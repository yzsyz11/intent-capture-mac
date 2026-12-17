import AppKit
import ApplicationServices

// MARK: - 分区

enum HomeSection: CaseIterable {
    case action, saving, trigger, features, appearance

    var title: String {
        switch self {
        case .action: return "快捷操作"
        case .saving: return "保存位置"
        case .trigger: return "触发"
        case .features: return "功能"
        case .appearance: return "外观"
        }
    }

    var symbolName: String {
        switch self {
        case .action: return "target"
        case .saving: return "folder"
        case .trigger: return "bolt"
        case .features: return "sparkles"
        case .appearance: return "paintpalette"
        }
    }
}

// MARK: - 窗口

/// 主页 + 设置合并成的单窗口：柔和半透明玻璃底 + 内嵌悬浮液态玻璃侧边栏 + 右侧弹簧切换内容区。
final class HomeWindow: NSWindow {
    private let homeView: HomeWindowView

    init(onSelectAction: @escaping (CaptureAction) -> Void, onSettingsSaved: @escaping () -> Void, onHeal: @escaping (PermissionKind) -> Void, onHotkeyRecording: @escaping (Bool) -> Void) {
        homeView = HomeWindowView(
            settings: AppSettings.shared,
            onSelectAction: onSelectAction,
            onSettingsSaved: onSettingsSaved,
            onHeal: onHeal,
            onHotkeyRecording: onHotkeyRecording
        )
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: Design.Layout.windowWidth, height: Design.Layout.windowHeight),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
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
        contentView = homeView
    }

    func showMainWindow(section: HomeSection = .action) {
        homeView.select(section, animated: false)
        if !isVisible { center() }
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshPermissionStatus() {
        homeView.refreshPermissionStatus()
    }
}

// MARK: - 根视图

final class HomeWindowView: NSView {
    private let onSelectAction: (CaptureAction) -> Void
    private let settings: AppSettings
    private let sidebar: SidebarView
    private let contentContainer = NSView()

    private let dashboard: DashboardSectionView
    private let savingSection: SavingSectionView
    private let triggerSection: TriggerSectionView
    private let makeFeaturesSection: () -> FeaturesSectionView
    private let appearanceSection: AppearanceSectionView
    private var sections: [HomeSection: NSView] = [:]
    private var current: HomeSection = .action

    override var isFlipped: Bool { true }

    init(settings: AppSettings, onSelectAction: @escaping (CaptureAction) -> Void, onSettingsSaved: @escaping () -> Void, onHeal: @escaping (PermissionKind) -> Void, onHotkeyRecording: @escaping (Bool) -> Void) {
        self.settings = settings
        self.onSelectAction = onSelectAction
        sidebar = SidebarView(settings: settings)
        dashboard = DashboardSectionView(settings: settings)
        savingSection = SavingSectionView(settings: settings, onSave: onSettingsSaved)
        triggerSection = TriggerSectionView(settings: settings, onSave: { [weak sidebar] in
            onSettingsSaved()
            sidebar?.refreshStatus()
        }, onHeal: onHeal, onHotkeyRecording: onHotkeyRecording)
        makeFeaturesSection = { FeaturesSectionView(settings: settings, onSave: onSettingsSaved) }
        appearanceSection = AppearanceSectionView(settings: settings)
        super.init(frame: CGRect(x: 0, y: 0, width: Design.Layout.windowWidth, height: Design.Layout.windowHeight))
        wantsLayer = true
        appearanceSection.onAccentChanged = { [weak self] in self?.refreshAccent() }
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        let backdrop = ControlSurface.makeWindowBackdrop(frame: bounds, material: .windowBackground)
        addSubview(backdrop)

        let inset = Design.Layout.sidebarInset
        sidebar.frame = CGRect(x: inset, y: 34, width: Design.Layout.sidebarWidth, height: bounds.height - 44)
        sidebar.autoresizingMask = [.height]
        sidebar.onSelect = { [weak self] section in self?.select(section, animated: true) }
        addSubview(ControlSurface.wrap(sidebar, radius: Design.Radius.sidebar, material: .sidebar))

        contentContainer.frame = CGRect(x: Design.Layout.contentOriginX, y: 0,
                                        width: bounds.width - Design.Layout.contentOriginX, height: bounds.height)
        contentContainer.autoresizingMask = [.width, .height]
        addSubview(contentContainer)

        dashboard.onSelect = { [weak self] action in self?.onSelectAction(action) }
        dashboard.onJump = { [weak self] section in self?.select(section, animated: true) }

        sections = [
            .action: dashboard,
            .saving: savingSection,
            .trigger: triggerSection,
            .appearance: appearanceSection
        ]
        sections.values.forEach(attachSection)
        select(.action, animated: false)
    }

    private func attachSection(_ view: NSView) {
        view.wantsLayer = true
        view.frame = contentContainer.bounds
        view.autoresizingMask = [.width, .height]
        view.isHidden = true
        contentContainer.addSubview(view)
    }

    /// 翻译设置可能触发钥匙串授权，仅在首次访问功能页时创建。
    func select(_ section: HomeSection, animated: Bool) {
        if section == .features, sections[section] == nil {
            let features = makeFeaturesSection()
            attachSection(features)
            sections[section] = features
        }
        sidebar.setActive(section, animated: animated)
        sidebar.refreshStatus()
        let old = sections[current]
        guard let new = sections[section] else { return }
        if section == .action { dashboard.reload() }
        if section == .trigger { triggerSection.refreshPermissionStatus() }

        if !animated || Design.Motion.reduceMotion || old == nil || old === new {
            for (key, view) in sections { view.isHidden = key != section; view.alphaValue = 1 }
            current = section
            return
        }

        old?.isHidden = true
        old?.alphaValue = 1
        new.isHidden = false
        new.alphaValue = 1
        if let l = new.layer {
            l.removeAnimation(forKey: "pageIn")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1
            let move = CABasicAnimation(keyPath: "transform.translation.y")
            move.fromValue = 6; move.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [fade, move]
            group.duration = Design.Motion.pageResponse
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(group, forKey: "pageIn")
        }
        current = section
    }

    func refreshPermissionStatus() {
        triggerSection.refreshPermissionStatus()
        sidebar.refreshStatus()
    }

    private func refreshAccent() {
        sidebar.reapplyAccent()
        dashboard.reload()
        func redraw(_ view: NSView) {
            if let card = view as? SurfaceCard { card.refreshSurface() }
            view.needsDisplay = true
            view.subviews.forEach(redraw)
        }
        sections.values.forEach(redraw)
    }
}

// MARK: - 悬浮液态玻璃侧边栏

final class SidebarView: NSView {
    var onSelect: ((HomeSection) -> Void)?
    private let settings: AppSettings
    private var buttons: [HomeSection: NavItemButton] = [:]
    private let pill = CALayer()
    private var active: HomeSection = .action
    private let statusDot = NSView()
    private let statusTitle = NSTextField(labelWithString: "")
    private let statusKey = NSTextField(labelWithString: "")
    private let statusFooter = NSControl()

    override var isFlipped: Bool { true }

