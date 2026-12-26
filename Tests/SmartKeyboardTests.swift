import UIKit
import XCTest

/// A text field stand-in. Cursor moves land late, like they do in a real host app.
private final class FakeField: TextTarget {
    var text: String
    var cursor: String.Index
    var selected: String?
    var ignoresMoves = false

    init(_ before: String, _ after: String = "") {
        text = before + after
        cursor = text.index(text.startIndex, offsetBy: before.count)
    }

    var before: String { String(text[..<cursor]) }
    var after: String { String(text[cursor...]) }

    func moveCursor(by utf16Offset: Int) {
        guard !ignoresMoves else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in
            cursor = text.utf16.index(cursor, offsetBy: utf16Offset, limitedBy: utf16Offset > 0 ? text.endIndex : text.startIndex)
                ?? (utf16Offset > 0 ? text.endIndex : text.startIndex)
        }
    }

    func insert(_ new: String) {
        let head = before
        let tail = after
        if let selected, let range = text.range(of: selected) {
            text.replaceSubrange(range, with: new)
            cursor = text.endIndex
            self.selected = nil
            return
        }
        text = head + new + tail
        cursor = text.index(text.startIndex, offsetBy: (head + new).count)
    }

    func deleteBackward() {
        guard cursor > text.startIndex else { return }
        let head = String(before.dropLast())
        text = head + after
        cursor = text.index(text.startIndex, offsetBy: head.count)
    }
}

@MainActor
final class TextReplacerTests: XCTestCase {
    func testReplacesTextOnBothSidesOfTheCursor() async {
        let field = FakeField("hola 👨‍👩‍👧 i has ", "two dog 🐶")
        let replacer = TextReplacer(target: field)
        let done = await replacer.replace(replacer.snapshot(), with: "Hola 👨‍👩‍👧 I have two dogs 🐶")
        XCTAssertTrue(done)
        XCTAssertEqual(field.text, "Hola 👨‍👩‍👧 I have two dogs 🐶")
    }

    func testReplacesOnlyTheSelection() async {
        let field = FakeField("keep this, fix tihs")
        field.selected = "tihs"
        let replacer = TextReplacer(target: field)
        let done = await replacer.replace(replacer.snapshot(), with: "this")
        XCTAssertTrue(done)
        XCTAssertEqual(field.text, "keep this, fix this")
    }

    func testLeavesTextAloneIfItChangedWhileWaiting() async {
        let field = FakeField("first")
        let replacer = TextReplacer(target: field)
        let snapshot = replacer.snapshot()
        field.insert(" more")
        let done = await replacer.replace(snapshot, with: "First")
        XCTAssertFalse(done)
        XCTAssertEqual(field.text, "first more")
    }

    func testLeavesTextAloneIfTheCursorCannotMove() async {
        let field = FakeField("one ", "two")
        field.ignoresMoves = true
        let replacer = TextReplacer(target: field, settleDelay: .milliseconds(1))
        let done = await replacer.replace(replacer.snapshot(), with: "One two")
        XCTAssertFalse(done)
        XCTAssertEqual(field.text, "one two")
    }

    func testUndo() async {
        let field = FakeField("teh cat")
        let replacer = TextReplacer(target: field)
        _ = await replacer.replace(replacer.snapshot(), with: "The cat")
        XCTAssertTrue(replacer.undo("The cat", original: "teh cat"))
        XCTAssertEqual(field.text, "teh cat")
        XCTAssertFalse(replacer.undo("The cat", original: "teh cat"))
    }

    func testOuterWhitespaceIsSplit() {
        let parts = "\n hi there \n".splitOuterWhitespace
        XCTAssertEqual(parts.leading, "\n ")
        XCTAssertEqual(parts.core, "hi there")
        XCTAssertEqual(parts.trailing, " \n")
        XCTAssertEqual("  ".splitOuterWhitespace.core, "")
    }
}

final class OpenAIClientTests: XCTestCase {
    private let client = OpenAIClient(apiKey: "test-key")

