import GoogleAPIClientForREST_YouTube
import Foundation
import Testing
@testable import VidUploading

@MainActor struct VidUploadingTests {
    static let sample = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Movies/NYK-UTA-Dec 23, 2026")

    @Test(.enabled(if: FileManager.default.fileExists(atPath: sample.path)))
    func sampleGame() throws {
        let rows = try Exports.load(directory: Self.sample, home: "NYK", away: "UTA")
        #expect(rows.count == 19)
        #expect(rows.allSatisfy { $0.problem == nil && ($0.player == nil || $0.shooting != nil) })
        #expect(rows.filter(\.selected).map(\.player) == [nil, "Jalen Brunson", "Keyonte George"])
        #expect(rows[0].description == "Lowlights / every miss from New York Knicks VS Utah Jazz on Dec 23, 2026")
        #expect(rows[1].shooting == "9/20")
        #expect(rows[2].shooting == "5/16")
        #expect(rows[1].hashtags.last == "#newyorkknicks")
        #expect(rows[2].hashtags.last == "#utahjazz")
        let sizes = rows.dropFirst().map(\.bytes)
        #expect(sizes == sizes.sorted(by: >))
    }

    @Test func exportsAndPrivacy() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let main = "Knicks VS Jazz | Bricklights | Dec 23, 2026"
        let player = "De_Andre Hunter | every brick VS Jazz | Dec 23, 2026"
        for file in [main + ".mp4", main + ".jpg", player + ".mp4", player + ".mp4.jpg", "source.mov", "other.mp4"] {
            try Data().write(to: dir.appending(path: file))
        }
        try "team,player_full_name,result\nNYK,De'Andre Hunter,made\nNYK,De'Andre Hunter,missed\n"
            .write(to: dir.appending(path: "test-0022600429.csv"), atomically: true, encoding: .utf8)
        let rows = try Exports.load(directory: dir, home: "NYK", away: "UTA")
        try #require(rows.count == 2)
        #expect(rows.allSatisfy { $0.selected && $0.thumbnail != nil })
        #expect(rows[1].title.hasPrefix("De'Andre"))
        #expect(rows[1].shooting == "1/2")
        let video = YouTube.metadata(rows[1])
        #expect(video.snippet?.descriptionProperty == "Every miss by De'Andre Hunter on Dec 23, 2026\n\n#nba #lowlights #newyorkknicks")
        #expect(video.status?.privacyStatus == "private")
        #expect(video.status?.selfDeclaredMadeForKids == false)
        #expect(video.status?.containsSyntheticMedia == false)
        #expect(video.paidProductPlacementDetails?.hasPaidProductPlacement == false)
        #expect(throws: UploadError.self) { try Exports.load(directory: dir, home: "UTA", away: "NYK") }
    }
}

extension VidUploadingTests {
    @Test func shortsRequireProcessingSuccess() throws {
        let video = GTLRYouTube_Video()
        let details = GTLRYouTube_VideoProcessingDetails()
        video.processingDetails = details
        #expect(try !YouTube.readyForThumbnail(video))
        details.processingStatus = "processing"
        #expect(try !YouTube.readyForThumbnail(video))
        details.processingStatus = "failed"
        #expect(throws: UploadError.self) { try YouTube.readyForThumbnail(video) }
        details.processingStatus = "succeeded"
        #expect(try YouTube.readyForThumbnail(video))
        let status = GTLRYouTube_VideoStatus()
        status.uploadStatus = "rejected"
        video.status = status
        #expect(throws: UploadError.self) { try YouTube.readyForThumbnail(video) }
    }
}
