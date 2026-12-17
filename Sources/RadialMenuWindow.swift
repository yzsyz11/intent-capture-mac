import AppKit

/// 中键长按呼出的液态玻璃环形动作选择器。
/// 生命周期：按下越过延时 → 展示长按进度环（present-progress）→ 达到阈值绽放成光学玻璃轮盘（bloom）。
/// 轮盘采用通透光学玻璃底盘 + 1px 棱镜外缘高光 + 中心凸透镜与指向光弧；选中扇区呈现主题色液态充盈与果冻弹簧外扩。
final class RadialMenuWindow: NSPanel {
    private let menuView: RadialMenuView

    /// anchor 为全局 AppKit 坐标（左下原点），即中键按下的位置。
    init(anchor: CGPoint, actions: [CaptureAction]) {
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) }
            ?? NSScreen.main
            ?? NSScreen.screens.first!
        let frame = screen.frame
        let centerInView = CGPoint(x: anchor.x - frame.minX, y: anchor.y - frame.minY)
        menuView = RadialMenuView(frame: CGRect(origin: .zero, size: frame.size),
                                  center: centerInView,
                                  actions: actions,
                                  backingScale: screen.backingScaleFactor)

        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentView = menuView
    }

    func presentProgress(duration: TimeInterval) {
        alphaValue = 0
        orderFrontRegardless()
        menuView.startProgress(duration: duration)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            animator().alphaValue = 1
        }
    }

    func bloomIntoWheel() {
        menuView.bloom()
    }

    func updateCursor(_ global: CGPoint) {
        let point = CGPoint(x: global.x - frame.minX, y: global.y - frame.minY)
        menuView.update(cursor: point)
    }

    func selectedAction() -> CaptureAction? {
        menuView.selectedAction()
    }

    func dismiss(completion: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.close()
            completion()
        })
    }
}

private final class RadialMenuView: NSView {
    private struct Sector {
        let action: CaptureAction
        let centerDeg: CGFloat
        let shape: CAShapeLayer
        let label: CALayer
        let icon: CALayer
        let title: CATextLayer
        let labelBase: CGPoint
        let normalIcon: CGImage?
        let selectedIcon: CGImage?
        let hubAccentIcon: CGImage?
    }

    private var accent: NSColor { AppSettings.shared.accentColor }
    private let r0: CGFloat = 62
    private let r1: CGFloat = 144
    private let bulge: CGFloat = 16
    private let radius: CGFloat = 182
    private let center: CGPoint
    private let backingScale: CGFloat

    private let contentLayer = CALayer()
    private var backdrop: NSView!
    private let wheelLayer = CALayer()
    private let progressTrack = CAShapeLayer()
    private let progressRing = CAShapeLayer()
    private var sectors: [Sector] = []
    private let hubIcon = CALayer()
    private var defaultHubIcon: CGImage?
    private let hubIndicatorArc = CAShapeLayer()
    private var hubTitle = CATextLayer()
    private var hubSub = CATextLayer()
    private var selectedIndex = -1
    private var bloomed = false

    private var localCenter: CGPoint { CGPoint(x: radius, y: radius) }