    init(settings: AppSettings) {
        self.settings = settings
        super.init(frame: CGRect(x: 0, y: 0, width: Design.Layout.sidebarWidth, height: Design.Layout.windowHeight - 44))
        wantsLayer = true
        build()
        refreshStatus()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        pill.cornerRadius = Design.Radius.nav
        pill.borderWidth = 0.75
        layer?.addSublayer(pill)

        // 顶部品牌区：App Icon + 标题 + 版本
        let iconView = NSImageView(image: NSApp.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 7
        iconView.layer?.masksToBounds = true
        iconView.frame = CGRect(x: 14, y: 14, width: 28, height: 28)
        addSubview(iconView)

        let brand = NSTextField(labelWithString: "iCap")
        brand.font = .systemFont(ofSize: 13.5, weight: .semibold)
        brand.textColor = Design.Color.textPrimary
        brand.frame = CGRect(x: 49, y: 13, width: bounds.width - 60, height: 17)
        addSubview(brand)

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
        let verLabel = NSTextField(labelWithString: "v\(version) · Liquid Glass")
        verLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        verLabel.textColor = Design.Color.textTertiary
        verLabel.frame = CGRect(x: 49, y: 30, width: bounds.width - 60, height: 13)
        addSubview(verLabel)

        var y: CGFloat = 58
        for section in HomeSection.allCases {
            let button = NavItemButton(section: section)
            button.target = self
            button.action = #selector(tap(_:))
            button.frame = CGRect(x: 10, y: y, width: bounds.width - 20, height: Design.Layout.navItemHeight)
            addSubview(button)
            buttons[section] = button
            y += Design.Layout.navItemHeight + Design.Layout.navItemGap
        }

        // 底部后台监听状态胶囊
        statusFooter.wantsLayer = true
        statusFooter.layer?.cornerRadius = 11
        statusFooter.target = self
        statusFooter.action = #selector(tapStatus)
        statusFooter.frame = CGRect(x: 10, y: bounds.height - 44, width: bounds.width - 20, height: 32)
        statusFooter.autoresizingMask = [.minYMargin, .width]

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.frame = CGRect(x: 10, y: 12.5, width: 7, height: 7)
        statusFooter.addSubview(statusDot)

        statusTitle.font = .systemFont(ofSize: 11.5, weight: .medium)
        statusTitle.textColor = Design.Color.textSecondary
        statusTitle.frame = CGRect(x: 22, y: 8.5, width: 92, height: 15)
        statusFooter.addSubview(statusTitle)

        statusKey.font = .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        statusKey.textColor = Design.Color.textTertiary
        statusKey.alignment = .right
        statusKey.frame = CGRect(x: statusFooter.bounds.width - 64, y: 9, width: 54, height: 14)
        statusKey.autoresizingMask = [.minXMargin]
        statusFooter.addSubview(statusKey)
        addSubview(statusFooter)

        pill.frame = buttons[active]?.frame ?? .zero
        updatePillStyle()
        setActive(.action, animated: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePillStyle()
        refreshStatus()
    }

    private func updatePillStyle() {
        let dark = Design.Color.isDark(effectiveAppearance)
        pill.backgroundColor = Design.Color.accentTint(dark ? 0.22 : 0.16).cgColor
        pill.borderColor = Design.Color.accentTint(dark ? 0.42 : 0.32).cgColor
        statusFooter.layer?.backgroundColor = Design.Color.subtleFill(dark: dark).cgColor
    }

    @objc private func tap(_ sender: NavItemButton) { onSelect?(sender.section) }
    @objc private func tapStatus() { onSelect?(.trigger) }

    func setActive(_ section: HomeSection, animated: Bool) {
        active = section
        buttons.forEach { $0.value.isActive = $0.key == section }
        guard let target = buttons[section]?.frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || Design.Motion.reduceMotion)
        if animated && !Design.Motion.reduceMotion { CATransaction.setAnimationDuration(Design.Motion.pageResponse) }
        pill.frame = target
        CATransaction.commit()
    }

    func refreshStatus() {
        let dark = Design.Color.isDark(effectiveAppearance)
        statusFooter.layer?.backgroundColor = Design.Color.subtleFill(dark: dark).cgColor
        let granted = PermissionEvaluator.state(of: .accessibility) == .granted
        let activeMonitoring = settings.middleClickEnabled && granted
        statusDot.layer?.backgroundColor = (activeMonitoring ? NSColor.systemGreen : NSColor.systemOrange).cgColor
        statusTitle.stringValue = activeMonitoring ? "中键监听中" : (settings.middleClickEnabled ? "待授辅助权限" : "中键已关闭")
        statusKey.stringValue = settings.actionHotkey.displayText
    }

    func reapplyAccent() {
        updatePillStyle()
        buttons.values.forEach { $0.needsDisplay = true }
    }
}

final class NavItemButton: NSButton {
    let section: HomeSection
    var isActive: Bool = false { didSet { needsDisplay = true } }
    private var isHovering = false
    private var accent: NSColor { Design.Color.accent }

    init(section: HomeSection) {
        self.section = section
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        setAccessibilityLabel(section.title)
        toolTip = section.title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovering = false; needsDisplay = true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        let dark = Design.Color.isDark(effectiveAppearance)
        if isHovering && !isActive {
            let path = NSBezierPath(roundedRect: bounds, xRadius: Design.Radius.nav, yRadius: Design.Radius.nav)
            Design.Color.subtleFill(dark: dark).setFill()
            path.fill()
        }
        if let symbol = NSImage(systemSymbolName: section.symbolName, accessibilityDescription: nil) {
            let tinted = symbol.tinted(with: isActive ? accent : NSColor.secondaryLabelColor)
            tinted.draw(in: CGRect(x: 11, y: bounds.midY - 8, width: 16, height: 16))
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: isActive ? .semibold : .regular),
            .foregroundColor: isActive ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.84)
        ]
        NSString(string: section.title).draw(at: CGPoint(x: 35, y: bounds.midY - 8.5), withAttributes: attrs)
    }
}

// MARK: - 分区脚手架

private func makeFormColumn(in host: NSView) -> NSStackView {
    let col = NSStackView()
    col.orientation = .vertical
    col.alignment = .leading
    col.spacing = 16
    col.translatesAutoresizingMaskIntoConstraints = false
    host.addSubview(col)
    let inset = Design.Layout.contentInset
    NSLayoutConstraint.activate([
        col.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: inset),
        col.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -inset)
    ])
    return col
}

private func addGroup(_ column: NSStackView, header: String, card: SettingsCard) {
    let head = GroupHeader(header)
    column.addArrangedSubview(head)
    column.setCustomSpacing(7, after: head)
    column.addArrangedSubview(card)
    card.leadingAnchor.constraint(equalTo: column.leadingAnchor).isActive = true
    card.trailingAnchor.constraint(equalTo: column.trailingAnchor).isActive = true
}

// MARK: - 快捷操作（液态玻璃仪表盘）

final class DashboardSectionView: NSView {
    var onSelect: ((CaptureAction) -> Void)?
    var onJump: ((HomeSection) -> Void)?

    private let settings: AppSettings
    private let repeatButton = LiquidPillButton(title: "立即执行", trailingSymbol: "arrow.right", variant: .primary)
    private let defaultBadge = StatusPillBadge(text: "默认", tint: Design.Color.accent)
    private let currentIconBadge = NSView()
    private let currentIcon = NSImageView()
    private let currentName = NSTextField(labelWithString: "")
    private let currentDetail = NSTextField(labelWithString: "")
    private var tiles: [ActionTile] = []
    private let statusBar: DashboardStatusBar

    override var isFlipped: Bool { true }

