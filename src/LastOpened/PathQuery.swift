import Foundation

/// Turns what the user typed into a file-name lookup plus ordered path constraints.
///
/// "notes/drafts/Report.md" means: the file name contains "Report.md", and that
/// whole fragment has to sit inside the full path as one unbroken string. A partial
/// folder name still hits. Words separated by spaces all have to appear in the full path.
struct PathQuery: Equatable {
    /// Text passed to Spotlight as a file-name contains match. Empty when the user gave only folders.
    let fileNameContains: String
    /// When set, the whole input must appear as one uninterrupted substring of the full path.
    let contiguousPath: String?
    /// Extra words that must each appear somewhere in the full path.
    let requiredWords: [String]

    var isEmpty: Bool { fileNameContains.isEmpty && contiguousPath == nil && requiredWords.isEmpty }

    static func parse(_ raw: String) -> PathQuery {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return PathQuery(fileNameContains: "", contiguousPath: nil, requiredWords: [])
        }

        if text.contains("/") {
            let expanded = expand(text)
            let parts = expanded.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            // A trailing slash means the last part is a folder, not a file name clue.
            let fileName = expanded.hasSuffix("/") ? "" : (parts.last ?? "")
            return PathQuery(
                fileNameContains: fileName,
                contiguousPath: expanded,
                requiredWords: []
            )
        }

        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return PathQuery(
            fileNameContains: words.last ?? text,
            contiguousPath: nil,
            requiredWords: words.dropLast().map { $0 }
        )
    }

    /// "~/Desktop/x" and "/Users/me/x" are usable as typed. Anything else is left alone.
    private static func expand(_ text: String) -> String {
        if text.hasPrefix("~/") || text == "~" {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return home + text.dropFirst()
        }
        return text
    }

    /// True only for a real match. A path query must sit inside the full path as one
    /// unbroken string, so a gap anywhere in the middle rejects it.
    func matches(_ path: String) -> Bool {
        score(path) != nil
    }

    /// Smaller means the match sits closer to the end of the path. `nil` is no match.
    func score(_ path: String) -> Int? {
        let fold: (String) -> String = {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        let folded = fold(path)

        if let contiguous = contiguousPath {
            guard let range = folded.range(of: fold(contiguous)) else { return nil }
            return folded.distance(from: range.upperBound, to: folded.endIndex)
        }

        let name = (path as NSString).lastPathComponent
        if !fileNameContains.isEmpty, !fold(name).contains(fold(fileNameContains)) { return nil }
        for word in requiredWords where !folded.contains(fold(word)) { return nil }
        return fold(name) == fold(fileNameContains) ? 0 : 1
    }

    /// Ranges, in the original path, of every fragment that matched. Used to highlight them.
    func matchRanges(in path: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        let folded = path.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        // Folding can change the length, so search the original with a case-insensitive compare.
        let needles = (contiguousPath.map { [$0] } ?? []) + requiredWords + (fileNameContains.isEmpty ? [] : [fileNameContains])
        for needle in needles where !needle.isEmpty {
            var search = path.startIndex
            while let found = path.range(
                of: needle,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: search..<path.endIndex,
                locale: .current
            ) {
                ranges.append(found)
                search = found.upperBound
            }
        }
        _ = folded
        return ranges
    }
}
