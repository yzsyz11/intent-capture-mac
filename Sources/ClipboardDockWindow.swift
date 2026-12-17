import AppKit
import Carbon
import ApplicationServices

final class ClipboardDockWindow: NSPanel {
    private let store: ClipboardHistoryStore
    private let dockView: ClipboardDockView
    private var outsideMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var editorPanel: ClipboardDockEditorPanel?
    var onOpenSettings: (() -> Void)?
    /// 呼出 Dock 前的前台 App，用于「点击条目回填到输入框」。
    private var previousApp: NSRunningApplication?
    /// 中键按下瞬间（环形菜单出现之前）记录的前台 App。环形菜单路径下，呼出 Dock 时本 App 可能已在前台，
    /// 此时用这个更早、更可靠的记录。由 MouseEventMonitor 在中键按下时写入。
    static var lastForegroundApp: NSRunningApplication?
    /// 仅在「真·选中条目」时置真，避免点外部关闭也触发回填。
    var pasteRequested = false

    init(store: ClipboardHistoryStore) {
        self.store = store
        self.dockView = ClipboardDockView(store: store)
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(screen.width - 48, 1160)
        let size = CGSize(width: width, height: 182)
        let rect = CGRect(x: screen.midX - width / 2, y: screen.minY + 18, width: size.width, height: size.height)
        super.init(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        // macOS 26+ NSGlassEffectView 自带原生液态玻璃投影与曲率裁剪；
        // 叠加窗口级 hasShadow 会产生多余外框/不规则黑边，故仅在旧版磨砂下开启窗口阴影。
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            hasShadow = false
        } else {
            hasShadow = true
        }
        #else
        hasShadow = true
        #endif
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        dockView.frame.size = size
        contentView = ControlSurface.wrap(dockView, radius: 26, material: .underWindowBackground)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func toggle() {
        isVisible ? hideDock() : showDock()
    }

    func showDock() {
        // 选定"上一个 App"：
        // - 全局快捷键路径：本 App 未激活，frontmostApplication 就是目标 App。
        // - 中键环形菜单路径：呼出时本 App 可能已在前台，改用中键按下瞬间记录的 lastForegroundApp。
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != selfPID {
            previousApp = front
        } else {
            previousApp = Self.lastForegroundApp
        }
        pasteRequested = false
        positionAboveDock()
        dockView.resetKeyboardFocus()
        dockView.reload()
        makeKeyAndOrderFront(nil)
        startDismissMonitors()
    }

    func refresh() {
        dockView.reload()
    }

    func hideDock(animated: Bool = false) {
        guard animated else {
            finishHide()
            return
        }
        // 复制动效结束后整条 Dock 直接淡出，避免"先露出清晰 Dock 再关"的闪烁。
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.finishHide()
            self?.alphaValue = 1   // 复位供下次呼出
        })
    }

    private func finishHide() {
        closeEditor()
        stopDismissMonitors()
        orderOut(nil)
        if pasteRequested {
            pasteRequested = false
            pasteIntoPreviousAppIfEnabled()
        }
    }

    /// 选中条目后：若前台 App 当前聚焦的是可编辑输入框，直接合成 ⌘V 填入；否则维持「仅复制」。
    private func pasteIntoPreviousAppIfEnabled() {
        guard AppSettings.shared.clipboardPasteIntoField else { return }
        guard let app = previousApp,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        // 关键：先把原前台 App 重新激活拿回焦点，等焦点稳定后再判定 + 合成粘贴。
        // 否则 Dock 刚收起时焦点元素可能读到空，被误判为「非输入框」而降级只复制。
        app.activate(options: [.activateIgnoringOtherApps])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard Self.focusedElementIsEditable(pid: app.processIdentifier) else { return }
            Self.synthesizePaste()
        }
    }

    /// 用辅助功能读目标 App 的焦点元素，判断是否可编辑文本（读不到即视为不可编辑，安全降级为仅复制）。
    private static func focusedElementIsEditable(pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        // Electron/Chromium 类应用默认不暴露网页 AX 树，先请求开启，让 contenteditable 输入框可被读到。
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focusedElement = focused else { return false }
        let element = focusedElement as! AXUIElement

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleRef as? String) ?? "nil"
        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef)
        let subrole = (subroleRef as? String) ?? "nil"

        let textRoles: Set<String> = [
            kAXTextFieldRole as String, kAXTextAreaRole as String,
            kAXComboBoxRole as String, "AXSearchField"
        ]
        let textSubroles: Set<String> = ["AXSecureTextField", "AXSearchField"]

        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
        // 文本类元素普遍支持"选中范围"属性——用它兜底覆盖 contenteditable 等未报标准 role 的输入框。
        var selRange: CFTypeRef?
        let hasSelection = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &selRange) == .success

        return textRoles.contains(role) || textSubroles.contains(subrole) || settable.boolValue || hasSelection
    }

    /// 合成一次 ⌘V，投递到系统会话事件流（前台 App 接收）。
    private static func synthesizePaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cgSessionEventTap)
        up?.post(tap: .cgSessionEventTap)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            if dockView.handleEscape() { return }
            hideDock()
            return
        }
        if dockView.handleKeyNavigation(event) { return }
        super.keyDown(with: event)
    }

    private func positionAboveDock() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }

        let visible = screen.visibleFrame
        let width = min(visible.width - 48, 1160)
        let height: CGFloat = 182
        // Dock 上方：visibleFrame.minY 会避开底部 Dock 占用区域。
        let y = visible.minY + 18
        setFrame(CGRect(x: visible.midX - width / 2, y: y, width: width, height: height), display: true)
    }

    private func startDismissMonitors() {
        stopDismissMonitors()
        outsideMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.hideIfMouseIsOutsideDock()
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.hideIfMouseIsOutsideDock()
            return event
        }
    }

    private func stopDismissMonitors() {
        if let outsideMouseMonitor { NSEvent.removeMonitor(outsideMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        outsideMouseMonitor = nil
        localMouseMonitor = nil
    }

    private func hideIfMouseIsOutsideDock() {
        guard isVisible else { return }
        let point = NSEvent.mouseLocation
        let isInsideEditor = editorPanel?.frame.insetBy(dx: -2, dy: -2).contains(point) ?? false
        if !frame.insetBy(dx: -2, dy: -2).contains(point), !isInsideEditor {
            hideDock()
        }
    }

    fileprivate func showEditor(for item: ClipboardHistoryItem, anchor: CGPoint) {
        closeEditor()
        let panel = ClipboardDockEditorPanel(
            item: item,
            onSave: { [weak self] text in
                guard let self else { return }
                self.store.update(item, newText: text)
                let panelFrame = self.editorPanel?.frame ?? CGRect(x: anchor.x, y: self.frame.maxY, width: 0, height: 0)
                let feedbackPoint = CGPoint(x: panelFrame.midX, y: panelFrame.maxY)
                self.closeEditor()
                self.dockView.reload()
                ClipboardDockFeedback.show(message: "已保存 · \(item.kind.categoryTitle)", tone: .success, anchor: feedbackPoint)
            },
            onCancel: { [weak self] in self?.closeEditor() }
        )
        editorPanel = panel
        addChildWindow(panel, ordered: .above)
        panel.show(above: frame, centeredAt: anchor.x)
    }

    private func closeEditor() {
        guard let editorPanel else { return }
        removeChildWindow(editorPanel)
        editorPanel.close()
        self.editorPanel = nil
    }

    fileprivate func requestOpenSettings() {
        hideDock()
        onOpenSettings?()
    }

}

final class ClipboardDockView: NSView, NSSearchFieldDelegate {
    private let store: ClipboardHistoryStore
    private let scrollView = HorizontalWheelScrollView()
    private let stripView = ClipboardCardStripView()
    private let title = NSTextField(labelWithString: "剪贴板拓展坞")
    private let subtitle = NSTextField(labelWithString: ClipboardDockView.browseHint)
    private let emptyLabel = NSTextField(labelWithString: "复制文字、截图或色值后，会出现在这里")
    private let searchButton = DockSymbolButton(symbolName: "magnifyingglass", tooltip: "搜索")
    private let settingsButton = DockSymbolButton(symbolName: "gearshape", tooltip: "设置")
    private let closeButton = DockSymbolButton(symbolName: "xmark", tooltip: "关闭")
    private let clearButton = DockSymbolButton(symbolName: "trash", tooltip: "选择删除")
    private let indicatorView = ScrollIndicatorView(frame: .zero)
    private let selectAllButton = DockTextButton(title: "全选", target: nil, action: nil)
    private let cancelDeleteButton = DockTextButton(title: "取消", target: nil, action: nil)
    private let confirmDeleteButton = DockTextButton(title: "删除（0）", target: nil, action: nil)
    private let cancelSearchButton = DockTextButton(title: "取消", target: nil, action: nil)
    private let searchField = NSSearchField()
    private let filterControl = NSSegmentedControl(
        labels: ["全部", "文字", "图片", "链接", "颜色"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private var selectionState = ClipboardDockSelectionState()
    private var isSearching = false
    private var searchQuery = ""
    private var activeKindFilter: ClipboardHistoryKind?
    private var displayedItems: [ClipboardHistoryItem] = []
    private var focusedIndex: Int?
    private static let browseHint = "⌘D 呼出 · ↑↓ 选择 · ↵ 复制 · 1-9 直选"
    private var dockWindow: ClipboardDockWindow? { window as? ClipboardDockWindow }
    private var scrollGeneration = 0

    init(store: ClipboardHistoryStore) {
        self.store = store
        super.init(frame: CGRect(x: 0, y: 0, width: 1160, height: 182))
        wantsLayer = true
        build()
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload() {
        let items = filteredItems()
        displayedItems = items
        if let idx = focusedIndex {
            focusedIndex = items.isEmpty ? nil : min(idx, items.count - 1)
        }
        stripView.configure(
            items: items,
            store: store,
            onToggleDeletion: { [weak self] id in self?.toggleDeletionSelection(id: id) },
            onEdit: { [weak self] item, anchor in self?.requestEdit(item: item, anchor: anchor) }
        )
        stripView.setDeletionState(isActive: selectionState.isActive, selectedIDs: selectionState.selectedIDs)
        stripView.setKeyboardFocus(focusedIndex)
        if store.items.isEmpty {
            emptyLabel.stringValue = "复制文字、截图或色值后，会出现在这里"
            emptyLabel.isHidden = false
        } else if items.isEmpty {
            emptyLabel.stringValue = "没有匹配的剪贴内容"
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }
        needsDisplay = true
        indicatorView.refresh()
        updateDeletionControls()
    }

    func resetKeyboardFocus() {
        focusedIndex = nil
    }

    // 浏览态下的键盘导航；搜索框聚焦时不拦截（交给输入框）。返回是否已处理。
    func handleKeyNavigation(_ event: NSEvent) -> Bool {
        if window?.firstResponder is NSText { return false }
        switch Int(event.keyCode) {
        case kVK_LeftArrow, kVK_UpArrow:
            moveKeyboardFocus(by: -1)
            return true
        case kVK_RightArrow, kVK_DownArrow:
            moveKeyboardFocus(by: 1)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            activateKeyboardFocus()
            return true
        default:
            if let chars = event.charactersIgnoringModifiers,
               let n = Int(chars), n >= 1, n <= 9 {
                selectByNumber(n)
                return true
            }
            return false
        }
    }

    private func moveKeyboardFocus(by delta: Int) {
        guard !displayedItems.isEmpty else { return }
        let next: Int
        if let current = focusedIndex {
            next = max(0, min(displayedItems.count - 1, current + delta))
        } else {
            next = delta > 0 ? 0 : displayedItems.count - 1
        }
        focusedIndex = next
        if let rect = stripView.setKeyboardFocus(next) {
            scrollCardIntoView(rect)
        }
    }

    private func activateKeyboardFocus() {
        guard let idx = focusedIndex else { return }
        stripView.activateCard(at: idx)
    }

    private func selectByNumber(_ n: Int) {
        let idx = n - 1
        guard idx >= 0, idx < displayedItems.count else { return }
        focusedIndex = idx
        stripView.setKeyboardFocus(idx)
        stripView.activateCard(at: idx)
    }

    private func scrollCardIntoView(_ rect: CGRect) {
        let clip = scrollView.contentView
        let visible = clip.bounds
        var targetX = visible.origin.x
        if rect.minX < visible.minX {
            targetX = rect.minX - 8
        } else if rect.maxX > visible.maxX {
            targetX = rect.maxX - visible.width + 8
        }
        let maxX = max((scrollView.documentView?.bounds.width ?? 0) - visible.width, 0)
        targetX = min(max(targetX, 0), maxX)
        clip.scroll(to: CGPoint(x: targetX, y: 0))
        scrollView.reflectScrolledClipView(clip)
        indicatorView.refresh()
    }

    // 按搜索词（匹配 preview / detail）与类型联合过滤；空条件返回全部。
    private func filteredItems() -> [ClipboardHistoryItem] {
        var items = store.items
        if let kind = activeKindFilter {
            items = items.filter { $0.kind == kind }
        }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            items = items.filter {
                $0.preview.lowercased().contains(query) || $0.detail.lowercased().contains(query)
            }
        }
        return items
    }

    func handleEscape() -> Bool {
        if selectionState.isActive {
            cancelDeletionMode()
            return true
        }
        if isSearching {
            exitSearch()
            return true
        }
        return false
    }

    @objc private func toggleSearch() {
        if isSearching {
            exitSearch()
        } else {
            isSearching = true
            needsLayout = true
            refreshHeaderChrome()
            window?.makeFirstResponder(searchField)
        }
    }

    @objc private func cancelSearch() {
        exitSearch()
    }

    private func exitSearch() {
        isSearching = false
        searchQuery = ""
        searchField.stringValue = ""
        activeKindFilter = nil
        filterControl.selectedSegment = 0
        window?.makeFirstResponder(nil)
        needsLayout = true
        refreshHeaderChrome()
        reload()
    }

    @objc private func filterChanged() {
        switch filterControl.selectedSegment {
        case 1: activeKindFilter = .text
        case 2: activeKindFilter = .image
        case 3: activeKindFilter = .link
        case 4: activeKindFilter = .color
        default: activeKindFilter = nil
        }
        reload()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSSearchField) === searchField else { return }
        searchQuery = searchField.stringValue
        reload()
    }

    override func layout() {
        super.layout()
        title.frame = CGRect(x: 24, y: bounds.height - 38, width: 150, height: 22)
        closeButton.frame = CGRect(x: bounds.width - 44, y: bounds.height - 39, width: 24, height: 24)
        settingsButton.frame = CGRect(x: bounds.width - 76, y: bounds.height - 39, width: 24, height: 24)
        searchButton.frame = CGRect(x: bounds.width - 108, y: bounds.height - 39, width: 24, height: 24)
        clearButton.frame = CGRect(x: bounds.width - 140, y: bounds.height - 39, width: 24, height: 24)
        confirmDeleteButton.frame = CGRect(x: bounds.width - 112, y: bounds.height - 41, width: 92, height: 26)
        cancelDeleteButton.frame = CGRect(x: bounds.width - 174, y: bounds.height - 41, width: 54, height: 26)
        selectAllButton.frame = CGRect(x: bounds.width - 236, y: bounds.height - 41, width: 54, height: 26)
        // 搜索簇右对齐：… [搜索框] [类型筛选] [取消]
        cancelSearchButton.frame = CGRect(x: bounds.width - 20 - 52, y: bounds.height - 41, width: 52, height: 26)
        filterControl.frame = CGRect(x: cancelSearchButton.frame.minX - 8 - 230, y: bounds.height - 40, width: 230, height: 26)
        searchField.frame = CGRect(x: filterControl.frame.minX - 8 - 190, y: bounds.height - 40, width: 190, height: 26)
        // 搜索时把副标题宽度压到搜索框左侧，避免与搜索簇重叠；平时用全宽。
        let subtitleWidth = isSearching ? max(120, searchField.frame.minX - 8 - 158) : 360
        subtitle.frame = CGRect(x: 158, y: bounds.height - 35, width: subtitleWidth, height: 17)
        scrollView.frame = CGRect(x: 20, y: 25, width: bounds.width - 40, height: 108)
        emptyLabel.frame = CGRect(x: 24, y: 70, width: bounds.width - 48, height: 24)
        indicatorView.frame = CGRect(x: bounds.midX - 90, y: 16, width: 180, height: 4)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawContentBand()
    }

    private func drawContentBand() {
        let dark = Design.Color.isDark(effectiveAppearance)
        let band = CGRect(x: 14, y: 12, width: bounds.width - 28, height: 124)
        let bandPath = NSBezierPath(roundedRect: band, xRadius: 16, yRadius: 16)
        (dark ? NSColor.white.withAlphaComponent(0.03)
              : NSColor.black.withAlphaComponent(0.025)).setFill()
        bandPath.fill()
    }

    private func build() {
        indicatorView.metricsProvider = { [weak self] in
            self?.scrollMetrics() ?? (progress: 0, visibleRatio: 1, canScroll: false)
        }
        addSubview(indicatorView)
        scrollView.onScroll = { [weak self] in
            guard let self else { return }
            // Only the small indicator layer needs to move every frame — invalidating
            // the whole 1160x182 panel here was the actual cause of scroll jank.
            self.indicatorView.refresh()
            // 滚动期间抑制 hover（卡片从光标下滑过会反复 enter/exit，一闪一闪）；
            // 停止滚动 0.14s 后再对光标正下方的卡评估一次 hover。
            self.stripView.beginScrollSuppression()
            self.scrollGeneration += 1
            let generation = self.scrollGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                guard let self, self.scrollGeneration == generation else { return }
                let mouse = self.window?.mouseLocationOutsideOfEventStream ?? .zero
                self.stripView.endScrollSuppression(mouseInWindow: mouse)
            }
        }

        title.font = .systemFont(ofSize: 15.5, weight: .semibold)
        title.textColor = .labelColor
        addSubview(title)

        subtitle.font = .systemFont(ofSize: 11.5, weight: .regular)
        subtitle.textColor = .secondaryLabelColor
        addSubview(subtitle)

        closeButton.target = self
        closeButton.action = #selector(closePanel)
        closeButton.autoresizingMask = [.minXMargin, .minYMargin]
        addSubview(closeButton)

        settingsButton.target = self
        settingsButton.action = #selector(openSettings)
        settingsButton.autoresizingMask = [.minXMargin, .minYMargin]
        addSubview(settingsButton)

        searchButton.target = self
        searchButton.action = #selector(toggleSearch)
        searchButton.autoresizingMask = [.minXMargin, .minYMargin]
        addSubview(searchButton)

        searchField.isHidden = true
        searchField.placeholderString = "搜索剪贴内容"
        searchField.delegate = self
        searchField.sendsWholeSearchString = false
        searchField.focusRingType = .none
        addSubview(searchField)

        filterControl.isHidden = true
        filterControl.selectedSegment = 0
        filterControl.segmentDistribution = .fillEqually
        filterControl.target = self
        filterControl.action = #selector(filterChanged)
        addSubview(filterControl)

        cancelSearchButton.isHidden = true
        cancelSearchButton.target = self
        cancelSearchButton.action = #selector(cancelSearch)
        addSubview(cancelSearchButton)

        clearButton.target = self
        clearButton.action = #selector(enterDeletionMode)
        clearButton.autoresizingMask = [.minXMargin, .minYMargin]
        addSubview(clearButton)

        selectAllButton.target = self
        selectAllButton.action = #selector(selectAllForDeletion)
        selectAllButton.isHidden = true
        addSubview(selectAllButton)

        cancelDeleteButton.target = self
        cancelDeleteButton.action = #selector(cancelDeletionMode)
        cancelDeleteButton.isHidden = true
        addSubview(cancelDeleteButton)

        confirmDeleteButton.target = self
        confirmDeleteButton.action = #selector(confirmDeletion)
        confirmDeleteButton.contentTintColor = .systemRed
        confirmDeleteButton.isHidden = true
        addSubview(confirmDeleteButton)

        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.documentView = stripView
        addSubview(scrollView)

        emptyLabel.alignment = .center
        emptyLabel.font = .systemFont(ofSize: 13, weight: .medium)
        emptyLabel.textColor = .labelColor
        addSubview(emptyLabel)
    }

    @objc private func closePanel() {
        dockWindow?.hideDock()
    }

    @objc private func openSettings() {
        dockWindow?.requestOpenSettings()
    }

    @objc private func enterDeletionMode() {
        selectionState.enter()
        updateDeletionControls()
    }

    @objc private func selectAllForDeletion() {
        // 若正在筛选，只全选当前可见（已过滤）的卡片。
        selectionState.selectAll(ids: filteredItems().map(\.id))
        updateDeletionControls()
    }

    @objc private func cancelDeletionMode() {
        selectionState.cancel()
        updateDeletionControls()
    }

    @objc private func confirmDeletion() {
        let ids = selectionState.selectedIDs
        guard !ids.isEmpty else { return }
        let count = ids.count
        let mouse = NSEvent.mouseLocation
        let anchor = CGPoint(x: window?.frame.midX ?? mouse.x, y: window?.frame.maxY ?? mouse.y)
        selectionState.cancel()
        updateDeletionControls()
        store.delete(ids: ids)
        ClipboardDockFeedback.show(message: "已删除 · \(count) 项", tone: .delete, anchor: anchor)
    }

    private func toggleDeletionSelection(id: String) {
        selectionState.toggle(id: id)
        updateDeletionControls()
    }

    private func requestEdit(item: ClipboardHistoryItem, anchor: CGPoint) {
        guard !selectionState.isActive else { return }
        dockWindow?.showEditor(for: item, anchor: anchor)
    }

    private func updateDeletionControls() {
        let isDeleting = selectionState.isActive
        refreshHeaderChrome()
        confirmDeleteButton.title = "删除（\(selectionState.selectedIDs.count)）"
        confirmDeleteButton.isEnabled = !selectionState.selectedIDs.isEmpty
        subtitle.stringValue = isDeleting ? "选择要删除的卡片，确认后才会删除" : Self.browseHint
        stripView.setDeletionState(isActive: isDeleting, selectedIDs: selectionState.selectedIDs)
    }

    // 统一管理头部控件可见性：删除模式与搜索模式互斥，删除时优先。
    // 搜索时保留标题与提示（右侧空间足够），仅用搜索簇替换右侧图标簇。
    private func refreshHeaderChrome() {
        let isDeleting = selectionState.isActive
        let searching = isSearching && !isDeleting
        title.isHidden = false
        subtitle.isHidden = false
        // 右侧图标簇：删除模式或搜索模式下让位。
        searchButton.isHidden = isDeleting || searching
        settingsButton.isHidden = isDeleting || searching
        closeButton.isHidden = isDeleting || searching
        clearButton.isHidden = isDeleting || searching
        // 搜索簇。
        searchField.isHidden = !searching
        filterControl.isHidden = !searching
        cancelSearchButton.isHidden = !searching
        // 删除簇。
        selectAllButton.isHidden = !isDeleting
        cancelDeleteButton.isHidden = !isDeleting
        confirmDeleteButton.isHidden = !isDeleting
    }

    private func scrollMetrics() -> (progress: CGFloat, visibleRatio: CGFloat, canScroll: Bool) {
        guard let documentView = scrollView.documentView else {
            return (0, 1, false)
        }
        let contentWidth = documentView.bounds.width
        let visibleWidth = scrollView.contentView.bounds.width
        guard contentWidth > visibleWidth, visibleWidth > 0 else {
            return (0, 1, false)
        }
        let maxOffset = contentWidth - visibleWidth
        let offset = min(max(scrollView.contentView.bounds.minX, 0), maxOffset)
        return (offset / maxOffset, visibleWidth / contentWidth, true)
    }
}

// Backed by CALayers instead of Core Graphics draw(_:) so a scroll-driven position
// update is a cheap GPU-composited layer move, not a full redraw of this view.
final class ScrollIndicatorView: NSView {
    private let trackLayer = CALayer()
    private let thumbLayer = CALayer()
    var metricsProvider: (() -> (progress: CGFloat, visibleRatio: CGFloat, canScroll: Bool))?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        trackLayer.backgroundColor = NSColor.black.withAlphaComponent(0.24).cgColor
        layer?.addSublayer(trackLayer)
        thumbLayer.backgroundColor = NSColor.white.withAlphaComponent(0.92).cgColor
        layer?.addSublayer(thumbLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        trackLayer.frame = bounds
        trackLayer.cornerRadius = bounds.height / 2
        thumbLayer.cornerRadius = bounds.height / 2
        refresh()
    }

    func refresh() {
        let metrics = metricsProvider?() ?? (progress: 0, visibleRatio: 1, canScroll: false)
        let thumbWidth = max(36, bounds.width * metrics.visibleRatio)
        let thumbX = (bounds.width - thumbWidth) * metrics.progress
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.frame = CGRect(x: thumbX, y: 0, width: thumbWidth, height: bounds.height)
        // 可滚动时用主题色，不可滚动时淡出为中性白。
        thumbLayer.backgroundColor = metrics.canScroll
            ? NSColor.dockAccent.withAlphaComponent(0.95).cgColor
            : NSColor.white.withAlphaComponent(0.32).cgColor
        CATransaction.commit()
    }
}

final class HorizontalWheelScrollView: NSScrollView {
    var onScroll: (() -> Void)?
    private var momentumTimer: Timer?
    private var velocity: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        let horizontalIntent = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
        let rawDelta = horizontalIntent ? event.scrollingDeltaX : event.scrollingDeltaY
        // scrollingDeltaY is positive when the user scrolls up/left with natural
        // scrolling on; our content offset needs the opposite sign to track the gesture.
        let signedDelta = -rawDelta

        if event.hasPreciseScrollingDeltas {
            // Trackpad already streams smooth per-frame deltas, including its own
            // momentum phase after the finger lifts — just follow it directly.
            stopMomentum()
            scrollHorizontally(by: signedDelta * 1.8)
        } else {
            // A mechanical mouse wheel reports large discrete notches; snapping the
            // content by the full notch each time feels stuttery. Feed the notch into
            // a velocity that a decay timer glides smoothly instead.
            velocity += signedDelta * 15
            startMomentumIfNeeded()
        }
    }

    private func startMomentumIfNeeded() {
        guard momentumTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            guard abs(self.velocity) > 0.5 else {
                timer.invalidate()
                self.momentumTimer = nil
                self.velocity = 0
                return
            }
            self.scrollHorizontally(by: self.velocity)
            self.velocity *= 0.85
        }
        momentumTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopMomentum() {
        momentumTimer?.invalidate()
        momentumTimer = nil
        velocity = 0
    }

    func scrollHorizontally(by delta: CGFloat) {
        guard let documentView else { return }
        let clip = contentView
        let maxX = max(documentView.bounds.width - clip.bounds.width, 0)
        let nextX = min(max(clip.bounds.origin.x + delta, 0), maxX)
        clip.scroll(to: CGPoint(x: nextX, y: 0))
        reflectScrolledClipView(clip)
        onScroll?()
    }
}

