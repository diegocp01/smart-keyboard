import Foundation

enum KeyPage { case letters, numbers, symbols }

enum ShiftState { case off, on, locked }

enum Key: Equatable {
    case character(String)
    case shift, delete, globe, space, enter
    case page(KeyPage)

    var isCharacter: Bool {
        if case .character = self { return true }
        return false
    }
}

enum KeyLayout {
    static func rows(page: KeyPage, showsGlobe: Bool, extras: [String]) -> [[Key]] {
        func characters(_ text: String) -> [Key] { text.map { .character(String($0)) } }
        let top: [[Key]]
        let switchKey: Key
        switch page {
        case .letters:
            top = [characters("qwertyuiop"), characters("asdfghjkl"), [.shift] + characters("zxcvbnm") + [.delete]]
            switchKey = .page(.numbers)
        case .numbers:
            top = [characters("1234567890"), characters("-/:;()$&@\""), [.page(.symbols)] + characters(".,?!'") + [.delete]]
            switchKey = .page(.letters)
        case .symbols:
            top = [characters("[]{}#%^*+="), characters("_\\|~<>€£¥•"), [.page(.numbers)] + characters(".,?!'") + [.delete]]
            switchKey = .page(.letters)
        }
        let bottom = [switchKey] + (showsGlobe ? [.globe] : []) + [.space] + extras.map { Key.character($0) } + [.enter]
        return top + [bottom]
    }

    /// Shown when a key is held. The key itself comes first.
    static func alternates(for character: String) -> [String] {
        guard let extra = alternateMap[character.lowercased()] else { return [] }
        let all = [character.lowercased()] + extra.map(String.init)
        return character == character.lowercased() ? all : all.map { $0.uppercased() }
    }

    private static let alternateMap: [String: String] = [
        "a": "áàâäãåā", "c": "çćč", "e": "éèêëē", "i": "íìîïī", "l": "ł", "n": "ñń",
        "o": "óòôöõøō", "s": "śš", "u": "úùûüū", "y": "ÿ", "z": "žźż",
        "?": "¿", "!": "¡", "$": "€£¥", "-": "–•", "\"": "“”«»", "'": "‘’", "0": "°",
    ]
}
