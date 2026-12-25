import UIKit

/// The part of UITextDocumentProxy the edits need, so they can be tested without a keyboard.
protocol TextTarget: AnyObject {
    var before: String { get }
    var after: String { get }
    var selected: String? { get }
    func moveCursor(by utf16Offset: Int)
    func insert(_ text: String)
    func deleteBackward()
}

final class ProxyTarget: TextTarget {
    private let proxy: UITextDocumentProxy
    init(_ proxy: UITextDocumentProxy) { self.proxy = proxy }
    var before: String { proxy.documentContextBeforeInput ?? "" }
    var after: String { proxy.documentContextAfterInput ?? "" }
    var selected: String? { proxy.selectedText.flatMap { $0.isEmpty ? nil : $0 } }
    func moveCursor(by utf16Offset: Int) { proxy.adjustTextPosition(byCharacterOffset: utf16Offset) }
    func insert(_ text: String) { proxy.insertText(text) }
    func deleteBackward() { proxy.deleteBackward() }
}

/// Reads the text to edit and swaps in the result. It only deletes text it has read, and
/// changes nothing if the field no longer matches what was read.
@MainActor
struct TextReplacer {
    struct Snapshot: Equatable {
        let before: String
        let after: String
        let selected: String?
        var text: String { selected ?? before + after }
    }

    let target: TextTarget
    var settleDelay: Duration = .milliseconds(40)

    func snapshot() -> Snapshot {
        Snapshot(before: target.before, after: target.after, selected: target.selected)
    }

    /// Returns false, leaving the text alone, if the field changed since the snapshot.
    func replace(_ snapshot: Snapshot, with result: String) async -> Bool {
        guard self.snapshot() == snapshot else { return false }
        if snapshot.selected != nil {
            target.insert(result)
            return true
        }
        if !snapshot.after.isEmpty {
            let offset = snapshot.after.utf16.count
            target.moveCursor(by: offset)
            guard await cursorReachedEnd(of: snapshot) else {
                target.moveCursor(by: -offset)
                return false
            }
        }
        swap(snapshot.text, for: result)
        return true
    }

    /// Puts the original back if the edited text is still right before the cursor.
    func undo(_ result: String, original: String) -> Bool {
        guard target.selected == nil, endsMatch(target.before, result) else { return false }
        swap(result, for: original)
        return true
    }

    private func swap(_ old: String, for new: String) {
        for _ in 0..<old.count { target.deleteBackward() }
        target.insert(new)
    }

    /// The host app reports cursor moves a moment later, so wait for the new position.
    private func cursorReachedEnd(of snapshot: Snapshot) async -> Bool {
        for _ in 0..<12 {
            let before = target.before
            if before != snapshot.before, endsMatch(before, snapshot.text) { return true }
            try? await Task.sleep(for: settleDelay)
        }
        return false
    }

    /// iOS may shorten the visible context, so compare the overlapping ends.
    private func endsMatch(_ visible: String, _ full: String) -> Bool {
        let length = min(visible.count, full.count)
        return length > 0 && visible.suffix(length) == full.suffix(length)
    }
}

extension String {
    /// Splits off outer whitespace so an edit doesn't lose it.
    var splitOuterWhitespace: (leading: String, core: String, trailing: String) {
        let leading = String(prefix { $0.isWhitespace })
        let rest = dropFirst(leading.count)
        let trailing = String(rest.reversed().prefix { $0.isWhitespace }.reversed())
        return (leading, String(rest.dropLast(trailing.count)), trailing)
    }
}
