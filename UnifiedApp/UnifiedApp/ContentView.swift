import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

private struct Game: Identifiable {
    // Edit these values to change the names used in output filenames.
    private static let teamLongNames: [String: String] = [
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

    let id: String
    let date: String
    let teams: String
    let home: String
    let away: String

    var displayDate: String {
        let inputDate = ISO8601DateFormatter().date(from: date + "T00:00:00Z")
        return inputDate.map {
            $0.formatted(.dateTime.month(.abbreviated).day().year().locale(Locale(identifier: "en_US_POSIX")))
        } ?? date
    }

    var outputName: String {
        let homeName = Self.teamLongNames[home] ?? home
        let awayName = Self.teamLongNames[away] ?? away
        return "\(homeName) VS \(awayName) | Bricklights | \(displayDate)"
    }

    var compilationFilename: String { outputName + ".mp4" }

    static func parse(_ output: String) -> [Game] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 4, parts[0].count == 10,
                parts[0].allSatisfy(\.isNumber)
            else { return nil }
            return Game(
                id: String(parts[0]),
                date: String(parts[1]),
                teams: "\(parts[2]) vs \(parts[3])",
                home: String(parts[2]),
                away: String(parts[3])
            )
        }
    }
}

private struct LaunchOptions {
    let home: String?
    let away: String?
    let date: String?
    let video: URL?
    let error: String?

    init(_ arguments: [String]) {
        var values: [String: String] = [:]
        var issue: String?
        let names: Set<String> = ["--home", "--away", "--year", "--month", "--date", "--video"]
        var index = 0
        while index < arguments.count {
            let key = arguments[index]
            guard names.contains(key), index + 1 < arguments.count,
                  !arguments[index + 1].hasPrefix("--"), values[key] == nil else {
                issue = "Invalid launch option: \(key)"
                break
            }
            values[key] = arguments[index + 1]
            index += 2
        }
        home = values["--home"]?.uppercased()
        away = values["--away"]?.uppercased()
        var parsedDate: String?
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        let dateParts = ["--home", "--away", "--year", "--month", "--date"]
        if dateParts.contains(where: { values[$0] != nil }) {
            if dateParts.contains(where: { values[$0] == nil }) {
                issue = "Provide --home, --away, --year, --month, and --date together."
            } else if let home, let away, home.count == 3, away.count == 3,
                      let year = values["--year"], year.count == 4,
                      let month = values["--month"], month.count == 3,
                      let day = values["--date"], let dayNumber = Int(day),
                      let monthNumber = monthFormatter.shortMonthSymbols.firstIndex(where: {
                          $0.uppercased() == month.uppercased()
                      }).map({ $0 + 1 }),
                      let yearNumber = Int(year),
                      Calendar(identifier: .gregorian).date(from: DateComponents(
                          year: yearNumber, month: monthNumber, day: dayNumber
                      )).map({ Calendar(identifier: .gregorian).dateComponents(
                          [.year, .month, .day], from: $0).day == dayNumber
                      }) == true {
                parsedDate = String(format: "%04d-%02d-%02d", yearNumber, monthNumber, dayNumber)
            } else {
                issue = "Invalid game date or team codes in launch options."
            }
        }
        date = parsedDate
        if let path = values["--video"] {
            let url = URL(fileURLWithPath: path)
            video = url
            if !FileManager.default.fileExists(atPath: url.path) {
                issue = "Video does not exist: \(url.path)"
            }
        } else { video = nil }
        error = issue
    }

    init?(handoffURL: URL) {
        guard let components = URLComponents(url: handoffURL, resolvingAgainstBaseURL: false),
              components.scheme == "unifiedapp", components.host == "launch" else { return nil }
        let arguments = (components.queryItems ?? []).flatMap { ["--" + $0.name, $0.value ?? ""] }
        self.init(arguments)
    }
}

private enum Runner {
    nonisolated static let root: URL = {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if FileManager.default.fileExists(
            atPath: cwd.appending(path: "data_fetcher").path
        ) {
            return cwd
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }()

    nonisolated static func executable(_ relativePath: String) throws -> URL {
        let url = root.appending(path: relativePath)
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw RunError.missing(relativePath)
        }
        return url
    }

