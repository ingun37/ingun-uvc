import AppKit
import AVFoundation
import AVKit
import Charts
import Observation
import SwiftUI
import UniformTypeIdentifiers

private enum InputFile: String, CaseIterable {
    case video = "Video"
    case attempts = "Attempts CSV"
    case mapping = "Mapping JSON"

    var types: [UTType] {
        switch self {
        case .video: [.movie, .video]
        case .attempts: [.commaSeparatedText]
        case .mapping: [.json]
        }
    }
}

private final class ScopedFile {
    let url: URL
    private let hasAccess: Bool

    init(_ url: URL) {
        self.url = url
        hasAccess = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if hasAccess { url.stopAccessingSecurityScopedResource() }
    }
}

private struct MissChoice: Identifiable {
    let id: Int
    let attempt: MissedAttempt
    let clip: Clip?

    var title: String {
        "\(attempt.period) \(ClipPlanner.clockLabel(attempt.gameSecond)) · \(attempt.description)"
    }
}

@MainActor @Observable
private final class FlowModel {
    enum Scene { case files, misses }

    var scene: Scene = .files
    var misses: [MissChoice] = []
    var selectedID: Int?
    var width = 320
    var height = 320
    var samples: [FlowSample] = []
    var isBusy = false
    var status = ""
    private var files: [InputFile: ScopedFile] = [:]
    private var analysisTask: Task<Void, Never>?
    private var worker: Task<[FlowSample], Error>?

    var videoURL: URL? { files[.video]?.url }
    var canContinue: Bool { InputFile.allCases.allSatisfy { files[$0] != nil } && !isBusy }
    var selected: MissChoice? { misses.first { $0.id == selectedID } }
    var canAnalyze: Bool { selected?.clip != nil && !isBusy }

    func fileName(_ kind: InputFile) -> String { files[kind]?.url.lastPathComponent ?? "Choose file…" }

    func choose(_ kind: InputFile) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = kind.types
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        analysisTask?.cancel()
        worker?.cancel()
        isBusy = false
        files[kind] = ScopedFile(url)
        misses = []
        selectedID = nil
        samples = []
        status = ""
        scene = .files
    }

    func prepare() async {
        guard let videoURL, let csvURL = files[.attempts]?.url,
              let mappingURL = files[.mapping]?.url else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let asset = AVURLAsset(url: videoURL)
            guard try await !asset.loadTracks(withMediaType: .video).isEmpty else {
                throw FlowError.noVideo
            }
            let duration = try await asset.load(.duration).seconds
            let csv = try String(contentsOf: csvURL, encoding: .utf8)
            let attempts = try ClipPlanner.attempts(from: csv)
            let ranges = try JSONDecoder().decode([ClockRange].self, from: Data(contentsOf: mappingURL))
            misses = try attempts.enumerated().map { index, attempt in
                let plan = try ClipPlanner.plan(attempts: [attempt], ranges: ranges, videoDuration: duration)
                return MissChoice(id: index, attempt: attempt, clip: plan.clips.first)
            }
            selectedID = nil
            status = misses.isEmpty ? "No missed attempts found." : "\(misses.count) missed attempts; choose one to preview."
            scene = .misses
        } catch {
            status = error.localizedDescription
        }
    }

    func select(_ id: Int) {
        guard selectedID != id else { return }
        analysisTask?.cancel()
        worker?.cancel()
        isBusy = false
        selectedID = id
        samples = []
        if selected?.clip == nil {
            status = "This miss has no matching game-clock range."
        } else {
            analyze()
        }
    }

    func analyze() {
        analysisTask?.cancel()
        worker?.cancel()
        samples = []
        guard let videoFile = files[.video], let clip = selected?.clip else { return }
        let size = CGSize(width: width, height: height)
        isBusy = true
        status = "Analyzing optical flow…"
        let work = Task.detached(priority: .userInitiated) {
            // Retain the security scope until the reader has stopped.
            try FlowAnalyzer.analyze(url: videoFile.url, start: clip.start, end: clip.end, size: size)
        }
        worker = work
        analysisTask = Task { [weak self] in
            do {
                let result = try await work.value
                guard !Task.isCancelled else { return }
                self?.samples = result
                self?.status = result.isEmpty ? "No frame pairs were available in this clip." : "\(result.count) frame pairs analyzed. Positive values mean outward motion."
            } catch {
                guard !Task.isCancelled else { return }
                self?.status = error.localizedDescription
            }
            self?.isBusy = false
            self?.worker = nil
        }
    }

    func showFiles() {
        analysisTask?.cancel()
        worker?.cancel()
        isBusy = false
        scene = .files
    }
}

