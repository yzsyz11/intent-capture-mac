import AppKit

/// 从 app bundle Resources 加载翻译相关图标（打包时由 package-macos.sh 从 Assets/icon 拷入）。
enum TranslationAsset {
    static func image(_ name: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSImage(named: name)
    }
}

/// 覆盖式原位翻译结果窗口：盖在选区上，以高遮盖自适应液态玻璃卡片清晰替换原文，
/// 并在选区外侧独立悬浮一枚 Apple 风格液态玻璃控制胶囊（对照原文 · 引擎徽标 · 复制译文 · 关闭）。
final class TranslationOverlayWindow: NSPanel {
    private static let toolbarHeight: CGFloat = 42
    private static let gap: CGFloat = 12
    private static let minWidth: CGFloat = 310
    private weak var overlayView: TranslationOverlayView?

    init(regionRect: CGRect, background: NSImage?, lines: [OCRLine], isTranslating: Bool = false) {
        let screen = NSScreen.screens.first { $0.frame.intersects(regionRect) } ?? NSScreen.main
        let screenFrame = screen?.frame ?? regionRect

        let toolbar = Self.toolbarHeight
        let gap = Self.gap
        let width = max(regionRect.width, Self.minWidth)

        let placeBelow = regionRect.minY - gap - toolbar >= screenFrame.minY
        let windowHeight = regionRect.height + gap + toolbar
        let windowOriginY = placeBelow ? regionRect.minY - gap - toolbar : regionRect.minY
        let windowFrame = CGRect(x: regionRect.minX, y: windowOriginY, width: width, height: windowHeight)

        let contentRect = CGRect(x: 0,
                                 y: placeBelow ? gap + toolbar : 0,
                                 width: regionRect.width,
                                 height: regionRect.height)
        let toolbarRect = CGRect(x: 0,
                                 y: placeBelow ? 0 : regionRect.height + gap,
                                 width: width,
                                 height: toolbar)

        super.init(contentRect: windowFrame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        level = .screenSaver
        backgroundColor = .clear
        isOpaque = false
        isReleasedWhenClosed = false
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = TranslationOverlayView(frame: CGRect(origin: .zero, size: windowFrame.size),
                                          contentRect: contentRect,
                                          toolbarRect: toolbarRect,
                                          background: background,
                                          lines: lines,
                                          isTranslating: isTranslating)
        view.onClose = { [weak self] in self?.close() }
        contentView = view
        overlayView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func show() {
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    /// 流式刷新：把覆盖层里的行换成最新快照（骨架行 → 逐行译文），不重建窗口。
    func update(lines: [OCRLine], finished: Bool) {
        overlayView?.update(lines: lines, finished: finished)
    }
}

final class TranslationOverlayView: NSView {
    var onClose: (() -> Void)?

    private let contentRect: CGRect
    private let toolbarRect: CGRect
    private let background: NSImage?
    private let isLightBackground: Bool
    private var lines: [OCRLine]
    private var isTranslating: Bool
    private let accent = AppSettings.shared.accentColor
    private var showingOriginal = false
    private weak var compareButton: OverlayToolbarPillButton?

    init(frame: CGRect, contentRect: CGRect, toolbarRect: CGRect, background: NSImage?,
         lines: [OCRLine], isTranslating: Bool) {
        self.contentRect = contentRect
        self.toolbarRect = toolbarRect
        self.background = background
        self.isLightBackground = Self.estimateIsLight(image: background)
        self.lines = lines
        self.isTranslating = isTranslating
        super.init(frame: frame)
        wantsLayer = true
        buildToolbar()

        alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            animator().alphaValue = 1
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    /// 粗采样选区底图平均亮度，决定译文覆层采用浅色或深色高遮盖玻璃底，彻底消除中英重叠。
    private static func estimateIsLight(image: NSImage?) -> Bool {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let w = 8, h = 8
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var totalLuma: Double = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0
            totalLuma += 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        return (totalLuma / Double(w * h)) > 0.60
    }

    // MARK: - Floating Liquid Glass Control Capsule

    private func buildToolbar() {
        let compare = OverlayToolbarPillButton(symbol: "rectangle.split.2x1", title: "对照原文",
                                               accent: accent, style: .subtle)
        compare.target = self
        compare.action = #selector(toggleOriginal)
        compare.toolTip = "对照原文（再按切回译文）"
        compareButton = compare

        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 14)
        ])

        let engineName = AppSettings.shared.translationEngine == .apple ? "Apple 原生" : "DeepSeek"
        let engineLabel = NSTextField(labelWithString: engineName)
        engineLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        engineLabel.textColor = accent.blended(withFraction: 0.25, of: .white) ?? accent
        engineLabel.translatesAutoresizingMaskIntoConstraints = false

        let copy = OverlayToolbarPillButton(symbol: "doc.on.doc", title: "复制译文",
                                            accent: accent, style: .primary)
        copy.target = self
        copy.action = #selector(copyTranslations)
        copy.toolTip = "复制全部译文"

        let close = OverlayToolbarPillButton(symbol: "xmark", title: nil,
                                             accent: accent, style: .iconOnly)
        close.target = self
        close.action = #selector(closeTapped)
        close.toolTip = "关闭（Esc）"

        let stack = NSStackView(views: [compare, divider, engineLabel, copy, close])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 7, bottom: 5, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let capsuleHost = NSView()
        capsuleHost.wantsLayer = true
        capsuleHost.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: capsuleHost.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: capsuleHost.trailingAnchor),
            stack.topAnchor.constraint(equalTo: capsuleHost.topAnchor),
            stack.bottomAnchor.constraint(equalTo: capsuleHost.bottomAnchor)
        ])

        let glass = ControlSurface.wrap(capsuleHost, radius: 19, material: .hudWindow)
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 19
        glass.layer?.borderWidth = 0.85
        glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        glass.layer?.shadowColor = NSColor.black.cgColor
        glass.layer?.shadowOpacity = 0.42
        glass.layer?.shadowRadius = 16
        glass.layer?.shadowOffset = CGSize(width: 0, height: -4)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        NSLayoutConstraint.activate([
            glass.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            glass.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -(toolbarRect.minY + toolbarRect.height / 2)),
            glass.heightAnchor.constraint(equalToConstant: 38)
        ])
    }

    // MARK: - Actions

    @objc private func toggleOriginal() {
        showingOriginal.toggle()
        compareButton?.setActive(showingOriginal, activeTitle: "返回译文", normalTitle: "对照原文")
        needsDisplay = true
    }

    @objc private func copyTranslations() {
        let text = lines.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        onClose?()
        Toast.show("译文已复制", tone: .success)
    }

    @objc private func closeTapped() { onClose?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onClose?() }
        else { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        onClose?()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let framePath = NSBezierPath(roundedRect: contentRect, xRadius: 12, yRadius: 12)
        NSGraphicsContext.saveGraphicsState()
        framePath.addClip()
        background?.draw(in: contentRect)
        NSGraphicsContext.restoreGraphicsState()

        if !showingOriginal {
            let W = contentRect.width
            let H = contentRect.height
            for line in lines {
                let rect = CGRect(x: contentRect.minX + line.box.minX * W,
                                  y: contentRect.minY + line.box.minY * H,
                                  width: line.box.width * W,
                                  height: line.box.height * H).insetBy(dx: -5, dy: -3)
                if !line.text.isEmpty {
                    drawCard(in: rect, text: line.text)
                } else if isTranslating {
                    drawSkeletonCard(in: rect)
                }
            }
        }

        // 选区外框：细腻的液态主题色描边
        let strokeRect = contentRect.insetBy(dx: 0.75, dy: 0.75)
        let border = NSBezierPath(roundedRect: strokeRect, xRadius: 12, yRadius: 12)
        accent.withAlphaComponent(0.75).setStroke()
        border.lineWidth = 1.5
        border.stroke()
    }

    /// 流式刷新入口：主线程调用。
    func update(lines: [OCRLine], finished: Bool) {
        self.lines = lines
        self.isTranslating = !finished
        needsDisplay = true
    }

    /// 骨架行：译文流式生成中占位卡片，配微光渐变感底色与脉冲进度条。
    private func drawSkeletonCard(in rect: CGRect) {
        guard rect.width > 4, rect.height > 4 else { return }
        let radius = min(8, rect.height * 0.32)
        let card = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let fill: NSColor = isLightBackground
            ? NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.92)
            : NSColor(srgbRed: 0.08, green: 0.11, blue: 0.17, alpha: 0.90)
        fill.setFill()
        card.fill()

        let stroke: NSColor = isLightBackground
            ? accent.withAlphaComponent(0.28)
            : NSColor.white.withAlphaComponent(0.14)
        stroke.setStroke()
        card.lineWidth = 0.85
        card.stroke()

        // 内部柔和流式微光条
        let barHeight = max(5, min(rect.height * 0.38, 12))
        let barRect = CGRect(x: rect.minX + 8,
                             y: rect.midY - barHeight / 2,
                             width: max(12, rect.width * 0.62 - 16),
                             height: barHeight)
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: barHeight / 2, yRadius: barHeight / 2)
        if let grad = NSGradient(colors: [
            accent.withAlphaComponent(0.16),
            accent.withAlphaComponent(0.42),
            accent.withAlphaComponent(0.16)
        ]) {
            grad.draw(in: barPath, angle: 0)
        } else {
            accent.withAlphaComponent(0.28).setFill()
            barPath.fill()
        }
    }

    /// 单行译文：93%+ 高遮盖自适应圆角玻璃卡片彻底盖住原文 + 清晰自适应字号排版。
    private func drawCard(in rect: CGRect, text: String) {
        guard rect.width > 4, rect.height > 4 else { return }
        let radius = min(8, rect.height * 0.30)
        let card = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let bg: NSColor = isLightBackground
            ? NSColor(srgbRed: 0.97, green: 0.98, blue: 1.0, alpha: 0.95)
            : NSColor(srgbRed: 0.08, green: 0.11, blue: 0.17, alpha: 0.94)
        bg.setFill()
        card.fill()

        let border: NSColor = isLightBackground
            ? NSColor.black.withAlphaComponent(0.08)
            : NSColor.white.withAlphaComponent(0.13)
        border.setStroke()
        card.lineWidth = 0.75
        card.stroke()

        let inset = rect.insetBy(dx: 6, dy: 1.5)
        let font = Self.fittedFont(for: text, in: inset.size)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let textColor: NSColor = isLightBackground
            ? NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 1)
            : NSColor.white.withAlphaComponent(0.96)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: style
        ]
        let str = NSString(string: text)
        let textSize = str.size(withAttributes: attrs)
        let drawRect = CGRect(x: inset.minX,
                              y: inset.minY + max(0, (inset.height - textSize.height) / 2),
                              width: inset.width,
                              height: min(textSize.height, inset.height))
        str.draw(in: drawRect, withAttributes: attrs)
    }

    private static func fittedFont(for text: String, in size: CGSize) -> NSFont {
        var pt = max(10, min(size.height * 0.78, 32))
        let str = NSString(string: text)
        while pt > 10 {
            let font = NSFont.systemFont(ofSize: pt, weight: .medium)
            let w = str.size(withAttributes: [.font: font]).width
            if w <= size.width { return font }
            pt -= 1
        }
        return NSFont.systemFont(ofSize: 10, weight: .medium)
    }
}