    nonisolated static func run(
        _ executable: URL,
        arguments: [String],
        environment: [String: String] = [:],
        expectedOutput: URL? = nil
    ) throws -> String {
        let output = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString
        )
        let error = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString
        )
        FileManager.default.createFile(atPath: output.path, contents: nil)
        FileManager.default.createFile(atPath: error.path, contents: nil)
        defer {
            try? FileManager.default.removeItem(at: output)
            try? FileManager.default.removeItem(at: error)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(
            environment
        ) { _, new in new }
        process.standardOutput = try FileHandle(forWritingTo: output)
        process.standardError = try FileHandle(forWritingTo: error)
        try process.run()
        process.waitUntilExit()
        let stdout = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        let stderr = (try? String(contentsOf: error, encoding: .utf8)) ?? ""
        guard process.terminationStatus == 0 else {
            var details = ["Process exited with status \(process.terminationStatus)."]
            if !stdout.isEmpty { details.append("Output:\n\(stdout)") }
            if !stderr.isEmpty { details.append("Error output:\n\(stderr)") }
            throw RunError.failed(details.joined(separator: "\n\n"))
        }
        if let expectedOutput,
            !FileManager.default.fileExists(atPath: expectedOutput.path)
        {
            var details = ["The app closed without creating \(expectedOutput.path)."]
            if !stdout.isEmpty { details.append("Output:\n\(stdout)") }
            if !stderr.isEmpty { details.append("Error output:\n\(stderr)") }
            throw RunError.failed(details.joined(separator: "\n\n"))
        }
        return stdout
    }

    nonisolated static func runDataFetcher(
        arguments: [String], expectedOutput: URL? = nil
    ) throws -> String
    {
        let activate = root.appending(path: "data_fetcher/.venv/bin/activate")
        let script = root.appending(path: "data_fetcher/main.py")
        guard FileManager.default.fileExists(atPath: activate.path) else {
            throw RunError.missing("data_fetcher/.venv/bin/activate")
        }
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw RunError.missing("data_fetcher/main.py")
        }
        return try run(
            URL(fileURLWithPath: "/bin/zsh"),
            arguments: [
                "-ic", "source \"$1\" && shift && exec python \"$@\"",
                "data-fetcher", activate.path, script.path,
            ] + arguments,
            expectedOutput: expectedOutput
        )
    }

    nonisolated static func appExecutable(_ relativePath: String, name: String)
        throws -> URL
    {
        let bundle = root.appending(path: relativePath)
        guard FileManager.default.fileExists(atPath: bundle.path) else {
            throw RunError.missing(relativePath)
        }
        return try executable(relativePath + "/Contents/MacOS/" + name)
    }

    enum RunError: LocalizedError {
        case missing(String), failed(String), missingOutput(String)
        var errorDescription: String? {
            switch self {
            case .missing(let path): "Required executable is missing: \(path)"
            case .failed(let message):
                message.trimmingCharacters(in: .whitespacesAndNewlines)
            case .missingOutput(let path):
                "The app closed without creating \(path)."
            }
        }
    }
}

@MainActor @Observable
private final class Workflow {
    enum Scene { case games, attempts, video, mapper, editor, thumbnail, upload, done }
    var scene: Scene = .games
    var page = "1"
    var games: [Game] = []
    var message = ""
    var busy = false
    var selectedGame: Game?
    var videoURL: URL?
    private var launchOptions = LaunchOptions(Array(ProcessInfo.processInfo.arguments.dropFirst()))
    private let tempDirectory = FileManager.default.temporaryDirectory
        .appending(
            path: "unified-app-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
    private var stagedCSVURL: URL { tempDirectory.appending(path: "attempts.csv") }
    private var stagedBoxscoreURL: URL { tempDirectory.appending(path: "boxscore.csv") }
    private var csvURL: URL? {
        guard let videoURL, let selectedGame else { return nil }
        return videoURL.deletingLastPathComponent().appendingPathComponent(
            "\(videoURL.deletingPathExtension().lastPathComponent)-\(selectedGame.id).csv"
        )
    }
    private var boxscoreURL: URL? {
        guard let videoURL, let selectedGame else { return nil }
        return videoURL.deletingLastPathComponent().appendingPathComponent(
            "\(videoURL.deletingPathExtension().lastPathComponent)-\(selectedGame.id)-boxscore.csv"
        )
    }
    private var jsonURL: URL? {
        guard let videoURL else { return nil }
        return videoURL.deletingLastPathComponent().appendingPathComponent(
            "\(videoURL.deletingPathExtension().lastPathComponent)-map.json"
        )
    }

    func start() async {
        if let error = launchOptions.error { message = error; return }
        guard let date = launchOptions.date, let home = launchOptions.home,
              let away = launchOptions.away else { return }
        let year = Int(date.prefix(4))!
        let season = date.dropFirst(5).prefix(2) >= "10" ? year : year - 1
        busy = true
        message = "Finding \(home) vs \(away) on \(date)…"
        do {
            let output = try await Task.detached {
                try Runner.runDataFetcher(arguments: [
                    "games", "--season", String(format: "%04d-%02d", season, (season + 1) % 100),
                    "--page-size", "2000",
                ])
            }.value
            let matches = Game.parse(output).filter {
                $0.date == date && $0.home == home && $0.away == away
            }
            busy = false
            guard matches.count == 1 else {
                message = matches.isEmpty
                    ? "No game found for \(home) vs \(away) on \(date)."
                    : "Multiple games found for \(home) vs \(away) on \(date)."
                return
            }
            await select(matches[0])
        } catch { busy = false; message = error.localizedDescription }
    }

    func start(handoffURL: URL) async {
        guard let options = LaunchOptions(handoffURL: handoffURL) else {
            message = "Invalid GuraStreaming handoff URL."
            return
        }
        launchOptions = options
        await start()
    }

    func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        useVideo(url)
    }