final class ClipboardCardStripView: NSView {
    private var cardViews: [ClipboardCardView] = []

    func configure(
        items: [ClipboardHistoryItem],
        store: ClipboardHistoryStore,
        onToggleDeletion: @escaping (String) -> Void,
        onEdit: @escaping (ClipboardHistoryItem, CGPoint) -> Void
    ) {
        cardViews.forEach { $0.removeFromSuperview() }
        cardViews = items.map { item in
            let card = ClipboardCardView(item: item, store: store)
            card.onToggleDeletion = { onToggleDeletion(item.id) }
            card.onEdit = onEdit
            return card
        }
        cardViews.forEach(addSubview)
        needsLayout = true
    }

    func setDeletionState(isActive: Bool, selectedIDs: Set<String>) {
        cardViews.forEach { card in
            card.setDeletionState(isActive: isActive, isSelected: selectedIDs.contains(card.itemID))
        }
    }

    /// 设置键盘聚焦卡片，返回其在条内的 frame 供滚动到可见区。
    @discardableResult
    func setKeyboardFocus(_ index: Int?) -> CGRect? {
        for (i, card) in cardViews.enumerated() {
            card.isKeyboardFocused = (i == index)
        }
        guard let index, index >= 0, index < cardViews.count else { return nil }
        return cardViews[index].frame
    }

