import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import Vision

struct FlowSample: Identifiable, Sendable {
    let time: Double
    let divergence: Double
    var id: Double { time }
}

enum FlowError: LocalizedError {
    case noVideo, readerFailed, resizeFailed, noFlow

    var errorDescription: String? {
        switch self {
        case .noVideo: "The selected file has no video track."
        case .readerFailed: "Could not read the selected video clip."
        case .resizeFailed: "Could not create a resized video frame."
        case .noFlow: "Vision did not return an optical flow image."
        }
    }
}

enum FlowAnalyzer {
    // One point per frame pair, sampled at up to 10 frames per second.
    nonisolated static func analyze(url: URL, start: Double, end: Double, size: CGSize) throws -> [FlowSample] {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { throw FlowError.noVideo }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: end - start, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? FlowError.readerFailed }
        defer { reader.cancelReading() }

        let context = CIContext(options: [.cacheIntermediates: false])
        let target = CGRect(origin: .zero, size: size)
        var previous: CVPixelBuffer?
        var previousTime = -Double.infinity
        var result: [FlowSample] = []
        while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
            if Task<Never, Never>.isCancelled { break }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard time.isFinite, time - previousTime >= 0.095,
                  let source = CMSampleBufferGetImageBuffer(sample) else { continue }
            previousTime = time
            let frame = try resized(source, transform: track.preferredTransform,
                                    target: target, context: context)
            if let previous {
                let request = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: frame)
                request.computationAccuracy = .medium
                request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
                try VNImageRequestHandler(cvPixelBuffer: previous).perform([request])
                guard let flow = request.results?.first?.pixelBuffer else { throw FlowError.noFlow }
                result.append(FlowSample(time: time - start, divergence: radialDivergence(flow)))
            }
            previous = frame
        }
        if reader.status == .failed { throw reader.error ?? FlowError.readerFailed }
        return result
    }

    nonisolated private static func resized(_ buffer: CVPixelBuffer, transform: CGAffineTransform,
                                target: CGRect, context: CIContext) throws -> CVPixelBuffer {
        let oriented = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
        let extent = oriented.extent
        guard extent.width > 0, extent.height > 0 else { throw FlowError.resizeFailed }
        let scale = max(target.width / extent.width, target.height / extent.height)
        let image = oriented
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (target.width - extent.width * scale) / 2,
                                               y: (target.height - extent.height * scale) / 2))
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, Int(target.width), Int(target.height),
                                         kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer else { throw FlowError.resizeFailed }
        context.render(image, to: buffer, bounds: target, colorSpace: CGColorSpaceCreateDeviceRGB())
        return buffer
    }

    // Mean radial expansion: project each flow vector onto the radius from the
    // image center, then divide by radius squared. Ignore the unstable center.
    nonisolated private static func radialDivergence(_ buffer: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let centerX = Double(width - 1) / 2
        let centerY = Double(height - 1) / 2
        let centerLimit = pow(Double(min(width, height)) * 0.05, 2)
        var sum = 0.0
        var count = 0
        for y in 0..<height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
            for x in 0..<width {
                let dx = Double(x) - centerX
                let dy = Double(y) - centerY
                let radiusSquared = dx * dx + dy * dy
                guard radiusSquared > centerLimit else { continue }
                let u = Double(row[x * 2])
                let v = Double(row[x * 2 + 1])
                guard u.isFinite, v.isFinite else { continue }
                sum += (u * dx + v * dy) / radiusSquared
                count += 1
            }
        }
        return count == 0 ? 0 : sum / Double(count)
    }
}
