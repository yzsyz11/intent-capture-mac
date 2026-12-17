import AppKit

/// Liquid Glass 风格可复用原生组件库。
/// 全部基于 Auto Layout + 外观感知动态色彩，兼顾 macOS 26 原生 NSGlassEffectView 与 macOS 13–15 高保真磨砂退化。

/// 分组小标题（系统设置卡片外侧小字）。
final class GroupHeader: NSTextField {
    init(_ text: String) {
        super.init(frame: .zero)
        stringValue = text
        font = Design.Font.groupHeader
        textColor = Design.Color.textSecondary
        isEditable = false
        isBordered = false
        drawsBackground = false
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// 圆角玻璃图标徽章：放 SF Symbol 或图片，带 1px 内高光描边。
final class IconTile: NSView {
    private let baseFill: NSColor?
    private let tintColor: NSColor
    private let iconView = NSImageView()
    private let rimLayer = CALayer()

    init(symbol: String, tint: NSColor = Design.Color.textSecondary,
         fill: NSColor? = nil, size: CGFloat = 30, pointSize: CGFloat = 15) {
        self.baseFill = fill
        self.tintColor = tint
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.tile
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        rimLayer.borderWidth = 0.75
        rimLayer.cornerRadius = Design.Radius.tile
        layer?.addSublayer(rimLayer)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        iconView.contentTintColor = tint
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        rimLayer.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        let dark = Design.Color.isDark(effectiveAppearance)
        let fill = baseFill ?? Design.Color.subtleFill(dark: dark)
        layer?.backgroundColor = fill.cgColor
        rimLayer.borderColor = (baseFill != nil
            ? NSColor.white.withAlphaComponent(dark ? 0.24 : 0.45)
            : Design.Color.glassCardBorder(dark: dark)).cgColor
    }
}

/// 液态玻璃分组卡片：自适应浅/深磨砂底 + 连续平滑圆角极细描边 + 柔和投影。
class SurfaceCard: NSView {
    private let cornerRadiusValue: CGFloat

    init(frame frameRect: NSRect = .zero, radius: CGFloat = Design.Radius.card) {
        self.cornerRadiusValue = radius
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.borderWidth = 0.75
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        refreshSurface()
    }

    convenience init() {
        self.init(frame: .zero, radius: Design.Radius.card)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }

    func refreshSurface() {
        let dark = Design.Color.isDark(effectiveAppearance)
        layer?.backgroundColor = Design.Color.glassCardFill(dark: dark).cgColor
        layer?.borderColor = Design.Color.glassCardBorder(dark: dark).cgColor
        layer?.shadowOpacity = dark ? 0.22 : 0.05
    }
}

/// 语义状态液态胶囊徽章（如「默认」「● 已存钥匙串」「✓ 已授权」）。
final class StatusPillBadge: NSView {
    private let label = NSTextField(labelWithString: "")
    private var tintColor: NSColor

    init(text: String, tint: NSColor, fontSize: CGFloat = 11) {
        self.tintColor = tint
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = text
        label.font = .systemFont(ofSize: fontSize, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3)
        ])
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyStyle()
    }

    func update(text: String, tint: NSColor) {
        label.stringValue = text
        tintColor = tint
        applyStyle()
    }

    private func applyStyle() {
        let dark = Design.Color.isDark(effectiveAppearance)
        layer?.backgroundColor = tintColor.withAlphaComponent(dark ? 0.18 : 0.12).cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = tintColor.withAlphaComponent(dark ? 0.34 : 0.24).cgColor
        label.textColor = tintColor
    }
}

/// 卡片内极细分隔线（外观自适应）。
final class GlassHairline: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        refreshColor()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColor()
    }

    private func refreshColor() {
        let dark = Design.Color.isDark(effectiveAppearance)
        layer?.backgroundColor = Design.Color.hairline(dark: dark).cgColor
    }
}

final class SettingsCard: SurfaceCard {
    private let stack = NSStackView()