    func activateCard(at index: Int) {
        guard index >= 0, index < cardViews.count else { return }
        cardViews[index].activateFromKeyboard()
    }

    // 滚动开始：抑制所有卡片的 hover，避免卡片从光标下滑过时反复 enter/exit 抖动。
    func beginScrollSuppression() {
        cardViews.forEach { $0.suppressHover = true }
    }

    // 滚动结束：解除抑制，只对光标正下方那张卡重新点亮 hover。
    func endScrollSuppression(mouseInWindow point: CGPoint) {
        for card in cardViews {
            card.suppressHover = false
            let local = card.convert(point, from: nil)
            if card.bounds.contains(local) {
                card.hoverEnter(at: local)
            }
        }
    }

    override func layout() {
        super.layout()
        let cardWidth: CGFloat = 180
        let gap: CGFloat = 12
        var x: CGFloat = 4
        for card in cardViews {
            card.frame = CGRect(x: x, y: 2, width: cardWidth, height: 98)
            x += cardWidth + gap
        }
        frame.size = CGSize(width: max(x + 8, superview?.bounds.width ?? x), height: 104)
    }

    override var isFlipped: Bool { true }
}

final class ClipboardCardView: NSView {
    private let item: ClipboardHistoryItem
    private let store: ClipboardHistoryStore
    private let previewButton = ClipboardPreviewButton()
    private let pinButton: DockSymbolButton
    private let editButton = DockSymbolButton(symbolName: "pencil", tooltip: "编辑完整内容")
    private var isHovering = false
    private var isCopied = false
    private var isDeletionMode = false
    private var isSelectedForDeletion = false
    private var isCopying = false
    private var dragStart: CGPoint?
    private var isDragging = false
    private let dragSlop: CGFloat = 4
    private let deleteThreshold: CGFloat = 60   // 上拖超过此距离即删除
    var isKeyboardFocused = false {
        didSet { if oldValue != isKeyboardFocused { needsDisplay = true } }
    }
    var onToggleDeletion: (() -> Void)?
    var onEdit: ((ClipboardHistoryItem, CGPoint) -> Void)?
    var itemID: String { item.id }
    private var dockWindow: ClipboardDockWindow? { window as? ClipboardDockWindow }

