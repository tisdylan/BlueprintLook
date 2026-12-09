import AppKit

final class ModelCanvas: NSView {
    var painter: VoxelPainter?
    var storedImage: CGImage?
    var cameraChanged: ((Int?) -> Void)?
    private var camera = Camera.perspective
    private var framing: ModelFraming?
    private var dragStart: NSPoint?
    private var previous: NSPoint?

    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func setCamera(_ preset: Int) {
        camera = [Camera.perspective, .front, .top][preset]
        framing = painter?.framing(for: camera)
        cameraChanged?(preset)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if let painter {
            painter.draw(in: ctx, rect: bounds, camera: camera, framing: framing, dark: dark)
            return
        }
        VoxelPainter.background(in: ctx, rect: bounds, dark: dark)
        if let image = storedImage {
            let factor = min(bounds.width / Double(image.width), bounds.height / Double(image.height)) * 0.80
            let w = Double(image.width) * factor, h = Double(image.height) * factor
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h))
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if painter != nil { addCursorRect(bounds, cursor: .openHand) }
    }

    override func mouseDown(with event: NSEvent) {
        guard painter != nil else { return }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { setCamera(0); return }
        let point = convert(event.locationInWindow, from: nil)
        previous = point
        dragStart = point
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous, let dragStart, painter != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - dragStart.x, point.y - dragStart.y) > 2 else { return }
        camera.yaw -= (point.x - previous.x) * 0.012
        camera.pitch = min(.pi / 2, max(-.pi / 2, camera.pitch - (point.y - previous.y) * 0.012))
        self.previous = point
        cameraChanged?(nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        previous = nil
        dragStart = nil
        if painter != nil { NSCursor.openHand.set() }
    }

    private func zoom(_ factor: Double) {
        camera.zoom = min(6, max(0.3, camera.zoom * factor))
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard painter != nil else { super.scrollWheel(with: event); return }
        let delta = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.015 : 0.12)
        zoom(Darwin.exp(min(1, max(-1, delta))))
    }

    override func magnify(with event: NSEvent) {
        if painter != nil { zoom(1 + event.magnification) }
    }

    override func keyDown(with event: NSEvent) {
        guard painter != nil else { super.keyDown(with: event); return }
        switch event.charactersIgnoringModifiers {
        case "+", "=": zoom(1.2)
        case "-": zoom(1 / 1.2)
        case "0": setCamera(0)
        default: super.keyDown(with: event)
        }
    }
}

class BlueprintViewController: NSViewController {
    private let canvas = ModelCanvas()
    private let stats = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private lazy var angles = NSSegmentedControl(labels: ["3D", "Front", "Top"],
                                                  trackingMode: .selectOne, target: self, action: #selector(changeAngle))

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 520))
        view = root
        preferredContentSize = root.frame.size
        let divider = NSBox()
        divider.boxType = .separator
        for v in [canvas, stats, angles, divider, message] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        stats.font = .systemFont(ofSize: NSFont.systemFontSize)
        stats.lineBreakMode = .byTruncatingTail
        stats.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        message.alignment = .center
        message.maximumNumberOfLines = 4
        message.isHidden = true
        angles.segmentStyle = .rounded
        angles.selectedSegment = 0
        angles.setAccessibilityLabel("Viewing angle")
        angles.toolTip = "Choose a view to fit the model in the window."
        canvas.cameraChanged = { [weak self] preset in self?.angles.selectedSegment = preset ?? -1 }
        canvas.setAccessibilityElement(true)
        canvas.setAccessibilityRole(.image)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: root.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: divider.topAnchor),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -46),
            stats.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 15),
            stats.trailingAnchor.constraint(lessThanOrEqualTo: angles.leadingAnchor, constant: -10),
            stats.centerYAnchor.constraint(equalTo: angles.centerYAnchor),
            angles.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            angles.centerYAnchor.constraint(equalTo: root.bottomAnchor, constant: -23),
            message.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: canvas.widthAnchor, multiplier: 0.85)
        ])
    }

    @objc private func changeAngle() {
        if angles.selectedSegment >= 0 { canvas.setCamera(angles.selectedSegment) }
    }

    func show(_ blueprint: Blueprint) {
        _ = view
        canvas.painter = blueprint.scene.map(VoxelPainter.init)
        canvas.storedImage = blueprint.storedImage
        canvas.setCamera(0)
        let isInteractive = blueprint.scene?.blocks.isEmpty == false
        angles.isHidden = !isInteractive
        let count = blueprint.count.formatted(.number.locale(Locale(identifier: "en_US")))
        let blockCount = "\(count) \(blueprint.count == 1 ? "block" : "blocks")"
        var parts = [blueprint.format, blueprint.dimensions, blockCount].compactMap { $0 }
        if let step = blueprint.scene?.stride, step > 1 { parts.append("\(step)× simplified") }
        if blueprint.storedImage != nil { parts.append("Embedded thumbnail") }
        stats.stringValue = parts.joined(separator: "   ·   ")
        stats.toolTip = blueprint.notice ?? "Dimensions are shown in X × Y × Z order. Each occupied block position is counted once."
        let gestures = "Drag to rotate at the current zoom. Scroll or pinch to zoom. Double-click to reset."
        canvas.toolTip = isInteractive ? gestures : blueprint.notice
        canvas.setAccessibilityLabel(blueprint.title + " — " + stats.stringValue)
        canvas.setAccessibilityHelp(isInteractive ? gestures : blueprint.notice)
        message.isHidden = blueprint.count != 0 || blueprint.storedImage != nil
        message.stringValue = "No visible blocks"
        canvas.window?.invalidateCursorRects(for: canvas)
    }

    func showStatus(_ text: String) {
        _ = view
        canvas.painter = nil
        canvas.storedImage = nil
        canvas.needsDisplay = true
        angles.isHidden = true
        stats.stringValue = ""
        message.stringValue = text
        message.isHidden = false
        canvas.setAccessibilityLabel(text)
    }
}