    init(settings: AppSettings) {
        self.settings = settings
        statusBar = DashboardStatusBar(settings: settings)
        super.init(frame: .zero)
        build()
        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func build() {
        let inset = Design.Layout.contentInset

        let title = pageTitleLabel("快捷操作")
        addSubview(title)
        let subtitle = SettingRow.label("点击下方卡片立即执行，并设为中键短按默认动作", font: Design.Font.pageSubtitle, color: Design.Color.textSecondary)
        addSubview(subtitle)

        // 英雄「默认动作」液态玻璃胶囊卡
        let curBar = SurfaceCard()
        curBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(curBar)

        currentIconBadge.wantsLayer = true
        currentIconBadge.layer?.cornerRadius = 9
        currentIconBadge.translatesAutoresizingMaskIntoConstraints = false
        currentIcon.contentTintColor = .white
        currentIcon.translatesAutoresizingMaskIntoConstraints = false
        currentIconBadge.addSubview(currentIcon)

        currentName.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        currentName.textColor = Design.Color.textPrimary
        currentDetail.font = Design.Font.secondary
        currentDetail.textColor = Design.Color.textSecondary
        currentDetail.lineBreakMode = .byTruncatingTail

        let curStack = NSStackView(views: [defaultBadge, currentIconBadge, currentName, currentDetail])
        curStack.orientation = .horizontal
        curStack.alignment = .centerY
        curStack.spacing = 8
        curStack.translatesAutoresizingMaskIntoConstraints = false
        curBar.addSubview(curStack)

        repeatButton.target = self
        repeatButton.action = #selector(runDefault)
        curBar.addSubview(repeatButton)

        // 3×2 液态玻璃动作卡阵
        let grid = NSStackView()
        grid.orientation = .vertical
        grid.distribution = .fillEqually
        grid.spacing = 12
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        var rowStack: NSStackView?
        for (i, action) in CaptureAction.allCases.enumerated() {
            if i % 3 == 0 {
                let r = NSStackView()
                r.orientation = .horizontal
                r.distribution = .fillEqually
                r.spacing = 12
                grid.addArrangedSubview(r)
                r.leadingAnchor.constraint(equalTo: grid.leadingAnchor).isActive = true
                r.trailingAnchor.constraint(equalTo: grid.trailingAnchor).isActive = true
                rowStack = r
            }
            let tile = ActionTile(action: action)
            tile.target = self
            tile.action = #selector(tap(_:))
            tiles.append(tile)
            rowStack?.addArrangedSubview(tile)
        }

        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.onJump = { [weak self] section in self?.onJump?(section) }
        addSubview(statusBar)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),

            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),

            curBar.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 16),
            curBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            curBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            curBar.heightAnchor.constraint(equalToConstant: 56),

            curStack.leadingAnchor.constraint(equalTo: curBar.leadingAnchor, constant: 14),
            curStack.trailingAnchor.constraint(lessThanOrEqualTo: repeatButton.leadingAnchor, constant: -10),
            curStack.centerYAnchor.constraint(equalTo: curBar.centerYAnchor),
            currentIconBadge.widthAnchor.constraint(equalToConstant: 28),
            currentIconBadge.heightAnchor.constraint(equalToConstant: 28),
            currentIcon.centerXAnchor.constraint(equalTo: currentIconBadge.centerXAnchor),
            currentIcon.centerYAnchor.constraint(equalTo: currentIconBadge.centerYAnchor),

            repeatButton.trailingAnchor.constraint(equalTo: curBar.trailingAnchor, constant: -14),
            repeatButton.centerYAnchor.constraint(equalTo: curBar.centerYAnchor),

            grid.topAnchor.constraint(equalTo: curBar.bottomAnchor, constant: 16),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            grid.heightAnchor.constraint(equalToConstant: 112 * 2 + 12),

            statusBar.topAnchor.constraint(greaterThanOrEqualTo: grid.bottomAnchor, constant: 16),
            statusBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            statusBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            statusBar.heightAnchor.constraint(equalToConstant: Design.Layout.statusBarHeight),
            statusBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset)
        ])
    }

    func reload() {
        let action = settings.recentAction
        defaultBadge.update(text: "默认", tint: Design.Color.accent)
        currentIconBadge.layer?.backgroundColor = Design.Color.actionTint.cgColor
        currentIcon.image = NSImage(systemSymbolName: action.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        repeatButton.needsDisplay = true
        repeatButton.setAccessibilityLabel("执行默认动作，" + action.title)
        currentName.stringValue = action.title
        currentDetail.stringValue = "· " + action.detail
        tiles.forEach { $0.setSelected($0.captureAction == action) }
        statusBar.reload()
    }

    @objc private func runDefault() { onSelect?(settings.recentAction) }
    @objc private func tap(_ sender: ActionTile) { onSelect?(sender.captureAction) }
}

/// 液态玻璃 3×2 动作卡片：支持浅/深自适应磨砂、顶部 1px 高光折射边、悬停微抬与选中主题色玻璃光晕。
final class ActionTile: NSButton {
    let captureAction: CaptureAction
    private let iconBadge = NSView()
    private let symbol = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private let subCaption = NSTextField(labelWithString: "")
    private let checkmark = NSImageView()
    private var selectedState = false
    private var hovering = false

    init(action: CaptureAction) {
        captureAction = action
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        toolTip = action.detail

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = Design.Radius.tile
        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        symbol.image = NSImage(systemSymbolName: action.symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .medium))
        symbol.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(symbol)

        caption.stringValue = action.title
        caption.font = .systemFont(ofSize: 13, weight: .semibold)
        caption.translatesAutoresizingMaskIntoConstraints = false

        subCaption.stringValue = action.shortHint
        subCaption.font = .systemFont(ofSize: 11, weight: .regular)
        subCaption.lineBreakMode = .byTruncatingTail
        subCaption.translatesAutoresizingMaskIntoConstraints = false

        checkmark.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        checkmark.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconBadge)
        addSubview(caption)
        addSubview(subCaption)
        addSubview(checkmark)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 112),
            iconBadge.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconBadge.widthAnchor.constraint(equalToConstant: 34),
            iconBadge.heightAnchor.constraint(equalToConstant: 34),
            symbol.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            checkmark.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            checkmark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),

            caption.topAnchor.constraint(equalTo: iconBadge.bottomAnchor, constant: 12),
            caption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            caption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            subCaption.topAnchor.constraint(equalTo: caption.bottomAnchor, constant: 2),
            subCaption.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            subCaption.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
        translatesAutoresizingMaskIntoConstraints = false
        applyVisuals()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyVisuals()
    }

    func setSelected(_ selected: Bool) {
        selectedState = selected
        setAccessibilityLabel(captureAction.title + (selected ? "，默认动作" : ""))
        setAccessibilityHelp(captureAction.detail + "，执行并设为默认")
        applyVisuals()
    }

    private func applyVisuals() {
        let dark = Design.Color.isDark(effectiveAppearance)
        let accent = Design.Color.accent
        checkmark.isHidden = !selectedState
        checkmark.contentTintColor = accent
        if selectedState {
            iconBadge.layer?.backgroundColor = Design.Color.actionTint.cgColor
            symbol.contentTintColor = .white
        } else {
            iconBadge.layer?.backgroundColor = Design.Color.subtleFill(dark: dark).cgColor
            symbol.contentTintColor = Design.Color.textPrimary
        }
        caption.textColor = Design.Color.textPrimary
        subCaption.textColor = Design.Color.textSecondary
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = Design.Color.isDark(effectiveAppearance)
        let accent = Design.Color.accent
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = Design.Radius.card
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        if selectedState {
            let tintAlpha: CGFloat = dark ? 0.20 : 0.13
            accent.withAlphaComponent(tintAlpha).setFill()
            path.fill()
            accent.withAlphaComponent(dark ? 0.88 : 0.78).setStroke()
            path.lineWidth = 1.5
            path.stroke()
        } else {
            let base = Design.Color.glassCardFill(dark: dark)
            let fill = hovering
                ? (dark ? NSColor.white.withAlphaComponent(0.115) : NSColor.white.withAlphaComponent(0.92))
                : base
            fill.setFill()
            path.fill()
            (hovering ? accent.withAlphaComponent(0.42) : Design.Color.glassCardBorder(dark: dark)).setStroke()
            path.lineWidth = hovering ? 1.1 : 0.75
            path.stroke()
        }
    }
}