    func testEditRequest() throws {
        let request = try client.editRequest("helo", action: .proofread)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, Settings.textModel)
        XCTAssertEqual(body["service_tier"] as? String, "fast")
        XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "low")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["input"] as? String, "<text>\nhelo\n</text>")
    }

    func testTranscriptionRequest() throws {
        let request = client.transcriptionRequest(wav: WAV.wrap(pcm: Data(count: 4), sampleRate: 16_000), boundary: "B")
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/audio/transcriptions")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"model\"\r\n\r\n\(Settings.speechModel)\r\n"))
        XCTAssertTrue(body.contains("filename=\"speech.wav\""))
        XCTAssertTrue(body.hasSuffix("\r\n--B--\r\n"))
    }

    func testParsesEditAndSkipsReasoning() throws {
        let reply = #"{"status":"completed","output":[{"type":"reasoning","summary":[]},{"type":"message","content":[{"type":"output_text","text":" Hello. "}]}]}"#
        XCTAssertEqual(try OpenAIClient.parseEdit(Data(reply.utf8)), "Hello.")
    }

    func testRejectsUnfinishedEdit() {
        let reply = #"{"status":"incomplete","output":[{"type":"message","content":[{"type":"output_text","text":"Hel"}]}]}"#
        XCTAssertThrowsError(try OpenAIClient.parseEdit(Data(reply.utf8)))
    }

    func testReadableErrors() {
        XCTAssertEqual(OpenAIClient.failure(status: 401, body: Data()).message, "OpenAI rejected the API key")
        let quota = #"{"error":{"message":"x","code":"insufficient_quota"}}"#
        XCTAssertEqual(OpenAIClient.failure(status: 429, body: Data(quota.utf8)).message, "Your OpenAI account is out of credit")
    }

    func testWAVHeader() {
        let wav = WAV.wrap(pcm: Data(count: 320), sampleRate: 16_000)
        XCTAssertEqual(wav.count, 364)
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<16], as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(Array(wav[24..<28]), [0x80, 0x3E, 0, 0])
        XCTAssertEqual(Array(wav[40..<44]), [0x40, 0x01, 0, 0])
    }

    func testModelLabels() {
        XCTAssertEqual(Settings.displayName("gpt-6.3-astra"), "GPT-6.3 Astra")
        XCTAssertEqual(Settings.displayName("gpt-transcribe"), "GPT Transcribe")
        XCTAssertEqual(TextAction.proofread.progressTitle, "Proofreading - GPT-6.3 Astra low /fast")
    }

    func testPlaceholderIsNotAKey() {
        XCTAssertNil(APIKeyStore.clean("YOUR_OPENAI_API_KEY_HERE"))
        XCTAssertNil(APIKeyStore.clean("  "))
        XCTAssertEqual(APIKeyStore.clean(" sk-abc\n"), "sk-abc")
    }
}

@MainActor
final class TypingTests: XCTestCase {
    func testAutocorrect() {
        let corrector = Autocorrector(preferredLanguages: ["en_US"])
        XCTAssertEqual(corrector.correction(for: "teh"), "the")
        XCTAssertEqual(corrector.correction(for: "dont"), "don't")
        XCTAssertEqual(corrector.correction(for: "i"), "I")
        XCTAssertNil(corrector.correction(for: "hello"))
        XCTAssertNil(corrector.correction(for: "Diego"))
        corrector.ignore("teh")
        XCTAssertNil(corrector.correction(for: "teh"))
    }

    func testDistance() {
        XCTAssertEqual(Autocorrector.distance(Array("teh"), Array("the")), 1)
        XCTAssertEqual(Autocorrector.distance(Array("cat"), Array("dog")), 3)
        XCTAssertEqual(Autocorrector.lastWord(in: "Hi, don't"), "don't")
    }