    init(item: ClipboardHistoryItem, store: ClipboardHistoryStore) {
        self.item = item
        self.store = store
        self.pinButton = DockSymbolButton(symbolName: item.isPinned ? "pin.fill" : "pin", tooltip: item.isPinned ? "取消固定" : "固定到前面")
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = "单击立即复制并收起，编辑请使用按钮或右键菜单"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("复制\(item.kind.categoryTitle)：\(item.cardPreviewText(maxCharacters: 48))")
        setAccessibilityHelp("单击立即复制；删除模式下切换选择")
        setAccessibilityIdentifier("clipboard-card-\(item.id)")
        pinButton.target = self
        pinButton.action = #selector(togglePinned)
        pinButton.contentTintColor = item.isPinned ? .systemOrange : .secondaryLabelColor
        addSubview(pinButton)
        previewButton.target = self
        previewButton.action = #selector(previewItem)
        addSubview(previewButton)
        if item.kind != .image {
            editButton.target = self
            editButton.action = #selector(requestEdit)
            addSubview(editButton)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self))
    }

    override func layout() {
        super.layout()
        previewButton.frame = CGRect(x: bounds.width - 56, y: 8, width: 44, height: 22)
        pinButton.frame = CGRect(x: bounds.width - 86, y: 8, width: 22, height: 22)
        editButton.frame = CGRect(x: bounds.width - 116, y: 8, width: 22, height: 22)
    }

    override func mouseEntered(with event: NSEvent) {
        guard !suppressHover else { return }
        hoverEnter(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        guard !suppressHover, isHovering, !isDeletionMode, !isCopying else { return }
        updateTilt(at: convert(event.locationInWindow, from: nil), animated: false)
    }

    override func mouseExited(with event: NSEvent) {
        hoverExit()
    }

    // hover 进入/退出抽成方法，供 mouse 事件与滚动结束后的重新评估复用。
    func hoverEnter(at point: CGPoint) {
        isHovering = true
        needsDisplay = true
        guard !isDeletionMode, !isCopying else { return }
        raiseShadow(true)
        updateTilt(at: point, animated: true)
    }

    func hoverExit() {
        guard isHovering else { return }
        isHovering = false
        needsDisplay = true
        raiseShadow(false)
        resetTilt()
    }

    // 滚动期间由外部置位，屏蔽 mouseEntered 造成的反复 hover 抖动。
    var suppressHover = false {
        didSet {
            guard suppressHover, isHovering else { return }
            hoverExit()
        }
    }

    // 整卡跟随鼠标做轻微 3D 倾斜 + 微抬 + 阴影，营造漂浮感（不拆卡片结构）。
    private let maxTilt: CGFloat = 7 * .pi / 180
    private let hoverScale: CGFloat = 1.04

    private func updateTilt(at point: CGPoint, animated: Bool) {
        guard let layer, bounds.width > 0, bounds.height > 0 else { return }
        let nx = (point.x / bounds.width) * 2 - 1         // -1(左) … 1(右)
        let ny = (point.y / bounds.height) * 2 - 1        // -1(下) … 1(上)
        var t = CATransform3DIdentity
        t.m34 = -1 / 600                                  // 透视
        t = CATransform3DRotate(t, -maxTilt * ny, 1, 0, 0) // 光标上下 → 绕 X（朝光标翘）
        t = CATransform3DRotate(t, maxTilt * nx, 0, 1, 0)  // 光标左右 → 绕 Y
        t = CATransform3DScale(t, hoverScale, hoverScale, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated { CATransaction.setAnimationDuration(0.12) }
        layer.transform = t
        CATransaction.commit()
    }

    private func resetTilt() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }

    private func raiseShadow(_ up: Bool) {
        guard let layer else { return }
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowPath = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 10, cornerHeight: 10, transform: nil)
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        layer.shadowOpacity = up ? 0.35 : 0
        layer.shadowRadius = up ? 9 : 0
        layer.shadowOffset = up ? CGSize(width: 0, height: -3) : .zero
        CATransaction.commit()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        if isDeletionMode {
            onToggleDeletion?()
            return
        }
        // 记录起点，把「点击=复制」的判定推迟到 mouseUp，以便区分点击与拖动。
        dragStart = event.locationInWindow
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDeletionMode, let start = dragStart, !isCopying else { return }
        let dx = event.locationInWindow.x - start.x
        let dy = event.locationInWindow.y - start.y   // 上拖为正
        if !isDragging {
            guard hypot(dx, dy) > dragSlop else { return }
            isDragging = true
            resetTilt()   // 进入拖动，取消 hover 倾斜
        }
        let travel = max(dy, -10)                       // 上拖为正，下拖只给一点点阻尼
        let progress = min(max(travel / deleteThreshold, 0), 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // 卡片 layer 随翻转父视图几何翻转（+y 向下），上拖要向上移动须取负号。
        layer?.transform = CATransform3DMakeTranslation(0, -travel, 0)
        layer?.opacity = Float(1 - progress * 0.35)     // 越接近删除越淡
        CATransaction.commit()
    }

    override func mouseUp(with event: NSEvent) {
        guard !isDeletionMode, let start = dragStart else { return }
        dragStart = nil
        if !isDragging {
            performCopyAndClose()   // 真·点击
            return
        }
        isDragging = false
        let dy = event.locationInWindow.y - start.y
        if dy > deleteThreshold {
            performSwipeDelete()
        } else {
            springBack()
        }
    }

    private func springBack() {
        guard let layer else { return }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = layer.presentation()?.transform ?? layer.transform
        spring.toValue = CATransform3DIdentity
        spring.damping = 14
        spring.stiffness = 200
        spring.mass = 0.7
        spring.duration = spring.settlingDuration
        CATransaction.begin()
        CATransaction.setAnimationDuration(spring.settlingDuration)
        layer.add(spring, forKey: "springback")
        layer.transform = CATransform3DIdentity
        layer.opacity = 1
        CATransaction.commit()
    }

    private func performSwipeDelete() {
        guard let layer else { store.delete(item); return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        let anchor = feedbackAnchor
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            self.store.delete(self.item)   // reload 会重建卡片
            ClipboardDockFeedback.show(message: "已删除 · \(self.item.kind.categoryTitle)", tone: .delete, anchor: anchor)
        }
        layer.transform = CATransform3DMakeTranslation(0, -bounds.height, 0)   // 向上飞出
        layer.opacity = 0
        CATransaction.commit()
    }

    override func accessibilityPerformPress() -> Bool {
        if isDeletionMode {
            onToggleDeletion?()
        } else {
            performCopyAndClose()
        }
        return true
    }

    // 键盘（Enter / 数字键直选）走与单击相同的路径。
    func activateFromKeyboard() {
        if isDeletionMode {
            onToggleDeletion?()
        } else {
            performCopyAndClose()
        }
    }

    func setDeletionState(isActive: Bool, isSelected: Bool) {
        isDeletionMode = isActive
        isSelectedForDeletion = isSelected
        previewButton.isHidden = isActive
        pinButton.isHidden = isActive
        editButton.isHidden = isActive
        needsDisplay = true
    }

    private func performCopyAndClose() {
        // 防重入：动画播放期间忽略再次触发（也避免重复复制）。
        guard !isCopying else { return }
        isCopying = true
        store.restore(item)   // 复制是瞬时的；下面的转圈→对号仅作反馈动效。
        dockWindow?.pasteRequested = true   // 标记为「真·选中」，Dock 收起后按需回填输入框。
        playCardCopySuccess()
    }

    // 在被点卡片上播放「转圈→对号」：卡片级毛玻璃聚焦，动画结束后整条 Dock 直接淡出关闭。
    private func playCardCopySuccess() {
        resetTilt()
        let veil = NSVisualEffectView(frame: bounds)
        veil.material = .underWindowBackground
        veil.blendingMode = .withinWindow
        veil.state = .active
        veil.wantsLayer = true
        veil.layer?.cornerRadius = 10
        veil.layer?.masksToBounds = true
        veil.alphaValue = 0
        addSubview(veil)

        let d: CGFloat = 44
        let anim = SuccessAnimationView(diameter: d, accent: .dockAccent, showsBackdrop: false)
        anim.frame = CGRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        veil.addSubview(anim)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.08
            veil.animator().alphaValue = 1
        }
        anim.play { [weak self] in
            self?.dockWindow?.hideDock(animated: true)
        }
    }

    private var feedbackAnchor: CGPoint {
        guard let window else { return NSEvent.mouseLocation }
        let rectInWindow = convert(bounds, to: nil)
        let rectOnScreen = window.convertToScreen(rectInWindow)
        return CGPoint(x: rectOnScreen.midX, y: rectOnScreen.maxY)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isDeletionMode else { return nil }
        let menu = NSMenu()
        if item.kind != .image {
            let editItem = NSMenuItem(title: "编辑内容", action: #selector(requestEdit), keyEquivalent: "")
            editItem.target = self
            menu.addItem(editItem)
            menu.addItem(.separator())
        }
        let deleteItem = NSMenuItem(title: "删除这条历史", action: #selector(deleteItem), keyEquivalent: "")
        deleteItem.target = self
        menu.addItem(deleteItem)
        return menu
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = Design.Color.isDark(effectiveAppearance)
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let path = NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14)
        let fillColor: NSColor
        let strokeColor: NSColor
        if isSelectedForDeletion {
            fillColor = NSColor.systemRed.withAlphaComponent(dark ? 0.30 : 0.18)
            strokeColor = NSColor.systemRed.withAlphaComponent(0.95)
        } else if isCopied {
            fillColor = NSColor.systemGreen.withAlphaComponent(dark ? 0.32 : 0.20)
            strokeColor = NSColor.systemGreen.withAlphaComponent(0.95)
        } else if isHovering {
            fillColor = NSColor.dockAccent.withAlphaComponent(dark ? 0.24 : 0.14)
            strokeColor = NSColor.dockAccent.withAlphaComponent(0.88)
        } else if isKeyboardFocused {
            fillColor = NSColor.dockAccent.withAlphaComponent(dark ? 0.32 : 0.18)
            strokeColor = NSColor.dockAccent.withAlphaComponent(1.0)
        } else {
            fillColor = dark ? NSColor.white.withAlphaComponent(0.095)
                             : NSColor.white.withAlphaComponent(0.84)
            strokeColor = Design.Color.glassCardBorder(dark: dark)
        }
        fillColor.setFill()
        path.fill()
        strokeColor.setStroke()
        path.lineWidth = isKeyboardFocused ? 1.8 : (isHovering ? 1.25 : 0.75)
        path.stroke()

        if isDeletionMode {
            drawDeletionSelectionIndicator()
        }

        drawKindPill()
        switch item.kind {
        case .image:
            drawImageCard()
        case .color:
            drawColorCard()
        case .link:
            drawTextCard(accent: NSColor.systemBlue)
        case .text:
            drawTextCard(accent: NSColor.labelColor)
        }
    }

    private func drawDeletionSelectionIndicator() {
        let circleRect = CGRect(x: bounds.width - 30, y: 10, width: 18, height: 18)
        let circle = NSBezierPath(ovalIn: circleRect)
        let color = isSelectedForDeletion ? NSColor.systemRed : NSColor.secondaryLabelColor
        color.setStroke()
        circle.lineWidth = 1.8
        circle.stroke()
        guard isSelectedForDeletion else { return }
        NSColor.systemRed.setFill()
        circle.fill()
        NSColor.white.setStroke()
        let check = NSBezierPath()
        check.lineWidth = 1.8
        check.lineCapStyle = .round
        check.move(to: CGPoint(x: circleRect.minX + 4, y: circleRect.midY))
        check.line(to: CGPoint(x: circleRect.minX + 8, y: circleRect.minY + 5))
        check.line(to: CGPoint(x: circleRect.maxX - 3, y: circleRect.maxY - 5))
        check.stroke()
    }

    private func drawKindPill() {
        let label = "\(item.kind.categoryTitle) · \(item.relativeTimeText)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        NSString(string: label).draw(in: CGRect(x: 12, y: 11, width: bounds.width - 134, height: 14), withAttributes: attrs)
    }

    private func drawTextCard(accent: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.maximumLineHeight = 18
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: accent,
            .paragraphStyle: paragraph
        ]
        NSString(string: item.cardPreviewText()).draw(in: CGRect(x: 12, y: 33, width: bounds.width - 24, height: 52), withAttributes: attrs)
    }

    private func drawImageCard() {
        let imageRect = CGRect(x: 10, y: 31, width: bounds.width - 20, height: 58)
        guard let image = store.image(for: item) else {
            drawTextCard(accent: .secondaryLabelColor)
            return
        }
        let clip = NSBezierPath(roundedRect: imageRect, xRadius: 9, yRadius: 9)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        let fillRect = image.aspectFillRect(in: imageRect, pixelSize: item.pixelSizeValue)
        image.draw(in: fillRect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.14).setStroke()
        clip.lineWidth = 0.75
        clip.stroke()
    }

    private func drawColorCard() {
        let swatch = CGRect(x: 10, y: 33, width: bounds.width - 20, height: 38)
        let color = NSColor.fromClipboardString(item.preview) ?? NSColor(calibratedRed: 0.08, green: 0.72, blue: 0.89, alpha: 1)
        let path = NSBezierPath(roundedRect: swatch, xRadius: 9, yRadius: 9)
        color.setFill()
        path.fill()
        NSColor.black.withAlphaComponent(0.12).setStroke()
        path.lineWidth = 0.75
        path.stroke()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        NSString(string: item.preview).draw(in: CGRect(x: 12, y: 76, width: bounds.width - 24, height: 18), withAttributes: attrs)
    }

    @objc private func previewItem() {
        ClipboardPreviewWindow.show(item: item, image: store.image(for: item))
    }

    @objc private func requestEdit() {
        guard item.kind != .image else { return }
        onEdit?(item, feedbackAnchor)
    }

    @objc private func togglePinned() {
        store.togglePinned(item)
        ClipboardDockFeedback.show(
            message: item.isPinned ? "已取消固定" : "已固定到前面",
            tone: .info,
            anchor: feedbackAnchor
        )
    }

    @objc private func deleteItem() {
        store.delete(item)
        ClipboardDockFeedback.show(message: "已删除 · 1 项", tone: .delete, anchor: feedbackAnchor)
    }
}

