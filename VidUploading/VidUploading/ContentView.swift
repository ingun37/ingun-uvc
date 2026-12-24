import GoogleAPIClientForREST_YouTube
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var home = ""
    @State private var away = ""
    @State private var directory: URL?
    @State private var items: [Export] = []
    @State private var youtube = YouTube()
    @State private var busy = false
    @State private var message = ""
    @State private var uploading = false

    private var repairIDs: [String]? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--thumbnails-only") else { return nil }
        guard i + 1 < args.count else { return [] }
        return args[i + 1].split(separator: ",").map(String.init)
    }

    private var selected: [Export] { items.filter { $0.selected && !$0.completed } }

    var body: some View {
        VStack(spacing: 0) {
            if items.isEmpty {
                setup
            } else {
                HStack {
                    Button { items = []; message = "" } label: { Image(systemName: "chevron.left") }
                        .help("Change game and discard edits")
                    VStack(alignment: .leading) {
                        Text("\(home) vs \(away)").font(.title2.bold())
                        Text(directory?.lastPathComponent ?? "").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let channel = youtube.channel {
                        Label(channel, systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    } else {
                        Text("@ingunsbricklights")
                    }
                    Button(youtube.channel == nil ? "Connect YouTube" : "Switch account") {
                        Task { await run(submit: false) }
                    }
                }.padding().disabled(busy)
                Divider()
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach($items) { $item in ExportRow(item: $item) }
                    }.padding()
                }.disabled(busy)
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("\(repairIDs == nil ? "Private upload" : "Thumbnails only")  ·  \(selected.count) selected of \(items.count)", systemImage: "lock.fill")
                            .font(.headline)
                        Text(repairIDs != nil ? "Video files and metadata will stay unchanged" : "Not made for kids  ·  No synthetic content  ·  No paid promotion")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if youtube.signingIn {
                        Button("Cancel sign-in") { youtube.cancelSignIn() }
                    }
                    Button(repairIDs == nil ? "Submit" : "Set thumbnails only") { Task { await run(submit: true) } }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(busy || selected.isEmpty || selected.contains { $0.problem != nil } || (repairIDs != nil && selected.contains { $0.videoID == nil }))
                }.padding()
            }
            if uploading { ProgressView(value: youtube.progress).padding(.horizontal) }
            if !message.isEmpty {
                Text(message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding().background(.quaternary)
            }
        }
        .frame(minWidth: 810, idealWidth: 970, minHeight: 560, idealHeight: 800)
        .onAppear {
            let args = CommandLine.arguments
            func value(_ key: String) -> String? {
                guard let i = args.firstIndex(of: key), i + 1 < args.count,
                      !args[i + 1].hasPrefix("--") else { return nil }
                return args[i + 1]
            }
            home = value("--home") ?? ""
            away = value("--away") ?? ""
            if let path = value("--directory"), !path.isEmpty {
                directory = URL(fileURLWithPath: path, isDirectory: true)
            }
            if directory != nil && !home.isEmpty && !away.isEmpty { load() }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Prepare YouTube uploads", systemImage: "play.rectangle.fill").font(.largeTitle.bold())
            HStack {
                LabeledContent("Home") { TextField("NYK", text: $home) }
                LabeledContent("Away") { TextField("UTA", text: $away) }
            }.textFieldStyle(.roundedBorder)
            HStack {
                Button("Choose folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK { directory = panel.url }
                }
                Text(directory?.path ?? "Videos and thumbnails").lineLimit(2).truncationMode(.middle)
            }
            Button("Review videos", action: load).keyboardShortcut(.defaultAction)
                .disabled(directory == nil || home.isEmpty || away.isEmpty)
        }.frame(width: 480).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func load() {
        guard let directory else { return }
        home = home.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        away = away.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        do {
            items = try Exports.load(directory: directory, home: home, away: away)
            if let ids = repairIDs {
                for index in items.indices { items[index].selected = false }
                message = "Thumbnail repair · Connect YouTube to match \(ids.count) existing videos by title. No videos will be uploaded."
            } else {
                message = ""
            }
        } catch { message = error.localizedDescription }
    }

    private func matchExistingVideos(_ ids: [String]) async throws {
        guard !ids.isEmpty else { throw UploadError("Supply comma-separated YouTube video IDs.") }
        var matches: [Int: String] = [:]
        for id in ids {
            let video = try await youtube.videoDetails(id)
            let indices = items.indices.filter { items[$0].title == video.snippet?.title }
            guard indices.count == 1, let index = indices.first, matches[index] == nil else {
                throw UploadError("No unique title match for \(id). No thumbnails changed.")
            }
            matches[index] = id
        }
        for (index, id) in matches {
            items[index].videoID = id
            items[index].selected = !items[index].completed
        }
        items.removeAll { $0.videoID == nil }
        message = "Matched \(matches.count) existing videos on @ingunsbricklights. Only thumbnails will change."
    }

    private func run(submit: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false; uploading = false }
        do {
            if youtube.channel == nil || !submit {
                message = "Choose @ingunsbricklights in your browser and grant both YouTube permissions."
                try await youtube.connect()
                message = "Channel verified. \(YouTube.channelID)"
            }
            if let ids = repairIDs, !submit { try await matchExistingVideos(ids) }
            guard submit else { return }
            let queue = items.indices.filter { items[$0].selected && !items[$0].completed }
            var failures = 0
            for (position, index) in queue.enumerated() {
                let item = items[index]
                guard let thumbnail = item.thumbnail else { continue }
                message = "\(position + 1) of \(queue.count) · \(item.title)"
                if item.videoID == nil {
                    guard repairIDs == nil else { throw UploadError("Thumbnail repair requires an existing video ID.") }
                    uploading = true
                    items[index].status = "Uploading…"
                    do {
                        items[index].videoID = try await youtube.upload(item)
                    } catch {
                        items[index].status = error.localizedDescription
                        throw error
                    }
                    uploading = false
                }
                guard let id = items[index].videoID else { continue }
                do {
                    if item.player != nil || repairIDs != nil {
                        items[index].status = "Waiting for YouTube to finish processing…"
                        try await youtube.waitForProcessing(id)
                    }
                    items[index].status = "Setting thumbnail…"
                    try await youtube.setThumbnail(thumbnail, videoID: id)
                    items[index].status = "YouTube accepted the thumbnail"
                    items[index].completed = true
                    items[index].selected = false
                } catch {
                    items[index].status = "Thumbnail failed. \(error.localizedDescription)"
                    failures += 1
                }
            }
            message = failures == 0 ? "YouTube accepted the thumbnails. Changes may take time to appear in Studio."
                : "\(failures) thumbnail(s) failed. Submit again to retry those thumbnails only."
        } catch { message = error.localizedDescription }
    }
}

