import Foundation

enum RecordingMetadata {
    struct Team: Identifiable {
        let code: String
        let name: String
        var id: String { code }
    }

    struct Division: Identifiable {
        let name: String
        let teams: [Team]
        var id: String { name }
    }

    struct Conference: Identifiable {
        let name: String
        let divisions: [Division]
        var id: String { name }
    }

    static let conferences: [Conference] = [
        Conference(name: "Eastern", divisions: [
            Division(name: "Atlantic", teams: [Team(code: "BOS", name: "Celtics"), Team(code: "BKN", name: "Nets"), Team(code: "NYK", name: "Knicks"), Team(code: "PHI", name: "76ers"), Team(code: "TOR", name: "Raptors")]),
            Division(name: "Central", teams: [Team(code: "CHI", name: "Bulls"), Team(code: "CLE", name: "Cavaliers"), Team(code: "DET", name: "Pistons"), Team(code: "IND", name: "Pacers"), Team(code: "MIL", name: "Bucks")]),
            Division(name: "Southeast", teams: [Team(code: "ATL", name: "Hawks"), Team(code: "CHA", name: "Hornets"), Team(code: "MIA", name: "Heat"), Team(code: "ORL", name: "Magic"), Team(code: "WAS", name: "Wizards")])
        ]),
        Conference(name: "Western", divisions: [
            Division(name: "Northwest", teams: [Team(code: "DEN", name: "Nuggets"), Team(code: "MIN", name: "Timberwolves"), Team(code: "OKC", name: "Thunder"), Team(code: "POR", name: "Trail Blazers"), Team(code: "UTA", name: "Jazz")]),
            Division(name: "Pacific", teams: [Team(code: "GSW", name: "Warriors"), Team(code: "LAC", name: "Clippers"), Team(code: "LAL", name: "Lakers"), Team(code: "PHX", name: "Suns"), Team(code: "SAC", name: "Kings")]),
            Division(name: "Southwest", teams: [Team(code: "DAL", name: "Mavericks"), Team(code: "HOU", name: "Rockets"), Team(code: "MEM", name: "Grizzlies"), Team(code: "NOP", name: "Pelicans"), Team(code: "SAS", name: "Spurs")])
        ])
    ]

    static let codes = Set(conferences.flatMap(\.divisions).flatMap(\.teams).map(\.code))

    static func date(from text: String) -> Date? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in ["MMM d, yyyy", "MMMM d, yyyy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.isLenient = false
            formatter.dateFormat = pattern
            if let date = formatter.date(from: value), formatter.string(from: date) == value {
                return date
            }
        }
        return nil
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: date)
    }

    static func folderName(home: String, away: String, dateText: String) -> String? {
        let home = home.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let away = away.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard codes.contains(home), codes.contains(away),
              let date = date(from: dateText) else { return nil }
        return "\(home)-\(away)-\(self.dateText(date))"
    }

    static func unifiedAppArguments(home: String, away: String, dateText: String,
                                    videoURL: URL) -> [String]? {
        guard let folder = folderName(home: home, away: away, dateText: dateText),
              videoURL.deletingLastPathComponent().lastPathComponent == folder,
              let date = date(from: dateText) else { return nil }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN",
                      "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        return ["--home", home.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                "--away", away.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                "--year", String(year), "--month", months[month - 1],
                "--date", String(day), "--video", videoURL.path]
    }
}

enum RecordingFileOrganizer {
    static func organize(movieURL: URL, folderName: String?, thumbnailDirectory: URL) throws -> (URL, String?) {
        guard let folderName else { return (movieURL, nil) }
        let folder = movieURL.deletingLastPathComponent().appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let movedMovie = folder.appendingPathComponent(movieURL.lastPathComponent)
        try FileManager.default.moveItem(at: movieURL, to: movedMovie)
        if FileManager.default.fileExists(atPath: thumbnailDirectory.path) {
            do {
                try FileManager.default.moveItem(
                    at: thumbnailDirectory,
                    to: folder.appendingPathComponent(thumbnailDirectory.lastPathComponent, isDirectory: true)
                )
            } catch {
                return (movedMovie, error.localizedDescription)
            }
        }
        return (movedMovie, nil)
    }
}
