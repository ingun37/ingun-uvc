import AVFoundation
import AVKit
import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

private enum MergeDuration {
    static let defaultValue = 7.0
}

private enum TeamNames {
    static let teamLongNames: [String: String] = [
        "ATL": "Hawks",
        "BOS": "Celtics",
        "BKN": "Nets",
        "CHA": "Hornets",
        "CHI": "Bulls",
        "CLE": "Cavs",
        "DAL": "Mavs",
        "DEN": "Nuggets",
        "DET": "Pistons",
        "GSW": "Warriors",
        "HOU": "Rockets",
        "IND": "Pacers",
        "LAC": "Clippers",
        "LAL": "Lakers",
        "MEM": "Grizzlies",
        "MIA": "Heat",
        "MIL": "Bucks",
        "MIN": "Wolves",
        "NOP": "Pelicans",
        "NYK": "Knicks",
        "OKC": "Thunder",
        "ORL": "Magic",
        "PHI": "76ers",
        "PHX": "Suns",
        "POR": "Blazers",
        "SAC": "Kings",
        "SAS": "Spurs",
        "TOR": "Raptors",
        "UTA": "Jazz",
        "WAS": "Wizards",
    ]
}

private enum InputKind: String, CaseIterable, Hashable {
    case video = "Video"
    case mapping = "Game time mapping JSON"
    case attempts = "Field goal attempts CSV"
    case boxscore = "Final box score CSV (optional)"

    static let required: [Self] = [.video, .mapping, .attempts]

    var types: [UTType] {
        switch self {
        case .video: [.movie, .video]
        case .mapping: [.json]
        case .attempts, .boxscore: [.commaSeparatedText]
        }
    }
}

private final class FileAccess {
    let url: URL
    private let scoped: Bool

    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if scoped { url.stopAccessingSecurityScopedResource() }
    }
}

@MainActor @Observable
private final class EditorModel {
    enum Scene { case choose, edit, compilation }

    var scene: Scene = .choose
    var clips: [Clip] = []
    var unmatched: [String] = []
    var videoDuration = 0.0
    var teams: [String] = []
    var countEvents: [String: [CountEvent]] = [:]
    var boxScore: BoxScore?
    var gameDate: String?
    var message = ""
    var errorDetails: String?
    var isBusy = false
    var exportedURL: URL?
    var playerExportURLs: [URL] = []
    var exportedPlayerStats: [PlayerFieldGoalStats] = []
    var effectWarnings: [String] = []
    var shotEffectSettings: ShotEffectSettings = .defaults
    var mergeDuration = MergeDuration.defaultValue
    private var files: [InputKind: FileAccess] = [:]