private struct ExportRow: View {
    @Binding var item: Export

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Toggle("Upload", isOn: $item.selected).labelsHidden().toggleStyle(.checkbox)
                .disabled(item.completed)
            VStack {
                if let url = item.thumbnail {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { Image(systemName: "photo") }
                    .frame(width: 180, height: item.player == nil ? 102 : 140)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Button(item.thumbnail == nil ? "Choose thumbnail…" : "Change thumbnail…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.jpeg, .png]
                    panel.directoryURL = item.id.deletingLastPathComponent()
                    if panel.runModal() == .OK { item.thumbnail = panel.url }
                }.disabled(item.completed).controlSize(.small)
            }.frame(width: 180)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(item.player ?? "Main compilation").font(.headline)
                    if item.player != nil {
                        Text("FGM/FGA  \(item.shooting ?? "—")").monospacedDigit()
                    }
                    Spacer()
                    Text(Int64(item.bytes).formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                }
                Group {
                    TextField("Title", text: $item.title)
                    TextField("Description", text: $item.description, axis: .vertical).lineLimit(2...5)
                    if item.player != nil { chips }
                }.textFieldStyle(.roundedBorder).disabled(item.videoID != nil)
                if let problem = item.problem { Text(problem).foregroundStyle(.orange) }
                if let id = item.videoID, let url = URL(string: "https://studio.youtube.com/video/\(id)/edit") {
                    Link("Open in YouTube Studio", destination: url)
                }
                if !item.status.isEmpty { Text(item.status).textSelection(.enabled) }
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(item.selected ? Color.accentColor : .secondary.opacity(0.25)))
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(item.hashtags.indices, id: \.self) { i in
                    HStack(spacing: 4) {
                        TextField("#tag", text: Binding(
                            get: { item.hashtags[i] },
                            set: { item.hashtags[i] = Export.hashtag($0) }
                        )).textFieldStyle(.plain).fixedSize()
                        Button { item.hashtags.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                Button { item.hashtags.append("#") } label: { Image(systemName: "plus") }
            }
        }
    }
}
