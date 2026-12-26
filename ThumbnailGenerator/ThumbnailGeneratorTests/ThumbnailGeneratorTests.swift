import AppKit
import Testing
@testable import ThumbnailGenerator

@MainActor
struct ThumbnailGeneratorTests {
    @Test func optionalLaunchDirectory() throws {
        let arguments = ["--video", #filePath, "--home", "ATL", "--away", "BOS",
                         "--date", "Dec 26, 2026", "--output", "/tmp/output.jpg"]
        #expect(try Options(arguments).candidates == nil)
        let path = "/tmp/game one-thumbnail-candidates"
        let options = try Options(arguments + ["--thumbnail-candidates", path])
        #expect(options.candidates?.path == path)
    }

    @Test func candidateCSV() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 360, bitsPerSample: 8,
            samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        let jpeg = try #require(bitmap.representation(using: .jpeg, properties: [:]))
        for name in ["10.125.jpg", "2.000.jpg"] {
            try jpeg.write(to: folder.appending(path: name))
        }
        let csv = folder.appending(path: "log.csv")
        try """
        video_timestamp,image_path,positive_probability,threshold
        10.125,"10.125.jpg",0.900000,0.650000
        2.000,"2.000.jpg",0.800000,0.650000
        3.000,"missing.jpg",0.800000,0.650000
        nan,"2.000.jpg",0.800000,0.650000
        """.write(to: csv, atomically: true, encoding: .utf8)
        let items = try await ThumbnailCandidate.load(from: folder)
        #expect(items.map(\.seconds) == [2, 10.125])
        let first = try #require(items.first)
        let image = await first.preview()
        #expect(image?.width == 288)
    }
}
