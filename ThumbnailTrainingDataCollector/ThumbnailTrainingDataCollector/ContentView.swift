import AppKit
import CryptoKit
import SwiftUI

struct UpcomingImage: Identifiable {
    let url: URL
    let image: NSImage
    var id: URL { url }
}

@MainActor @Observable final class ReviewSession {
    var input: URL?
    var output: URL?
    var files: [URL] = []
    var index = 0
    var image: NSImage?
    var feedback: String?
    var upcoming: [UpcomingImage] = []
    var error: String?
    var positiveCount = 0
    var negativeCount = 0
    private var known = Set<String>()
    private let fm = FileManager.default
    private var feedbackTask: Task<Void, Never>?
    private let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "bmp", "webp"]

    func pickInput() { pickFolder { input = $0; reload() } }
    func pickOutput() { pickFolder { output = $0; reload() } }

    private func pickFolder(_ action: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { action(url) }
    }

    func reload() {
        feedbackTask?.cancel()
        feedback = nil
        files = []; index = 0; image = nil; upcoming = []; error = nil
        guard let input, let output else { return }
        do {
            let input = input.standardizedFileURL
            let output = output.standardizedFileURL
            guard input != output else { error = "Choose different input and output folders."; return }
            known = []; positiveCount = 0; negativeCount = 0
            for label in ["positive", "negative"] {
                let folder = output.appendingPathComponent(label)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) {
                    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    known.insert(file.deletingPathExtension().lastPathComponent)
                    if label == "positive" { positiveCount += 1 } else { negativeCount += 1 }
                }
            }
            let enumerator = fm.enumerator(at: input, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            while let file = enumerator?.nextObject() as? URL {
                if file.standardizedFileURL == output || file.standardizedFileURL.path.hasPrefix(output.path + "/") {
                    enumerator?.skipDescendants(); continue
                }
                if imageExtensions.contains(file.pathExtension.lowercased()),
                   (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(file) }
            }
            files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            advance()
        } catch { self.error = error.localizedDescription }
    }

    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func advance() {
        image = nil
        upcoming = []
        while index < files.count {
            do {
                let data = try Data(contentsOf: files[index])
                if known.contains(hash(data)) { index += 1; continue }
                guard let preview = NSImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
                image = preview
                loadUpcoming()
                return
            } catch {
                self.error = "Skipped \(files[index].lastPathComponent): \(error.localizedDescription)"
                index += 1
            }
        }
    }

    private func loadUpcoming() {
        guard index + 1 < files.count else { return }
        for url in files.dropFirst(index + 1) {
            if upcoming.count == 3 { break }
            guard let data = try? Data(contentsOf: url),
                  !known.contains(hash(data)),
                  let preview = NSImage(data: data) else { continue }
            upcoming.append(UpcomingImage(url: url, image: preview))
        }
    }

    func label(_ value: String) {
        guard let output, image != nil, index < files.count, feedback == nil else { return }
        do {
            let file = files[index]
            let data = try Data(contentsOf: file)
            let digest = hash(data)
            if !known.contains(digest) {
                let destination = output.appendingPathComponent(value)
                    .appendingPathComponent(digest).appendingPathExtension(file.pathExtension.lowercased())
                try data.write(to: destination, options: .atomic)
                known.insert(digest)
                if value == "positive" { positiveCount += 1 } else { negativeCount += 1 }
            }
            error = nil
            feedback = value
            feedbackTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                self.feedback = nil
                self.index += 1
                self.advance()
            }
        } catch { self.error = "Could not save label: \(error.localizedDescription)" }
    }
}

struct ContentView: View {
    @State private var session = ReviewSession()

    var body: some View {
        VStack(spacing: 16) {
            HStack { Button("Choose images…") { session.pickInput() }; Text(session.input?.path ?? "No input folder").lineLimit(1).truncationMode(.middle); Spacer() }
            HStack { Button("Choose output…") { session.pickOutput() }; Text(session.output?.path ?? "No output folder").lineLimit(1).truncationMode(.middle); Spacer() }
            Divider()
            if let image = session.image {
                HStack(alignment: .top, spacing: 16) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(session.feedback == "positive" ? .green : .red, lineWidth: 9)
                                .opacity(session.feedback == nil ? 0 : 1)
                        }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Up next").font(.headline)
                        ForEach(session.upcoming) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Image(nsImage: item.image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 220, height: 120)
                                    .background(.quaternary)
                                Text(item.url.lastPathComponent)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .frame(width: 220, alignment: .leading)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: 220)
                }
                Text(session.files[session.index].lastPathComponent).font(.caption).lineLimit(1)
            } else {
                ContentUnavailableView(session.input == nil || session.output == nil ? "Choose folders to begin" : "All images reviewed", systemImage: "photo.on.rectangle")
                    .frame(maxHeight: .infinity)
            }
            if let error = session.error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Negative  ←") { session.label("negative") }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Positive  →") { session.label("positive") }.keyboardShortcut(.rightArrow, modifiers: [])
                Text("Saved: \(session.negativeCount) negative · \(session.positiveCount) positive").foregroundStyle(.secondary)
                Spacer()
                Text("\(min(session.index + 1, session.files.count)) / \(session.files.count)").monospacedDigit()
            }
            .disabled(session.image == nil || session.feedback != nil)
        }
        .padding(20)
        .frame(minWidth: 1000, minHeight: 640)
    }
}
