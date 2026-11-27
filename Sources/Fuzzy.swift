/// Scores how well a typed query matches a line of text.
/// Each word of the query must appear in the text as an in-order run of letters.
/// Returns nil when a word does not match. Higher is better.
enum Fuzzy {
    static func score(_ query: String, _ text: String) -> Int? {
        let words = query.lowercased().split(separator: " ")
        if words.isEmpty { return 0 }
        let haystack = Array(text.lowercased())
        var total = 0
        for word in words {
            guard let s = score(word: Array(word), in: haystack) else { return nil }
            total += s
        }
        return total
    }

    private static func score(word: [Character], in text: [Character]) -> Int? {
        var wi = 0
        var score = 0
        var last = -2
        for (i, c) in text.enumerated() where wi < word.count {
            guard c == word[wi] else { continue }
            score += 1
            if i == last + 1 { score += 5 }
            if i == 0 || !(text[i - 1].isLetter || text[i - 1].isNumber) { score += 8 }
            last = i
            wi += 1
        }
        return wi == word.count ? score : nil
    }
}
