import AppKit

/// 权限引导向导：首次启动或装了新版且有权限未生效时弹出。
/// 采用 Apple Liquid Glass 欢迎窗规范：柔透玻璃背景 + 顶部微光 App 图标 + 双段进度条 + 语义权限卡片。
final class OnboardingWindow: NSWindow {
    private let content: OnboardingContentView
    var onDismiss: (() -> Void)?

    init(onGranted: @escaping (PermissionKind) -> Void) {
        content = OnboardingContentView(onGranted: onGranted)
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 420, height: 544),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "iCap"
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        contentView = content
        content.onFinish = { [weak self] in self?.close() }
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        content.startWatching()
        center()
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    override func close() {
        content.stopWatching()
        onDismiss?()
        super.close()
    }
}

// MARK: - 内容视图

final class OnboardingContentView: NSView {
    var onFinish: (() -> Void)?
    private let onGranted: (PermissionKind) -> Void

    private let progressLabel = NSTextField(labelWithString: "")
    private let segments: [NSView] = [NSView(), NSView()]
    private let rows: [PermissionRowView]
    private let finishButton = LiquidPillButton(title: "完成并开始使用", variant: .primary)
    private var watcher: PermissionWatcher?

    private var revealed: Set<PermissionKind> = []
    private var initialized = false

    override var isFlipped: Bool { true }

