import AVFoundation
import AppKit
import Combine
import SwiftUI

struct ContentView: View {
    @State private var model = CaptureModel()
    @State private var unifiedAppError: String?
    private var bundleVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch model.screen {
            case .devices:
                deviceList
            case let .frequency(device):
                VStack(alignment: .leading, spacing: 20) {
                    Button("Back to video sources", systemImage: "chevron.left") { model.back() }
                    Text(device.localizedName).font(.largeTitle.bold())
                    Text("Choose a capture frame rate before opening this source.")
                        .foregroundStyle(.secondary)
                    if model.supportedFrameRates.isEmpty {
                        ContentUnavailableView("No frame rates reported", systemImage: "video.slash",
                                               description: Text("This source does not report a supported frame rate for its active format."))
                    } else {
                        Picker("Video frequency", selection: $model.selectedFrameRate) {
                            ForEach(model.supportedFrameRates, id: \.self) { rate in
                                Text(String(format: "%.2f fps", rate)).tag(rate)
                            }
                        }
                        .frame(maxWidth: 360)
                        Button("Open video source", systemImage: "arrow.right") {
                            Task { await model.open(device) }
                        }
                        .disabled(model.preparingCapture)
                    }
                    if !model.message.isEmpty {
                        Label(model.message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                }
            case let .detail(device, resource):
                HStack {
                    Button("Back", systemImage: "chevron.left") {
                        model.back()
                    }
                    .disabled(model.recording?.phase.isBusy == true)
                    Text(device.localizedName).font(.title2.bold())
                    Spacer()
                    Button("Record", systemImage: "record.circle") { model.record(resource) }
                        .disabled(model.recording?.phase.isBusy == true)
                    Button("Stop", systemImage: "stop.circle") { model.recording?.stop() }
                        .disabled(model.recording?.phase != .recording && model.recording?.phase != .starting)
                }
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        CapturePreview(renderer: resource.renderer)
                            .aspectRatio(
                                { let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                                    return CGFloat(size.width) / CGFloat(size.height) }(),
                                contentMode: .fit
                            )
                            .frame(minWidth: 320, maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityLabel("Live video preview")
                        AudioVisualizer(meter: resource.audioMeter,
                                        sourceName: resource.audioSourceName,
                                        message: model.audioMessage)
                    }
                    DeviceDetail(device: device)
                        .frame(width: 440)
                }
                if !model.streamMessage.isEmpty {
                    Label(model.streamMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Text("Stop after frozen video")
                    TextField("Seconds", value: $model.freezeTimeout, format: .number)
                        .frame(width: 65)
                        .disabled(model.recording?.phase.isBusy == true)
                    Text("seconds")
                    if let recording = model.recording {
                        if let remaining = recording.freezeCountdown {
                            Label("Video frozen · stopping in \(remaining) seconds", systemImage: "pause.circle")
                                .foregroundStyle(.orange)
                        } else {
                            Label("Video is moving", systemImage: "play.circle")
                                .foregroundStyle(.blue)
                        }
                    }
                }
                .onChange(of: model.freezeTimeout) { _, value in
                    if !value.isFinite { model.freezeTimeout = 60 }
                }
                HStack {
                    Text("Stop after no sound")
                    TextField("Seconds", value: $model.silenceTimeout, format: .number)
                        .frame(width: 65)
                        .disabled(model.recording?.phase.isBusy == true)
                    Text("seconds")
                    if let recording = model.recording, recording.phase == .recording {
                        if let remaining = recording.silenceCountdown {
                            Label("No sound · stopping in \(remaining) seconds", systemImage: "speaker.slash")
                                .foregroundStyle(.orange)
                        } else {
                            Label("Sound detected", systemImage: "speaker.wave.2")
                                .foregroundStyle(.blue)
                        }
                    }
                }
                .onChange(of: model.silenceTimeout) { _, value in
                    if !value.isFinite { model.silenceTimeout = 60 }
                }
                if let recording = model.recording {
                    if recording.phase.isBusy {
                        GroupBox("Game details") {
                            VStack(alignment: .leading, spacing: 10) {
                                teamInput("Home NBA team", code: Binding(
                                    get: { recording.homeTeam }, set: { recording.homeTeam = $0 }
                                ))
                                teamInput("Away NBA team", code: Binding(
                                    get: { recording.awayTeam }, set: { recording.awayTeam = $0 }
                                ))
                                HStack {
                                    Text("Date").frame(width: 125, alignment: .leading)
                                    TextField("Dec 1, 2026", text: Binding(
                                        get: { recording.gameDate }, set: { recording.gameDate = $0 }
                                    ))
                                        .frame(width: 160)
                                    DatePicker("Choose date", selection: Binding(
                                        get: { RecordingMetadata.date(from: recording.gameDate) ?? Date() },
                                        set: { recording.gameDate = RecordingMetadata.dateText($0) }
                                    ), displayedComponents: .date)
                                        .labelsHidden()
                                    if RecordingMetadata.date(from: recording.gameDate) == nil {
                                        Text("Use a date like Dec 1, 2026")
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text("When all three values are valid, the finished video and thumbnail candidates are moved into a game folder in Movies.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                        }
                        .disabled(recording.metadataLocked)
                    }
                    Text(recording.message).textSelection(.enabled)
                    if let savedURL = recording.savedURL {
                        HStack {
                            Button("Open directory") {
                                NSWorkspace.shared.open(savedURL.deletingLastPathComponent())
                            }
                            Button("Open file") { NSWorkspace.shared.open(savedURL) }
                            if let arguments = RecordingMetadata.unifiedAppArguments(
                                home: recording.homeTeam, away: recording.awayTeam,
                                dateText: recording.gameDate, videoURL: savedURL
                            ) {
                                Button("Open UnifiedApp") { openUnifiedApp(arguments: arguments) }
                            }
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(minWidth: 900, minHeight: 580)
        .navigationTitle("GuraStreaming v\(bundleVersion)")
        .alert("Could not open UnifiedApp", isPresented: Binding(
            get: { unifiedAppError != nil },
            set: { if !$0 { unifiedAppError = nil } }
        )) {
            Button("OK") { unifiedAppError = nil }
        } message: {
            Text(unifiedAppError ?? "")
        }
        .task { await model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) {
            model.disconnected($0)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification)) {
            model.sessionFailed($0)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification)) { notification in
            if case let .detail(_, resource) = model.screen,
               let session = notification.object as? AVCaptureSession, session === resource.session {
                model.streamMessage = "Capture was interrupted. It will resume when the device becomes available."
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.interruptionEndedNotification)) { notification in
            if case let .detail(_, resource) = model.screen,
               let session = notification.object as? AVCaptureSession, session === resource.session {
                model.streamMessage = ""
            }
        }
    }

    private func openUnifiedApp(arguments: [String]) {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("UnifiedApp/build/UnifiedApp.app")
        guard FileManager.default.fileExists(atPath: app.path) else {
            unifiedAppError = "UnifiedApp is missing at \(app.path)"
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        var handoff = URLComponents()
        handoff.scheme = "unifiedapp"
        handoff.host = "launch"
        handoff.queryItems = stride(from: 0, to: arguments.count, by: 2).map {
            URLQueryItem(name: String(arguments[$0].dropFirst(2)), value: arguments[$0 + 1])
        }
        guard let url = handoff.url else {
            unifiedAppError = "Could not encode the game details."
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { _, error in
            if let error {
                Task { @MainActor in unifiedAppError = error.localizedDescription }
            }
        }
    }

    private func teamInput(_ title: String, code: Binding<String>) -> some View {
        HStack {
            Text(title).frame(width: 125, alignment: .leading)
            TextField("3-letter code", text: code)
                .frame(width: 120)
            Menu(code.wrappedValue.isEmpty ? "Select team" : code.wrappedValue) {
                Button("None") { code.wrappedValue = "" }
                ForEach(RecordingMetadata.conferences) { conference in
                    Menu(conference.name + " Conference") {
                        ForEach(conference.divisions) { division in
                            Menu(division.name) {
                                ForEach(division.teams) { team in
                                    Button("\(team.code) · \(team.name)") { code.wrappedValue = team.code }
                                }
                            }
                        }
                    }
                }
            }
            if !code.wrappedValue.isEmpty &&
                !RecordingMetadata.codes.contains(code.wrappedValue.trimmingCharacters(in: .whitespaces).uppercased()) {
                Text("Enter an NBA team code").foregroundStyle(.orange)
            }
        }
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Video sources").font(.largeTitle.bold())
                    Text("Choose a capture card or camera to inspect its live video.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
            }
            if model.permissionDenied {
                ContentUnavailableView {
                    Label("Camera access required", systemImage: "camera.badge.ellipsis")
                } description: {
                    Text("Allow camera access in System Settings → Privacy & Security → Camera, then refresh.")
                } actions: {
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            } else if model.devices.isEmpty {
                ContentUnavailableView("No video sources found", systemImage: "video.slash",
                                       description: Text("Connect a USB capture card or camera, then click Refresh."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.devices, id: \.uniqueID) { device in
                            Button { model.select(device) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "video").font(.title2).frame(width: 36)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(device.localizedName).font(.headline)
                                        Text(device.deviceType.rawValue).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                                .padding(16).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            if !model.message.isEmpty {
                Label(model.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }
}

private struct AudioVisualizer: View {
    let meter: AudioLevelMeter
    let sourceName: String?
    let message: String

    var body: some View {
        GroupBox("Audio level") {
            VStack(alignment: .leading, spacing: 8) {
                if let sourceName {
                    Text(sourceName).font(.caption).foregroundStyle(.secondary)
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary)
                            Capsule().fill(.green)
                                .frame(width: max(2, geometry.size.width * meter.level))
                        }
                    }
                    .frame(height: 14)
                    .animation(.linear(duration: 0.05), value: meter.level)
                    .accessibilityLabel("Audio level")
                    .accessibilityValue("\(Int(meter.level * 100)) percent")
                } else {
                    Text(message).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }
}

private struct CapturePreview: NSViewRepresentable {
    let renderer: MetalPreviewRenderer

    func makeNSView(context: Context) -> PreviewView {
        PreviewView(renderer: renderer)
    }

    func updateNSView(_ view: PreviewView, context: Context) {
        view.renderer = renderer
    }
}

private final class PreviewView: NSView {
    var renderer: MetalPreviewRenderer {
        didSet {
            if oldValue !== renderer {
                layer = renderer.layer
                needsLayout = true
            }
        }
    }

    init(renderer: MetalPreviewRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        wantsLayer = true
        layer = renderer.layer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        renderer.layer.contentsScale = window?.backingScaleFactor ?? 1
        renderer.layer.drawableSize = CGSize(
            width: bounds.width * renderer.layer.contentsScale,
            height: bounds.height * renderer.layer.contentsScale
        )
    }
}

private struct DeviceDetail: View {
    let device: AVCaptureDevice

    private var rows: [DetailRow] {
        let format = device.activeFormat
        let description = format.formatDescription
        let dimensions = CMVideoFormatDescriptionGetDimensions(description)
        let rates = format.videoSupportedFrameRateRanges.map {
            String(format: "%.2f–%.2f fps", $0.minFrameRate, $0.maxFrameRate)
        }.joined(separator: ", ")
        return [
            DetailRow(label: "Device type", value: device.deviceType.rawValue),
            DetailRow(label: "Unique ID", value: device.uniqueID),
            DetailRow(label: "Model ID", value: device.modelID),
            DetailRow(label: "Manufacturer", value: device.manufacturer),
            DetailRow(label: "Transport", value: fourCC(UInt32(bitPattern: device.transportType))),
            DetailRow(label: "Media type", value: fourCC(CMFormatDescriptionGetMediaType(description))),
            DetailRow(label: "Pixel format / codec", value: fourCC(CMFormatDescriptionGetMediaSubType(description))),
            DetailRow(label: "Active resolution", value: "\(dimensions.width) × \(dimensions.height)"),
            DetailRow(label: "Supported frame rates", value: rates),
            DetailRow(label: "Available formats", value: "\(device.formats.count)")
        ]
    }

    private var colorRows: [DetailRow] {
        let description = device.activeFormat.formatDescription
        func reported(_ key: CFString) -> String {
            guard let value = CMFormatDescriptionGetExtension(description, extensionKey: key) else {
                return "Not reported"
            }
            return String(describing: value)
        }
        return [
            DetailRow(label: "Color primaries", value: reported(kCMFormatDescriptionExtension_ColorPrimaries)),
            DetailRow(label: "Transfer function", value: reported(kCMFormatDescriptionExtension_TransferFunction)),
            DetailRow(label: "YCbCr matrix", value: reported(kCMFormatDescriptionExtension_YCbCrMatrix))
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                GroupBox("Video source") { details(rows) }
                GroupBox("Color profile") { details(colorRows) }
                GroupBox("USB descriptors") {
                    let usb = USBDetails.rows(for: device)
                    if usb.isEmpty {
                        Text("USB descriptors are unavailable for this source. The device may use a non-USB transport, or macOS may not expose its registry information.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    } else { details(usb) }
                }
            }
        }
    }

    private func details(_ rows: [DetailRow]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
            ForEach(rows) { row in
                GridRow {
                    Text(row.label).foregroundStyle(.secondary)
                    Text(row.value.isEmpty ? "Not reported" : row.value)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(8)
    }

    private func fourCC(_ value: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((value >> $0) & 0xff) }
        if bytes.allSatisfy({ (32...126).contains($0) }) {
            return String(bytes: bytes, encoding: .ascii) ?? "Unknown"
        }
        return String(format: "0x%08X", value)
    }
}