    override init(frame frameRect: NSRect, radius: CGFloat = Design.Radius.card) {
        super.init(frame: frameRect, radius: radius)
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 追加一行。非首行时自动在上方插入内缩极细分隔线。
    func addRow(_ row: NSView) {
        if !stack.arrangedSubviews.isEmpty {
            let lineWrap = NSView()
            lineWrap.translatesAutoresizingMaskIntoConstraints = false
            let line = GlassHairline()
            lineWrap.addSubview(line)
            stack.addArrangedSubview(lineWrap)
            NSLayoutConstraint.activate([
                lineWrap.widthAnchor.constraint(equalTo: stack.widthAnchor),
                lineWrap.heightAnchor.constraint(equalToConstant: 1),
                line.leadingAnchor.constraint(equalTo: lineWrap.leadingAnchor, constant: 14),
                line.trailingAnchor.constraint(equalTo: lineWrap.trailingAnchor, constant: -14),
                line.centerYAnchor.constraint(equalTo: lineWrap.centerYAnchor),
                line.heightAnchor.constraint(equalToConstant: 0.75)
            ])
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}

/// 一行「左说明 + 右控件」，两端对齐，含 Apple HIG 标准内边距。
enum SettingRow {
    static func make(title: String, control: NSView,
                     leading: NSView? = nil, subtitle: String? = nil,
                     badge: NSView? = nil) -> NSView {
        if let toggle = control as? NSSwitch { toggle.setAccessibilityLabel(title) }
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = label(title, font: Design.Font.rowTitle, color: Design.Color.textPrimary)
        let titleLine: NSView
        if let badge {
            let pair = NSStackView(views: [titleLabel, badge])
            pair.orientation = .horizontal
            pair.alignment = .centerY
            pair.spacing = 8
            titleLine = pair
        } else {
            titleLine = titleLabel
        }

        let textStack = NSStackView(views: [titleLine])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        if let subtitle {
            textStack.addArrangedSubview(label(subtitle, font: Design.Font.secondary, color: Design.Color.textSecondary))
        }
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let h = NSStackView()
        h.orientation = .horizontal
        h.alignment = .centerY
        h.spacing = 12
        h.translatesAutoresizingMaskIntoConstraints = false
        if let leading { h.addArrangedSubview(leading) }
        h.addArrangedSubview(textStack)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        h.addArrangedSubview(spacer)
        control.translatesAutoresizingMaskIntoConstraints = false
        h.addArrangedSubview(control)

        row.addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 15),
            h.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -15),
            h.topAnchor.constraint(equalTo: row.topAnchor, constant: 11),
            h.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -11),
            spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 8)
        ])
        return row
    }

    static func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.textColor = color
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }
}

/// 液态玻璃容器封装：macOS 26+ 使用原生 NSGlassEffectView，旧版自动回退至带高光描边的 NSVisualEffectView。
enum ControlSurface {
    static func wrap(_ content: NSView, radius: CGFloat,
                     material: NSVisualEffectView.Material) -> NSView {
        let frame = content.frame
        content.frame.origin = .zero
        content.autoresizingMask = [.width, .height]
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.cornerRadius = radius
            glass.contentView = content
            return glass
        }
        #endif
        let blur = NSVisualEffectView(frame: frame)
        blur.material = material
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = radius
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 0.75
        let dark = Design.Color.isDark()
        blur.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.16)
                                        : NSColor.white.withAlphaComponent(0.75)).cgColor
        blur.addSubview(content)
        return blur
    }

    /// 窗口底层柔和半透明毛玻璃背景，让主窗/引导窗具备 macOS Tahoe 轻透景深。
    static func makeWindowBackdrop(frame: NSRect, material: NSVisualEffectView.Material = .windowBackground) -> NSVisualEffectView {
        let v = NSVisualEffectView(frame: frame)
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.autoresizingMask = [.width, .height]
        return v
    }
}

/// 液态玻璃胶囊按钮：解决系统 `.glass` 按钮在非激活窗口/暗色模式下底色消失导致文字难辨的问题，
/// 始终呈现 Apple 旗舰级液态渐变、顶部 1px 折射高光与丝滑悬停反馈。
final class LiquidPillButton: NSButton {
    enum Variant { case primary, secondary }

    private let variant: Variant
    private var trailingSymbolName: String?
    private var hovering = false