    init(onGranted: @escaping (PermissionKind) -> Void) {
        self.onGranted = onGranted
        rows = [
            PermissionRowView(kind: .accessibility, symbol: "computermouse", subtitle: "中键短按 · 长按环形菜单"),
            PermissionRowView(kind: .screenRecording, symbol: "camera.viewfinder", subtitle: "截图 · 取色 · OCR · 区域翻译")
        ]
        super.init(frame: CGRect(x: 0, y: 0, width: 420, height: 544))
        wantsLayer = true
        build()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        let inset: CGFloat = 30
        addSubview(ControlSurface.makeWindowBackdrop(frame: bounds, material: .windowBackground))

        // 顶部带柔和环境光晕的 App 图标
        let iconGlow = NSView()
        iconGlow.wantsLayer = true
        iconGlow.layer?.cornerRadius = 18
        iconGlow.layer?.shadowColor = Design.Color.accent.cgColor
        iconGlow.layer?.shadowOpacity = 0.35
        iconGlow.layer?.shadowRadius = 18
        iconGlow.layer?.shadowOffset = CGSize(width: 0, height: -6)
        iconGlow.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 18
        icon.layer?.masksToBounds = true
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconGlow.addSubview(icon)

        let title = NSTextField(labelWithString: "开启完整功能")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        title.textColor = Design.Color.textPrimary
        title.alignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false

        let subtitle = NSTextField(labelWithString: "授予两项系统权限，随时中键唤起环形菜单")
        subtitle.font = .systemFont(ofSize: 12.5, weight: .regular)
        subtitle.textColor = Design.Color.textSecondary
        subtitle.alignment = .center
        subtitle.translatesAutoresizingMaskIntoConstraints = false

        // 进度条标题与双段液态胶囊
        let progressCaption = NSTextField(labelWithString: "配置进度")
        progressCaption.font = .systemFont(ofSize: 12, weight: .medium)
        progressCaption.textColor = Design.Color.textSecondary
        progressCaption.translatesAutoresizingMaskIntoConstraints = false

        progressLabel.font = .systemFont(ofSize: 12.5)
        progressLabel.alignment = .right
        progressLabel.translatesAutoresizingMaskIntoConstraints = false

        let segStack = NSStackView(views: segments)
        segStack.orientation = .horizontal
        segStack.distribution = .fillEqually
        segStack.spacing = 8
        segStack.translatesAutoresizingMaskIntoConstraints = false
        for s in segments {
            s.wantsLayer = true
            s.layer?.cornerRadius = 3.5
            s.heightAnchor.constraint(equalToConstant: 7).isActive = true
        }

        // 液态玻璃权限卡片
        let card = SurfaceCard()
        let separator = GlassHairline()
        for r in rows {
            r.translatesAutoresizingMaskIntoConstraints = false
            r.onAction = { [weak self] kind in self?.initiate(kind) }
            card.addSubview(r)
        }
        card.addSubview(separator)

        let hint = NSTextField(wrappingLabelWithString: "授权后将自动检测进度；屏幕录制完成后向导会自动重启生效。")
        hint.font = .systemFont(ofSize: 11.5)
        hint.textColor = Design.Color.textSecondary
        hint.alignment = .center
        hint.translatesAutoresizingMaskIntoConstraints = false

        finishButton.font = .systemFont(ofSize: 13.5, weight: .semibold)
        finishButton.target = self
        finishButton.action = #selector(finishTapped)

        let later = LinkButton(title: "稍后再说")
        later.target = self
        later.action = #selector(finishTapped)
        later.translatesAutoresizingMaskIntoConstraints = false

        [iconGlow, title, subtitle, progressCaption, progressLabel, segStack, card, hint, finishButton, later].forEach(addSubview)

        NSLayoutConstraint.activate([
            iconGlow.topAnchor.constraint(equalTo: topAnchor, constant: 34),
            iconGlow.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconGlow.widthAnchor.constraint(equalToConstant: 74),
            iconGlow.heightAnchor.constraint(equalToConstant: 74),
            icon.leadingAnchor.constraint(equalTo: iconGlow.leadingAnchor),
            icon.trailingAnchor.constraint(equalTo: iconGlow.trailingAnchor),
            icon.topAnchor.constraint(equalTo: iconGlow.topAnchor),
            icon.bottomAnchor.constraint(equalTo: iconGlow.bottomAnchor),

            title.topAnchor.constraint(equalTo: iconGlow.bottomAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),

            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 5),
            subtitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            subtitle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),

            progressCaption.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 24),
            progressCaption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 2),
            progressLabel.centerYAnchor.constraint(equalTo: progressCaption.centerYAnchor),
            progressLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(inset + 2)),

            segStack.topAnchor.constraint(equalTo: progressCaption.bottomAnchor, constant: 9),
            segStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            segStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),

            card.topAnchor.constraint(equalTo: segStack.bottomAnchor, constant: 20),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),

            rows[0].topAnchor.constraint(equalTo: card.topAnchor),
            rows[0].leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rows[0].trailingAnchor.constraint(equalTo: card.trailingAnchor),
            separator.topAnchor.constraint(equalTo: rows[0].bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 70),
            separator.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            separator.heightAnchor.constraint(equalToConstant: 0.75),
            rows[1].topAnchor.constraint(equalTo: separator.bottomAnchor),
            rows[1].leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rows[1].trailingAnchor.constraint(equalTo: card.trailingAnchor),
            rows[1].bottomAnchor.constraint(equalTo: card.bottomAnchor),

            hint.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 14),
            hint.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset + 4),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(inset + 4)),

            finishButton.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 20),
            finishButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            finishButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            finishButton.heightAnchor.constraint(equalToConstant: 38),

            later.topAnchor.constraint(equalTo: finishButton.bottomAnchor, constant: 12),
            later.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }

    private func initiate(_ kind: PermissionKind) {
        let state = PermissionEvaluator.state(of: kind)
        guard state != .granted else { return }
        Toast.show("请在系统设置中允许\(kind.displayName)，向导会等待并自动打勾。", tone: .warning)
        PermissionHealer.heal(kind, state: state)
        rows.first { $0.kind == kind }?.showPending()
    }

    // MARK: 轮询与刷新

    func startWatching() {
        watcher = PermissionWatcher { [weak self] _ in self?.refresh() }
        watcher?.start()
    }

    func stopWatching() {
        watcher?.stop()
        watcher = nil
    }

    private func refresh() {
        for row in rows {
            let state = PermissionEvaluator.state(of: row.kind)
            if state == .granted {
                if revealed.contains(row.kind) { continue }
                revealed.insert(row.kind)
                if initialized {
                    row.revealGranted()
                    onGranted(row.kind)
                } else {
                    row.update(state: .granted)
                }
            } else {
                revealed.remove(row.kind)
                row.update(state: state)
            }
        }
        initialized = true
        updateProgress()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateProgress()
    }

    private func updateProgress() {
        let grantedCount = revealed.count
        let total = rows.count
        let dark = Design.Color.isDark(effectiveAppearance)

        let attr = NSMutableAttributedString(
            string: "已完成 ",
            attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Design.Color.textSecondary]
        )
        attr.append(NSAttributedString(
            string: "\(grantedCount)",
            attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: Design.Color.accent]
        ))
        attr.append(NSAttributedString(
            string: " / \(total)",
            attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: Design.Color.textSecondary]
        ))
        progressLabel.attributedStringValue = attr

        for (i, seg) in segments.enumerated() {
            let filled = i < grantedCount
            seg.layer?.backgroundColor = (filled ? Design.Color.accent : Design.Color.subtleFill(dark: dark)).cgColor
        }

        let allGranted = grantedCount == total
        finishButton.isEnabled = allGranted
        finishButton.keyEquivalent = allGranted ? "\r" : ""
    }

    @objc private func finishTapped() {
        onFinish?()
    }
}

// MARK: - 权限行

final class PermissionRowView: NSView {
    let kind: PermissionKind
    var onAction: ((PermissionKind) -> Void)?

    private let tile = NSView()
    private let iconView = NSImageView()
    private let trailingContainer = NSView()
    private let grantedBadge = StatusPillBadge(text: "✓ 已授权", tint: .systemGreen, fontSize: 11.5)
    private let actionButton = LiquidPillButton(title: "前往授权", variant: .primary)
    private let spinner = NSProgressIndicator()
    private let pendingLabel = NSTextField(labelWithString: "等待授权")
    private lazy var pendingStack = NSStackView(views: [pendingLabel, spinner])

