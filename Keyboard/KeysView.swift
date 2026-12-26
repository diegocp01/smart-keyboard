import UIKit

@MainActor
protocol KeysViewDelegate: AnyObject {
    func keysView(_ view: KeysView, didType character: String)
    func keysViewDidTapSpace(_ view: KeysView)
    func keysViewDidTapReturn(_ view: KeysView)
    func keysViewDidDelete(_ view: KeysView, wholeWord: Bool)
    func keysView(_ view: KeysView, didMoveCursorBy offset: Int)
    func keysViewDidFinishMovingCursor(_ view: KeysView)
}

/// The letter, number and symbol keys, drawn and behaving like the iOS keyboard.
final class KeysView: UIView {
    weak var delegate: KeysViewDelegate?

    var page = KeyPage.letters { didSet { if page != oldValue { rebuild() } } }
    var shift = ShiftState.off { didSet { if shift != oldValue { refreshCaps() } } }
    var showsGlobe = false { didSet { if showsGlobe != oldValue { rebuild() } } }
    var extras: [String] = [] { didSet { if extras != oldValue { rebuild() } } }
    var returnKey = ReturnKey.plain { didSet { if returnKey != oldValue { refreshCaps() } } }
    var metrics = KeyMetrics.phone { didSet { if metrics != oldValue { refreshCaps(); setNeedsLayout() } } }

    /// A real button, because iOS needs its touch events to show the keyboard list.
    let globeButton = UIButton(type: .system)

    private var rows: [[KeyCap]] = []
    private var presses: [UITouch: Press] = [:]
    private var lastShiftTap = Date.distantPast
    private let popup = KeyPopup()

    private final class Press {
        var cap: KeyCap
        var timer: Timer?
        var alternates: [String] = []
        var startX: CGFloat = 0
        /// Set while holding space moves the cursor.
        var cursorX: CGFloat?
        var repeats = 0
        init(cap: KeyCap) { self.cap = cap }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        // iOS drops touches on fully clear parts of a keyboard.
        backgroundColor = UIColor(white: 1, alpha: 0.005)
        globeButton.setImage(UIImage(systemName: "globe"), for: .normal)
        globeButton.tintColor = .label
        globeButton.accessibilityLabel = "Next keyboard"
        popup.isHidden = true
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // MARK: Building

    private func rebuild() {
        cancelPresses()
        rows.joined().forEach { $0.removeFromSuperview() }
        rows = KeyLayout.rows(page: page, showsGlobe: showsGlobe, extras: extras).map { $0.map(KeyCap.init) }
        rows.joined().forEach(addSubview)
        globeButton.removeFromSuperview()
        if showsGlobe { addSubview(globeButton) }
        addSubview(popup)
        refreshCaps()
        setNeedsLayout()
    }

