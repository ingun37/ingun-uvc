import Foundation
import TabularData

struct UploadError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Export: Identifiable {
    let id: URL
    let bytes: Int
    var thumbnail: URL?
    let player: String?
    let shooting: String?
    var title: String
    var description: String
    var hashtags: [String]
    var selected = false
    var videoID: String?
    var completed = false
    var status = ""

    var caption: String {
        ([description] + [hashtags.joined(separator: " ")]).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func hashtag(_ text: String) -> String {
        "#" + text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    var problem: String? {
        if thumbnail == nil { return "Choose a thumbnail." }
        if videoID != nil { return nil }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 100 {
            return "Enter a title of 1–100 characters."
        }
        if caption.utf8.count > 5000 { return "Description exceeds 5,000 bytes." }
        if (title + caption).contains(where: { "<>".contains($0) }) { return "Remove angle brackets." }
        if hashtags.contains("#") { return "Finish or remove the empty hashtag." }
        return nil
    }
}

enum Exports {
    // Keep aliases in sync with UnifiedApp and ClipCompiler filenames.
    static let teams = [
        "ATL": "Atlanta Hawks", "BOS": "Boston Celtics", "BKN": "Brooklyn Nets",
        "CHA": "Charlotte Hornets", "CHI": "Chicago Bulls", "CLE": "Cleveland Cavaliers",
        "DAL": "Dallas Mavericks", "DEN": "Denver Nuggets", "DET": "Detroit Pistons",
        "GSW": "Golden State Warriors", "HOU": "Houston Rockets", "IND": "Indiana Pacers",
        "LAC": "LA Clippers", "LAL": "Los Angeles Lakers", "MEM": "Memphis Grizzlies",
        "MIA": "Miami Heat", "MIL": "Milwaukee Bucks", "MIN": "Minnesota Timberwolves",
        "NOP": "New Orleans Pelicans", "NYK": "New York Knicks", "OKC": "Oklahoma City Thunder",
        "ORL": "Orlando Magic", "PHI": "Philadelphia 76ers", "PHX": "Phoenix Suns",
        "POR": "Portland Trail Blazers", "SAC": "Sacramento Kings", "SAS": "San Antonio Spurs",
        "TOR": "Toronto Raptors", "UTA": "Utah Jazz", "WAS": "Washington Wizards"
    ]

    static func nickname(_ code: String) -> String {
        ["CLE": "Cavs", "DAL": "Mavs", "MIN": "Wolves"][code]
            ?? teams[code]?.components(separatedBy: " ").last ?? code
    }

    static func load(directory: URL, home: String, away: String) throws -> [Export] {
        guard let homeName = teams[home], let awayName = teams[away], home != away else {
            throw UploadError("Enter two distinct NBA team codes.")
        }
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        )
        let videos = files.filter { $0.pathExtension.lowercased() == "mp4" }
        let prefix = "\(nickname(home)) VS \(nickname(away)) | Bricklights | "
        let matches = videos.filter { $0.lastPathComponent.hasPrefix(prefix) }
        guard matches.count == 1, let main = matches.first else {
            throw UploadError("Expected one \(prefix)<date>.mp4 in this folder. Check the teams and folder.")
        }
        let title = main.deletingPathExtension().lastPathComponent
        let date = String(title.dropFirst(prefix.count))
        let stats = try shootingStats(files, teams: [home, away])
        func thumbnail(_ url: URL) -> URL? {
            for base in [url.deletingPathExtension(), url] {
                for ext in ["jpg", "jpeg", "png"] {
                    let image = base.appendingPathExtension(ext)
                    if FileManager.default.fileExists(atPath: image.path) { return image }
                }
            }
            return nil
        }
        var compilation = Export(
            id: main, bytes: try main.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
            thumbnail: thumbnail(main), player: nil, shooting: nil, title: title,
            description: "Lowlights / every miss from \(homeName) VS \(awayName) on \(date)", hashtags: []
        )
        compilation.selected = true
        var clips = try videos.compactMap { url -> Export? in
            let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: "'")
            let parts = name.components(separatedBy: " | ")
            guard parts.count == 3, parts[2] == date,
                  let opponent = [home, away].first(where: { parts[1] == "every brick VS \(nickname($0))" })
            else { return nil }
            let team = opponent == home ? away : home
            return Export(
                id: url, bytes: try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
                thumbnail: thumbnail(url), player: parts[0], shooting: stats[team + parts[0]],
                title: name, description: "Every miss by \(parts[0]) on \(date)",
                hashtags: ["#nba", "#lowlights", Export.hashtag(teams[team] ?? team)]
            )
        }
        clips.sort { $0.bytes == $1.bytes ? $0.title < $1.title : $0.bytes > $1.bytes }
        for index in clips.indices.prefix(2) { clips[index].selected = true }
        return [compilation] + clips
    }

    private static func shootingStats(_ files: [URL], teams: Set<String>) throws -> [String: String] {
        var counts: [String: (made: Int, total: Int)] = [:]
        let boxes = files.filter { $0.lastPathComponent.hasSuffix("-boxscore.csv") }
        let attempts = files.filter { $0.lastPathComponent.range(of: #"-\d{10}\.csv$"#, options: .regularExpression) != nil }
        let sources = boxes.isEmpty ? attempts : boxes
        guard sources.count == 1, let url = sources.first else { return [:] }
        let columns = boxes.isEmpty ? ["team", "player_full_name", "result"]
            : ["team", "player", "fieldGoalsMade", "fieldGoalsAttempted"]
        let table = try DataFrame(contentsOfCSVFile: url, columns: columns,
                                  types: Dictionary(uniqueKeysWithValues: columns.map { ($0, CSVType.string) }))
        for row in table.rows {
            guard let team = row["team"] as? String, teams.contains(team),
                  let name = row[columns[1]] as? String else { continue }
            let key = team + name.replacingOccurrences(of: "’", with: "'")
            if boxes.isEmpty {
                counts[key, default: (0, 0)].total += 1
                if row["result"] as? String == "made" { counts[key]?.made += 1 }
            } else if let made = Int(row[columns[2]] as? String ?? ""),
                      let total = Int(row[columns[3]] as? String ?? "") {
                counts[key] = (made, total)
            }
        }
        return counts.mapValues { "\($0.made)/\($0.total)" }
    }
}
