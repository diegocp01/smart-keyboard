import UIKit

/// The row above the keys: Proofread, Rewrite and the mic, or what is happening right now.
final class ToolbarView: UIView {
    enum State: Equatable {
        case idle
        case busy(String)
        case recording(seconds: Int)
        case message(String, canUndo: Bool)
    }

    var onProofread: (() -> Void)?
    var onRewrite: (() -> Void)?
    var onMic: (() -> Void)?
    var onFinishRecording: (() -> Void)?
    var onCancel: (() -> Void)?
    var onUndo: (() -> Void)?

    var state = State.idle { didSet { if state != oldValue { refresh() } } }

    private let stack = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()
    private let level = UIProgressView(progressViewStyle: .default)
    private lazy var proofread = button("Proofread", "text.badge.checkmark") { [weak self] in self?.onProofread?() }
    private lazy var rewrite = button("Rewrite", "wand.and.stars") { [weak self] in self?.onRewrite?() }
    private lazy var mic = button(nil, "mic.fill", label: "Voice to text") { [weak self] in self?.onMic?() }
    private lazy var finish = button("Done", "checkmark", tint: .systemRed) { [weak self] in self?.onFinishRecording?() }
    private lazy var cancel = button(nil, "xmark", label: "Cancel") { [weak self] in self?.onCancel?() }
    private lazy var undo = button("Undo", "arrow.uturn.backward") { [weak self] in self?.onUndo?() }
    private let spacer = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 1, alpha: 0.005)
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        label.numberOfLines = 2
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        level.progressTintColor = .systemRed
        level.widthAnchor.constraint(equalToConstant: 56).isActive = true
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    /// Loudness of the mic, from 0 to 1.
    func setLevel(_ rms: Float) { level.progress = min(1, rms * 6) }

    private func refresh() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        spinner.stopAnimating()
        let views: [UIView]
        switch state {
        case .idle:
            views = [proofread, rewrite, spacer, mic]
        case .busy(let title):
            label.text = title
            spinner.startAnimating()
            views = [spinner, label, cancel]
        case .recording(let seconds):
            label.text = String(format: "Listening %d:%02d", seconds / 60, seconds % 60) + "\n\(Settings.speechModelLabel)"
            views = [cancel, level, label, finish]
        case .message(let text, let canUndo):
            label.text = text
            views = canUndo ? [label, undo, mic] : [label, cancel]
        }
        views.forEach(stack.addArrangedSubview)
    }

    private func button(
        _ title: String?, _ symbol: String, label: String? = nil, tint: UIColor? = nil, action: @escaping () -> Void
    ) -> UIButton {
        var style: UIButton.Configuration = tint == nil ? .gray() : .filled()
        style.title = title
        style.image = UIImage(systemName: symbol)
        style.imagePadding = 5
        style.preferredSymbolConfigurationForImage = .init(pointSize: 14, weight: .medium)
        style.contentInsets = .init(top: 7, leading: 12, bottom: 7, trailing: 12)
        style.cornerStyle = .capsule
        style.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: 15, weight: .medium)
            return attributes
        }
        if let tint { style.baseBackgroundColor = tint } else { style.baseForegroundColor = .label }
        let button = UIButton(configuration: style, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label ?? title
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }
}
