import UIKit

@objc(KeyboardViewController)
final class KeyboardViewController: UIInputViewController {
    private var controller: SynthBoardController!
    private var heightConstraint: NSLayoutConstraint?
    private var lastLayoutKey = ""
    private var accessHint: UIView?

    override func viewDidLoad() {
        super.viewDidLoad()

        let palette = BoardPalette.day
        view.backgroundColor = palette.tray

        let defaults = UserDefaults.standard
        let soundOn: Bool
        if defaults.object(forKey: SynthBoardController.soundDefaultsKey) != nil {
            soundOn = defaults.bool(forKey: SynthBoardController.soundDefaultsKey)
        } else {
            soundOn = true
        }

        controller = SynthBoardController(palette: palette, soundOn: soundOn)
        controller.onInsert = { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }
        controller.onDelete = { [weak self] in
            self?.textDocumentProxy.deleteBackward()
        }
        controller.onNextKeyboard = { [weak self] in
            self?.advanceToNextInputMode()
        }

        let board = controller.board
        board.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(board)

        let height = view.heightAnchor.constraint(equalToConstant: 330)
        height.priority = .required
        heightConstraint = height

        let aspect = board.heightAnchor.constraint(
            equalTo: board.widthAnchor,
            multiplier: KeyboardLayout.boardHeight / KeyboardLayout.boardWidth
        )
        aspect.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            board.topAnchor.constraint(equalTo: view.topAnchor),
            board.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            board.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            board.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            aspect,
            height
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateAccessHint()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeightIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        controller?.suspend()
    }

    private func updateAccessHint() {
        // iOS blocks speaker output from a keyboard extension without Full Access.
        if hasFullAccess {
            accessHint?.removeFromSuperview()
            accessHint = nil
            return
        }
        guard accessHint == nil else { return }
        let pill = HintPill(text: "Turn on Allow Full Access in Settings for sound")
        pill.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pill)
        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            pill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pill.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 8),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -8)
        ])
        accessHint = pill
    }

    private func updateHeightIfNeeded() {
        let width = view.bounds.width
        guard width > 0, let heightConstraint else { return }

        let screenSize = view.window?.windowScene?.screen.bounds.size ?? UIScreen.main.bounds.size
        let isLandscape = screenSize.width > screenSize.height
        let safeBottom = view.safeAreaInsets.bottom

        let contentHeight: CGFloat
        if isLandscape {
            contentHeight = min(300, max(220, screenSize.height * 0.66))
        } else {
            let ideal = width * KeyboardLayout.boardHeight / KeyboardLayout.boardWidth
            contentHeight = min(420, max(250, ideal))
        }
        let total = contentHeight + safeBottom

        let key = "\(Int(width.rounded()))-\(Int(safeBottom.rounded()))-\(isLandscape ? 1 : 0)"
        guard key != lastLayoutKey else { return }
        lastLayoutKey = key
        heightConstraint.constant = total
    }
}

/// Small dark pill shown over the board until Full Access is turned on.
private final class HintPill: UIView {
    init(text: String) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = UIColor(white: 0.09, alpha: 0.82)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous

        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
