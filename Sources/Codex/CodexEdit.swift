import Foundation

struct CodexEdit: Codable, Identifiable, Equatable {
    var path: String
    var added = 0
    var removed = 0
    var deleted = false
    var id: String { path }
    var counts: String { deleted ? "Deleted" : "+\(added)  −\(removed)" }

    // Only count hunks we actually saw. Git status can include unrelated work.
    static func parse(_ patch: String, cwd: String) -> [Self] {
        var result = [Self]()
        func relative(_ path: Substring) -> String {
            path.hasPrefix(cwd + "/") ? String(path.dropFirst(cwd.count + 1)) : String(path)
        }
        for line in patch.split(whereSeparator: \.isNewline) {
            if let prefix = ["*** Update File: ", "*** Add File: ", "*** Delete File: "].first(where: {
                line.hasPrefix($0)
            }) {
                result.append(
                    Self(path: relative(line.dropFirst(prefix.count)), deleted: prefix == "*** Delete File: "))
            } else if !result.isEmpty {
                let index = result.count - 1
                if line.hasPrefix("*** Move to: ") { result[index].path = relative(line.dropFirst(13)) }
                if line.first == "+" { result[index].added += 1 }
                if line.first == "-" { result[index].removed += 1 }
            }
        }
        return result
    }
}
