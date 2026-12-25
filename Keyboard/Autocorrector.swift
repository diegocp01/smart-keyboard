import UIKit

/// Light autocorrect built on Apple's spell checker. It only fixes one-letter slips,
/// missing accents and missing apostrophes, and leaves anything less certain alone.
final class Autocorrector {
    private let checker = UITextChecker()
    private let languages: [String]
    private var shortcuts: [String: String] = [:]
    private var ignored: Set<String> = []
    private static let contractions = ["i": "I", "im": "I'm", "ive": "I've"]

    init(preferredLanguages: [String] = Settings.spellCheckLanguages) {
        let available = UITextChecker.availableLanguages
        languages = preferredLanguages.compactMap { wanted in
            available.first { $0 == wanted } ?? available.first { $0.hasPrefix(wanted.prefix(2)) }
        }
    }

    /// Contact names and the text replacements from iOS Settings.
    func use(_ lexicon: UILexicon) {
        for entry in lexicon.entries { shortcuts[entry.userInput.lowercased()] = entry.documentText }
    }

    func ignore(_ word: String) { ignored.insert(word.lowercased()) }

    static func lastWord(in text: String) -> String {
        String(text.reversed().prefix { $0.isLetter || $0 == "'" || $0 == "’" }.reversed())
    }

    func correction(for word: String) -> String? {
        let lower = word.lowercased()
        guard !word.isEmpty, !ignored.contains(lower) else { return nil }
        if let expansion = shortcuts[lower] {
            return expansion.lowercased() == lower ? nil : expansion
        }
        if let contraction = Self.contractions[word] { return contraction }

        // Skip short words, acronyms, camelCase and capitalized words, which are often names.
        guard word.count >= 3, word == lower else { return nil }
        guard !languages.isEmpty, languages.allSatisfy({ isMisspelled(word, in: $0) }) else { return nil }
        for language in languages {
            let guesses = checker.guesses(forWordRange: Self.range(word), in: word, language: language) ?? []
            if let guess = guesses.prefix(3).first(where: { Self.isCloseFix($0, for: word) }) { return guess }
        }
        return nil
    }

    private func isMisspelled(_ word: String, in language: String) -> Bool {
        checker.rangeOfMisspelledWord(in: word, range: Self.range(word), startingAt: 0, wrap: false, language: language)
            .location != NSNotFound
    }

    private static func range(_ word: String) -> NSRange { NSRange(location: 0, length: word.utf16.count) }

    static func isCloseFix(_ guess: String, for word: String) -> Bool {
        guard !guess.contains(where: \.isWhitespace), !guess.contains("-") else { return false }
        func plain(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter(\.isLetter)
        }
        return distance(Array(plain(guess)), Array(plain(word))) <= 1
    }

    /// Edit distance where swapping two neighboring letters counts as one slip.
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var rows = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { rows[i][0] = i }
        for j in 0...b.count { rows[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                rows[i][j] = min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    rows[i][j] = min(rows[i][j], rows[i - 2][j - 2] + 1)
                }
            }
        }
        return rows[a.count][b.count]
    }
}