    private func refreshCaps() {
        for cap in rows.joined() { cap.refresh(shift: shift, returnKey: returnKey, metrics: metrics) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let gap = metrics.gap
        let side = metrics.side
        let height = metrics.keyHeight
        let width = bounds.width - side * 2
        let unit = (width + gap) / 10

        for (index, row) in rows.enumerated() {
            let y = metrics.top + CGFloat(index) * (height + metrics.rowGap)
            let widths = keyWidths(for: row, rowIndex: index, unit: unit, gap: gap, total: width)
            let used = widths.reduce(0, +) + gap * CGFloat(row.count - 1)
            let isSpread = index == 2
            // Row 3 pushes shift and delete to the edges, like the iOS keyboard.
            let slack = isSpread ? (width - used) / 2 : 0
            var x = side + (isSpread ? 0 : (width - used) / 2)
            for (position, cap) in row.enumerated() {
                if isSpread, position == 1 || position == row.count - 1 { x += slack }
                cap.frame = CGRect(x: x, y: y, width: widths[position], height: height)
                if cap.key == .globe { globeButton.frame = cap.frame }
                x += widths[position] + gap
            }
        }
    }

    private func keyWidths(for row: [KeyCap], rowIndex: Int, unit: CGFloat, gap: CGFloat, total: CGFloat) -> [CGFloat] {
        let letter = unit - gap
        if rowIndex < 2 { return row.map { _ in letter } }
        if rowIndex == 2 {
            let wide = unit * 1.3 - gap
            let middle = page == .letters ? letter : (total - wide * 2 - unit * 0.4 - gap * 6) / 5
            return row.map { $0.key.isCharacter ? middle : wide }
        }
        let fixed = row.map { cap -> CGFloat in
            switch cap.key {
            case .enter: return unit * metrics.returnUnits - gap
            case .page: return unit * metrics.smallKeyUnits * (showsGlobe ? 1 : 2) - gap
            case .globe: return unit * metrics.smallKeyUnits - gap
            case .space: return 0
            default: return unit * 1.1 - gap
            }
        }
        let space = total - fixed.reduce(0, +) - gap * CGFloat(row.count - 1)
        return zip(row, fixed).map { $0.key == .space ? space : $1 }
    }

    func cap(for key: Key) -> KeyCap? { rows.joined().first { $0.key == key } }

    // MARK: Touches

    /// Finds the closest key, so taps in the gaps still count.
    private func cap(at point: CGPoint) -> KeyCap? {
        func distance(_ frame: CGRect) -> CGFloat {
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
        return rows.joined().min { distance($0.frame) < distance($1.frame) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            // Fast typing: a new key finishes the one still held.
            for (other, press) in presses where press.cap.key != .shift { finish(other, press) }
            guard let cap = cap(at: touch.location(in: self)), cap.key != .globe else { continue }
            begin(touch, cap)
        }
    }

    private func begin(_ touch: UITouch, _ cap: KeyCap) {
        let press = Press(cap: cap)
        press.startX = touch.location(in: self).x
        presses[touch] = press
        cap.isPressed = true
        UIDevice.current.playInputClick()

        switch cap.key {
        case .character:
            showPopup(for: press)
            schedule(press, after: 0.4) { [weak self, weak press] in
                guard let self, let press else { return }
                self.showAlternates(for: press)
            }
        case .shift:
            tapShift()
        case .page(let next):
            presses[touch] = nil
            page = next
        case .delete:
            delegate?.keysViewDidDelete(self, wholeWord: false)
            schedule(press, after: 0.45) { [weak self, weak press] in
                guard let self, let press else { return }
                self.repeatDelete(press)
            }
        case .space:
            schedule(press, after: 0.4) { [weak self, weak press, weak touch] in
                guard let self, let press, let touch else { return }
                self.startMovingCursor(press, at: touch.location(in: self).x)
            }
        case .enter, .globe:
            break
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let press = presses[touch] else { continue }
            let point = touch.location(in: self)
            if let start = press.cursorX {
                let steps = Int((point.x - start) / 9)
                if steps != 0 {
                    press.cursorX = start + CGFloat(steps) * 9
                    delegate?.keysView(self, didMoveCursorBy: steps)
                }
            } else if press.cap.key == .space {
                // A clear slide along the space bar starts moving right away, without the hold.
                if abs(point.x - press.startX) > 24 { startMovingCursor(press, at: point.x) }
            } else if !press.alternates.isEmpty {
                popup.select(at: convert(point, to: popup))
            } else if press.cap.key.isCharacter, let next = cap(at: point), next !== press.cap, next.key.isCharacter {
                press.cap.isPressed = false
                press.cap = next
                next.isPressed = true
                showPopup(for: press)
                schedule(press, after: 0.4) { [weak self, weak press] in
                    guard let self, let press else { return }
                    self.showAlternates(for: press)
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let press = presses[touch] { finish(touch, press) }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { release(touch) }
    }

    private func finish(_ touch: UITouch, _ press: Press) {
        let picked = press.alternates.isEmpty ? nil : popup.selection
        let wasMovingCursor = press.cursorX != nil
        release(touch)
        switch press.cap.key {
        case .character(let character):
            delegate?.keysView(self, didType: picked ?? (shift == .off ? character : character.uppercased()))
        case .space:
            if wasMovingCursor { delegate?.keysViewDidFinishMovingCursor(self) } else { delegate?.keysViewDidTapSpace(self) }
        case .enter:
            delegate?.keysViewDidTapReturn(self)
        default:
            break
        }
    }

    private func release(_ touch: UITouch) {
        guard let press = presses.removeValue(forKey: touch) else { return }
        press.timer?.invalidate()
        press.cap.isPressed = false
        if press.cap.key.isCharacter { popup.isHidden = true }
        if press.cursorX != nil { setCursorMode(false) }
    }

    func cancelPresses() {
        for touch in Array(presses.keys) { release(touch) }
    }

    private func schedule(_ press: Press, after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        press.timer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { action() }
        }
        // Common modes keep it firing while a finger is down and moving.
        RunLoop.main.add(timer, forMode: .common)
        press.timer = timer
    }

    private func repeatDelete(_ press: Press) {
        press.repeats += 1
        let wholeWord = press.repeats > 20
        delegate?.keysViewDidDelete(self, wholeWord: wholeWord)
        schedule(press, after: wholeWord ? 0.25 : 0.09) { [weak self, weak press] in
            guard let self, let press else { return }
            self.repeatDelete(press)
        }
    }

    private func tapShift() {
        let isDoubleTap = Date().timeIntervalSince(lastShiftTap) < 0.35
        lastShiftTap = Date()
        if isDoubleTap, shift != .locked { shift = .locked } else { shift = shift == .off ? .on : .off }
    }

    /// Hold space, then slide left or right, like the iOS keyboard.
    private func startMovingCursor(_ press: Press, at x: CGFloat) {
        guard press.cursorX == nil else { return }
        press.timer?.invalidate()
        press.cursorX = x
        press.cap.isPressed = false
        setCursorMode(true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func setCursorMode(_ isOn: Bool) {
        for cap in rows.joined() { cap.contentAlpha = isOn ? 0 : 1 }
    }

    // MARK: Popups

    private func showPopup(for press: Press) {
        popup.show([press.cap.title], over: press.cap.frame, in: bounds)
    }

    private func showAlternates(for press: Press) {
        guard case .character(let character) = press.cap.key else { return }
        let options = KeyLayout.alternates(for: shift == .off ? character : character.uppercased())
        guard !options.isEmpty else { return }
        press.alternates = options
        popup.show(options, over: press.cap.frame, in: bounds)
    }
}

/// What the return key says. Keys that finish something, like search, are blue.
struct ReturnKey: Equatable {
    var title: String
    var symbol: String?
    var isAction = false

    static let plain = ReturnKey(title: "return", symbol: "return")
}

/// Colors that follow light and dark mode by themselves, so keys always match the background iOS draws.
enum KeyColors {
    static let key = dynamic(light: .white, dark: UIColor(white: 1, alpha: 0.30))
    static let muted = dynamic(light: UIColor(red: 0.67, green: 0.69, blue: 0.74, alpha: 1), dark: UIColor(white: 1, alpha: 0.13))
    static let content = dynamic(light: .black, dark: .white)
    static let badge = dynamic(light: UIColor(white: 0, alpha: 0.25), dark: UIColor(white: 1, alpha: 0.35))
    static let popup = dynamic(light: .white, dark: UIColor(white: 0.42, alpha: 1))

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}

/// One key.
final class KeyCap: UIView {
    /// From iOS 26, Apple's keys are all one color, have no shadow, and the space bar is blank.
    static var isModern: Bool { if #available(iOS 26, *) { true } else { false } }

    let key: Key
    private let label = UILabel()
    private let icon = UIImageView()
    /// The small "GPT" in the corner of the space bar, where Apple shows the language.
    private let badge = UILabel()
    private var isActive = false
    private var isAction = false

    var isPressed = false { didSet { updateColor() } }
    var contentAlpha: CGFloat = 1 { didSet { [label, icon, badge].forEach { $0.alpha = contentAlpha } } }
    var title: String { label.text ?? "" }

    init(key: Key) {
        self.key = key
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = Self.isModern ? 0 : 0.25
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        icon.contentMode = .center
        addSubview(label)
        addSubview(icon)
        if key == .space {
            badge.text = "GPT"
            badge.font = .systemFont(ofSize: 13, weight: .regular, width: .condensed)
            badge.sizeToFit()
            addSubview(badge)
        }
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func refresh(shift: ShiftState, returnKey: ReturnKey, metrics: KeyMetrics) {
        layer.cornerRadius = metrics.radius
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: metrics.iconSize, weight: .regular)
        var symbol: String?
        var name: String
        switch key {
        case .character(let character):
            name = shift == .off ? character : character.uppercased()
            label.text = name
            label.font = .systemFont(ofSize: metrics.letterSize)
        case .shift:
            symbol = shift == .locked ? "capslock.fill" : (shift == .on ? "shift.fill" : "shift")
            name = "shift"
        case .delete:
            symbol = "delete.left"
            name = "delete"
        case .globe:
            name = "Next keyboard"
        case .space:
            name = "space"
        case .enter:
            name = returnKey.title
            symbol = returnKey.symbol
        case .page(let page):
            name = switch page {
            case .letters: "ABC"
            case .numbers: "123"
            case .symbols: "#+="
            }
        }
        if !key.isCharacter {
            label.text = symbol == nil && key != .globe ? name : nil
            label.font = .systemFont(ofSize: metrics.labelSize)
        }
        if key == .space, Self.isModern { label.text = nil }
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        isActive = key == .shift && shift != .off
        isAction = key == .enter && returnKey.isAction
        accessibilityLabel = name
        isAccessibilityElement = key != .globe
        updateColor()
    }

    private func updateColor() {
        let isPlain = Self.isModern || key.isCharacter || key == .space
        let isSwapped = isPressed && !key.isCharacter
        if isAction {
            backgroundColor = isPressed ? KeyColors.key : .systemBlue
        } else if isActive, !Self.isModern {
            backgroundColor = .white
        } else {
            backgroundColor = isPlain != isSwapped ? KeyColors.key : KeyColors.muted
        }
        let content: UIColor
        if isAction, !isPressed {
            content = .white
        } else {
            content = isActive && !Self.isModern ? .black : KeyColors.content
        }
        label.textColor = content
        icon.tintColor = content
        badge.textColor = KeyColors.badge
    }

    var contentColor: UIColor { label.textColor }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 2, dy: 0)
        icon.frame = bounds
        badge.frame.origin = CGPoint(x: bounds.maxX - badge.bounds.width - 5, y: bounds.maxY - badge.bounds.height - 4)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }
}

/// The bubble above a pressed key, also used to pick accents.
final class KeyPopup: UIView {
    private var labels: [UILabel] = []
    private var selectedIndex = 0
    var selection: String? { labels.indices.contains(selectedIndex) ? labels[selectedIndex].text : nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ options: [String], over key: CGRect, in area: CGRect) {
        labels.forEach { $0.removeFromSuperview() }
        let height: CGFloat = 44
        let cell = options.count == 1 ? key.width + 14 : max(key.width, 34)
        let width = cell * CGFloat(options.count)
        let wantedX = options.count == 1 ? key.midX - width / 2 : key.midX - cell / 2
        let x = max(area.minX + 2, min(wantedX, area.maxX - width - 2))
        frame = CGRect(x: x, y: key.minY - height - 3, width: width, height: height)
        backgroundColor = KeyColors.popup
        labels = options.enumerated().map { index, text in
            let label = UILabel(frame: CGRect(x: cell * CGFloat(index), y: 0, width: cell, height: height).insetBy(dx: 2, dy: 3))
            label.text = text
            label.textAlignment = .center
            label.font = .systemFont(ofSize: options.count == 1 ? 30 : 23)
            label.layer.cornerRadius = 7
            label.clipsToBounds = true
            addSubview(label)
            return label
        }
        isHidden = false
        highlight(0)
    }

    func select(at point: CGPoint) {
        guard !labels.isEmpty else { return }
        let index = Int(point.x / (bounds.width / CGFloat(labels.count)))
        highlight(max(0, min(labels.count - 1, index)))
    }

    private func highlight(_ index: Int) {
        selectedIndex = index
        for (position, label) in labels.enumerated() {
            let isOn = labels.count > 1 && position == index
            label.backgroundColor = isOn ? .systemBlue : .clear
            label.textColor = isOn ? .white : KeyColors.content
        }
    }
}