/// 仪表盘底部三段式悬浮液态玻璃状态条：快捷键 / 中键监听 / 剪贴板坞，点一下跳对应页。
final class DashboardStatusBar: SurfaceCard {
    var onJump: ((HomeSection) -> Void)?
    private let settings: AppSettings
    private var items: [StatusItem] = []

    override var isFlipped: Bool { true }

    init(settings: AppSettings) {
        self.settings = settings
        super.init(frame: .zero, radius: Design.Radius.card)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        let specs: [(String, String, HomeSection)] = [
            ("keyboard", "快捷键", .trigger),
            ("computermouse", "中键监听", .trigger),
            ("clipboard", "剪贴板坞", .features)
        ]
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        for (i, spec) in specs.enumerated() {
            let item = StatusItem(symbol: spec.0, label: spec.1, section: spec.2)
            item.target = self
            item.action = #selector(tap(_:))
            items.append(item)
            stack.addArrangedSubview(item)
            if i < specs.count - 1 {
                let sep = GlassHairline()
                addSubview(sep)
                NSLayoutConstraint.activate([
                    sep.widthAnchor.constraint(equalToConstant: 0.75),
                    sep.topAnchor.constraint(equalTo: topAnchor, constant: 13),
                    sep.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -13),
                    sep.leadingAnchor.constraint(equalTo: item.trailingAnchor)
                ])
            }
        }
    }

    func reload() {
        refreshSurface()
        items[0].setValue(settings.actionHotkey.displayText, monospaced: true)
        items[1].setValue(settings.middleClickEnabled ? "已启用" : "已关闭",
                          highlighted: settings.middleClickEnabled,
                          dotColor: settings.middleClickEnabled ? .systemGreen : .tertiaryLabelColor)
        items[2].setValue(settings.clipboardHistoryEnabled ? "已启用" : "已关闭",
                          highlighted: settings.clipboardHistoryEnabled,
                          dotColor: settings.clipboardHistoryEnabled ? .systemGreen : .tertiaryLabelColor)
    }

    @objc private func tap(_ sender: StatusItem) { onJump?(sender.section) }
}

final class StatusItem: NSControl {
    let section: HomeSection
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let value = NSTextField(labelWithString: "")

    init(symbol: String, label labelText: String, section: HomeSection) {
        self.section = section
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
        icon.contentTintColor = Design.Color.textSecondary
        icon.translatesAutoresizingMaskIntoConstraints = false
        label.stringValue = labelText
        label.font = Design.Font.secondary
        label.textColor = Design.Color.textSecondary
        value.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        value.textColor = Design.Color.textPrimary

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.isHidden = true

        let top = NSStackView(views: [icon, label])
        top.orientation = .horizontal
        top.spacing = 4
        top.alignment = .centerY

        let bottom = NSStackView(views: [dot, value])
        bottom.orientation = .horizontal
        bottom.spacing = 5
        bottom.alignment = .centerY

        let v = NSStackView(views: [top, bottom])
        v.orientation = .vertical
        v.alignment = .centerX
        v.spacing = 3
        v.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        NSLayoutConstraint.activate([
            v.centerXAnchor.constraint(equalTo: centerXAnchor),
            v.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 13),
            icon.heightAnchor.constraint(equalToConstant: 13),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setValue(_ text: String, highlighted: Bool = false, monospaced: Bool = false, dotColor: NSColor? = nil) {
        value.stringValue = text
        value.font = monospaced ? Design.Font.mono : NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        value.textColor = highlighted ? Design.Color.accent : Design.Color.textPrimary
        if let dotColor {
            dot.isHidden = false
            dot.layer?.backgroundColor = dotColor.cgColor
        } else {
            dot.isHidden = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        let dark = Design.Color.isDark(effectiveAppearance)
        layer?.backgroundColor = Design.Color.subtleFill(dark: dark).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) { sendAction(action, to: target) }
}

// MARK: - 保存位置

final class SavingSectionView: NSView {
    private let directory = GlassTextField()
    private let colorFormat = NSSegmentedControl(labels: ["HEX", "RGB"], trackingMode: .selectOne, target: nil, action: nil)
    private let settings: AppSettings
    private let onSave: () -> Void

    override var isFlipped: Bool { true }

    init(settings: AppSettings, onSave: @escaping () -> Void) {
        self.settings = settings
        self.onSave = onSave
        super.init(frame: .zero)

        let title = pageTitleLabel("保存位置")
        addSubview(title)
        let subtitle = SettingRow.label("配置截图归档路径与取色复制格式", font: Design.Font.pageSubtitle, color: Design.Color.textSecondary)
        addSubview(subtitle)

        let col = makeFormColumn(in: self)
        col.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 18).isActive = true

        directory.stringValue = settings.saveDirectory.path
        directory.target = self
        directory.action = #selector(save)
        directory.translatesAutoresizingMaskIntoConstraints = false
        directory.heightAnchor.constraint(equalToConstant: 28).isActive = true
        directory.widthAnchor.constraint(equalToConstant: 210).isActive = true
        let choose = LiquidPillButton(title: "选择…", variant: .secondary, target: self, action: #selector(pickDirectory))
        let dirTrailing = NSStackView(views: [directory, choose])
        dirTrailing.spacing = 8

        let imgCard = SettingsCard()
        imgCard.addRow(SettingRow.make(title: "保存目录", control: dirTrailing, subtitle: "截图保存时默认写入位置"))
        addGroup(col, header: "图片输出", card: imgCard)

        colorFormat.selectedSegment = settings.colorFormat == "RGB" ? 1 : 0
        colorFormat.target = self
        colorFormat.action = #selector(save)
        let colorCard = SettingsCard()
        colorCard.addRow(SettingRow.make(title: "复制格式", control: colorFormat, subtitle: "取色结果默认格式（HEX / RGB）"))
        addGroup(col, header: "色值格式", card: colorCard)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: Design.Layout.contentInset),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Design.Layout.contentInset),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Design.Layout.contentInset)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func pickDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = settings.saveDirectory
        if panel.runModal() == .OK, let url = panel.url {
            directory.stringValue = url.path
            save()
        }
    }

    @objc private func save() {
        let path = directory.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !path.isEmpty { settings.saveDirectory = URL(fileURLWithPath: path, isDirectory: true) }
        settings.colorFormat = colorFormat.selectedSegment == 1 ? "RGB" : "HEX"
        onSave()
        Toast.show("设置已保存", tone: .success)
    }
}

// MARK: - 触发（快捷键 + 鼠标中键）

