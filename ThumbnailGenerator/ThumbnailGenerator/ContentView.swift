import AVFoundation
import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

struct Options {
    static let teamCodes = [
        "ATL", "BOS", "BKN", "CHA", "CHI", "CLE", "DAL", "DEN", "DET", "GSW",
        "HOU", "IND", "LAC", "LAL", "MEM", "MIA", "MIL", "MIN", "NOP", "NYK",
        "OKC", "ORL", "PHI", "PHX", "POR", "SAC", "SAS", "TOR", "UTA", "WAS",
    ]

    let video: URL
    let home: String
    let away: String
    let date: String
    let output: URL
    let candidates: URL?
    let completion: URL?

    init(video: URL, home: String, away: String, date: String, output: URL,
         candidates: URL? = nil, completion: URL? = nil) throws {
        guard FileManager.default.fileExists(atPath: video.path) else {
            throw ThumbnailError.message("Video does not exist: \(video.path)")
        }
        let home = home.uppercased()
        let away = away.uppercased()
        guard Self.teamCodes.contains(home), Self.teamCodes.contains(away), home != away else {
            throw ThumbnailError.message("Choose two different NBA teams.")
        }
        guard !date.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ThumbnailError.message("Choose a game date.")
        }
        self.video = video
        self.home = home
        self.away = away
        self.date = date
        self.output = output
        self.candidates = candidates
        self.completion = completion
    }

    init(_ arguments: [String]) throws {
        var values: [String: String] = [:]
        let names: Set<String> = ["--video", "--home", "--away", "--date", "--output", "--completion", "--thumbnail-candidates"]
        var index = 0
        while index < arguments.count {
            let key = arguments[index]
            guard names.contains(key), index + 1 < arguments.count,
                  !arguments[index + 1].hasPrefix("--"), values[key] == nil else {
                throw ThumbnailError.message("Invalid launch option: \(key)")
            }
            values[key] = arguments[index + 1]
            index += 2
        }
        guard let videoPath = values["--video"], let home = values["--home"],
              let away = values["--away"], let date = values["--date"],
              let outputPath = values["--output"] else {
            throw ThumbnailError.message("Provide --video, --home, --away, --date, and --output.")
        }
        try self.init(
            video: URL(fileURLWithPath: videoPath),
            home: home, away: away, date: date,
            output: URL(fileURLWithPath: outputPath),
            candidates: values["--thumbnail-candidates"].map { URL(fileURLWithPath: $0) },
            completion: values["--completion"].map { URL(fileURLWithPath: $0) }
        )
    }
}

private enum ThumbnailError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case let .message(message) = self { return message }
        return nil
    }
}

private enum Renderer {
    nonisolated static let root: URL = {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if FileManager.default.fileExists(atPath: cwd.appending(path: "thumbnail-web").path) {
            return cwd
        }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }()

    nonisolated static func run(background: URL, options: Options) throws {
        let script = root.appending(path: "thumbnail-web/render-thumbnail.mjs")
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw ThumbnailError.message("Missing renderer: \(script.path)")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [
            "-ic", "exec node \"$@\"", "thumbnail-render", script.path,
            background.path, options.home, options.away, options.date, options.output.path,
        ]
        let stdout = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let stderr = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        FileManager.default.createFile(atPath: stdout.path, contents: nil)
        FileManager.default.createFile(atPath: stderr.path, contents: nil)
        defer {
            try? FileManager.default.removeItem(at: stdout)
            try? FileManager.default.removeItem(at: stderr)
        }
        process.standardOutput = try FileHandle(forWritingTo: stdout)
        process.standardError = try FileHandle(forWritingTo: stderr)
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let details = (try? String(contentsOf: stderr, encoding: .utf8)) ?? ""
            throw ThumbnailError.message("Renderer exited with status \(process.terminationStatus).\n\(details)")
        }
        guard FileManager.default.fileExists(atPath: options.output.path) else {
            throw ThumbnailError.message("Renderer did not create \(options.output.path).")
        }
    }
}

@MainActor @Observable
private final class ThumbnailWorkflow {
    var options: Options?
    var message = ""
    var busy = false

    init() {
        let arguments = Array(ProcessInfo.processInfo.arguments.dropFirst())
        guard !arguments.isEmpty else {
            options = nil
            return
        }
        do {
            options = try Options(arguments)
        } catch {
            options = nil
            message = error.localizedDescription
        }
    }

    func use(_ options: Options) {
        self.options = options
        message = ""
    }

