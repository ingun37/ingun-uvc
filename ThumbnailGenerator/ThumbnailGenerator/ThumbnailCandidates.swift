import ImageIO
import SwiftUI

nonisolated struct ThumbnailCandidate: Identifiable {
    let seconds: Double
    let image: URL
    var id: URL { image }

    @concurrent static func load(from directory: URL) async throws -> [Self] {
        let csv = directory.appending(path: "log.csv")
        let log = try String(contentsOf: csv, encoding: .utf8)
        var seen = Set<URL>()
        return log.split(whereSeparator: \.isNewline).dropFirst().compactMap { line -> Self? in
            // GuraStreaming writes decimal seconds and a quoted timestamp.jpg basename.
            let fields = line.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count >= 2, let seconds = Double(fields[0]) else { return nil }
            let name = fields[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            guard seconds.isFinite, seconds >= 0, !name.contains("/"),
                  name.lowercased().hasSuffix(".jpg") || name.lowercased().hasSuffix(".jpeg")
            else { return nil }
            let image = directory.appending(path: name)
            guard seen.insert(image).inserted, FileManager.default.isReadableFile(atPath: image.path)
            else { return nil }
            return Self(seconds: seconds, image: image)
        }.sorted { $0.seconds < $1.seconds }
    }

    @concurrent func preview() async -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(image as CFURL, nil)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 288,
        ] as CFDictionary)
    }
}

struct CandidateFolderPicker: View {
    @Binding var directory: URL?
    let video: URL?

    var body: some View {
        if directory != nil {
            Button("Clear") { directory = nil }
                .help("Remove candidate previews")
        }
        Button(directory == nil ? "Choose Candidates…" : "Change Candidates…") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.directoryURL = directory ?? video?.deletingLastPathComponent()
            panel.prompt = "Choose Candidates"
            if panel.runModal() == .OK { directory = panel.url }
        }
        .help(directory?.path ?? "Choose a thumbnail candidates folder")
    }
}

struct CandidateStrip: View {
    let directory: URL
    let duration: Double
    let jump: (Double) -> Void
    @State private var items: [ThumbnailCandidate] = []
    @State private var status = "Loading candidates…"

    var body: some View {
        if items.isEmpty {
            Text(status).foregroundStyle(.secondary)
                .task {
                    do {
                        items = try await ThumbnailCandidate.load(from: directory)
                        status = "No usable candidates in \(directory.lastPathComponent)."
                    } catch {
                        status = "Couldn’t read log.csv in \(directory.lastPathComponent)."
                    }
                }
        } else {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(items) { item in
                        Button { jump(item.seconds) } label: {
                            CandidateLabel(item: item)
                        }
                        .buttonStyle(.plain)
                        .disabled(item.seconds >= duration)
                    }
                }
                .padding(.bottom, 8)
            }
            .frame(height: 116)
        }
    }
}

private struct CandidateLabel: View {
    let item: ThumbnailCandidate
    @State private var preview: CGImage?

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Color.black
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: "photo").foregroundStyle(.white)
                }
            }
            .frame(width: 144, height: 81)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(String(format: "%.3f s", item.seconds)).monospacedDigit()
        }
        .task { preview = await item.preview() }
    }
}