final class TriggerSectionView: NSView {
    private let actionHotkey: HotkeyRecorderButton
    private let panelHotkey: HotkeyRecorderButton
    private let clipboardDockHotkey: HotkeyRecorderButton
    private let mouseSwitch = NSSwitch(frame: .zero)
    private let permBadge = StatusPillBadge(text: "已授权", tint: .systemGreen)
    private let permButton = LiquidPillButton(title: "去授权", variant: .primary)
    private let settings: AppSettings
    private let onSave: () -> Void
    private let onHeal: (PermissionKind) -> Void

    override var isFlipped: Bool { true }

    init(settings: AppSettings, onSave: @escaping () -> Void, onHeal: @escaping (PermissionKind) -> Void, onHotkeyRecording: @escaping (Bool) -> Void) {
        self.settings = settings
        self.onSave = onSave
        self.onHeal = onHeal
        actionHotkey = HotkeyRecorderButton(hotkey: settings.actionHotkey)
        panelHotkey = HotkeyRecorderButton(hotkey: settings.panelHotkey)
        clipboardDockHotkey = HotkeyRecorderButton(hotkey: settings.clipboardDockHotkey)
        super.init(frame: .zero)

        let title = pageTitleLabel("触发")
        addSubview(title)
        let subtitle = SettingRow.label("自定义全局快捷键、中键环形菜单与辅助功能权限", font: Design.Font.pageSubtitle, color: Design.Color.textSecondary)
        addSubview(subtitle)

        let col = makeFormColumn(in: self)
        col.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 18).isActive = true

        for recorder in [actionHotkey, panelHotkey, clipboardDockHotkey] {
            recorder.translatesAutoresizingMaskIntoConstraints = false
            recorder.widthAnchor.constraint(equalToConstant: 156).isActive = true
            recorder.heightAnchor.constraint(equalToConstant: 28).isActive = true
        }
        let keyCard = SettingsCard()
        keyCard.addRow(SettingRow.make(title: "执行默认动作", control: actionHotkey))
        keyCard.addRow(SettingRow.make(title: "打开主页", control: panelHotkey))
        keyCard.addRow(SettingRow.make(title: "剪贴板拓展坞", control: clipboardDockHotkey))
        addGroup(col, header: "键盘快捷键", card: keyCard)

        mouseSwitch.state = settings.middleClickEnabled ? .on : .off
        mouseSwitch.target = self
        mouseSwitch.action = #selector(toggleMouse)
        permButton.target = self
        permButton.action = #selector(requestAccessibility)
        permButton.widthAnchor.constraint(equalToConstant: 84).isActive = true
        permButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let permWrap = NSStackView(views: [permBadge, permButton])
        permWrap.orientation = .horizontal
        permWrap.spacing = 8
        permWrap.alignment = .centerY

        let mouseCard = SettingsCard()
        mouseCard.addRow(SettingRow.make(title: "启用中键触发", control: mouseSwitch, subtitle: "短按执行默认动作 · 长按呼出环形液态菜单"))
        mouseCard.addRow(SettingRow.make(title: "辅助功能权限", control: permWrap))
        addGroup(col, header: "鼠标中键", card: mouseCard)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: Design.Layout.contentInset),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Design.Layout.contentInset),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Design.Layout.contentInset)
        ])

        actionHotkey.onChange = { hotkey in settings.actionHotkey = hotkey; onSave(); Toast.show("动作快捷键已更新：\(hotkey.displayText)", tone: .success) }
        panelHotkey.onChange = { hotkey in settings.panelHotkey = hotkey; onSave(); Toast.show("主页快捷键已更新：\(hotkey.displayText)", tone: .success) }
        clipboardDockHotkey.onChange = { hotkey in settings.clipboardDockHotkey = hotkey; onSave(); Toast.show("剪贴板快捷键已更新：\(hotkey.displayText)", tone: .success) }

        for recorder in [actionHotkey, panelHotkey, clipboardDockHotkey] {
            recorder.onRecordingChanged = onHotkeyRecording
        }
        actionHotkey.conflictProbe = { [weak self] in self?.conflict(of: $0, excluding: .action) }
        panelHotkey.conflictProbe = { [weak self] in self?.conflict(of: $0, excluding: .panel) }
        clipboardDockHotkey.conflictProbe = { [weak self] in self?.conflict(of: $0, excluding: .clipboard) }

        refreshPermissionStatus()
    }

    required init?(coder: NSCoder) { fatalError() }

    private enum HotkeySlot { case action, panel, clipboard }

    private func conflict(of candidate: HotkeyDefinition, excluding slot: HotkeySlot) -> String? {
        func same(_ a: HotkeyDefinition, _ b: HotkeyDefinition) -> Bool {
            a.keyCode == b.keyCode && a.modifiers == b.modifiers
        }
        if slot != .action, same(candidate, settings.actionHotkey) { return "默认动作" }
        if slot != .panel, same(candidate, settings.panelHotkey) { return "主页" }
        if slot != .clipboard, same(candidate, settings.clipboardDockHotkey) { return "剪贴板" }
        return nil
    }

    @objc private func toggleMouse() {
        settings.middleClickEnabled = mouseSwitch.state == .on
        onSave()
        refreshPermissionStatus()
        Toast.show(settings.middleClickEnabled ? "已启用鼠标中键触发" : "已关闭鼠标中键触发", tone: .success)
    }

    @objc private func requestAccessibility() {
        settings.middleClickEnabled = true
        mouseSwitch.state = .on
        onSave()
        onHeal(.accessibility)
        refreshPermissionStatus()
    }

    func refreshPermissionStatus() {
        if !settings.middleClickEnabled {
            permBadge.update(text: "中键关闭中", tint: .secondaryLabelColor)
            permBadge.isHidden = false
            permButton.isHidden = true
            return
        }
        switch PermissionEvaluator.state(of: .accessibility) {
        case .granted:
            permBadge.update(text: "✓ 已授权", tint: .systemGreen)
            permBadge.isHidden = false
            permButton.isHidden = true
        case .stale:
            permBadge.update(text: "授权失效", tint: .systemOrange)
            permBadge.isHidden = false
            permButton.title = "一键修复"
            permButton.isHidden = false
        case .notGranted:
            permBadge.isHidden = true
            permButton.title = "去授权"
            permButton.isHidden = false
        }
    }
}

// MARK: - 功能（剪贴板 + 区域翻译）

final class FeaturesSectionView: NSView {
    private let clipboardSwitch = NSSwitch(frame: .zero)
    private let pasteSwitch = NSSwitch(frame: .zero)
    private let enginePicker = EnginePicker(frame: .zero)
    private let targetLanguage = NSPopUpButton()
    private let apiKey = SecretKeyField(frame: .zero)
    private let keyStatusBadge = StatusPillBadge(text: "● 已存钥匙串", tint: .systemGreen)
    private let clearKeyButton = LiquidPillButton(title: "清除", variant: .secondary)
    private let debugSwitch = NSSwitch(frame: .zero)
    private let translationCard = SettingsCard()
    private let keyCard = SettingsCard()
    private let keyWarning = SettingRow.label("未填 API Key，区域翻译暂不可用", font: Design.Font.secondary, color: .systemOrange)
    private let settings: AppSettings
    private let onSave: () -> Void

    private static let languages = ["中文（简体）", "中文（繁体）", "English", "日本語", "한국어"]

