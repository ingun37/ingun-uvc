import AVFoundation
import AppKit
import Combine
import SwiftUI

struct ThumbnailSelectionView: View {
    let videoURL: URL
    let busy: Bool
    @State var candidates: URL?
    let generate: (CGRect, Double) -> Void
    @State private var player = AVPlayer()
    @State private var selection: CGRect?
    @State private var currentTime = 0.0
    @State private var duration = 0.0
    @State private var playing = false
    @State private var seeking = false
    @State private var zoom = 1.0
    @State private var windowStart = 0.0

    private var windowLength: Double { max(duration / zoom, 0.01) }
    private var windowEnd: Double { min(windowStart + windowLength, duration) }

    private func centerWindow(on time: Double) {
        windowStart = min(max(time - windowLength / 2, 0), max(duration - windowLength, 0))
    }

    private func moveWindow(_ direction: Double) {
        windowStart = min(max(windowStart + direction * windowLength * 0.8, 0), max(duration - windowLength, 0))
        currentTime = min(max(currentTime, windowStart), windowEnd)
        seek(to: currentTime)
    }

    private func seek(to time: Double) {
        seeking = true
        player.seek(
            to: CMTime(seconds: time, preferredTimescale: 6000),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { finished in
            if finished {
                DispatchQueue.main.async {
                    currentTime = player.currentTime().seconds
                    seeking = false
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Thumbnail Generation").font(.title2.bold())
                Spacer()
                CandidateFolderPicker(directory: $candidates, video: videoURL)
            }
            Text(
                "Play or scrub to a frame, then drag one rectangle over the video. Drag again to replace it."
            )
            ThumbnailRegionView(player: player, selection: $selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button(playing ? "Pause" : "Play") {
                    if playing {
                        player.pause()
                        currentTime = player.currentTime().seconds
                    } else { player.play() }
                }
                Slider(
                    value: Binding(
                        get: { currentTime },
                        set: { time in
                            currentTime = time
                            seek(to: time)
                        }
                    ),
                    in: windowStart...max(windowEnd, windowStart + 0.01)
                ) { editing in
                    if editing { player.pause() }
                }
                Text(String(format: "%.1f / %.1f s", currentTime, duration))
                    .monospacedDigit()
            }
            HStack {
                Button("Earlier") { moveWindow(-1) }
                    .disabled(zoom == 1 || windowStart == 0)
                Slider(value: $zoom, in: 1...128)
                    .onChange(of: zoom) { centerWindow(on: currentTime) }
                Text(String(format: "%.0f× zoom", zoom))
                    .frame(width: 90, alignment: .trailing)
                Button("Later") { moveWindow(1) }
                    .disabled(zoom == 1 || windowEnd >= duration)
                Text(String(format: "%.1f–%.1f s", windowStart, windowEnd))
                    .monospacedDigit()
                    .frame(width: 150, alignment: .trailing)
            }
            if let candidates {
                CandidateStrip(directory: candidates, duration: duration) { time in
                    player.pause()
                    currentTime = time
                    centerWindow(on: time)
                    seek(to: time)
                }
                .id(candidates)
                .disabled(busy)
            }
            Button(busy ? "Generating…" : "Generate Thumbnail") {
                if let selection { generate(selection, player.currentTime().seconds) }
            }
            .disabled(selection == nil || busy || seeking)
        }
        .task {
            let asset = AVURLAsset(url: videoURL)
            duration = (try? await asset.load(.duration).seconds) ?? 1
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        }
        .onReceive(
            Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
        ) { _ in
            playing = player.rate != 0
            if playing {
                currentTime = player.currentTime().seconds
                if currentTime > windowEnd { centerWindow(on: currentTime) }
            }
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }
}

private struct ThumbnailRegionView: NSViewRepresentable {
    let player: AVPlayer
    @Binding var selection: CGRect?

    func makeNSView(context: Context) -> ThumbnailRegionNSView {
        let view = ThumbnailRegionNSView()
        view.playerLayer.player = player
        view.onChange = { context.coordinator.selection.wrappedValue = $0 }
        return view
    }
    func updateNSView(_ view: ThumbnailRegionNSView, context: Context) {
        context.coordinator.selection = $selection
        view.playerLayer.player = player
        view.selection = selection
        view.onChange = { context.coordinator.selection.wrappedValue = $0 }
    }
    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
    final class Coordinator {
        var selection: Binding<CGRect?>
        init(selection: Binding<CGRect?>) { self.selection = selection }
    }
}

private final class ThumbnailRegionNSView: NSView {
    let playerLayer = AVPlayerLayer()
    private let outline = CAShapeLayer()
    var selection: CGRect? { didSet { drawOutline() } }
    var onChange: ((CGRect?) -> Void)?
    private var start: CGPoint?
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
        outline.strokeColor = NSColor.systemYellow.cgColor
        outline.fillColor =
            NSColor.systemYellow.withAlphaComponent(0.15).cgColor
        outline.lineWidth = 2
        layer?.addSublayer(outline)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        playerLayer.frame = bounds
        outline.frame = bounds
        drawOutline()
    }
    private func drawOutline() {
        guard let selection else {
            outline.path = nil
            return
        }
        let video = playerLayer.videoRect
        outline.path = CGPath(
            rect: CGRect(
                x: video.minX + selection.minX * video.width,
                y: video.minY + selection.minY * video.height,
                width: selection.width * video.width,
                height: selection.height * video.height
            ),
            transform: nil
        )
    }
    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        let video = playerLayer.videoRect
        return CGPoint(
            x: min(max(p.x, video.minX), video.maxX),
            y: min(max(p.y, video.minY), video.maxY)
        )
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard playerLayer.videoRect.contains(p) else { return }
        start = point(event)
        selection = nil
        onChange?(nil)
    }
    override func mouseDragged(with event: NSEvent) {
        update(event, finished: false)
    }
    override func mouseUp(with event: NSEvent) {
        update(event, finished: true)
        start = nil
    }
    private func update(_ event: NSEvent, finished: Bool) {
        guard let start else { return }
        let end = point(event)
        let video = playerLayer.videoRect
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(start.x - end.x),
            height: abs(start.y - end.y)
        )
        selection =
            finished && (rect.width < 4 || rect.height < 4)
            ? nil
            : CGRect(
                x: (rect.minX - video.minX) / video.width,
                y: (rect.minY - video.minY) / video.height,
                width: rect.width / video.width,
                height: rect.height / video.height
            )
        onChange?(selection)
    }
}
