import AppKit

struct GitStatus: Equatable {
    let primary: String
    let branch: String
    let changes: String
    let lines: String
    var tooltip: String { changes.isEmpty ? branch : branch + "   " + changes }

    // Only display data from the shell. Empty or malformed reports clear the header.
    init?(_ payload: Substring) {
        guard payload.utf8.count <= 1024, payload.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let fields = payload.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 6, !fields[1].isEmpty,
              let tracked = UInt(fields[2]), let new = UInt(fields[3]),
              let added = UInt(fields[4]), let deleted = UInt(fields[5]) else { return nil }
        primary = String(fields[0])
        branch = String(fields[1])
        lines = tracked > 0 ? "+\(added) −\(deleted)" : ""
        var parts: [String] = []
        if tracked > 0 { parts.append("\(tracked)  " + lines) }
        if new > 0 { parts.append("?\(new)") }
        changes = parts.joined(separator: "  ")
    }

    func summary(fitting width: CGFloat, font: NSFont) -> (String, CGFloat) {
        for label in [changes, lines] where !label.isEmpty {
            let required = ceil((label as NSString).size(withAttributes: [.font: font]).width) + 40
            if required <= width { return (label, required) }
        }
        return ("", 0)
    }
}
