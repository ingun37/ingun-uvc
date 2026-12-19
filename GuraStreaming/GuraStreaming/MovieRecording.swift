import AVFoundation
import Observation

/// Owns a movie output and reports success only after AVFoundation finalizes it.
@Observable
final class MovieRecording: NSObject, AVCaptureFileOutputRecordingDelegate {
    enum Phase {
        case starting, recording, stopping, saved, failed

        var isBusy: Bool {
            switch self {
            case .starting, .recording, .stopping: true
            case .saved, .failed: false
            }
        }
    }

    let resource: CaptureResource
    let output = AVCaptureMovieFileOutput()
    let destinationURL: URL
    var phase: Phase = .starting
    var message = "Starting recording…"
    var freezeCountdown: Int?
    var silenceCountdown: Int?
    var stopReason = "Stopped by clicking Stop"
    var savedURL: URL?
    var homeTeam = ""
    var awayTeam = ""
    var metadataLocked = false
    var gameDate = RecordingMetadata.dateText(
        Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
    )
    private var silenceTimeout: TimeInterval = 60
    @ObservationIgnored private var sleepActivity: NSObjectProtocol?

    private func endSleepActivity() {
        if let sleepActivity {
            ProcessInfo.processInfo.endActivity(sleepActivity)
            self.sleepActivity = nil
        }
    }

    init(resource: CaptureResource) throws {
        self.resource = resource
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        try FileManager.default.createDirectory(at: movies, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let base = formatter.string(from: Date()) + "-" + String(UUID().uuidString.prefix(8))
        var destination = movies.appendingPathComponent("\(base).mov")
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = movies.appendingPathComponent("\(base)-\(suffix).mov")
            suffix += 1
        }
        destinationURL = destination
        super.init()
    }

    func start(freezeTimeout: TimeInterval, silenceTimeout: TimeInterval) {
        self.silenceTimeout = silenceTimeout
        let detector = resource.freezeDetector
        detector.timeout = freezeTimeout
        detector.onCountdown = { [weak self] remaining in
            Task { @MainActor [weak self] in self?.freezeCountdown = remaining }
        }
        detector.onTimeout = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .recording else { return }
                self.stop(reason: "Stopped because the video was frozen")
                self.message = "Recording stopped because video was frozen. Finishing…"
            }
        }
        detector.setActive(true)
        resource.startRecording(self)
    }

    func stop(reason: String = "Stopped by clicking Stop") {
        stopReason = reason
        resource.freezeDetector.setActive(false)
        resource.silenceDetector.stop()
        resource.thumbnails.stopAccepting()
        freezeCountdown = nil
        silenceCountdown = nil
        switch phase {
        case .starting:
            phase = .stopping
            message = "Stopping recording…"
        case .recording:
            phase = .stopping
            message = "Finishing recording…"
            resource.stopRecording(output)
        default: break
        }
    }

    func failed(_ reason: String) {
        endSleepActivity()
        resource.freezeDetector.setActive(false)
        resource.silenceDetector.stop()
        resource.thumbnails.stopAccepting()
        phase = .failed
        message = "Stopped because of an error: \(reason)"
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection]) {
        Task { @MainActor [self] in
            if sleepActivity == nil {
                sleepActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .latencyCritical],
                    reason: "GuraStreaming is recording"
                )
            }
            if phase == .stopping {
                resource.thumbnails.start(for: outputFileURL)
                resource.thumbnails.stopAccepting()
                resource.stopRecording(self.output)
            } else if phase == .starting {
                phase = .recording
                message = "Recording…"
                resource.thumbnails.start(for: outputFileURL)
                silenceCountdown = Int(ceil(silenceTimeout))
                resource.silenceDetector.start(timeout: silenceTimeout) { [weak self] remaining in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .recording else { return }
                        self.silenceCountdown = remaining
                    }
                } onTimeout: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .recording else { return }
                        self.stop(reason: "Stopped because there was no sound")
                        self.message = "Recording stopped because there was no sound. Finishing…"
                    }
                }
            }
        }
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        let failure = error as NSError?
        let success = failure == nil || (failure?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true)
        let failureText = failure?.localizedDescription ?? "Recording did not finish successfully."
        Task { @MainActor [self] in
            endSleepActivity()
            resource.freezeDetector.setActive(false)
            resource.silenceDetector.stop()
            resource.removeRecordingOutput(self.output)
            guard success else {
                resource.thumbnails.finish { _ in }
                failed(failureText)
                return
            }
            phase = .stopping
            message = "Finishing thumbnail candidates…"
            metadataLocked = true
            let folderName = RecordingMetadata.folderName(
                home: homeTeam, away: awayTeam, dateText: gameDate
            )
            resource.thumbnails.finish { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let logWarning: String?
                    if case let .failure(error) = result {
                        logWarning = "Could not write thumbnail candidate log: \(error.localizedDescription)"
                    } else { logWarning = nil }
                    do {
                        let (savedURL, warning) = try RecordingFileOrganizer.organize(
                            movieURL: outputFileURL, folderName: folderName,
                            thumbnailDirectory: outputFileURL.deletingLastPathComponent()
                                .appendingPathComponent(outputFileURL.deletingPathExtension().lastPathComponent + "-thumbnail-candidates")
                        )
                        self.savedURL = savedURL
                        self.message = "\(self.stopReason). Video is saved to \(savedURL.path)"
                        if let warning { self.message += ". Could not move thumbnails: \(warning)" }
                        if let logWarning { self.message += ". \(logWarning)" }
                    } catch {
                        self.savedURL = outputFileURL
                        self.message = "\(self.stopReason). Video is saved to \(outputFileURL.path). Could not organize files: \(error.localizedDescription)"
                    }
                    self.phase = .saved
                    print(self.message)
                }
            }
        }
    }

}