    var videoURL: URL? { files[.video]?.url }
    var canContinue: Bool { InputKind.required.allSatisfy { files[$0] != nil } && !isBusy }
    var selectedClips: [Clip] { clips.filter(\.included) }
    var missingLocationCount: Int {
        selectedClips.flatMap(\.captions).filter { $0.location == nil }.count
    }
    var playerKeys: [String] {
        ClipPlanner.playerKeys(clips: clips, countEvents: countEvents)
    }
    var playerGroups: [(key: String, name: String, clips: [Clip])] {
        let keys = playerKeys.filter { key in selectedClips.contains { $0.players.contains(key) } }
        return keys.map { key in
            (key, String(key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).last ?? ""),
             selectedClips.filter { $0.players.contains(key) })
        }
    }

    func name(for kind: InputKind) -> String { files[kind]?.url.lastPathComponent ?? "Choose file…" }

    func accept(_ url: URL, for kind: InputKind) -> Bool {
        guard url.isFileURL,
              let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
              kind.types.contains(where: { type.conforms(to: $0) }) else { return false }
        files[kind] = FileAccess(url)
        clips = []
        unmatched = []
        countEvents = [:]
        boxScore = nil
        exportedURL = nil
        playerExportURLs = []
        exportedPlayerStats = []
        effectWarnings = []
        message = ""
        errorDetails = nil
        return true
    }

    func choose(_ kind: InputKind) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = kind.types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            _ = accept(url, for: kind)
        }
    }

    func prepare() async {
        guard let video = videoURL,
              let mapping = files[.mapping]?.url,
              let attempts = files[.attempts]?.url else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let asset = AVURLAsset(url: video)
            guard try await !asset.loadTracks(withMediaType: .video).isEmpty else {
                throw VideoCompilation.CompilationError.noVideo
            }
            let duration = try await asset.load(.duration).seconds
            let ranges = try JSONDecoder().decode([ClockRange].self, from: Data(contentsOf: mapping))
            let csv = try String(contentsOf: attempts, encoding: .utf8)
            teams = try ClipPlanner.teams(from: csv)
            let shots = try ClipPlanner.attempts(from: csv)
            countEvents = try ClipPlanner.countEvents(from: csv)
            boxScore = try files[.boxscore].map {
                try BoxScore(csv: String(contentsOf: $0.url, encoding: .utf8))
            }
            let plan = try ClipPlanner.plan(attempts: shots, ranges: ranges, videoDuration: duration, mergeDuration: mergeDuration)
            videoDuration = duration
            clips = plan.clips
            unmatched = plan.unmatched
            message = plan.clips.isEmpty ? "No missed attempts matched the game time mapping." : ""
            scene = .edit
        } catch {
            message = error.localizedDescription
        }
    }

    func export(to outputURL: URL? = nil, effects: [ShotEffectKey: AppliedShotEffect] = [:]) async {
        guard let video = videoURL, !selectedClips.isEmpty else { return }
        let destination: URL
        if let outputURL {
            destination = outputURL
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.mpeg4Movie]
            panel.nameFieldStringValue = "Missed Field Goals.mp4"
            guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
            destination = selectedURL
        }
        let access = FileAccess(destination)
        let groups = playerGroups
        isBusy = true
        exportedURL = nil
        playerExportURLs = []
        exportedPlayerStats = []
        effectWarnings = []
        errorDetails = nil
        message = "Exporting compilation…"
        defer { isBusy = false; _ = access }
        var exportPhase = "prepare the compilation"
        do {
            var warnings: [String] = []
            var prepared: [ShotEffectKey: PreparedShotEffect] = [:]
            let fetchDateText = gameDate ?? destination.deletingPathExtension().lastPathComponent
                .components(separatedBy: " | ").last
            let date = PlayerAttemptFetcher.gameDate(fetchDateText)
            let courtSpots = Result { try CourtSpotMap.bundled() }
            var fetched: [String: Result<String, Error>] = [:]
            for clip in selectedClips {
                for index in clip.attempts.indices {
                    let key = ShotEffectKey(clipID: clip.id, attemptIndex: index)
                    guard let effect = effects[key] else { continue }
                    let label = "\(effect.playerName), attempt \(index + 1)"
                    guard effect.timestamp >= clip.start, effect.timestamp < clip.end else {
                        warnings.append("\(label): saved release frame is outside the edited clip")
                        continue
                    }
                    guard let playerID = effect.playerID, !playerID.isEmpty else {
                        warnings.append("\(label): \(ShotEffectError.missingPlayerID.localizedDescription)")
                        continue
                    }
                    guard let date else {
                        warnings.append("\(label): \(ShotEffectError.missingDate.localizedDescription)")
                        continue
                    }
                    if fetched[playerID] == nil {
                        message = "Fetching past-year attempts for \(effect.playerName)…"
                        do {
                            let csv = try await PlayerAttemptFetcher.fetch(playerID: playerID, gameDate: date)
                            fetched[playerID] = .success(csv)
                            do {
                                _ = try PlayerAttemptFetcher.saveCopy(csv, shortName: effect.playerName,
                                                                     playerID: playerID, beside: video)
                            } catch {
                                warnings.append("\(label): Could not save the past-year CSV beside the input video: \(error.localizedDescription)")
                                effectWarnings = warnings
                            }
                        } catch {
                            fetched[playerID] = .failure(error)
                        }
                    }
                    do {
                        let csv = try fetched[playerID]!.get()
                        guard let location = effect.shotLocation else {
                            throw ShotEffectError.missingShotLocation
                        }
                        let mapping = try courtSpots.get()
                        guard let spotIndex = mapping.nearestSpotIndex(to: location),
                              let spotLabel = mapping.label(at: spotIndex) else {
                            throw ShotEffectError.missingCourtSpot
                        }
                        let stats = try LocalShotStats.atSpot(spotIndex, in: csv, mapping: mapping)
                        guard stats.hasEnoughSamplesForEffect else {
                            let detail = "\(label) at \(String(format: "%.3f", effect.timestamp))s " +
                                "(\(effect.shotDescription)): \(stats.attempts) past-year attempts " +
                                "at \(spotLabel); at least \(LocalShotStats.minimumSamplesForEffect) required"
                            print("[ClipCompiler] Skipped shot effect: \(detail)")
                            warnings.append(detail)
                            effectWarnings = warnings
                            continue
                        }
                        prepared[key] = PreparedShotEffect(effect: effect, stats: stats,
                                                           spotLabel: spotLabel)
                    } catch {
                        warnings.append("\(label): \(error.localizedDescription)")
                        effectWarnings = warnings
                    }
                }
            }
            effectWarnings = warnings
            let compilationCard = try boxScore.map {
                try BoxScoreVideo.render(CompilationBoxScoreView(boxScore: $0, date: gameDate))
            }
            let playerCards: [String: CGImage] = try boxScore.map { score in
                var cards: [String: CGImage] = [:]
                for group in groups {
                    guard let player = score.players.first(where: { $0.matches(group.key) }) else {
                        throw BoxScore.BoxScoreError.playerMissing(group.name)
                    }
                    cards[group.key] = try BoxScoreVideo.render(PlayerBoxScoreView(player: player))
                }
                return cards
            } ?? [:]
            exportPhase = "export the all-player compilation"
            message = "Exporting compilation…"
            try await VideoCompilation.export(videoURL: video, clips: selectedClips,
                                              destination: destination, endCard: compilationCard,
                                              shotEffects: prepared,
                                              shotEffectSettings: shotEffectSettings)
            var playerURLs: [URL] = []
            var usedNames: Set<String> = [destination.lastPathComponent.lowercased()]
            let compilationName = destination.deletingPathExtension().lastPathComponent
            let dateText = gameDate ?? compilationName.components(separatedBy: " | ").last.flatMap {
                $0 == compilationName ? nil : $0
            } ?? "Unknown date"
            let shortDate = dateText.components(separatedBy: ",").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? dateText
            for group in groups {
                let safeName = group.name.replacingOccurrences(of: #"[^\p{L}\p{N}._ -]"#,
                    with: "_", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
                let team = String(group.key.split(separator: "|", maxSplits: 1,
                    omittingEmptySubsequences: false).first ?? "")
                let opponent = teams.first { $0 != team } ?? "Unknown team"
                let opponentName = TeamNames.teamLongNames[opponent] ?? opponent
                let base = "\(safeName.isEmpty ? "Unknown player" : safeName) | every brick VS \(opponentName) | \(dateText)"
                var name = base
                var suffix = 2
                while usedNames.contains("\(name).mp4".lowercased()) {
                    name = "\(base) \(suffix)"
                    suffix += 1
                }
                usedNames.insert("\(name).mp4".lowercased())
                let url = destination.deletingLastPathComponent().appendingPathComponent("\(name).mp4")
                exportPhase = "export \(group.name)'s video"
                message = "Exporting \(group.name)…"
                try await VideoCompilation.export(videoURL: video, clips: group.clips, destination: url,
                                                  title: group.name,
                                                  subtitle: "Every 🧱 VS \(opponent) | \(shortDate)",
                                                  player: group.key, square: true,
                                                  countEvents: countEvents[group.key] ?? [],
                                                  endCard: playerCards[group.key],
                                                  shotEffects: prepared,
                                                  shotEffectSettings: shotEffectSettings)
                playerURLs.append(url)
            }
            exportedURL = destination
            playerExportURLs = playerURLs
            exportedPlayerStats = PlayerFieldGoalStats.exportedPlayers(groups.map(\.key), countEvents: countEvents)
            message = "Saved compilation and \(playerURLs.count) player videos to \(destination.deletingLastPathComponent().path)."
            effectWarnings = warnings
        } catch {
            message = "Could not \(exportPhase)."
            errorDetails = Self.errorDetails(for: error)
        }
    }

    private static func errorDetails(for error: Error) -> String {
        var lines: [String] = []
        var current: NSError? = error as NSError
        var seen: Set<ObjectIdentifier> = []
        while let problem = current, seen.insert(ObjectIdentifier(problem)).inserted {
            lines.append("\(problem.localizedDescription) [\(problem.domain), code \(problem.code)]")
            if let reason = problem.localizedFailureReason, !reason.isEmpty,
               reason != problem.localizedDescription {
                lines.append("Reason: \(reason)")
            }
            if let suggestion = problem.localizedRecoverySuggestion, !suggestion.isEmpty {
                lines.append("Suggestion: \(suggestion)")
            }
            current = problem.userInfo[NSUnderlyingErrorKey] as? NSError
            if current != nil { lines.append("Caused by:") }
        }
        return lines.joined(separator: "\n")
    }
}