final class ClipboardPreviewWindow: NSPanel {
    private static var current: ClipboardPreviewWindow?

    static func show(item: ClipboardHistoryItem, image: NSImage?) {
        current?.close()
        let panel = ClipboardPreviewWindow(item: item, image: image)
        current = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    init(item: ClipboardHistoryItem, image: NSImage?) {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 620, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        title = "剪贴板预览"
        isReleasedWhenClosed = false
        contentView = ClipboardPreviewView(item: item, image: image)
    }
}

final class ClipboardPreviewView: NSView {
    private let item: ClipboardHistoryItem
    private let image: NSImage?

    init(item: ClipboardHistoryItem, image: NSImage?) {
        self.item = item
        self.image = image
        super.init(frame: CGRect(x: 0, y: 0, width: 620, height: 420))
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func build() {
        if let image {
            let imageView = NSImageView(frame: bounds.insetBy(dx: 24, dy: 24))
            imageView.autoresizingMask = [.width, .height]
            imageView.image = image
            imageView.imageScaling = .scaleProportionallyUpOrDown
            addSubview(imageView)
            return
        }

        let scroll = NSScrollView(frame: bounds.insetBy(dx: 18, dy: 18))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.isSelectable = true
        text.string = item.preview
        text.font = .systemFont(ofSize: 15)
        text.textColor = .labelColor
        text.backgroundColor = .clear
        scroll.documentView = text
        addSubview(scroll)
    }
}

final class DockIconButton: NSButton {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 12
    }

    convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        font = .systemFont(ofSize: 17, weight: .medium)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class DockTextButton: NSButton {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded
        font = .systemFont(ofSize: 12, weight: .medium)
    }

    convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class DockSymbolButton: NSButton {
    private var isHovered = false

    init(symbolName: String, tooltip: String) {
        super.init(frame: .zero)
        title = ""
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)
        imagePosition = .imageOnly
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 12
        contentTintColor = .secondaryLabelColor
        toolTip = tooltip
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        contentTintColor = .labelColor
        animateScale(1.12)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        contentTintColor = .secondaryLabelColor
        animateScale(1.0)
        needsDisplay = true
    }

    private func animateScale(_ scale: CGFloat) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = Design.Color.isDark(effectiveAppearance)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        let baseFill: NSColor = dark
            ? NSColor.white.withAlphaComponent(isHighlighted ? 0.26 : (isHovered ? 0.18 : 0.09))
            : NSColor.black.withAlphaComponent(isHighlighted ? 0.14 : (isHovered ? 0.09 : 0.045))
        baseFill.setFill()
        path.fill()
        let strokeColor: NSColor = dark
            ? NSColor.white.withAlphaComponent(isHovered ? 0.30 : 0.15)
            : NSColor.black.withAlphaComponent(isHovered ? 0.14 : 0.08)
        strokeColor.setStroke()
        path.lineWidth = 0.75
        path.stroke()
        super.draw(dirtyRect)
    }
}

