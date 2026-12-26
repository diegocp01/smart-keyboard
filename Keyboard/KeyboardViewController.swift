import UIKit

final class KeyboardViewController: UIInputViewController {
    private let toolbar = ToolbarView()
    private let keys = KeysView()
    private let autocorrector = Autocorrector()
    private var heightConstraint: NSLayoutConstraint?
    private var toolbarHeight: NSLayoutConstraint?

    private var work: Task<Void, Never>?
    private var messageTimer: Timer?
    private var lastEdit: (result: String, original: String)?
    private var lastCorrection: (typed: String, corrected: String)?

    private var capture: WebAudioCapture?
    private var recordingTimer: Timer?
    private var recording = Data()
    private var loudest: Float = 0

    private var target: TextTarget { ProxyTarget(textDocumentProxy) }

    // MARK: Lifecycle

    /// Tells iOS this keyboard has its own mic.
    override var hasDictationKey: Bool {
        get { true }
        set {}
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        for subview in [toolbar, keys] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        let toolbarHeight = toolbar.heightAnchor.constraint(equalToConstant: 46)
        let height = view.heightAnchor.constraint(equalToConstant: 262)
        height.priority = .init(999)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: view.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            toolbarHeight,
            keys.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            keys.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keys.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height,
        ])
        self.toolbarHeight = toolbarHeight
        heightConstraint = height

        keys.delegate = self
        keys.globeButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        toolbar.onProofread = { [weak self] in self?.edit(.proofread) }
        toolbar.onRewrite = { [weak self] in self?.edit(.rewrite) }
        toolbar.onMic = { [weak self] in self?.startDictation() }
        toolbar.onFinishRecording = { [weak self] in self?.finishDictation() }
        toolbar.onCancel = { [weak self] in self?.cancelEverything() }
        toolbar.onUndo = { [weak self] in self?.undoEdit() }

        requestSupplementaryLexicon { [weak self] lexicon in
            Task { @MainActor in self?.autocorrector.use(lexicon) }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureForField()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelEverything()
        keys.cancelPresses()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        keys.showsGlobe = needsInputModeSwitchKey
        let isLandscape = traitCollection.verticalSizeClass == .compact
        let metrics = KeyMetrics.fitting(width: view.bounds.width, isShort: isLandscape)
        let toolbarSize: CGFloat = isLandscape ? 40 : 46
        keys.metrics = metrics
        toolbarHeight?.constant = toolbarSize
        heightConstraint?.constant = toolbarSize + metrics.totalHeight
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        applyFieldStyle()
        updateShift()
    }

    // MARK: Matching the field

    private func configureForField() {
        switch textDocumentProxy.keyboardType {
        case .numberPad, .decimalPad, .phonePad, .numbersAndPunctuation, .asciiCapableNumberPad: keys.page = .numbers
        default: keys.page = .letters
        }
        keys.shift = .off
        lastCorrection = nil
        applyFieldStyle()
        updateShift()
    }

    private func applyFieldStyle() {
        keys.extras = switch textDocumentProxy.keyboardType {
        case .emailAddress: ["@", "."]
        case .URL: ["/", "."]
        default: []
        }
        keys.returnKey = switch textDocumentProxy.returnKeyType {
        case .search, .google, .yahoo: ReturnKey(title: "search", symbol: "magnifyingglass", isAction: true)
        case .go: ReturnKey(title: "go", isAction: true)
        case .send: ReturnKey(title: "send", isAction: true)
        case .done: ReturnKey(title: "done", isAction: true)
        case .join: ReturnKey(title: "join", isAction: true)
        case .route: ReturnKey(title: "route", isAction: true)
        case .next: ReturnKey(title: "next")
        case .continue: ReturnKey(title: "continue")
        default: .plain
        }
    }

    private func updateShift() {
        guard keys.shift != .locked else { return }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let shouldCapitalize: Bool
        switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case .none: shouldCapitalize = false
        case .allCharacters: shouldCapitalize = true
        case .words: shouldCapitalize = before.last?.isWhitespace ?? true
        default: shouldCapitalize = Self.startsSentence(after: before)
        }
        keys.shift = shouldCapitalize ? .on : .off
    }

    static func startsSentence(after text: String) -> Bool {
        guard let last = text.last else { return true }
        if last.isNewline { return true }
        guard last.isWhitespace else { return false }
        let trimmed = text.reversed().drop { $0.isWhitespace }
        guard let end = trimmed.first else { return true }
        return ".!?".contains(end)
    }

    // MARK: Proofread and Rewrite

    private func edit(_ action: TextAction) {
        guard let client = makeClient() else { return }
        let replacer = TextReplacer(target: target)
        let snapshot = replacer.snapshot()
        let (leading, core, trailing) = snapshot.text.splitOuterWhitespace
        guard !core.isEmpty else { return show("Type or select some text first") }

        lastCorrection = nil
        toolbar.state = .busy(action.progressTitle)
        work = Task { [weak self] in
            do {
                let edited = try await client.edit(core, action: action)
                try Task.checkCancellation()
                guard let self else { return }
                let result = leading + edited + trailing
                if result == snapshot.text {
                    self.show("Looks good. Nothing to change")
                } else if await replacer.replace(snapshot, with: result) {
                    self.lastEdit = (result, snapshot.text)
                    self.show("Text updated", canUndo: true)
                } else {
                    UIPasteboard.general.string = edited
                    self.show("Text changed meanwhile. Result copied")
                }
                self.updateShift()
            } catch {
                self?.report(error)
            }
        }
    }

    private func undoEdit() {
        guard let edit = lastEdit else { return }
        lastEdit = nil
        if TextReplacer(target: target).undo(edit.result, original: edit.original) {
            toolbar.state = .idle
        } else {
            UIPasteboard.general.string = edit.original
            show("Can't undo here. Original copied")
        }
        updateShift()
    }

    // MARK: Dictation

    private func startDictation() {
        guard makeClient() != nil else { return }
        lastEdit = nil
        recording = Data()
        loudest = 0
        toolbar.state = .busy("Starting mic…")

        let capture = self.capture ?? makeCapture()
        self.capture = capture
        capture.start()
        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dictationFailed("timeout") }
        }
    }

    private func makeCapture() -> WebAudioCapture {
        let capture = WebAudioCapture()
        capture.onStarted = { [weak self] in self?.recordingStarted() }
        capture.onAudio = { [weak self] data, rms in
            guard let self else { return }
            self.recording.append(data)
            self.loudest = max(self.loudest, rms)
            self.toolbar.setLevel(rms)
        }
        capture.onFailure = { [weak self] in self?.dictationFailed($0) }
        capture.attach(to: view)
        return capture
    }

    private var recordedSeconds: Double { Double(recording.count) / Double(WebAudioCapture.sampleRate * 2) }

    private func recordingStarted() {
        toolbar.state = .recording(seconds: 0)
        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.toolbar.state = .recording(seconds: Int(self.recordedSeconds))
                if self.recordedSeconds >= Settings.maxRecordingSeconds { self.finishDictation() }
            }
        }
    }

    private func finishDictation() {
        stopRecording()
        let audio = recording
        let duration = recordedSeconds
        recording = Data()
        // Skip silence, which speech models tend to turn into made-up words.
        guard duration > 0.3, loudest > 0.002 else { return show("Didn't hear anything") }
        guard let client = makeClient() else { return }

        toolbar.state = .busy("Transcribing - \(Settings.speechModelLabel)")
        work = Task { [weak self] in
            do {
                let text = try await client.transcribe(pcm: audio, sampleRate: WebAudioCapture.sampleRate)
                try Task.checkCancellation()
                guard let self else { return }
                guard !text.isEmpty else { return self.show("Didn't hear anything") }
                let previous = self.textDocumentProxy.documentContextBeforeInput?.last
                let needsSpace = previous.map { !$0.isWhitespace && !"([{¿¡\"“".contains($0) } ?? false
                self.textDocumentProxy.insertText((needsSpace ? " " : "") + text)
                self.lastCorrection = nil
                self.toolbar.state = .idle
                self.updateShift()
            } catch {
                self?.report(error)
            }
        }
    }

    private func dictationFailed(_ reason: String) {
        // If a call or alarm interrupts, keep what was already said.
        if case .recording = toolbar.state, recordedSeconds > 1 { return finishDictation() }
        stopRecording()
        recording = Data()
        if reason.contains("NotAllowed") {
            show("Open the Smart Keyboard app and allow the mic")
        } else {
            show("The mic didn't start. Try again")
        }
    }

    private func stopRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        capture?.stop()
    }

    // MARK: Status

    private func makeClient() -> OpenAIClient? {
        guard hasFullAccess else {
            show("Turn on Allow Full Access in Settings")
            return nil
        }
        guard let key = APIKeyStore.current else {
            show("Add your OpenAI key in the Smart Keyboard app")
            return nil
        }
        return OpenAIClient(apiKey: key)
    }

    private func show(_ text: String, canUndo: Bool = false) {
        toolbar.state = .message(text, canUndo: canUndo)
        messageTimer?.invalidate()
        messageTimer = Timer.scheduledTimer(withTimeInterval: canUndo ? 8 : 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissMessage() }
        }
    }

    private func report(_ error: Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
        show(error.localizedDescription)
    }

    private func dismissMessage() {
        if case .message = toolbar.state { toolbar.state = .idle }
    }

    private func cancelEverything() {
        work?.cancel()
        work = nil
        stopRecording()
        recording = Data()
        toolbar.state = .idle
    }

    private func didType() {
        lastEdit = nil
        dismissMessage()
        updateShift()
    }
}

