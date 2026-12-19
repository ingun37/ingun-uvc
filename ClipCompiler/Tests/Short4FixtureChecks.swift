import AppKit
import AVFoundation
import Foundation

@main
@MainActor
struct Short4FixtureChecks {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            fatalError("Usage: short4-fixture-checks PATH_TO_SHORT_4")
        }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let video = directory.appending(path: "short.mov")
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration).seconds
        precondition(duration > 300 && duration < 320)
        let videoTrack = try await asset.loadTracks(withMediaType: .video).first!
        let sourceSize = try await videoTrack.load(.naturalSize)
        precondition(sourceSize == CGSize(width: 1920, height: 1080))
        let centerCrop = ShotEffectArea.centeredSquareCrop(in: sourceSize)
        precondition(centerCrop.minX == 420)
        let leftCrop = ShotEffectArea.squareCrop(
            containing: CGRect(x: 40, y: 300, width: 100, height: 200), in: sourceSize)
        let rightCrop = ShotEffectArea.squareCrop(
            containing: CGRect(x: 1780, y: 300, width: 100, height: 200), in: sourceSize)
        precondition(leftCrop.minX == 0 && rightCrop.maxX == sourceSize.width)
        precondition(leftCrop.contains(CGPoint(x: 40, y: 300)))
        precondition(rightCrop.contains(CGPoint(x: 1880, y: 500)))
        precondition(ShotEffectArea.squareCrop(
            containing: CGRect(x: 800, y: 300, width: 100, height: 200),
            in: sourceSize) == centerCrop)
        let wideEllipse = ShotEffectArea.ellipse(
            atBottomOf: CGRect(x: 10, y: 1000, width: 600, height: 70),
            in: sourceSize)
        precondition(wideEllipse.width == 2400 && abs(wideEllipse.height - 672) < 0.001)
        precondition(wideEllipse.midX == 310 && wideEllipse.midY == 1070)
        precondition(wideEllipse.minX < 0 && wideEllipse.maxY > sourceSize.height)
        let rightEllipse = ShotEffectArea.ellipse(
            atBottomOf: CGRect(x: 1800, y: 300, width: 100, height: 200),
            in: sourceSize)
        precondition(rightEllipse.midX == 1850 && rightEllipse.maxX > sourceSize.width)
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio)
        precondition(!sourceAudio.isEmpty)

        let mapping = try JSONDecoder().decode([ClockRange].self,
            from: Data(contentsOf: directory.appending(path: "full-map.json")))
        let csv = try String(contentsOf: directory.appending(path: "full-0022600278.csv"), encoding: .utf8)
        let attempts = try ClipPlanner.attempts(from: csv)
        let counts = try ClipPlanner.countEvents(from: csv)
        let score = try BoxScore(csv: String(contentsOf:
            directory.appending(path: "full-0022600278-boxscore.csv"), encoding: .utf8))
        precondition(attempts.count == 106)
        precondition(counts.values.reduce(0) { $0 + $1.count } == 179)
        precondition(score.teams == ["NOP", "SAS"])

        let plan = try ClipPlanner.plan(attempts: attempts, ranges: mapping,
                                         videoDuration: duration, mergeDuration: 6)
        precondition(plan.clips.count == 5 && plan.unmatched.count == 101,
                     "Full-game mapping must not collapse attempts after short.mov onto its final frame")
        precondition(plan.unmatched.allSatisfy { $0.contains("outside source video") })
        precondition(plan.clips.allSatisfy { $0.start >= 0 && $0.end <= duration && $0.end > $0.start })
        precondition(plan.clips.map(\.gameTimes[0]) == [
            "1ST 11:44.00", "1ST 11:20.00", "1ST 11:00.00",
            "1ST 10:46.00", "1ST 10:09.00",
        ])
        let keys = ClipPlanner.playerKeys(clips: plan.clips, countEvents: counts)
        precondition(keys == ["SAS|Victor Wembanyama", "SAS|Julian Champagnie",
                              "NOP|Yves Missi", "SAS|Devin Vassell"])
        precondition(keys.allSatisfy { key in score.players.contains { $0.matches(key) } })
        print("Fixture planning, player order, and box score checks passed")

        let outputDirectory = FileManager.default.temporaryDirectory
            .appending(path: "clip-compiler-short4-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outputDirectory) }
        let compilation = outputDirectory.appending(path: "short4-compilation.mp4")
        let compilationCard = try BoxScoreVideo.render(
            CompilationBoxScoreView(boxScore: score, date: "Nov 21, 2026"))
        try await VideoCompilation.export(videoURL: video, clips: plan.clips,
                                          destination: compilation, endCard: compilationCard)
        try await checkVideo(compilation, square: false, audio: true)

        for key in keys {
            let clips = plan.clips.filter { $0.players.contains(key) }
            let name = String(key.split(separator: "|", maxSplits: 1).last ?? "")
            let player = score.players.first { $0.matches(key) }!
            let card = try BoxScoreVideo.render(PlayerBoxScoreView(player: player))
            let output = outputDirectory.appending(path: "\(name).mp4")
            try await VideoCompilation.export(videoURL: video, clips: clips,
                destination: output, title: name, player: key, square: true,
                countEvents: counts[key] ?? [], endCard: card)
            try await checkVideo(output, square: true, audio: true)
            let thumbnail = URL(fileURLWithPath: output.path + ".jpg")
            let data = try Data(contentsOf: thumbnail)
            precondition(data.starts(with: [0xff, 0xd8]))
            let image = NSBitmapImageRep(data: data)!
            precondition(image.pixelsWide == image.pixelsHigh && image.pixelsWide > 0)
        }
        print("Fixture compilation, four player videos, audio, box scores, and thumbnails passed")

        let effectClip = Clip(start: 2, end: 10, descriptions: ["two effects"], attempts: [
            ClipAttempt(sourceTime: 4, text: nil, location: nil, player: "TEST|Player"),
            ClipAttempt(sourceTime: 7, text: nil, location: nil, player: "TEST|Player"),
        ], players: ["TEST|Player"])
        let effectBounds = [CGRect(x: 40, y: 300, width: 100, height: 200),
                            CGRect(x: 1780, y: 300, width: 100, height: 200)]
        var effects: [ShotEffectKey: PreparedShotEffect] = [:]
        for index in effectBounds.indices {
            let effect = AppliedShotEffect(timestamp: effectClip.attempts[index].sourceTime,
                bounds: effectBounds[index], frameSize: sourceSize, maskPNG: Data(),
                maskPixels: Data(count: Int(sourceSize.width * sourceSize.height)),
                playerID: nil, playerName: "Player", shotDescription: "miss",
                shotLocation: nil)
            effects[ShotEffectKey(clipID: effectClip.id, attemptIndex: index)] =
                PreparedShotEffect(effect: effect, stats: LocalShotStats(makes: 1, attempts: 20),
                                   spotLabel: "left wing")
        }
        let twoEffectOutput = outputDirectory.appending(path: "two-effects.mp4")
        try await VideoCompilation.export(videoURL: video, clips: [effectClip],
            destination: twoEffectOutput, title: "Player", player: "TEST|Player", square: true,
            shotEffects: effects)
        let twoEffectDuration = try await AVURLAsset(url: twoEffectOutput).load(.duration).seconds
        precondition(abs(twoEffectDuration - 12) < 0.1)
        print("Two edge shot effects in one square clip passed")
    }

    private static func checkVideo(_ url: URL, square: Bool, audio: Bool) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        precondition(duration > 5)
        let video = try await asset.loadTracks(withMediaType: .video).first!
        let size = try await video.load(.naturalSize)
        precondition(size.width > 0 && size.height > 0)
        if square { precondition(size.width == size.height) }
        if audio {
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            precondition(!audioTracks.isEmpty)
        }
    }
}