/// 翻译控制胶囊内的液态玻璃子按钮（次要胶囊 / 主题主行动胶囊 / 圆形关闭钮）。
final class OverlayToolbarPillButton: NSButton {
    enum Style { case subtle, primary, iconOnly }

    private let accent: NSColor
    private let styleKind: Style
    private let iconView = NSImageView()
    private let labelView = NSTextField(labelWithString: "")
    private var active = false
    private var hovering = false

    init(symbol: String, title: String?, accent: NSColor, style: Style) {
        self.accent = accent
        self.styleKind = style
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        self.title = ""
        wantsLayer = true

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        iconView.contentTintColor = .white
        iconView.translatesAutoresizingMaskIntoConstraints = false

        if let title {
            labelView.stringValue = title
            labelView.font = .systemFont(ofSize: 12, weight: .medium)
            labelView.textColor = .white
            labelView.translatesAutoresizingMaskIntoConstraints = false
            let stack = NSStackView(views: [iconView, labelView])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 5
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: 28),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        } else {
            addSubview(iconView)
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: 26),
                heightAnchor.constraint(equalToConstant: 26),
                iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
                iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) != nil ? self : nil
    }

    func setActive(_ on: Bool, activeTitle: String, normalTitle: String) {
        active = on
        labelView.stringValue = on ? activeTitle : normalTitle
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r)
        switch styleKind {
        case .primary:
            let tint = Design.Color.actionTint
            (hovering ? tint.blended(withFraction: 0.12, of: .white) ?? tint : tint).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.32).setStroke()
            path.lineWidth = 0.75
            path.stroke()
        case .subtle:
            if active {
                accent.withAlphaComponent(0.35).setFill()
                path.fill()
                accent.withAlphaComponent(0.85).setStroke()
                path.lineWidth = 0.85
                path.stroke()
            } else if hovering {
                NSColor.white.withAlphaComponent(0.14).setFill()
                path.fill()
            }
        case .iconOnly:
            NSColor.white.withAlphaComponent(hovering ? 0.22 : 0.11).setFill()
            path.fill()
        }
    }
}