final class ClipboardPreviewButton: NSButton {
    init() {
        super.init(frame: .zero)
        title = "预览"
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 11
        controlSize = .small
        font = .systemFont(ofSize: 11, weight: .semibold)
        toolTip = "查看完整内容"
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = Design.Color.isDark(effectiveAppearance)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        let fill: NSColor = dark
            ? NSColor.white.withAlphaComponent(isHighlighted ? 0.24 : 0.12)
            : NSColor.black.withAlphaComponent(isHighlighted ? 0.13 : 0.06)
        fill.setFill()
        path.fill()
        let stroke: NSColor = dark
            ? NSColor.white.withAlphaComponent(0.18)
            : NSColor.black.withAlphaComponent(0.09)
        stroke.setStroke()
        path.lineWidth = 0.75
        path.stroke()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        let text = NSString(string: title)
        let size = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private extension NSColor {
    /// 拓展坞内所有主题相关色的单一来源；hover / 聚焦 / 内容带 / 滚动条统一从这里派生。
    static var dockAccent: NSColor { AppSettings.shared.accentColor }

    static func fromClipboardString(_ value: String) -> NSColor? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") {
            let hex = String(trimmed.dropFirst())
            guard hex.count == 6, let int = Int(hex, radix: 16) else { return nil }
            return NSColor(
                calibratedRed: CGFloat((int >> 16) & 0xff) / 255,
                green: CGFloat((int >> 8) & 0xff) / 255,
                blue: CGFloat(int & 0xff) / 255,
                alpha: 1
            )
        }
        return nil
    }
}

