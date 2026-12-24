import Foundation

struct GitStatus: Equatable {
    let sync: String
    let branch: String

    init?(_ payload: Substring) {
        guard payload.utf8.count <= 1024, payload.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let fields = payload.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, !fields[0].isEmpty else { return nil }
        branch = String(fields[0])
        let remote = fields[1] == "." ? "local" : String(fields[1])
        switch fields[2] {
        case "detached": sync = "detached HEAD"
        case "unborn": sync = "no commits"
        case "unknown": sync = "sync unavailable"
        case "gone": sync = "upstream missing"
        case "": sync = remote.isEmpty ? "local only" : remote + "  synced"
        default:
            var counts = [String]()
            for pair in fields[2].split(separator: ",") {
                let parts = pair.split(separator: " ")
                guard parts.count == 2, ["ahead", "behind"].contains(parts[0]),
                      let count = Int(parts[1]), count > 0 else { return nil }
                counts.append((parts[0] == "ahead" ? "↑" : "↓") + String(count))
            }
            guard !remote.isEmpty, !counts.isEmpty else { return nil }
            sync = remote + "  " + counts.joined(separator: "  ")
        }
    }
}