    override var isFlipped: Bool { true }

    init(settings: AppSettings, onSave: @escaping () -> Void) {
        self.settings = settings
        self.onSave = onSave
        super.init(frame: .zero)

        let title = pageTitleLabel("功能")
        addSubview(title)
        let col = makeFormColumn(in: self)
        col.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14).isActive = true

        // 剪贴板
        clipboardSwitch.state = settings.clipboardHistoryEnabled ? .on : .off
        clipboardSwitch.target = self
        clipboardSwitch.action = #selector(toggleClipboard)
        let clipTile = IconTile(symbol: "clipboard", tint: .white, fill: NSColor(srgbRed: 0.14, green: 0.56, blue: 0.96, alpha: 1), size: 30)
        let clipCard = SettingsCard()
        clipCard.addRow(SettingRow.make(title: "剪贴板拓展坞", control: clipboardSwitch, leading: clipTile, subtitle: "快速查看并复用最近文本、截图与色值"))
        pasteSwitch.state = settings.clipboardPasteIntoField ? .on : .off
        pasteSwitch.target = self
        pasteSwitch.action = #selector(togglePasteIntoField)
        clipCard.addRow(SettingRow.make(title: "点击直接填入输入框", control: pasteSwitch, subtitle: "聚焦输入框时填入，否则仅复制"))
        addGroup(col, header: "剪贴板", card: clipCard)

        // 区域翻译
        enginePicker.select(settings.translationEngine)
        enginePicker.onChange = { [weak self] engine in
            guard let self else { return }
            self.settings.translationEngine = engine
            self.rebuildKeyRow()
            self.onSave()
            Toast.show("已切换到\(engine.toggleTitle)", tone: .success)
        }
        enginePicker.translatesAutoresizingMaskIntoConstraints = false
        enginePicker.heightAnchor.constraint(equalToConstant: 36).isActive = true

        var titles = Self.languages
        if !titles.contains(settings.translationTargetLanguage) { titles.insert(settings.translationTargetLanguage, at: 0) }
        targetLanguage.addItems(withTitles: titles)
        targetLanguage.selectItem(withTitle: settings.translationTargetLanguage)
        targetLanguage.target = self
        targetLanguage.action = #selector(save)

        debugSwitch.state = settings.translationDebugLogEnabled ? .on : .off
        debugSwitch.target = self
        debugSwitch.action = #selector(save)

        apiKey.translatesAutoresizingMaskIntoConstraints = false
        apiKey.widthAnchor.constraint(equalToConstant: 196).isActive = true
        apiKey.heightAnchor.constraint(equalToConstant: 28).isActive = true
        apiKey.onCommit = { [weak self] in self?.save() }

        clearKeyButton.target = self
        clearKeyButton.action = #selector(clearAPIKey)
        let keyTrailing = NSStackView(views: [apiKey, clearKeyButton])
        keyTrailing.spacing = 8
        refreshKeyField(prefill: true)

        translationCard.addRow(SettingRow.make(title: "翻译引擎", control: enginePicker))
        translationCard.addRow(SettingRow.make(title: "目标语言", control: targetLanguage))
        translationCard.addRow(SettingRow.make(title: "调试日志", control: debugSwitch))
        addGroup(col, header: "区域翻译", card: translationCard)

        keyCard.addRow(SettingRow.make(title: "API Key", control: keyTrailing, badge: keyStatusBadge))
        col.addArrangedSubview(keyCard)
        keyCard.leadingAnchor.constraint(equalTo: col.leadingAnchor).isActive = true
        keyCard.trailingAnchor.constraint(equalTo: col.trailingAnchor).isActive = true
        col.addArrangedSubview(keyWarning)
        col.setCustomSpacing(6, after: keyCard)
        rebuildKeyRow()

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: Design.Layout.contentInset),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Design.Layout.contentInset)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func rebuildKeyRow() {
        keyCard.isHidden = !settings.translationEngine.needsAPIKey
        refreshKeyField()
        refreshKeyWarning()
    }

    private func refreshKeyField(prefill: Bool = false) {
        let stored = settings.deepSeekAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if prefill {
            apiKey.stringValue = stored
        }
        let hasKey = !stored.isEmpty || settings.hasStoredDeepSeekAPIKey
        keyStatusBadge.isHidden = !hasKey
        if !stored.isEmpty {
            apiKey.placeholderString = "留空则沿用已保存的 Key"
        } else if settings.hasStoredDeepSeekAPIKey {
            apiKey.placeholderString = "已存在，未显示（留空则保持不变）"
        } else {
            apiKey.placeholderString = "粘贴 API Key（sk-…）"
        }
        clearKeyButton.isEnabled = hasKey
    }

    private func refreshKeyWarning() {
        let needsKey = settings.translationEngine.needsAPIKey
        let empty = settings.deepSeekAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard needsKey, empty else {
            keyWarning.isHidden = true
            return
        }
        keyWarning.stringValue = settings.hasStoredDeepSeekAPIKey
            ? "已保存的 Key 这次读不到（可能钥匙串未解锁），留空保存不会删除它"
            : "未填 API Key，区域翻译暂不可用"
        keyWarning.isHidden = false
    }

    @objc private func clearAPIKey() {
        guard settings.hasStoredDeepSeekAPIKey else {
            Toast.show("当前没有已保存的 Key", tone: .info)
            return
        }
        let alert = NSAlert()
        alert.messageText = "清除 API Key？"
        alert.informativeText = "清除后区域翻译不可用，需要重新粘贴 Key。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清除")
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        settings.clearDeepSeekAPIKey()
        apiKey.stringValue = ""
        refreshKeyField()
        refreshKeyWarning()
        Toast.show("已清除 API Key", tone: .success)
    }

    @objc private func toggleClipboard() {
        settings.clipboardHistoryEnabled = clipboardSwitch.state == .on
        onSave()
        Toast.show(settings.clipboardHistoryEnabled ? "已启用剪贴板历史" : "已关闭剪贴板历史", tone: .success)
    }

    @objc private func togglePasteIntoField() {
        settings.clipboardPasteIntoField = pasteSwitch.state == .on
        onSave()
        Toast.show(settings.clipboardPasteIntoField ? "点击将填入输入框" : "点击仅复制", tone: .success)
    }

    @objc private func save() {
        let typedKey = apiKey.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let keepsStoredKey = typedKey.isEmpty && settings.hasStoredDeepSeekAPIKey
        if typedKey.isEmpty {
            TranslationDebugLog.log("设置保存：API Key 字段为空，保留已存 Key 不覆盖")
        } else {
            settings.deepSeekAPIKey = typedKey
        }
        settings.translationTargetLanguage = targetLanguage.titleOfSelectedItem ?? "中文（简体）"
        settings.translationDebugLogEnabled = debugSwitch.state == .on
        enginePicker.reload()
        refreshKeyField()
        refreshKeyWarning()
        onSave()
        Toast.show(keepsStoredKey ? "设置已保存（Key 已保留）" : "设置已保存", tone: .success)
    }
}

