import Foundation

@main
struct ClipPlanningChecks {
    static func main() throws {
        let ranges = [ClockRange(period: "1ST", game_start_seconds: 200,
                                 game_end_seconds: 0, video_start_seconds: 0,
                                 video_end_seconds: 200)]
        func attempt(_ time: Double, _ team: String, _ name: String) -> MissedAttempt {
            MissedAttempt(period: "1ST", gameSecond: 200 - time,
                          description: "Missed shot", player: "\(team)|\(name)")
        }
        let shots = [attempt(100, "A", "Alice"), attempt(104, "A", "Amy"),
                     attempt(106, "B", "Bob"), attempt(109, "A", "Alice"),
                     attempt(120, "A", "Amy")]
        let plan = try ClipPlanner.plan(attempts: shots, ranges: ranges,
                                        videoDuration: 200, mergeDuration: 5)
        precondition(plan.clips.map(\.attempts.count) == [2, 1, 1, 1],
                     "Only consecutive same-team attempts within five seconds should merge")
        precondition(plan.clips[0].players == ["A|Alice", "A|Amy"])
        var shared = plan.clips[0]
        shared.moveHandle(0, to: shared.start + 0.5, moveAll: true, in: 80...130)
        precondition(shared.attempts[0].sourceTime == 100.5 &&
                     shared.attempts[1].sourceTime == 104.5,
                     "A merged clip must edit all attempt markers together")
        let counts = [
            "A|Alice": [CountEvent(made: 3, attempted: 8, isMade: false, gameTime: nil)],
            "A|Amy": [CountEvent(made: 2, attempted: 5, isMade: false, gameTime: nil)],
            "B|Bob": [CountEvent(made: 6, attempted: 9, isMade: false, gameTime: nil)],
        ]
        precondition(ClipPlanner.playerKeys(clips: plan.clips, countEvents: counts) ==
                     ["B|Bob", "A|Alice", "A|Amy"],
                     "Player order must use all field goal attempts, including makes")
        let noMerge = try ClipPlanner.plan(attempts: shots, ranges: ranges,
                                           videoDuration: 200, mergeDuration: 0)
        precondition(noMerge.clips.count == 5)
        print("Clip planning checks passed")
    }
}