    init(title: String, trailingSymbol: String? = nil, variant: Variant = .primary,
         target: AnyObject? = nil, action: Selector? = nil) {
        self.variant = variant
        self.trailingSymbolName = trailingSymbol
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        font = .systemFont(ofSize: variant == .primary ? 12.5 : 12, weight: variant == .primary ? .semibold : .medium)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let fontUsed = font ?? .systemFont(ofSize: 12.5, weight: .semibold)
        let textW = (title as NSString).size(withAttributes: [.font: fontUsed]).width
        let iconW: CGFloat = trailingSymbolName != nil ? 16 : 0
        let padX: CGFloat = variant == .primary ? 26 : 20
        let h: CGFloat = variant == .primary ? 30 : 26
        return NSSize(width: ceil(textW + iconW + padX), height: h)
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
        let dark = Design.Color.isDark(effectiveAppearance)
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let r = rect.height / 2
        let path = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)

        switch variant {
        case .primary:
            if isEnabled {
                let top = Design.Color.accent.blended(withFraction: hovering ? 0.14 : 0.04, of: .white) ?? Design.Color.accent
                let bot = Design.Color.actionTint.blended(withFraction: isHighlighted ? 0.14 : 0.0, of: .black) ?? Design.Color.actionTint
                if let grad = NSGradient(starting: top, ending: bot) {
                    grad.draw(in: path, angle: 90)
                } else {
                    bot.setFill(); path.fill()
                }
                NSColor.white.withAlphaComponent(dark ? 0.34 : 0.45).setStroke()
                path.lineWidth = 0.75
                path.stroke()
            } else {
                Design.Color.subtleFill(dark: dark).setFill()
                path.fill()
                Design.Color.glassCardBorder(dark: dark).setStroke()
                path.lineWidth = 0.75
                path.stroke()
            }
        case .secondary:
            let fill: NSColor = dark
                ? NSColor.white.withAlphaComponent(isHighlighted ? 0.20 : (hovering ? 0.15 : 0.095))
                : NSColor.black.withAlphaComponent(isHighlighted ? 0.12 : (hovering ? 0.085 : 0.05))
            fill.setFill()
            path.fill()
            Design.Color.glassCardBorder(dark: dark).setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }

        let textColor: NSColor
        if variant == .primary {
            textColor = isEnabled ? .white : Design.Color.textTertiary
        } else {
            textColor = isEnabled ? Design.Color.textPrimary : Design.Color.textTertiary
        }
        let fontUsed = font ?? .systemFont(ofSize: 12.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: fontUsed, .foregroundColor: textColor]
        let nsTitle = title as NSString
        let textSize = nsTitle.size(withAttributes: attrs)

        let iconSide: CGFloat = 12
        let gap: CGFloat = trailingSymbolName != nil ? 5 : 0
        let totalW = textSize.width + (trailingSymbolName != nil ? gap + iconSide : 0)
        let startX = bounds.midX - totalW / 2
        let textY = bounds.midY - textSize.height / 2 - 0.5
        nsTitle.draw(at: CGPoint(x: startX, y: textY), withAttributes: attrs)

        if let symbolName = trailingSymbolName,
           let baseImg = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)) {
            let tinted = NSImage(size: baseImg.size)
            tinted.lockFocus()
            textColor.set()
            let rImg = NSRect(origin: .zero, size: baseImg.size)
            baseImg.draw(in: rImg)
            rImg.fill(using: .sourceAtop)
            tinted.unlockFocus()
            let iconRect = CGRect(x: startX + textSize.width + gap,
                                  y: bounds.midY - baseImg.size.height / 2,
                                  width: baseImg.size.width,
                                  height: baseImg.size.height)
            tinted.draw(in: iconRect)
        }
    }
}

extension NSButton {
    func applyActionStyle() {
        bezelStyle = .rounded
        #if compiler(>=6.2)
        if #available(macOS 26, *) { bezelStyle = .glass }
        #endif
        bezelColor = Design.Color.actionTint
    }

    func applyGlassSecondaryStyle() {
        bezelStyle = .rounded
    }
}