    init(frame: CGRect, center: CGPoint, actions: [CaptureAction], backingScale: CGFloat) {
        self.center = center
        self.backingScale = backingScale
        super.init(frame: frame)
        wantsLayer = true
        build(actions: actions)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Build

    private func build(actions: [CaptureAction]) {
        contentLayer.frame = CGRect(x: center.x - radius, y: center.y - radius,
                                    width: radius * 2, height: radius * 2)
        contentLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        contentLayer.position = center

        let disc = NSView(frame: CGRect(x: center.x - r1, y: center.y - r1,
                                        width: 2 * r1, height: 2 * r1))
        backdrop = ControlSurface.wrap(disc, radius: r1, material: .hudWindow)
        backdrop.appearance = NSAppearance(named: .darkAqua)
        backdrop.wantsLayer = true
        backdrop.layer?.shadowColor = NSColor.black.cgColor
        backdrop.layer?.shadowOpacity = 0.45
        backdrop.layer?.shadowRadius = 26
        backdrop.layer?.shadowOffset = CGSize(width: 0, height: -8)
        backdrop.isHidden = true
        addSubview(backdrop)

        let foreground = NSView(frame: contentLayer.frame)
        foreground.wantsLayer = true
        addSubview(foreground, positioned: .above, relativeTo: backdrop)
        contentLayer.frame = foreground.bounds
        foreground.layer?.addSublayer(contentLayer)

        wheelLayer.frame = contentLayer.bounds
        wheelLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        wheelLayer.position = localCenter
        wheelLayer.opacity = 0
        contentLayer.addSublayer(wheelLayer)

        // 光学玻璃外环高光描边（Specular Prism Outer Rim）
        let outerRim = CAShapeLayer()
        outerRim.path = CGPath(ellipseIn: CGRect(x: localCenter.x - r1, y: localCenter.y - r1,
                                                 width: r1 * 2, height: r1 * 2), transform: nil)
        outerRim.fillColor = NSColor.clear.cgColor
        outerRim.strokeColor = NSColor.white.withAlphaComponent(0.30).cgColor
        outerRim.lineWidth = 1.25
        wheelLayer.addSublayer(outerRim)

        let count = actions.count
        let step: CGFloat = 360 / CGFloat(max(count, 1))
        for (i, action) in actions.enumerated() {
            let centerDeg = 90 - CGFloat(i) * step
            let shape = CAShapeLayer()
            shape.path = sectorPath(centerDeg: centerDeg, half: step / 2, outer: r1)
            shape.fillColor = NSColor.black.withAlphaComponent(0.18).cgColor
            shape.strokeColor = NSColor.white.withAlphaComponent(0.10).cgColor
            shape.lineWidth = 0.85
            wheelLayer.addSublayer(shape)

            // 扇区间微发光分隔线
            let divider = CAShapeLayer()
            divider.path = boundaryLine(deg: centerDeg - step / 2)
            divider.strokeColor = NSColor.white.withAlphaComponent(0.15).cgColor
            divider.lineWidth = 0.85
            wheelLayer.addSublayer(divider)

            // 扇区图标 + 标题
            let rm = (r0 + r1) / 2 - 2
            let a = centerDeg * .pi / 180
            let lp = CGPoint(x: localCenter.x + rm * cos(a), y: localCenter.y + rm * sin(a))
            let label = CALayer()
            label.bounds = CGRect(x: 0, y: 0, width: 96, height: 54)
            label.position = lp

            let normalIcon = symbolImage(action.radialSymbolName, color: NSColor.white.withAlphaComponent(0.90), pointSize: 18)
            let selectedIcon = symbolImage(action.radialSymbolName, color: .white, pointSize: 20)
            let hubAccentIcon = symbolImage(action.radialSymbolName, color: accent, pointSize: 18)

            let icon = CALayer()
            icon.contents = normalIcon
            icon.contentsGravity = .resizeAspect
            icon.frame = CGRect(x: 36, y: 27, width: 24, height: 24)
            label.addSublayer(icon)

            let title = makeText(action.title, size: 12, weight: .medium, color: NSColor.white.withAlphaComponent(0.92))
            title.frame = CGRect(x: 4, y: 4, width: 88, height: 18)
            title.shadowColor = NSColor.black.cgColor
            title.shadowOpacity = 0.45
            title.shadowRadius = 2
            title.shadowOffset = CGSize(width: 0, height: -1)
            label.addSublayer(title)

            wheelLayer.addSublayer(label)

            sectors.append(Sector(action: action, centerDeg: centerDeg, shape: shape,
                                  label: label, icon: icon, title: title, labelBase: lp,
                                  normalIcon: normalIcon, selectedIcon: selectedIcon,
                                  hubAccentIcon: hubAccentIcon))
        }

        buildHub()
        buildProgressRing()
    }

    private func buildHub() {
        // 中心凸透镜玻璃枢纽
        let hub = CAShapeLayer()
        hub.path = CGPath(ellipseIn: CGRect(x: localCenter.x - r0, y: localCenter.y - r0,
                                            width: r0 * 2, height: r0 * 2), transform: nil)
        hub.fillColor = NSColor(srgbRed: 0.07, green: 0.10, blue: 0.16, alpha: 0.70).cgColor
        hub.strokeColor = NSColor.white.withAlphaComponent(0.28).cgColor
        hub.lineWidth = 1.15
        hub.shadowColor = NSColor.black.cgColor
        hub.shadowOpacity = 0.40
        hub.shadowRadius = 10
        hub.shadowOffset = .zero
        wheelLayer.addSublayer(hub)

        // 指向当前选中扇区的发光弧线
        hubIndicatorArc.fillColor = NSColor.clear.cgColor
        hubIndicatorArc.strokeColor = accent.cgColor
        hubIndicatorArc.lineWidth = 3.2
        hubIndicatorArc.lineCap = .round
        hubIndicatorArc.shadowColor = accent.cgColor
        hubIndicatorArc.shadowOpacity = 0.85
        hubIndicatorArc.shadowRadius = 6
        hubIndicatorArc.shadowOffset = .zero
        hubIndicatorArc.opacity = 0
        wheelLayer.addSublayer(hubIndicatorArc)

        defaultHubIcon = symbolImage("cursorarrow", color: accent, pointSize: 18)
        hubIcon.contents = defaultHubIcon
        hubIcon.contentsGravity = .resizeAspect
        hubIcon.frame = CGRect(x: localCenter.x - 12, y: localCenter.y + 8, width: 24, height: 24)
        wheelLayer.addSublayer(hubIcon)

        hubTitle = makeText("移动鼠标", size: 13.5, weight: .semibold, color: .white)
        hubTitle.frame = CGRect(x: localCenter.x - 48, y: localCenter.y - 13, width: 96, height: 19)
        wheelLayer.addSublayer(hubTitle)

        hubSub = makeText("选择动作", size: 10.5, weight: .medium,
                          color: NSColor.white.withAlphaComponent(0.72))
        hubSub.frame = CGRect(x: localCenter.x - 48, y: localCenter.y - 30, width: 96, height: 15)
        wheelLayer.addSublayer(hubSub)
    }

    private func buildProgressRing() {
        let pr: CGFloat = 16
        let ringRect = CGRect(x: localCenter.x - pr, y: localCenter.y - pr, width: pr * 2, height: pr * 2)

        progressTrack.path = CGPath(ellipseIn: ringRect, transform: nil)
        progressTrack.fillColor = NSColor.black.withAlphaComponent(0.22).cgColor
        progressTrack.strokeColor = NSColor.white.withAlphaComponent(0.28).cgColor
        progressTrack.lineWidth = 2.75
        contentLayer.addSublayer(progressTrack)

        let arc = CGMutablePath()
        arc.addArc(center: localCenter, radius: pr, startAngle: .pi / 2,
                   endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        progressRing.path = arc
        progressRing.fillColor = NSColor.clear.cgColor
        progressRing.strokeColor = accent.cgColor
        progressRing.lineWidth = 2.75
        progressRing.lineCap = .round
        progressRing.strokeEnd = 0
        progressRing.shadowColor = accent.cgColor
        progressRing.shadowOpacity = 0.7
        progressRing.shadowRadius = 4
        progressRing.shadowOffset = .zero
        contentLayer.addSublayer(progressRing)
    }

    // MARK: Lifecycle animations

    func startProgress(duration: TimeInterval) {
        let anim = CABasicAnimation(keyPath: "strokeEnd")
        anim.fromValue = 0
        anim.toValue = 1
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        progressRing.strokeEnd = 1
        progressRing.add(anim, forKey: "progress")
    }

    func bloom() {
        guard !bloomed else { return }
        bloomed = true
        backdrop.isHidden = false
        if Design.Motion.reduceMotion {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            progressRing.opacity = 0
            progressTrack.opacity = 0
            wheelLayer.opacity = 1
            CATransaction.commit()
            return
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.14)
        progressRing.opacity = 0
        progressTrack.opacity = 0
        CATransaction.commit()

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.16
        fade.fillMode = .forwards
        wheelLayer.opacity = 1
        wheelLayer.add(fade, forKey: "fade")
        backdrop.layer?.add(fade, forKey: "fade")

        let scale = CASpringAnimation(keyPath: "transform.scale")
        scale.damping = 14
        scale.stiffness = 280
        scale.mass = 1
        scale.fromValue = 0.84
        scale.toValue = 1
        scale.duration = scale.settlingDuration
        wheelLayer.add(scale, forKey: "appear")
        backdrop.layer?.add(scale, forKey: "appear")
    }

    // MARK: Interaction

    func update(cursor: CGPoint) {
        guard bloomed else { return }
        let dx = cursor.x - center.x
        let dy = cursor.y - center.y
        let dist = hypot(dx, dy)
        if dist < r0 {
            apply(selection: -1)
            return
        }
        let ang = atan2(dy, dx) * 180 / .pi
        var best = 0
        var bestDelta: CGFloat = 999
        for (i, s) in sectors.enumerated() {
            var d = abs((ang - s.centerDeg).truncatingRemainder(dividingBy: 360))
            if d > 180 { d = 360 - d }
            if d < bestDelta { bestDelta = d; best = i }
        }
        apply(selection: best)
    }

    func selectedAction() -> CaptureAction? {
        guard selectedIndex >= 0 && selectedIndex < sectors.count else { return nil }
        return sectors[selectedIndex].action
    }

    private func apply(selection newIndex: Int) {
        guard newIndex != selectedIndex else { return }
        let previous = selectedIndex
        selectedIndex = newIndex

        CATransaction.begin()
        CATransaction.setDisableActions(Design.Motion.reduceMotion)
        CATransaction.setAnimationDuration(0.16)
        if previous >= 0 { setSector(previous, selected: false) }
        if newIndex >= 0 { setSector(newIndex, selected: true) }
        CATransaction.commit()

        if newIndex >= 0 {
            let s = sectors[newIndex]
            hubIcon.contents = s.hubAccentIcon ?? defaultHubIcon
            hubTitle.string = s.action.title
            hubSub.string = "松开中键执行"
            let arc = CGMutablePath()
            let a0 = (s.centerDeg - 22) * .pi / 180
            let a1 = (s.centerDeg + 22) * .pi / 180
            arc.addArc(center: localCenter, radius: r0 - 3, startAngle: a0, endAngle: a1, clockwise: false)
            hubIndicatorArc.path = arc
            hubIndicatorArc.opacity = 1
        } else {
            hubIcon.contents = defaultHubIcon
            hubTitle.string = "移动鼠标"
            hubSub.string = "选择动作"
            hubIndicatorArc.opacity = 0
        }
    }

    private func setSector(_ i: Int, selected: Bool) {
        let s = sectors[i]
        let activeFill = (accent.blended(withFraction: 0.22, of: .black) ?? accent).withAlphaComponent(0.86)
        s.shape.fillColor = (selected ? activeFill : NSColor.black.withAlphaComponent(0.18)).cgColor
        s.shape.strokeColor = (selected ? NSColor.white.withAlphaComponent(0.72)
                                        : NSColor.white.withAlphaComponent(0.10)).cgColor
        s.shape.lineWidth = selected ? 1.5 : 0.85
        s.shape.shadowColor = selected ? accent.cgColor : nil
        s.shape.shadowOpacity = selected ? 0.55 : 0
        s.shape.shadowRadius = selected ? 14 : 0
        s.shape.shadowOffset = .zero

        s.icon.contents = selected ? s.selectedIcon : s.normalIcon
        s.title.foregroundColor = (selected ? NSColor.white : NSColor.white.withAlphaComponent(0.90)).cgColor

        let step: CGFloat = 360 / CGFloat(sectors.count)
        let targetOuter = selected ? r1 + bulge : r1
        let targetPath = sectorPath(centerDeg: s.centerDeg, half: step / 2, outer: targetOuter)
        if Design.Motion.reduceMotion {
            s.shape.path = targetPath
            s.label.position = s.labelBase
            return
        }
        let spring = CASpringAnimation(keyPath: "path")
        spring.damping = 11.5
        spring.stiffness = 320
        spring.mass = 1
        spring.initialVelocity = 6
        spring.duration = spring.settlingDuration
        spring.fromValue = s.shape.presentation()?.path ?? s.shape.path
        spring.toValue = targetPath
        s.shape.path = targetPath
        s.shape.add(spring, forKey: "jelly")

        let a = s.centerDeg * .pi / 180
        let push: CGFloat = selected ? 7 : 0
        let target = CGPoint(x: s.labelBase.x + push * cos(a), y: s.labelBase.y + push * sin(a))
        let move = CASpringAnimation(keyPath: "position")
        move.damping = 12
        move.stiffness = 320
        move.mass = 1
        move.duration = move.settlingDuration
        move.fromValue = s.label.presentation()?.position ?? s.label.position
        move.toValue = target
        s.label.position = target
        s.label.add(move, forKey: "labelJelly")
    }

    // MARK: Geometry helpers

    private func sectorPath(centerDeg: CGFloat, half: CGFloat, outer: CGFloat) -> CGPath {
        let a0 = (centerDeg - half) * .pi / 180
        let a1 = (centerDeg + half) * .pi / 180
        let c = localCenter
        let path = CGMutablePath()
        path.move(to: CGPoint(x: c.x + r0 * cos(a0), y: c.y + r0 * sin(a0)))
        path.addLine(to: CGPoint(x: c.x + outer * cos(a0), y: c.y + outer * sin(a0)))
        path.addArc(center: c, radius: outer, startAngle: a0, endAngle: a1, clockwise: false)
        path.addLine(to: CGPoint(x: c.x + r0 * cos(a1), y: c.y + r0 * sin(a1)))
        path.addArc(center: c, radius: r0, startAngle: a1, endAngle: a0, clockwise: true)
        path.closeSubpath()
        return path
    }

    private func boundaryLine(deg: CGFloat) -> CGPath {
        let a = deg * .pi / 180
        let c = localCenter
        let path = CGMutablePath()
        path.move(to: CGPoint(x: c.x + r0 * cos(a), y: c.y + r0 * sin(a)))
        path.addLine(to: CGPoint(x: c.x + r1 * cos(a), y: c.y + r1 * sin(a)))
        return path
    }

    private func makeText(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> CATextLayer {
        let text = CATextLayer()
        text.string = string
        text.font = NSFont.systemFont(ofSize: size, weight: weight)
        text.fontSize = size
        text.foregroundColor = color.cgColor
        text.alignmentMode = .center
        text.truncationMode = .none
        text.contentsScale = backingScale
        return text
    }

    private func symbolImage(_ name: String, color: NSColor, pointSize: CGFloat = 18) -> CGImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        let size = base.size
        let tinted = NSImage(size: size)
        tinted.lockFocus()
        color.set()
        let rect = NSRect(origin: .zero, size: size)
        base.draw(in: rect)
        rect.fill(using: .sourceAtop)
        tinted.unlockFocus()
        var proposed = CGRect(origin: .zero, size: size)
        return tinted.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
    }
}

private extension CaptureAction {
    var radialSymbolName: String {
        switch self {
        case .screenshotCopy: return "camera.viewfinder"
        case .screenshotSave: return "square.and.arrow.down"
        case .screenshotSaveAndCopy: return "square.and.arrow.down.on.square"
        case .ocrCopy: return "text.viewfinder"
        case .translate: return "character.bubble"
        case .pickColor: return "eyedropper"
        }
    }
}