    private enum Trailing { case button, pending, check }
    private var isPending = false

    override var isFlipped: Bool { true }

    init(kind: PermissionKind, symbol: String, subtitle: String) {
        self.kind = kind
        super.init(frame: .zero)

        tile.wantsLayer = true
        tile.layer?.cornerRadius = 12
        tile.layer?.borderWidth = 0.75
        tile.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(iconView)

        let titleLabel = NSTextField(labelWithString: kind.displayName)
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = Design.Color.textPrimary
        let subLabel = NSTextField(labelWithString: subtitle)
        subLabel.font = .systemFont(ofSize: 11.5)
        subLabel.textColor = Design.Color.textSecondary
        let textStack = NSStackView(views: [titleLabel, subLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        grantedBadge.wantsLayer = true
        actionButton.font = .systemFont(ofSize: 12, weight: .semibold)
        actionButton.target = self
        actionButton.action = #selector(actionTapped)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        pendingLabel.font = .systemFont(ofSize: 11.5)
        pendingLabel.textColor = Design.Color.textSecondary
        pendingStack.orientation = .horizontal
        pendingStack.spacing = 6
        pendingStack.alignment = .centerY
        pendingStack.isHidden = true
        pendingStack.translatesAutoresizingMaskIntoConstraints = false

        trailingContainer.translatesAutoresizingMaskIntoConstraints = false
        trailingContainer.addSubview(grantedBadge)
        trailingContainer.addSubview(actionButton)
        trailingContainer.addSubview(pendingStack)

        [tile, textStack, trailingContainer].forEach(addSubview)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 72),
            tile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            tile.centerYAnchor.constraint(equalTo: centerYAnchor),
            tile.widthAnchor.constraint(equalToConstant: 40),
            tile.heightAnchor.constraint(equalToConstant: 40),
            iconView.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: tile.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 14),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            trailingContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            trailingContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 74),
            trailingContainer.heightAnchor.constraint(equalToConstant: 30),
            grantedBadge.trailingAnchor.constraint(equalTo: trailingContainer.trailingAnchor),
            grantedBadge.centerYAnchor.constraint(equalTo: trailingContainer.centerYAnchor),
            actionButton.trailingAnchor.constraint(equalTo: trailingContainer.trailingAnchor),
            actionButton.centerYAnchor.constraint(equalTo: trailingContainer.centerYAnchor),
            actionButton.heightAnchor.constraint(equalToConstant: 28),
            actionButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 76),
            pendingStack.trailingAnchor.constraint(equalTo: trailingContainer.trailingAnchor),
            pendingStack.centerYAnchor.constraint(equalTo: trailingContainer.centerYAnchor),
            trailingContainer.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: 10)
        ])
    }

    func showPending() {
        isPending = true
        setTrailing(.pending)
    }

    private func setTrailing(_ mode: Trailing) {
        actionButton.isHidden = mode != .button
        pendingStack.isHidden = mode != .pending
        grantedBadge.isHidden = mode != .check
        if mode == .pending { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    required init?(coder: NSCoder) { fatalError() }

    func revealGranted() {
        isPending = false
        tile.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.15).cgColor
        tile.layer?.borderColor = NSColor.systemGreen.withAlphaComponent(0.28).cgColor
        iconView.contentTintColor = .systemGreen
        setTrailing(.check)

        guard let layer = grantedBadge.layer else { return }
        layoutSubtreeIfNeeded()
        let f = grantedBadge.frame
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: f.midX, y: f.midY)

        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.65
        pop.toValue = 1.0
        pop.damping = 12
        pop.stiffness = 240
        pop.initialVelocity = 6
        pop.duration = pop.settlingDuration
        layer.add(pop, forKey: "pop")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.2
        layer.add(fade, forKey: "fade")
    }

    func update(state: PermissionState) {
        switch state {
        case .granted:
            isPending = false
            tile.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.15).cgColor
            tile.layer?.borderColor = NSColor.systemGreen.withAlphaComponent(0.28).cgColor
            iconView.contentTintColor = .systemGreen
            setTrailing(.check)
        case .notGranted, .stale:
            tile.layer?.backgroundColor = Design.Color.accentTint(0.13).cgColor
            tile.layer?.borderColor = Design.Color.accentTint(0.26).cgColor
            iconView.contentTintColor = Design.Color.accent
            actionButton.title = (state == .stale) ? "一键修复" : "前往授权"
            actionButton.needsDisplay = true
            setTrailing(isPending ? .pending : .button)
        }
    }

    @objc private func actionTapped() {
        onAction?(kind)
    }
}

// MARK: - 小组件

final class LinkButton: NSButton {
    init(title: String) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        wantsLayer = true
        font = .systemFont(ofSize: 12.5)
        contentTintColor = Design.Color.textSecondary
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