    func testSentenceStart() {
        XCTAssertTrue(KeyboardViewController.startsSentence(after: ""))
        XCTAssertTrue(KeyboardViewController.startsSentence(after: "Hi. "))
        XCTAssertTrue(KeyboardViewController.startsSentence(after: "Hi\n"))
        XCTAssertFalse(KeyboardViewController.startsSentence(after: "Hi, "))
        XCTAssertFalse(KeyboardViewController.startsSentence(after: "Hi."))
    }

    /// Apple's own sizes, measured on an unfolded iPhone Duo. `inset` is the margin iOS adds on each side.
    private func check(_ key: Key, in view: KeysView, inset: CGFloat, x: CGFloat, width: CGFloat, line: UInt = #line) throws {
        let frame = try XCTUnwrap(view.cap(for: key), line: line).frame
        XCTAssertEqual(frame.minX + inset, x, accuracy: 1.5, line: line)
        XCTAssertEqual(frame.width, width, accuracy: 1.5, line: line)
    }

    private func makeKeys(width: CGFloat) -> KeysView {
        let metrics = KeyMetrics.fitting(width: width, isShort: false)
        let view = KeysView(frame: CGRect(x: 0, y: 0, width: width, height: metrics.totalHeight))
        view.metrics = metrics
        view.showsGlobe = true
        view.layoutIfNeeded()
        return view
    }

    func testKeysMatchAppleOnUnfoldedDuoHeldTall() throws {
        let view = makeKeys(width: 655)
        try check(.character("q"), in: view, inset: 7, x: 18, width: 55)
        try check(.character("p"), in: view, inset: 7, x: 596, width: 55)
        try check(.character("a"), in: view, inset: 7, x: 50, width: 55)
        try check(.shift, in: view, inset: 7, x: 18, width: 74)
        try check(.character("z"), in: view, inset: 7, x: 114, width: 55)
        try check(.delete, in: view, inset: 7, x: 577, width: 74)
        try check(.page(.numbers), in: view, inset: 7, x: 18, width: 51)
        try check(.globe, in: view, inset: 7, x: 78, width: 51)
        try check(.enter, in: view, inset: 7, x: 570, width: 81)
    }

    func testKeysMatchAppleOnUnfoldedDuoHeldWide() throws {
        let view = makeKeys(width: 801)
        try check(.character("q"), in: view, inset: 75, x: 85, width: 69)
        try check(.character("p"), in: view, inset: 75, x: 797, width: 69)
        try check(.shift, in: view, inset: 75, x: 85, width: 93)
        try check(.character("z"), in: view, inset: 75, x: 204, width: 69)
        try check(.delete, in: view, inset: 75, x: 773, width: 93)
        try check(.page(.numbers), in: view, inset: 75, x: 85, width: 64)
        try check(.globe, in: view, inset: 75, x: 159, width: 64)
        try check(.enter, in: view, inset: 75, x: 765, width: 101)
    }

    /// Keys once kept their dark colors after iOS switched to light mode.
    func testKeyColorsFollowLightAndDarkMode() throws {
        let cap = try XCTUnwrap(makeKeys(width: 388).cap(for: .character("q")))
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        func white(_ color: UIColor?, _ traits: UITraitCollection) -> CGFloat {
            var white: CGFloat = -1
            color?.resolvedColor(with: traits).getWhite(&white, alpha: nil)
            return white
        }
        XCTAssertEqual(white(cap.contentColor, light), 0)
        XCTAssertEqual(white(cap.contentColor, dark), 1)
        XCTAssertEqual(cap.backgroundColor?.resolvedColor(with: light).cgColor.alpha, 1)
        XCTAssertLessThan(cap.backgroundColor?.resolvedColor(with: dark).cgColor.alpha ?? 1, 0.5)
    }

    func testEveryPageHasTheEssentialKeys() {
        for page in [KeyPage.letters, .numbers, .symbols] {
            let keys = KeyLayout.rows(page: page, showsGlobe: true, extras: []).joined()
            for key in [Key.delete, .space, .enter, .globe] { XCTAssertTrue(keys.contains(key)) }
        }
        XCTAssertEqual(KeyLayout.alternates(for: "N"), ["N", "Ñ", "Ń"])
    }
}