struct ContentView: View {
    @Environment(ShotEffectStore.self) private var shotEffects
    let videoURL: URL?
    let mappingURL: URL?
    let attemptsURL: URL?
    let boxscoreURL: URL?
    let outputURL: URL?
    let gameDate: String?
    private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    private let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    @State private var model = EditorModel()
    @State private var didLoadLaunchInputs = false
    @State private var dateInput = ""
    @State private var ellipseSizeInput = String(ShotEffectSettings.defaults.ellipseWidthMultiplier)
    @State private var effectDurationInput = String(ShotEffectSettings.defaults.duration)
    @State private var cropReturnDurationInput = String(ShotEffectSettings.defaults.cropReturnDuration)
    @State private var mergeDurationInput = String(MergeDuration.defaultValue)
    @State private var previewSpeed = 4.0
    @State private var selectedPlayerKey: String?
    @State private var selectedAttemptIndex = 0
    @State private var effectSelection: ShotEffectWindow?
    @State private var enabledEffects: Set<ShotEffectKey> = []
    @State private var didAutoPrepare = false
    @State private var selectedPreviewID: UUID?
    @State private var moveAllByClipID: [UUID: Bool] = [:]
    @State private var previewPlayToggle = 0
    @State private var previewKeyMonitor: Any?

    init(videoURL: URL? = nil, mappingURL: URL? = nil,
         attemptsURL: URL? = nil, boxscoreURL: URL? = nil,
         outputURL: URL? = nil, gameDate: String? = nil) {
        self.videoURL = videoURL
        self.mappingURL = mappingURL
        self.attemptsURL = attemptsURL
        self.boxscoreURL = boxscoreURL
        self.outputURL = outputURL
        self.gameDate = gameDate
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("ClipCompiler").font(.largeTitle.bold())
                Spacer()
                Text(stepTitle).foregroundStyle(.secondary)
                Text("Version \(version) (\(build))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Divider()
            switch model.scene {
            case .choose: chooseScene
            case .edit: editScene
            case .compilation: compilationScene
            }
            if !model.message.isEmpty {
                Text(model.message)
                    .foregroundStyle(model.exportedURL == nil ? .orange : .green)
                    .accessibilityIdentifier("statusMessage")
            }
            if let details = model.errorDetails {
                ScrollView {
                    Text(details)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 170)
                .accessibilityIdentifier("exportErrorDetails")
            }
            if !model.effectWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Skipped special effects", systemImage: "exclamationmark.triangle.fill")
                    ScrollView {
                        Text(model.effectWarnings.joined(separator: "\n\n"))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 170)
                }
                .foregroundStyle(.orange)
            }
        }
        .padding(24)
        .frame(minWidth: 1180, minHeight: 760)
        .onAppear {
            guard !didLoadLaunchInputs else { return }
            didLoadLaunchInputs = true
            model.gameDate = gameDate
            var invalidPaths: [String] = []
            for (kind, url) in [(InputKind.video, videoURL), (.mapping, mappingURL),
                                (.attempts, attemptsURL), (.boxscore, boxscoreURL)] {
                if let url, !model.accept(url, for: kind) {
                    invalidPaths.append("\(kind.rawValue): \(url.path)")
                }
            }
            if !invalidPaths.isEmpty {
                model.message = "Could not use launch inputs: \(invalidPaths.joined(separator: ", "))."
            }
            prepareIfReady()
        }
    }

    private var stepTitle: String {
        switch model.scene {
        case .choose: "1 of \(outputURL == nil ? 3 : 2) · Choose files"
        case .edit: "2 of \(outputURL == nil ? 3 : 2) · Edit clips"
        case .compilation: "3 of 3 · Compilation"
        }
    }

    private var chooseScene: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Choose the source video and its game data.")
                .font(.title2)
            ForEach(InputKind.allCases, id: \.self) { kind in
                HStack {
                    Text(kind.rawValue).frame(width: 230, alignment: .leading)
                    Text(model.name(for: kind))
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Choose…") { model.choose(kind) }
                }
                .padding(10)
                .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .dropDestination(for: URL.self) { urls, _ in
                    guard urls.count == 1, let url = urls.first else { return false }
                    return model.accept(url, for: kind)
                }
            }
            if gameDate == nil {
                HStack {
                    Text("Game date").frame(width: 230, alignment: .leading)
                    TextField("Nov 16, 2026", text: $dateInput)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("gameDateInput")
                    Text("MMM d, yyyy")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                if !dateInput.isEmpty && PlayerAttemptFetcher.inputGameDate(dateInput) == nil {
                    Text("Enter the game date like Nov 16, 2026.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            HStack {
                Text("Ellipse size").frame(width: 230, alignment: .leading)
                TextField("Width multiplier", text: $ellipseSizeInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Text("× bounding box width")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Shot effect duration").frame(width: 230, alignment: .leading)
                TextField("Seconds", text: $effectDurationInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Text("seconds")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Crop return duration").frame(width: 230, alignment: .leading)
                TextField("Seconds", text: $cropReturnDurationInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Text("seconds after the last shot effect in a clip")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if shotEffectSettingsInput == nil {
                Text("Use an ellipse size from 0.1 to 10, an effect duration from 0.3 to 30 seconds, and a crop return duration from 0.1 to 5 seconds.")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Text("Merge duration").frame(width: 230, alignment: .leading)
                TextField("Seconds", text: $mergeDurationInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Text("seconds between consecutive attempts by the same team")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if mergeDurationValue == nil {
                Text("Enter a merge duration from 0 to 60 seconds.")
                    .font(.caption).foregroundStyle(.orange)
            }
            Spacer()
            HStack {
                Spacer()
                Button(model.isBusy ? "Reading files…" : "Next") {
                    guard let settings = shotEffectSettingsInput else { return }
                    model.shotEffectSettings = settings
                    model.mergeDuration = mergeDurationValue ?? MergeDuration.defaultValue
                    didAutoPrepare = true
                    if gameDate == nil {
                        model.gameDate = PlayerAttemptFetcher.inputGameDate(dateInput)
                    }
                    Task { await model.prepare() }
                }
                .disabled(!model.canContinue ||
                          shotEffectSettingsInput == nil || mergeDurationValue == nil ||
                          (gameDate == nil && PlayerAttemptFetcher.inputGameDate(dateInput) == nil))
                .keyboardShortcut(.defaultAction)
            }
        }
        .onChange(of: model.canContinue) { _, _ in prepareIfReady() }
        .onChange(of: dateInput) { _, _ in prepareIfReady() }
        .onChange(of: ellipseSizeInput) { _, _ in prepareIfReady() }
        .onChange(of: effectDurationInput) { _, _ in prepareIfReady() }
        .onChange(of: cropReturnDurationInput) { _, _ in prepareIfReady() }
        .onChange(of: mergeDurationInput) { _, _ in prepareIfReady() }
    }

    private var mergeDurationValue: Double? {
        guard let value = Double(mergeDurationInput), value.isFinite, (0...60).contains(value) else { return nil }
        return value
    }

    private func prepareIfReady() {
        guard !didAutoPrepare, model.scene == .choose, model.canContinue,
              let settings = shotEffectSettingsInput, let mergeDuration = mergeDurationValue,
              gameDate != nil || PlayerAttemptFetcher.inputGameDate(dateInput) != nil else { return }
        didAutoPrepare = true
        model.shotEffectSettings = settings
        model.mergeDuration = mergeDuration
        if gameDate == nil { model.gameDate = PlayerAttemptFetcher.inputGameDate(dateInput) }
        Task { await model.prepare() }
    }

    private var shotEffectSettingsInput: ShotEffectSettings? {
        ShotEffectSettings.parse(ellipseSize: ellipseSizeInput, duration: effectDurationInput,
                                 cropReturnDuration: cropReturnDurationInput)
    }

    private struct PlayerAttemptEntry: Identifiable {
        let clipID: UUID
        let attemptIndex: Int
        let time: Double
        let gameTime: String
        let description: String
        var id: String { "\(clipID.uuidString)-\(attemptIndex)" }
    }

    private var selectedEntries: [PlayerAttemptEntry] {
        guard let selectedPlayerKey else { return [] }
        return model.clips.flatMap { clip in
            clip.attempts.indices.compactMap { index -> PlayerAttemptEntry? in
                guard clip.attempts[index].player == selectedPlayerKey else { return nil }
                return PlayerAttemptEntry(clipID: clip.id, attemptIndex: index,
                                          time: clip.attempts[index].originalSourceTime,
                                          gameTime: clip.gameTimes.indices.contains(index) ? clip.gameTimes[index] : "",
                                          description: clip.descriptions.indices.contains(index) ? clip.descriptions[index] : "")
            }
        }.sorted { $0.time < $1.time }
    }

    private func selectPlayer(_ key: String) {
        guard model.playerKeys.contains(key) else { return }
        selectedPlayerKey = key
        if let first = selectedEntries.first {
            selectedPreviewID = first.clipID
            selectedAttemptIndex = first.attemptIndex
            restoreEffectEditor(for: first.clipID, preferredIndex: first.attemptIndex)
        } else {
            selectedPreviewID = nil
            effectSelection = nil
        }
    }

    private func selectAttempt(_ entry: PlayerAttemptEntry) {
        selectedPreviewID = entry.clipID
        selectedAttemptIndex = entry.attemptIndex
        restoreEffectEditor(for: entry.clipID, preferredIndex: entry.attemptIndex)
    }

    private func restoreEffectEditor(for clipID: UUID, preferredIndex: Int) {
        guard let clip = model.clips.first(where: { $0.id == clipID }),
              let videoURL = model.videoURL else { effectSelection = nil; return }
        let indices = [preferredIndex] + clip.attempts.indices.filter { $0 != preferredIndex }
        guard let index = indices.first(where: {
            let key = ShotEffectKey(clipID: clipID, attemptIndex: $0)
            return enabledEffects.contains(key) || shotEffects.effects[key] != nil
        }) else { effectSelection = nil; return }
        effectSelection = shotEffectWindow(for: clip, attemptIndex: index,
                                           videoURL: videoURL, settings: model.shotEffectSettings)
    }

    private func setEffect(_ enabled: Bool, for clip: Clip, attemptIndex: Int, videoURL: URL) {
        let key = ShotEffectKey(clipID: clip.id, attemptIndex: attemptIndex)
        if enabled {
            enabledEffects.insert(key)
            effectSelection = shotEffectWindow(for: clip, attemptIndex: attemptIndex,
                                               videoURL: videoURL, settings: model.shotEffectSettings)
        } else {
            enabledEffects.remove(key)
            shotEffects.effects.removeValue(forKey: key)
            if effectSelection?.clipID == clip.id && effectSelection?.attemptIndex == attemptIndex {
                effectSelection = nil
            }
        }
    }

    private var editScene: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Missed field goals").font(.title2.bold())
                Spacer()
                Text("\(model.clips.count) clips · \(model.selectedClips.count) included")
                    .foregroundStyle(.secondary)
            }
            if !model.unmatched.isEmpty {
                DisclosureGroup("\(model.unmatched.count) attempts could not be placed in the source video") {
                    ForEach(model.unmatched, id: \.self) { Text($0).font(.caption) }
                }
            }
            if model.missingLocationCount > 0 {
                Label("\(model.missingLocationCount) included attempts have no shot location. Their captions will appear at the bottom center.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            HStack {
                Text("Preview speed")
                Slider(value: $previewSpeed, in: 0.5...6).frame(maxWidth: 250)
                Text("\(previewSpeed, specifier: "%.1f")×").monospacedDigit()
                Spacer()
                Text("⌃Tab players · ⌘↑/↓ attempts · ←/→ move clip · Space play · 1/2 shot effect")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.playerKeys, id: \.self) { key in
                        let name = String(key.split(separator: "|", maxSplits: 1).last ?? "")
                        let attempts = model.countEvents[key]?.last?.attempted ?? 0
                        Button("\(name) (\(attempts))") { selectPlayer(key) }
                            .buttonStyle(.bordered)
                            .tint(selectedPlayerKey == key ? .accentColor : .gray)
                            .accessibilityLabel("\(name), \(attempts) field goal attempts")
                    }
                }
                .padding(.vertical, 3)
            }
            Divider()
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(selectedEntries) { entry in
                            Button {
                                selectAttempt(entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.gameTime).font(.headline).monospacedDigit()
                                    Text(entry.description).font(.caption).lineLimit(2)
                                    if let clip = model.clips.first(where: { $0.id == entry.clipID }),
                                       clip.attempts.count > 1 {
                                        Text("Merged · \(clip.attempts.count) attempts")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(selectedPreviewID == entry.clipID && selectedAttemptIndex == entry.attemptIndex
                                            ? Color.accentColor.opacity(0.22) : Color.gray.opacity(0.10),
                                            in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(width: 210)
                .accessibilityIdentifier("attemptSidebar")
                if let selectedPreviewID,
                   let index = model.clips.firstIndex(where: { $0.id == selectedPreviewID }),
                   let videoURL = model.videoURL {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ClipRow(clip: $model.clips[index], videoURL: videoURL,
                                    videoDuration: model.videoDuration,
                                    previewSpeed: previewSpeed, isSelected: true,
                                    playToggle: previewPlayToggle,
                                    moveAll: moveAllBinding(for: selectedPreviewID),
                                    effectEnabled: { attemptIndex in
                                        let key = ShotEffectKey(clipID: selectedPreviewID, attemptIndex: attemptIndex)
                                        return enabledEffects.contains(key) || shotEffects.effects[key] != nil
                                    }, setEffectEnabled: { attemptIndex, enabled in
                                        setEffect(enabled, for: model.clips[index],
                                                  attemptIndex: attemptIndex, videoURL: videoURL)
                                    })
                                .id(selectedPreviewID)
                            if let effectSelection, effectSelection.clipID == selectedPreviewID {
                                Text("Shot effect · attempt \(effectSelection.attemptIndex + 1)")
                                    .font(.title3.bold())
                                ShotEffectView(selection: effectSelection)
                                    .id("\(effectSelection.clipID)-\(effectSelection.attemptIndex)")
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("No mapped attempts", systemImage: "film")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            HStack {
                Button("Back") { model.scene = .choose }
                Spacer()
                Button(outputURL == nil ? "Next" : (model.isBusy ? "Exporting…" : "Export")) {
                    if let outputURL {
                        Task { await model.export(to: outputURL, effects: shotEffects.effects) }
                    } else {
                        model.scene = .compilation
                    }
                }
                .disabled(model.selectedClips.isEmpty || model.isBusy)
                .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            if selectedPlayerKey == nil, let first = model.playerKeys.first { selectPlayer(first) }
            installKeyMonitor()
        }
        .onDisappear {
            if let previewKeyMonitor {
                NSEvent.removeMonitor(previewKeyMonitor)
                self.previewKeyMonitor = nil
            }
        }
    }

    private func installKeyMonitor() {
        guard previewKeyMonitor == nil else { return }
        previewKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window === NSApp.mainWindow, NSApp.modalWindow == nil else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 48, modifiers == .control || modifiers == [.control, .shift] {
                guard !model.playerKeys.isEmpty else { return nil }
                let index = model.playerKeys.firstIndex(of: selectedPlayerKey ?? "") ?? 0
                let offset = modifiers.contains(.shift) ? -1 : 1
                selectPlayer(model.playerKeys[(index + offset + model.playerKeys.count) % model.playerKeys.count])
                return nil
            }
            if (modifiers == .command || modifiers == .control),
               event.keyCode == 125 || event.keyCode == 126 {
                let entries = selectedEntries
                guard !entries.isEmpty else { return nil }
                let index = entries.firstIndex {
                    $0.clipID == selectedPreviewID && $0.attemptIndex == selectedAttemptIndex
                } ?? 0
                selectAttempt(entries[min(max(index + (event.keyCode == 125 ? 1 : -1), 0), entries.count - 1)])
                return nil
            }
            guard modifiers.isEmpty else { return event }
            switch event.keyCode {
            case 49:
                if selectedPreviewID != nil { previewPlayToggle += 1 }
                return nil
            case 18, 19, 83, 84:
                guard let selectedPreviewID,
                      let clip = model.clips.first(where: { $0.id == selectedPreviewID }),
                      let videoURL = model.videoURL else { return event }
                let attemptIndex = (event.keyCode == 18 || event.keyCode == 83) ? 0 : 1
                guard clip.attempts.indices.contains(attemptIndex) else { return event }
                setEffect(true, for: clip, attemptIndex: attemptIndex, videoURL: videoURL)
                return nil
            case 123, 124:
                guard let selectedPreviewID,
                      moveAllByClipID[selectedPreviewID, default: true],
                      let index = model.clips.firstIndex(where: { $0.id == selectedPreviewID }) else { return event }
                let clip = model.clips[index]
                let first = clip.attempts.map(\.originalSourceTime).min() ?? clip.originalStart
                let last = clip.attempts.map(\.originalSourceTime).max() ?? clip.originalEnd
                let range = max(0, first - 15)...min(model.videoDuration, last + 15)
                model.clips[index].moveHandle(0, to: clip.start + (event.keyCode == 123 ? -0.5 : 0.5),
                                              moveAll: true, in: range)
                return nil
            default:
                return event
            }
        }
    }

    private var compilationScene: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Compilation").font(.title2.bold())
            Text("\(model.selectedClips.count) included clips · \(ClipPlanner.clockLabel(model.selectedClips.reduce(0) { $0 + $1.end - $1.start })) total")
            Text("Video cuts at each clip boundary. Audio extends across the cut and fades between clips where source audio is available.")
                .foregroundStyle(.secondary)
            if let url = model.exportedURL {
                HStack {
                    Text(url.path).lineLimit(1).truncationMode(.middle)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            if !model.playerExportURLs.isEmpty {
                Text("Player videos: \(model.playerExportURLs.map(\.lastPathComponent).joined(separator: ", "))")
                    .textSelection(.enabled)
            }
            Spacer()
            HStack {
                Button("Back") { model.scene = .edit }
                Spacer()
                Button(model.isBusy ? "Exporting…" : "Choose Save Location and Export") {
                    Task { await model.export(effects: shotEffects.effects) }
                }
                .disabled(model.isBusy)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func moveAllBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { moveAllByClipID[id, default: true] },
            set: { moveAllByClipID[id] = $0 }
        )
    }
}

private struct ClipRow: View {
    @Binding var clip: Clip
    let videoURL: URL
    let videoDuration: Double
    let previewSpeed: Double
    let isSelected: Bool
    let playToggle: Int
    @Binding var moveAll: Bool
    let effectEnabled: (Int) -> Bool
    let setEffectEnabled: (Int, Bool) -> Void

    private var timelineRange: ClosedRange<Double> {
        let first = clip.attempts.map(\.originalSourceTime).min() ?? clip.originalStart
        let last = clip.attempts.map(\.originalSourceTime).max() ?? clip.originalEnd
        return max(0, first - 15)...min(videoDuration, last + 15)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 20) {
                ClipPreview(url: videoURL, start: clip.start, end: clip.end,
                            attemptTimes: clip.attempts.map(\.sourceTime), speed: previewSpeed,
                            isSelected: isSelected, playToggle: playToggle)
                    .frame(width: 400, height: 400)
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Include in compilation", isOn: $clip.included)
                    Text(clip.descriptions.joined(separator: " · "))
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Game time: \(clip.gameTimes.joined(separator: " · "))")
                        .monospacedDigit().foregroundStyle(.secondary)
                    if !clip.captions.isEmpty {
                        Text("FGM/FGA captions: \(clip.captions.map { $0.text.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " · "))")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    HStack {
                        Toggle("Move All", isOn: $moveAll)
                            .toggleStyle(.checkbox)
                        Spacer()
                        Text("\(ClipPlanner.clockLabel(clip.start)) – \(ClipPlanner.clockLabel(clip.end))")
                            .monospacedDigit().foregroundStyle(.secondary)
                        Button("Reset timing") { clip.resetTiming() }
                            .disabled(clip.timingIsOriginal)
                    }
                    ClipTimeline(clip: $clip, range: timelineRange, moveAll: moveAll)
                        .frame(height: 32)
                    Text((["Start \(ClipPlanner.clockLabel(clip.start))"] +
                          clip.attempts.enumerated().map { "Attempt \($0.offset + 1) \(ClipPlanner.clockLabel($0.element.sourceTime))" } +
                          ["End \(ClipPlanner.clockLabel(clip.end))"]).joined(separator: " · "))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    
                    Spacer(minLength: 8)
                    Text("Shot effects")
                        .font(.subheadline.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)],
                              alignment: .leading, spacing: 8) {
                        ForEach(clip.attempts.indices, id: \.self) { index in
                            Toggle("Attempt \(index + 1)", isOn: Binding(
                                get: { effectEnabled(index) },
                                set: { setEffectEnabled(index, $0) }))
                                .toggleStyle(.checkbox)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 400, alignment: .topLeading)
            }
            
        }
        .padding(12)
        .background(isSelected ? Color.accentColor.opacity(0.14) : Color.gray.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2))
    }
}

private func shotEffectWindow(for clip: Clip, attemptIndex: Int, videoURL: URL,
                              settings: ShotEffectSettings) -> ShotEffectWindow {
    let attempt = clip.attempts[attemptIndex]
    return ShotEffectWindow(clipID: clip.id, attemptIndex: attemptIndex,
                            videoURL: videoURL, clipStart: clip.start,
                            attemptTime: attempt.sourceTime,
                            playerID: attempt.playerID,
                            playerName: attempt.shortName ?? attempt.player?.split(separator: "|", maxSplits: 1).last.map(String.init) ?? "Player",
                            shotDescription: attempt.shotDescription,
                            shotX: attempt.location.map { Double($0.x) },
                            shotY: attempt.location.map { Double($0.y) },
                            settings: settings)
}

private struct ClipTimeline: View {
    @Binding var clip: Clip
    let range: ClosedRange<Double>
    let moveAll: Bool

    private let handleSize = 16.0
    @State private var dragOrigin: (index: Int, time: Double)?

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - handleSize)
            let span = max(0.001, range.upperBound - range.lowerBound)
            let times = [clip.start] + clip.attempts.map(\.sourceTime) + [clip.end]
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 4)
                    .padding(.horizontal, handleSize / 2)
                Capsule()
                    .fill(Color.accentColor.opacity(0.45))
                    .frame(width: max(0, (clip.end - clip.start) / span * width), height: 4)
                    .offset(x: handleSize / 2 + (clip.start - range.lowerBound) / span * width)
                ForEach(times.indices, id: \.self) { index in
                    let time = times[index]
                    let isEdge = index == 0 || index == times.count - 1
                    RoundedRectangle(cornerRadius: isEdge ? 4 : 8)
                        .fill(isEdge ? Color.accentColor : Color.orange)
                        .frame(width: handleSize, height: isEdge ? 24 : 20)
                        .overlay(RoundedRectangle(cornerRadius: isEdge ? 4 : 8)
                            .strokeBorder(.white, lineWidth: 1))
                        .offset(x: (time - range.lowerBound) / span * width)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("clipTimeline"))
                            .onChanged { value in
                                if dragOrigin?.index != index { dragOrigin = (index, time) }
                                guard let dragOrigin else { return }
                                clip.moveHandle(index, to: dragOrigin.time + value.translation.width / width * span,
                                                moveAll: moveAll, in: range)
                            }
                            .onEnded { _ in dragOrigin = nil })
                        .accessibilityLabel(index == 0 ? "Start" : index == times.count - 1 ? "End" : "Attempt \(index)")
                        .accessibilityValue(ClipPlanner.clockLabel(time))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .coordinateSpace(name: "clipTimeline")
        }
    }
}

private struct ClipPreview: View {
    let url: URL
    let start: Double
    let end: Double
    let attemptTimes: [Double]
    let speed: Double
    let isSelected: Bool
    let playToggle: Int
    @State private var player = AVPlayer()
    @State private var timeObserver: Any?
    @State private var previousPlaybackTime: Double?
    @State private var observedAttemptTimes: [Double] = []
    @State private var flashTask: Task<Void, Never>?
    @State private var isFlashing = false

    var body: some View {
        NativePlayerView(player: player)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.yellow, lineWidth: 10)
                    .shadow(color: .yellow.opacity(0.8), radius: 8)
                    .opacity(isFlashing ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .onAppear {
                observedAttemptTimes = attemptTimes
                player.defaultRate = Float(speed)
                player.replaceCurrentItem(with: AVPlayerItem(url: url))
                resetRange()
                timeObserver = player.addPeriodicTimeObserver(
                    forInterval: CMTime(seconds: 1.0 / 60.0, preferredTimescale: 600),
                    queue: .main
                ) { time in
                    let currentTime = time.seconds
                    guard currentTime.isFinite else { return }
                    if player.rate > 0, let previousPlaybackTime,
                       observedAttemptTimes.contains(where: { previousPlaybackTime < $0 && $0 <= currentTime }) {
                        flashAtAttempt()
                    }
                    previousPlaybackTime = currentTime
                }
            }
            .onChange(of: speed) { _, newSpeed in
                player.defaultRate = Float(newSpeed)
                if player.timeControlStatus != .paused {
                    player.rate = Float(newSpeed)
                }
            }
            .onChange(of: isSelected) { _, selected in
                if !selected { player.pause() }
            }
            .onChange(of: playToggle) { _, _ in
                guard isSelected else { return }
                if player.timeControlStatus == .paused {
                    player.playImmediately(atRate: Float(speed))
                } else {
                    player.pause()
                }
            }
            .onChange(of: start) { _, _ in resetRange() }
            .onChange(of: end) { _, _ in resetRange() }
            .onChange(of: attemptTimes) { _, _ in
                observedAttemptTimes = attemptTimes
                previousPlaybackTime = player.currentTime().seconds
            }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { notification in
                guard let item = notification.object as? AVPlayerItem, item === player.currentItem else { return }
                player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
            }
            .onDisappear {
                flashTask?.cancel()
                flashTask = nil
                isFlashing = false
                if let timeObserver {
                    player.removeTimeObserver(timeObserver)
                    self.timeObserver = nil
                }
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
    }

    private func flashAtAttempt() {
        flashTask?.cancel()
        isFlashing = true
        flashTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            isFlashing = false
        }
    }

    private func resetRange() {
        player.pause()
        flashTask?.cancel()
        flashTask = nil
        isFlashing = false
        previousPlaybackTime = nil
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
    }
}

// AVKit's SwiftUI VideoPlayer bridge can abort during metadata initialization in
// archived Release builds. Use the native macOS player view directly instead.
private struct NativePlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        view.videoGravity = .resizeAspectFill
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
    }
}

#Preview { ContentView() }