private extension ClipboardHistoryKind {
    var categoryTitle: String {
        switch self {
        case .text: return "文字"
        case .image: return "图片"
        case .color: return "颜色"
        case .link: return "链接"
        }
    }
}

private extension ClipboardHistoryItem {
    var pixelSizeValue: CGSize? {
        guard let width = imageWidth, let height = imageHeight, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    var relativeTimeText: String {
        let seconds = max(0, Int(Date().timeIntervalSince(createdAt)))
        if seconds < 60 { return seconds < 8 ? "刚刚" : "\(seconds)秒前" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)分钟前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)小时前" }
        let days = hours / 24
        return "\(days)天前"
    }
}

private extension NSImage {
    // `size` can disagree with the source's actual pixel aspect ratio once an
    // NSImage round-trips through disk (DPI metadata, HiDPI reps, etc.), which is
    // what was squashing thumbnails. The stored pixel dimensions are ground truth.
    // Fill (not fit): scale to cover the target and crop the overflow so the
    // thumbnail has no letterbox padding around it.
    func aspectFillRect(in target: CGRect, pixelSize: CGSize? = nil) -> CGRect {
        let sourceSize = pixelSize ?? size
        guard sourceSize.width > 0, sourceSize.height > 0, target.width > 0, target.height > 0 else {
            return target
        }
        let scale = max(target.width / sourceSize.width, target.height / sourceSize.height)
        let width = sourceSize.width * scale
        let height = sourceSize.height * scale
        return CGRect(x: target.midX - width / 2, y: target.midY - height / 2, width: width, height: height)
    }
}
