import AVFoundation
import AppKit
import CoreImage
import CoreML

/// A recording-only, low-frequency consumer. The capture callback only swaps a retained frame.
nonisolated final class ThumbnailCandidateDetector: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ingun37.GuraStreaming.thumbnails", qos: .background)
    private let lock = NSLock()
    private var waiting: (CVPixelBuffer, CMTime)?
    private var running = false
    private var active = false
    private var lastOffered: CMTime?
    private var origin: CMTime?
    private var directory: URL?
    private var log: [Candidate] = []
    private var model: MLModel?
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    private static let interval = 5.0
    private static let threshold = 0.65

    func start(for movieURL: URL) {
        lock.lock()
        active = true
        waiting = nil
        lastOffered = nil
        origin = nil
        lock.unlock()
        queue.async { [self] in
            directory = movieURL.deletingLastPathComponent()
                .appendingPathComponent(movieURL.deletingPathExtension().lastPathComponent + "-thumbnail-candidates")
            log = []
            do { try prepareModel() }
            catch { print("Thumbnail detection unavailable: \(error.localizedDescription)") }
        }
    }

    func offer(_ frame: CVPixelBuffer, at time: CMTime) {
        guard time.isValid else { return }
        lock.lock()
        guard active else { lock.unlock(); return }
        if let lastOffered, CMTimeSubtract(time, lastOffered).seconds < Self.interval {
            lock.unlock()
            return
        }
        if origin == nil { origin = time }
        lastOffered = time
        waiting = (frame, CMTimeSubtract(time, origin!))
        let shouldSchedule = !running
        if shouldSchedule { running = true }
        lock.unlock()
        if shouldSchedule { queue.async { [self] in process() } }
    }

    func stopAccepting() {
        lock.lock()
        active = false
        waiting = nil
        lock.unlock()
    }

    /// Runs after all queued inference and image writes, including an in-flight frame.
    func finish(completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        stopAccepting()
        queue.async { [self] in
            do {
                guard let directory else { throw ThumbnailError.noDirectory }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let csv = directory.appendingPathComponent("log.csv")
                let rows = ["video_timestamp,image_path,positive_probability,threshold"]
                    + log.map { candidate in
                        [candidate.timestamp, csvField(candidate.url.lastPathComponent),
                         scoreField(candidate.probability), scoreField(Self.threshold)]
                            .joined(separator: ",")
                    }
                try (rows.joined(separator: "\n") + "\n").write(to: csv, atomically: true, encoding: .utf8)
                completion(.success(csv))
            } catch { completion(.failure(error)) }
        }
    }

    private func process() {
        lock.lock()
        let item = waiting
        waiting = nil
        if item == nil { running = false }
        lock.unlock()
        guard let (frame, time) = item else { return }
        if model != nil {
            do {
                let probability = try classify(frame)
                if probability >= Self.threshold {
                    try save(frame, at: time, probability: probability)
                }
            } catch { print("Thumbnail frame analysis failed: \(error.localizedDescription)") }
        }
        process()
    }

    private func prepareModel() throws {
        guard model == nil else { return }
        guard let url = Bundle.main.url(forResource: "ThumbnailClassifier", withExtension: "mlmodelc") else {
            throw ThumbnailError.missingModel
        }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        model = try MLModel(contentsOf: url, configuration: config)
    }

    private func classify(_ frame: CVPixelBuffer) throws -> Double {
        guard let model else { throw ThumbnailError.missingModel }
        let source = CIImage(cvPixelBuffer: frame)
        let extent = source.extent
        let resized = source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: 224 / extent.width, y: 224 / extent.height))
        var input: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, 224, 224,
                                         kCVPixelFormatType_32BGRA, nil, &input)
        guard status == kCVReturnSuccess, let input else { throw ThumbnailError.pixelBuffer }
        context.render(resized, to: input)
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": input])
        let prediction = try model.prediction(from: features)
        guard let output = prediction.featureValue(for: "logit")?.multiArrayValue,
              output.count == 1 else { throw ThumbnailError.invalidOutput }
        let logit = output[0].doubleValue
        guard logit.isFinite else { throw ThumbnailError.invalidOutput }
        return logit >= 0 ? 1 / (1 + exp(-logit)) : exp(logit) / (1 + exp(logit))
    }

    private func save(_ frame: CVPixelBuffer, at time: CMTime, probability: Double) throws {
        guard let directory else { throw ThumbnailError.noDirectory }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let seconds = max(0, time.seconds)
        let stamp = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), seconds)
        let url = directory.appendingPathComponent(stamp + ".jpg")
        guard let cgImage = context.createCGImage(CIImage(cvPixelBuffer: frame),
                                                  from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(frame),
                                                               height: CVPixelBufferGetHeight(frame))),
              let jpeg = NSBitmapImageRep(cgImage: cgImage)
                .representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            throw ThumbnailError.jpeg
        }
        try jpeg.write(to: url, options: .atomic)
        log.append(Candidate(timestamp: stamp, url: url, probability: probability))
        print("Thumbnail candidate at \(stamp)s: \(url.path) (probability: \(scoreField(probability)))")
    }

    private func scoreField(_ score: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), score)
    }

    private func csvField(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

nonisolated private struct Candidate {
    let timestamp: String
    let url: URL
    let probability: Double
}

private enum ThumbnailError: LocalizedError {
    case noDirectory, missingModel, invalidOutput, pixelBuffer, jpeg
    var errorDescription: String? {
        switch self {
        case .noDirectory: "Thumbnail output directory is unavailable."
        case .missingModel: "The thumbnail classifier is missing from the app bundle."
        case .invalidOutput: "The thumbnail classifier returned an invalid score."
        case .pixelBuffer: "Could not allocate a thumbnail model input."
        case .jpeg: "Could not encode the thumbnail candidate as JPEG."
        }
    }
}