// MARK: - Typing

extension KeyboardViewController: KeysViewDelegate {
    private var canAutocorrect: Bool {
        guard textDocumentProxy.autocorrectionType != .no else { return false }
        switch textDocumentProxy.keyboardType {
        case .emailAddress, .URL, .webSearch, .twitter: return false
        default: return true
        }
    }

    func keysView(_ view: KeysView, didType character: String) {
        if ".,!?;:".contains(character) { autocorrect(then: character) } else {
            lastCorrection = nil
            textDocumentProxy.insertText(character)
        }
        if character == "'" { keys.page = .letters }
        didType()
    }

    func keysViewDidTapSpace(_ view: KeysView) {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        if before.hasSuffix(" "), let previous = before.dropLast().last, previous.isLetter || previous.isNumber {
            textDocumentProxy.deleteBackward()
            textDocumentProxy.insertText(". ")
            lastCorrection = nil
        } else {
            autocorrect(then: " ")
        }
        keys.page = .letters
        didType()
    }

    func keysViewDidTapReturn(_ view: KeysView) {
        lastCorrection = nil
        textDocumentProxy.insertText("\n")
        didType()
    }

    /// Fixes the word just finished. Deleting right after brings back what was typed.
    private func autocorrect(then ending: String) {
        lastCorrection = nil
        let word = Autocorrector.lastWord(in: textDocumentProxy.documentContextBeforeInput ?? "")
        if canAutocorrect, let fixed = autocorrector.correction(for: word) {
            for _ in 0..<word.count { textDocumentProxy.deleteBackward() }
            textDocumentProxy.insertText(fixed + ending)
            lastCorrection = (word, fixed + ending)
        } else {
            textDocumentProxy.insertText(ending)
        }
    }

    func keysViewDidDelete(_ view: KeysView, wholeWord: Bool) {
        if let correction = lastCorrection, target.before.hasSuffix(correction.corrected) {
            for _ in 0..<correction.corrected.count { textDocumentProxy.deleteBackward() }
            textDocumentProxy.insertText(correction.typed)
            autocorrector.ignore(correction.typed)
        } else if wholeWord {
            let before = target.before
            let spaces = before.reversed().prefix { $0.isWhitespace }.count
            let letters = before.dropLast(spaces).reversed().prefix { !$0.isWhitespace }.count
            for _ in 0..<max(1, spaces + letters) { textDocumentProxy.deleteBackward() }
        } else {
            textDocumentProxy.deleteBackward()
        }
        lastCorrection = nil
        didType()
    }

    func keysView(_ view: KeysView, didMoveCursorBy offset: Int) {
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
    }

    func keysViewDidFinishMovingCursor(_ view: KeysView) {
        lastCorrection = nil
        updateShift()
    }
}

/// Lets the keys play the standard click.
extension UIInputView: @retroactive UIInputViewAudioFeedback {
    public var enableInputClicksWhenVisible: Bool { true }
}