/// 液态玻璃引擎胶囊选择器：Apple 原生 ｜ DeepSeek，带图标与清晰文案。
final class EnginePicker: NSView {
    var onChange: ((TranslationEngine) -> Void)?
    private let order: [TranslationEngine] = [.apple, .deepseek]
    private var tiles: [EngineTile] = []
    private var current: TranslationEngine = .apple

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        for engine in order {
            let tile = EngineTile(engine: engine)
            tile.target = self
            tile.action = #selector(tap(_:))
            tiles.append(tile)
            stack.addArrangedSubview(tile)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func select(_ engine: TranslationEngine) { current = engine; refresh() }
    func reload() { refresh() }

    @objc private func tap(_ sender: EngineTile) {
        guard sender.engine != current else { return }
        current = sender.engine
        refresh()
        onChange?(current)
    }

    private func refresh() { tiles.forEach { $0.setSelected($0.engine == current) } }
}

final class EngineTile: NSControl {
    let engine: TranslationEngine
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var selectedState = false

    init(engine: TranslationEngine) {
        self.engine = engine
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.tile
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = engine == .apple ? "Apple 原生" : "DeepSeek"
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let row = NSStackView(views: [iconView, titleLabel])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16)
        ])
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ on: Bool) { selectedState = on; updateStyle() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) != nil ? self : nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) { sendAction(action, to: target) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStyle()
    }

    private func updateStyle() {
        let dark = Design.Color.isDark(effectiveAppearance)
        let accent = Design.Color.accent
        switch engine {
        case .apple:
            iconView.image = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: "Apple")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .medium))
            iconView.contentTintColor = selectedState ? accent : Design.Color.textSecondary
        case .deepseek:
            if AppSettings.shared.hasStoredDeepSeekAPIKey, let whale = TranslationAsset.image("deepseek1") {
                whale.isTemplate = false
                iconView.image = whale
                iconView.contentTintColor = nil
            } else {
                iconView.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "DeepSeek")?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .medium))
                iconView.contentTintColor = selectedState ? accent : Design.Color.textSecondary
            }
        }
        titleLabel.textColor = selectedState ? (dark ? .white : Design.Color.actionTint) : Design.Color.textPrimary
        layer?.backgroundColor = (selectedState ? accent.withAlphaComponent(dark ? 0.22 : 0.13) : Design.Color.subtleFill(dark: dark)).cgColor
        layer?.borderColor = (selectedState ? accent.withAlphaComponent(0.92) : Design.Color.glassCardBorder(dark: dark)).cgColor
        layer?.borderWidth = selectedState ? 1.25 : 0.75
    }
}

// MARK: - 外观

final class AppearanceSectionView: NSView {
    private let settings: AppSettings
    var onAccentChanged: () -> Void = {}
    private let themeControl = NSSegmentedControl(
        labels: AppThemeMode.allCases.map(\.title),
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let colorWell = NSColorWell()
    private var swatches: [AccentSwatchButton] = []
    private let presets = ["#14B8E4", "#0A84FF", "#6366F1", "#EC4899",
                           "#F59E0B", "#10B981", "#2EA6C7", "#8A8F98"]

    override var isFlipped: Bool { true }

    init(settings: AppSettings) {
        self.settings = settings
        super.init(frame: .zero)

        let title = pageTitleLabel("外观")
        addSubview(title)
        let subtitle = SettingRow.label("自由切换浅色（白）/ 深色（黑）主题配色，强调色实时作用于全局", font: Design.Font.pageSubtitle, color: Design.Color.textSecondary)
        addSubview(subtitle)

        let col = makeFormColumn(in: self)
        col.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 18).isActive = true

        // 主题配色（黑白双主题 + 跟随系统）
        themeControl.selectedSegment = AppThemeMode.allCases.firstIndex(of: settings.themeMode) ?? 0
        themeControl.target = self
        themeControl.action = #selector(pickTheme)
        let themeCard = SettingsCard()
        themeCard.addRow(SettingRow.make(title: "主题配色", control: themeControl, subtitle: "一键切换全局浅色或深色界面"))
        addGroup(col, header: "主题", card: themeCard)

        let swatchRow = NSStackView()
        swatchRow.orientation = .horizontal
        swatchRow.spacing = 12
        for hex in presets {
            let swatch = AccentSwatchButton(hex: hex)
            swatch.translatesAutoresizingMaskIntoConstraints = false
            swatch.widthAnchor.constraint(equalToConstant: 30).isActive = true
            swatch.heightAnchor.constraint(equalToConstant: 30).isActive = true
            swatch.target = self
            swatch.action = #selector(pickPreset(_:))
            swatches.append(swatch)
            swatchRow.addArrangedSubview(swatch)
        }
        let swatchWrap = NSView()
        swatchWrap.translatesAutoresizingMaskIntoConstraints = false
        swatchWrap.addSubview(swatchRow)
        swatchRow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            swatchRow.leadingAnchor.constraint(equalTo: swatchWrap.leadingAnchor, constant: 15),
            swatchRow.trailingAnchor.constraint(lessThanOrEqualTo: swatchWrap.trailingAnchor, constant: -15),
            swatchRow.topAnchor.constraint(equalTo: swatchWrap.topAnchor, constant: 14),
            swatchRow.bottomAnchor.constraint(equalTo: swatchWrap.bottomAnchor, constant: -14)
        ])

        colorWell.color = settings.accentColor
        colorWell.target = self
        colorWell.action = #selector(pickCustom)
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true

        let accentCard = SettingsCard()
        accentCard.addRow(swatchWrap)
        accentCard.addRow(SettingRow.make(title: "自定义颜色", control: colorWell, subtitle: "支持取色器任意选色"))
        addGroup(col, header: "强调色", card: accentCard)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: Design.Layout.contentInset),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Design.Layout.contentInset),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Design.Layout.contentInset)
        ])
        refreshSelection()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose),
                                               name: NSWindow.willCloseNotification, object: window)
    }

    @objc private func windowWillClose() {
        colorWell.deactivate()
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible { NSColorPanel.shared.orderOut(nil) }
    }

    @objc private func pickTheme() {
        let index = themeControl.selectedSegment
        guard index >= 0, index < AppThemeMode.allCases.count else { return }
        let mode = AppThemeMode.allCases[index]
        settings.themeMode = mode
        onAccentChanged()
        Toast.show("已切换至\(mode.title)", tone: .success)
    }

    @objc private func pickPreset(_ sender: AccentSwatchButton) {
        settings.accentHex = sender.hex
        colorWell.color = settings.accentColor
        onAccentChanged()
        refreshSelection()
        Toast.show("主题色已更新", tone: .success)
    }

    @objc private func pickCustom() {
        settings.accentColor = colorWell.color
        onAccentChanged()
        refreshSelection()
    }

    private func refreshSelection() {
        let current = settings.accentHex.uppercased()
        swatches.forEach { $0.isCurrent = $0.hex.uppercased() == current }
    }
}

// MARK: - 共享控件

private func pageTitleLabel(_ text: String) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = Design.Font.pageTitle
    label.textColor = Design.Color.textPrimary
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
}

final class SecretKeyField: NSView {
    var onCommit: (() -> Void)?
    var placeholderString: String? {
        didSet { plain.placeholderString = placeholderString; secure.placeholderString = placeholderString }
    }
    var stringValue: String {
        get { revealed ? plain.stringValue : secure.stringValue }
        set { plain.stringValue = newValue; secure.stringValue = newValue }
    }