    func useVideo(_ url: URL) {
        guard let selectedGame else { return }
        let csv = url.deletingLastPathComponent().appendingPathComponent(
            "\(url.deletingPathExtension().lastPathComponent)-\(selectedGame.id).csv"
        )
        let boxscore = url.deletingLastPathComponent().appendingPathComponent(
            "\(url.deletingPathExtension().lastPathComponent)-\(selectedGame.id)-boxscore.csv"
        )
        do {
            try Data(contentsOf: stagedCSVURL).write(to: csv, options: .atomic)
            try Data(contentsOf: stagedBoxscoreURL).write(to: boxscore, options: .atomic)
            videoURL = url
            scene = .mapper
            Task { await runMapper() }
        } catch { message = error.localizedDescription }
    }

    func query() async {
        guard let number = Int(page), number > 0 else {
            message = "Enter a positive page number."
            return
        }
        busy = true
        message = "Querying games…"
        defer { busy = false }
        do {
            let output = try await Task.detached {
                try Runner.runDataFetcher(arguments: [
                    "games", "--page", String(number),
                ])
            }.value
            games = Game.parse(output)
            message =
                games.isEmpty
                ? output.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        } catch { message = error.localizedDescription }
    }

    func select(_ game: Game) async {
        videoURL = nil
        selectedGame = game
        scene = .attempts
        busy = true
        message = "Fetching attempts for \(game.id)…"
        defer { busy = false }
        do {
            try FileManager.default.createDirectory(
                at: tempDirectory,
                withIntermediateDirectories: true
            )
            let csv = stagedCSVURL
            let boxscore = stagedBoxscoreURL
            _ = try await Task.detached {
                try Runner.runDataFetcher(
                    arguments: ["attempts", game.id, "--output", csv.path,
                                "--boxscore", boxscore.path],
                    expectedOutput: csv
                )
            }.value
            guard FileManager.default.fileExists(atPath: boxscore.path) else {
                throw Runner.RunError.missingOutput(boxscore.path)
            }
            scene = .video
            message = "Choose the source video."
            if launchOptions.error == nil, let video = launchOptions.video { useVideo(video) }
        } catch { message = error.localizedDescription }
    }

    func runMapper() async {
        guard let videoURL, let json = jsonURL else { return }
        busy = true
        defer { busy = false }
        do {
            let executable = try Runner.appExecutable(
                "TheMapper/build/TheMapper.app",
                name: "TheMapper"
            )
            _ = try await Task.detached {
                try Runner.run(
                    executable,
                    arguments: [
                        "--video", videoURL.path, "--output", json.path,
                    ]
                )
            }.value
            guard FileManager.default.fileExists(atPath: json.path) else {
                throw Runner.RunError.missingOutput(json.path)
            }
            scene = .editor
            message = "ClipCompiler is open. Finish the compilation there."
            await runEditor(videoPath: videoURL.path)
        } catch { message = error.localizedDescription }
    }

    func runEditor(videoPath: String) async {
        guard let selectedGame, let json = jsonURL, let csv = csvURL,
              let boxscore = boxscoreURL else { return }
        busy = true
        defer { busy = false }
        do {
            let executable = try Runner.appExecutable(
                "ClipCompiler/build/ClipCompiler.app",
                name: "ClipCompiler"
            )
            let video = URL(fileURLWithPath: videoPath)
            let output = video.deletingLastPathComponent()
                .appendingPathComponent(
                    selectedGame.compilationFilename
                )
            let arguments = [
                "--video", videoPath, "--json", json.path,
                "--csv", csv.path, "--boxscore", boxscore.path,
                "--output", output.path,
                "--date", selectedGame.displayDate,
            ]
            _ = try await Task.detached {
                try Runner.run(executable, arguments: arguments)
            }.value
            scene = .thumbnail
            message = "ThumbnailGenerator is open. Finish the thumbnail there."
            await runThumbnailGenerator()
        } catch { message = error.localizedDescription }
    }