struct ContentView: View {
    @State private var model = FlowModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Vision Flow Playground").font(.title.bold())
                Spacer()
                if model.scene == .misses {
                    Button("Files") { model.showFiles() }
                }
            }
            if model.scene == .files { fileScene } else { missScene }
            if !model.status.isEmpty {
                Text(model.status)
                    .foregroundStyle(model.status.contains("No ") || model.status.contains("error") ? .orange : .secondary)
            }
        }
        .padding(24)
        .frame(minWidth: 900, minHeight: 680)
    }

    private var fileScene: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Select the source files").font(.headline)
            ForEach(InputFile.allCases, id: \.self) { kind in
                HStack {
                    Text(kind.rawValue).frame(width: 130, alignment: .leading)
                    Text(model.fileName(kind)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Choose…") { model.choose(kind) }
                }
            }
            Spacer()
            HStack {
                Spacer()
                Button("Next") { Task { await model.prepare() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canContinue)
            }
        }
    }

    private var missScene: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading) {
                Text("Missed attempts").font(.headline)
                List(model.misses, selection: Binding(
                    get: { model.selectedID },
                    set: { if let id = $0 { model.select(id) } }
                )) { miss in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(miss.title).lineLimit(2)
                        if miss.clip == nil { Text("No mapping").font(.caption).foregroundStyle(.orange) }
                    }
                    .tag(miss.id)
                }
            }
            .frame(width: 320)
            VStack(alignment: .leading, spacing: 14) {
                if let clip = model.selected?.clip, let url = model.videoURL {
                    Text("Clip · \(String(format: "%.2f", clip.start))–\(String(format: "%.2f", clip.end)) s")
                        .font(.headline)
                    FlowPreview(url: url, start: clip.start, end: clip.end)
                        .frame(width: CGFloat(model.width) * previewScale,
                               height: CGFloat(model.height) * previewScale)
                    HStack {
                        Text("Fill aspect size")
                        Stepper("Width: \(model.width)", value: $model.width, in: 64...1024, step: 16)
                        Stepper("Height: \(model.height)", value: $model.height, in: 64...1024, step: 16)
                        Button("Analyze") { model.analyze() }.disabled(model.isBusy)
                    }
                    Text("Average radial divergence")
                        .font(.headline)
                    if model.samples.isEmpty {
                        ContentUnavailableView("No flow data", systemImage: "waveform.path")
                            .frame(maxHeight: .infinity)
                    } else {
                        Chart(model.samples) { sample in
                            LineMark(x: .value("Clip time (s)", sample.time),
                                     y: .value("Radial divergence", sample.divergence))
                                .interpolationMethod(.linear)
                        }
                        .chartXAxisLabel("Seconds into clip")
                        .chartYAxisLabel("Mean radial expansion / frame")
                        .frame(maxHeight: .infinity)
                    }
                } else {
                    ContentUnavailableView("Choose a mapped miss", systemImage: "play.rectangle")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var previewScale: CGFloat {
        min(440 / CGFloat(model.width), 290 / CGFloat(model.height))
    }
}

private struct FlowPreview: NSViewRepresentable {
    let url: URL
    let start: Double
    let end: Double

    final class Coordinator {
        var configuration: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspectFill
        let player = AVPlayer(url: url)
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
        view.player = player
        context.coordinator.configuration = "\(url.path)|\(start)|\(end)"
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        let configuration = "\(url.path)|\(start)|\(end)"
        guard context.coordinator.configuration != configuration else { return }
        context.coordinator.configuration = configuration
        guard let player = view.player else { return }
        if (player.currentItem?.asset as? AVURLAsset)?.url != url {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
        }
        player.pause()
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600))
    }
}