    func generate(selection: CGRect, time: Double) async {
        guard let options else { return }
        busy = true
        message = "Generating thumbnail…"
        defer { busy = false }
        do {
            let asset = AVURLAsset(url: options.video)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let frame = try generator.copyCGImage(
                at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil
            )
            let crop = CGRect(
                x: selection.minX * CGFloat(frame.width),
                y: selection.minY * CGFloat(frame.height),
                width: selection.width * CGFloat(frame.width),
                height: selection.height * CGFloat(frame.height)
            ).integral
            guard let image = frame.cropping(to: crop),
                  let data = NSBitmapImageRep(cgImage: image).representation(
                    using: .jpeg, properties: [.compressionFactor: 0.9]
                  ) else {
                throw ThumbnailError.message("Could not crop the selected frame region.")
            }
            let background = FileManager.default.temporaryDirectory.appending(
                path: "thumbnail-background-\(UUID().uuidString).jpg"
            )
            defer { try? FileManager.default.removeItem(at: background) }
            try data.write(to: background)
            try await Task.detached { try Renderer.run(background: background, options: options) }.value
            if let completion = options.completion {
                try Data().write(to: completion)
            }
            NSApp.terminate(nil)
        } catch {
            message = error.localizedDescription
        }
    }
}

struct ContentView: View {
    @State private var workflow = ThumbnailWorkflow()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let options = workflow.options {
                ThumbnailSelectionView(
                    videoURL: options.video, busy: workflow.busy,
                    candidates: options.candidates
                ) { selection, time in
                    Task { await workflow.generate(selection: selection, time: time) }
                }
            } else {
                ThumbnailSetupView { workflow.use($0) }
            }
            if !workflow.message.isEmpty {
                Text(workflow.message).textSelection(.enabled)
            }
        }
        .padding(24)
        .frame(minWidth: 700, minHeight: 500)
    }
}

private struct ThumbnailSetupView: View {
    let continueToSelection: (Options) -> Void
    @State private var videoURL: URL?
    @State private var candidates: URL?
    @State private var outputURL: URL?
    @State private var home = "ATL"
    @State private var away = "BOS"
    @State private var gameDate = Date()
    @State private var error = ""

    private var displayDate: String {
        gameDate.formatted(
            .dateTime.month(.abbreviated).day().year()
                .locale(Locale(identifier: "en_US_POSIX"))
        )
    }

    private var suggestedOutputURL: URL? {
        videoURL?.deletingLastPathComponent().appendingPathComponent(
            (videoURL?.deletingPathExtension().lastPathComponent ?? "thumbnail")
                + "-thumbnail.jpg"
        )
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let video = panel.url else { return }
        videoURL = video
        outputURL = nil
        error = ""
    }

    private func chooseOutput() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        panel.canCreateDirectories = true
        panel.directoryURL = outputURL?.deletingLastPathComponent()
            ?? videoURL?.deletingLastPathComponent()
        panel.nameFieldStringValue = outputURL?.lastPathComponent
            ?? suggestedOutputURL?.lastPathComponent ?? "thumbnail.jpg"
        guard panel.runModal() == .OK, let output = panel.url else { return }
        outputURL = output
        error = ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Thumbnail Generator").font(.largeTitle.bold())
            Text("Choose the source video and game details.")
            HStack {
                Text("Video").frame(width: 90, alignment: .leading)
                Text(videoURL?.path ?? "No video selected")
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button("Choose Video…", action: chooseVideo)
            }
            HStack {
                Text("Candidates").frame(width: 90, alignment: .leading)
                Text(candidates?.path ?? "Optional")
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                CandidateFolderPicker(directory: $candidates, video: videoURL)
            }
            HStack {
                Text("Home team").frame(width: 90, alignment: .leading)
                Picker("Home team", selection: $home) {
                    ForEach(Options.teamCodes, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                Text("Away team").frame(width: 90, alignment: .trailing)
                Picker("Away team", selection: $away) {
                    ForEach(Options.teamCodes, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
            HStack {
                Text("Game date").frame(width: 90, alignment: .leading)
                DatePicker("Game date", selection: $gameDate, displayedComponents: .date)
                    .labelsHidden()
                Text(displayDate).foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                Text("Output").frame(width: 90, alignment: .leading)
                Text(outputURL?.path ?? "Choose where to save the JPEG")
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button("Save As…", action: chooseOutput)
                    .disabled(videoURL == nil)
            }
            if home == away {
                Text("Choose two different teams.").foregroundStyle(.red)
            }
            if !error.isEmpty {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            Spacer()
            HStack {
                Spacer()
                Button("Continue") {
                    guard let videoURL, let outputURL else { return }
                    do {
                        continueToSelection(try Options(
                            video: videoURL, home: home, away: away,
                            date: displayDate, output: outputURL, candidates: candidates
                        ))
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .disabled(videoURL == nil || outputURL == nil || home == away)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}
