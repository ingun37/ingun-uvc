import AppKit
import AVFoundation
import Testing
import XCUIAutomation

@MainActor
struct ThumbnailGeneratorUITests {
    @Test func clickCandidateSeeksVideo() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let video = root.appending(path: "GuraStreaming/GuraStreamingTests/no_audio.mp4")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        let frame = try await generator.image(at: CMTime(seconds: 2, preferredTimescale: 600))
        let jpeg = try #require(NSBitmapImageRep(cgImage: frame.image).representation(using: .jpeg, properties: [:]))
        try jpeg.write(to: folder.appending(path: "2.000.jpg"))
        try """
        video_timestamp,image_path,positive_probability,threshold
        2.000,"2.000.jpg",0.900000,0.650000
        """.write(to: folder.appending(path: "log.csv"), atomically: true, encoding: .utf8)

        let app = XCUIApplication()
        app.launchArguments = [
            "--video", video.path, "--home", "ATL", "--away", "BOS", "--date", "Dec 26, 2026",
            "--output", folder.appending(path: "output.jpg").path, "--thumbnail-candidates", folder.path,
        ]
        app.launch()
        defer { app.terminate() }
        let candidate = app.buttons["2.000 s"]
        try #require(candidate.waitForExistence(timeout: 5))
        candidate.click()
        #expect(app.staticTexts["2.0 / 3.0 s"].waitForExistence(timeout: 5))
    }
}