    func runThumbnailGenerator() async {
        guard let videoURL, let selectedGame else { return }
        busy = true
        defer { busy = false }
        do {
            let executable = try Runner.appExecutable(
                "ThumbnailGenerator/build/ThumbnailGenerator.app",
                name: "ThumbnailGenerator"
            )
            let output = videoURL.deletingLastPathComponent()
                .appendingPathComponent(selectedGame.outputName + ".jpg")
            let completion = tempDirectory.appending(path: "thumbnail-\(UUID().uuidString).complete")
            defer { try? FileManager.default.removeItem(at: completion) }
            _ = try await Task.detached {
                var arguments = [
                    "--video", videoURL.path,
                    "--home", selectedGame.home,
                    "--away", selectedGame.away,
                    "--date", selectedGame.displayDate,
                    "--output", output.path,
                    "--completion", completion.path,
                ]
                let candidates = videoURL.deletingLastPathComponent().appendingPathComponent(
                    videoURL.deletingPathExtension().lastPathComponent + "-thumbnail-candidates"
                )
                if (try? candidates.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    arguments += ["--thumbnail-candidates", candidates.path]
                }
                return try Runner.run(executable, arguments: arguments, expectedOutput: completion)
            }.value
            guard FileManager.default.fileExists(atPath: output.path) else {
                throw Runner.RunError.missingOutput(output.path)
            }
            scene = .upload
            message = "Review and submit videos in VidUploading."
            await runUploader()
        } catch { message = error.localizedDescription }
    }

    func runUploader() async {
        guard let videoURL, let selectedGame else { return }
        busy = true
        defer { busy = false }
        do {
            let executable = try Runner.appExecutable(
                "VidUploading/build/VidUploading.app", name: "VidUploading"
            )
            let arguments = [
                "--home", selectedGame.home, "--away", selectedGame.away,
                "--directory", videoURL.deletingLastPathComponent().path,
            ]
            _ = try await Task.detached {
                try Runner.run(executable, arguments: arguments)
            }.value
            scene = .done
            message = "VidUploading closed."
        } catch { message = error.localizedDescription }
    }
}

struct ContentView: View {
    @State private var workflow = Workflow()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("Unified App").font(.largeTitle.bold())
                Spacer()
                if let version = Bundle.main.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString"
                ) as? String {
                    Text("v\(version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            switch workflow.scene {
            case .games:
                HStack {
                    Text("Page")
                    TextField("Page number", text: $workflow.page).frame(
                        width: 90
                    )
                    Button("Query") { Task { await workflow.query() } }
                        .disabled(workflow.busy)
                }
                List(workflow.games) { game in
                    Button {
                        Task { await workflow.select(game) }
                    } label: {
                        HStack {
                            Text(game.date).frame(
                                width: 110,
                                alignment: .leading
                            )
                            Text(game.teams)
                            Spacer()
                            Text(game.id).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            case .attempts, .mapper, .editor:
                if workflow.busy {
                    ProgressView(
                        workflow.scene == .attempts
                            ? "Fetching attempts…"
                            : workflow.scene == .mapper
                                ? "Waiting for TheMapper…"
                                : "Waiting for ClipCompiler…"
                    )
                } else if workflow.scene == .attempts,
                    let game = workflow.selectedGame
                {
                    Button("Retry fetching attempts") {
                        Task { await workflow.select(game) }
                    }
                    Button("Back to games") { workflow.scene = .games }
                } else if workflow.scene == .mapper {
                    Button("Retry TheMapper") {
                        Task { await workflow.runMapper() }
                    }
                }
                Spacer()
            case .video:
                Button("Choose Video…") { workflow.chooseVideo() }
                Spacer()
            case .thumbnail:
                if workflow.busy {
                    ProgressView("Waiting for ThumbnailGenerator…")
                } else {
                    Button("Retry ThumbnailGenerator") {
                        Task { await workflow.runThumbnailGenerator() }
                    }
                }
                Spacer()
            case .upload:
                if workflow.busy {
                    ProgressView("Waiting for VidUploading…")
                } else {
                    Button("Retry VidUploading") { Task { await workflow.runUploader() } }
                }
                Spacer()
            case .done:
                Label("Workflow complete", systemImage: "checkmark.circle.fill")
                Spacer()
            }
            if !workflow.message.isEmpty {
                Text(workflow.message).textSelection(.enabled)
            }
        }
        .padding(24)
        .frame(minWidth: 700, minHeight: 500)
        .task { await workflow.start() }
        .onOpenURL { url in Task { await workflow.start(handoffURL: url) } }
    }
}