    private let plain = BareTextField()
    private let secure = BareSecureField()
    private let eye = NSButton()
    private var revealed = false
    private var focused = false
    private var accent: NSColor { Design.Color.accent }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.field
        layer?.borderWidth = 1
        build()
        updateChrome(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        for field in [plain, secure] as [NSTextField] {
            field.target = self
            field.action = #selector(committed)
            field.translatesAutoresizingMaskIntoConstraints = false
            addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -32),
                field.centerYAnchor.constraint(equalTo: centerYAnchor),
                field.heightAnchor.constraint(equalToConstant: 18)
            ])
        }
        plain.onFocusChange = { [weak self] on in self?.setFocused(on) }
        secure.onFocusChange = { [weak self] on in self?.setFocused(on) }
        plain.isHidden = true

        eye.target = self
        eye.action = #selector(toggleReveal)
        eye.isBordered = false
        eye.bezelStyle = .regularSquare
        eye.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: "显示")
        eye.contentTintColor = .secondaryLabelColor
        eye.translatesAutoresizingMaskIntoConstraints = false
        addSubview(eye)
        NSLayoutConstraint.activate([
            eye.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            eye.centerYAnchor.constraint(equalTo: centerYAnchor),
            eye.widthAnchor.constraint(equalToConstant: 22),
            eye.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateChrome(animated: false)
    }

    private func setFocused(_ on: Bool) {
        guard focused != on else { return }
        focused = on
        updateChrome(animated: true)
    }

    private func updateChrome(animated: Bool) {
        let dark = Design.Color.isDark(effectiveAppearance)
        let border = (focused ? accent.withAlphaComponent(0.92) : Design.Color.glassCardBorder(dark: dark)).cgColor
        let bg = Design.Color.subtleFill(dark: dark).cgColor
        if animated {
            let anim = CABasicAnimation(keyPath: "borderColor")
            anim.fromValue = layer?.borderColor
            anim.toValue = border
            anim.duration = 0.18
            layer?.add(anim, forKey: "borderColor")
        }
        layer?.borderColor = border
        layer?.backgroundColor = bg
        layer?.borderWidth = focused ? 1.5 : 0.85
    }

    @objc private func committed() { onCommit?() }

    @objc private func toggleReveal() {
        let value = stringValue
        revealed.toggle()
        plain.stringValue = value
        secure.stringValue = value
        plain.isHidden = !revealed
        secure.isHidden = revealed
        eye.image = NSImage(systemSymbolName: revealed ? "eye" : "eye.slash", accessibilityDescription: nil)
        eye.contentTintColor = revealed ? accent : .secondaryLabelColor
        window?.makeFirstResponder(revealed ? plain : secure)
    }
}

final class BareTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?
    override init(frame frameRect: NSRect) { super.init(frame: frameRect); setupBare() }
    required init?(coder: NSCoder) { super.init(coder: coder); setupBare() }
    private func setupBare() {
        isBordered = false; drawsBackground = false; focusRingType = .none
        font = .systemFont(ofSize: 12, weight: .medium); textColor = .labelColor
        usesSingleLineMode = true; lineBreakMode = .byClipping; cell?.wraps = false; cell?.isScrollable = true
    }
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { onFocusChange?(true) }; return ok }
    override func textDidEndEditing(_ notification: Notification) { super.textDidEndEditing(notification); onFocusChange?(false) }
}

final class BareSecureField: NSSecureTextField {
    var onFocusChange: ((Bool) -> Void)?
    override init(frame frameRect: NSRect) { super.init(frame: frameRect); setupBare() }
    required init?(coder: NSCoder) { super.init(coder: coder); setupBare() }
    private func setupBare() {
        isBordered = false; drawsBackground = false; focusRingType = .none
        font = .systemFont(ofSize: 12, weight: .medium); textColor = .labelColor
        usesSingleLineMode = true; lineBreakMode = .byClipping; cell?.wraps = false; cell?.isScrollable = true
    }
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { onFocusChange?(true) }; return ok }
    override func textDidEndEditing(_ notification: Notification) { super.textDidEndEditing(notification); onFocusChange?(false) }
}

/// 液态玻璃圆形强调色珠：带顶部微光泽与选中光环。
final class AccentSwatchButton: NSButton {
    let hex: String
    var isCurrent = false { didSet { needsDisplay = true } }

    init(hex: String) {
        self.hex = hex
        super.init(frame: .zero)
        title = ""; isBordered = false; wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        let base = NSColor(hexString: hex) ?? .systemBlue
        let circleRect = bounds.insetBy(dx: 3.5, dy: 3.5)
        let circle = NSBezierPath(ovalIn: circleRect)
        let lighter = base.blended(withFraction: 0.22, of: .white) ?? base
        if let grad = NSGradient(starting: lighter, ending: base) {
            grad.draw(in: circle, angle: -90)
        } else {
            base.setFill()
            circle.fill()
        }
        NSColor.white.withAlphaComponent(0.35).setStroke()
        circle.lineWidth = 0.75
        circle.stroke()

        if isCurrent {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            base.setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }
    }
}

/// 带水平内边距与垂直居中的单行输入单元，消除文字贴左上角的问题。
final class PaddedTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let inset = rect.insetBy(dx: 10, dy: 0)
        let textH = cellSize(forBounds: inset).height
        let y = inset.minY + max(0, (inset.height - textH) / 2)
        return NSRect(x: inset.minX, y: y, width: inset.width, height: min(textH, inset.height))
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

/// 液态玻璃文本输入框：自适应浅/深底色 + 内边距垂直居中 + 聚焦主题色边框。
final class GlassTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { PaddedTextFieldCell.self }
        set {}
    }

    override init(frame frameRect: NSRect) { super.init(frame: frameRect); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    private func setup() {
        isBordered = false; drawsBackground = false; focusRingType = .none
        usesSingleLineMode = true; lineBreakMode = .byTruncatingMiddle
        cell?.wraps = false; cell?.isScrollable = true
        font = .systemFont(ofSize: 12, weight: .medium)
        textColor = Design.Color.textPrimary
        wantsLayer = true
        layer?.cornerRadius = Design.Radius.field
        layer?.borderWidth = 0.85
        refreshChrome(focused: false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChrome(focused: window?.firstResponder === currentEditor())
    }

    private func refreshChrome(focused: Bool) {
        let dark = Design.Color.isDark(effectiveAppearance)
        layer?.backgroundColor = Design.Color.subtleFill(dark: dark).cgColor
        layer?.borderColor = (focused ? Design.Color.accent.withAlphaComponent(0.85)
                                      : Design.Color.glassCardBorder(dark: dark)).cgColor
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { refreshChrome(focused: true) }
        return result
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        refreshChrome(focused: false)
    }
}

// MARK: - CaptureAction 图标与短文案

private extension CaptureAction {
    var symbolName: String {
        switch self {
        case .screenshotCopy: return "camera.viewfinder"
        case .screenshotSave: return "square.and.arrow.down"
        case .screenshotSaveAndCopy: return "doc.on.clipboard"
        case .ocrCopy: return "text.viewfinder"
        case .translate: return "character.bubble"
        case .pickColor: return "eyedropper"
        }
    }

    var shortHint: String {
        switch self {
        case .screenshotCopy: return "框选复制图片"
        case .screenshotSave: return "框选保存 PNG"
        case .screenshotSaveAndCopy: return "保存同时复制"
        case .ocrCopy: return "识别提取文字"
        case .translate: return "原位覆盖译文"
        case .pickColor: return "拾取 HEX 色值"
        }
    }
}

private extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        color.set()
        let rect = NSRect(origin: .zero, size: size)
        rect.fill(using: .sourceOver)
        draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)
        image.unlockFocus()
        return image
    }
}
