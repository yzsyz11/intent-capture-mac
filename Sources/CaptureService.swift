import AppKit
import CoreGraphics
import CoreText
import Foundation
import Vision

final class CaptureService {
    private let settings = AppSettings.shared
    private var activeSelectionWindow: RegionSelectionWindow?
    private var activeTranslationOverlay: TranslationOverlayWindow?

    /// 使用截图/取色/OCR 时若发现屏幕录制未授权，交由此回调统一弹权限向导（而非直接甩到系统设置）。
    var onNeedScreenRecording: (() -> Void)?

    func perform(_ action: CaptureAction) {
        guard activeSelectionWindow == nil else { return }
        guard ensureScreenCaptureAccess() else { return }

        switch action {
        case .pickColor:
            pickColor()
        default:
            Toast.show("拖拽选择截图区域，按 Esc 取消")
            selectRegion { [weak self] rect in
                self?.handle(action, rect: rect)
            }
        }
    }

    private func handle(_ action: CaptureAction, rect: CGRect) {
        guard let image = capture(rect: rect) else {
            Toast.show("截图失败，请检查屏幕录制权限", tone: .danger)
            return
        }

        switch action {
        case .screenshotCopy:
            copy(image)
            Toast.show("截图已复制，未保存文件", tone: .success, image: image)
        case .screenshotSave:
            save(image, copyAfterSave: false)
        case .screenshotSaveAndCopy:
            save(image, copyAfterSave: true)
        case .ocrCopy:
            recognize(image)
        case .translate:
            translate(rect: rect, image: image)
        case .pickColor:
            break
        }
    }

    private func selectRegion(_ completion: @escaping (CGRect) -> Void) {
        let selector = RegionSelectionWindow(screen: Self.currentMouseScreen(), mode: .region)
        activeSelectionWindow = selector
        selector.onRegion = { [weak self] rect in
            guard let self else { return }
            let window = self.activeSelectionWindow
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                completion(rect)
                self.activeSelectionWindow = nil
                _ = window
            }
        }
        selector.onCancel = { [weak self] in
            self?.activeSelectionWindow = nil
            Toast.show("已取消截图", tone: .danger)
        }
        selector.show()
    }

    private func pickColor() {
        Toast.show("点击一个像素复制颜色，按 Esc 取消")
        let screen = Self.currentMouseScreen()
        let bg = CGWindowListCreateImage(Self.appKitRectToQuartz(screen.frame),
                                         [.optionOnScreenOnly], kCGNullWindowID, [.bestResolution])
        let selector = RegionSelectionWindow(screen: screen, mode: .point, backgroundCapture: bg)
        activeSelectionWindow = selector
        selector.onPoint = { [weak self] point in
            guard let strongSelf = self else { return }
            let window = strongSelf.activeSelectionWindow
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                defer {
                    strongSelf.activeSelectionWindow = nil
                    _ = window
                }
                guard let color = strongSelf.sampleColor(at: point) else {
                    Toast.show("取色失败", tone: .danger)
                    return
                }
                let value = strongSelf.format(color)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
                Toast.show("已复制 \(value)", tone: .success)
            }
        }
        selector.onCancel = { [weak self] in
            self?.activeSelectionWindow = nil
            Toast.show("已取消取色", tone: .danger)
        }
        selector.show()
    }

    private func capture(rect: CGRect) -> NSImage? {
        let quartzRect = Self.appKitRectToQuartz(rect)
        guard let cgImage = CGWindowListCreateImage(quartzRect, [.optionOnScreenOnly], kCGNullWindowID, [.bestResolution]) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: rect.size)
    }

    private func copy(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    private func save(_ image: NSImage, copyAfterSave: Bool) {
        do {
            let url = try settings.buildFileURL()
            guard let data = image.pngData else {
                Toast.show("保存失败：无法编码 PNG", tone: .danger)
                return
            }
            try data.write(to: url)
            if copyAfterSave {
                copy(image)
                Toast.show("已保存并复制：\(url.lastPathComponent)", tone: .success, image: image)
            } else {
                Toast.show("已保存：\(url.lastPathComponent)", tone: .success, image: image)
            }
        } catch {
            Toast.show("保存失败：\(error.localizedDescription)", tone: .danger)
        }
    }

    private func recognize(_ image: NSImage) {
        let progress = Toast.showPersistent("识别中…")
        recognizeLines(image) { result in
            Toast.dismiss(progress)
            guard case .success(let lines) = result else { return }   // 失败提示由 recognizeLines 统一负责
            let text = lines.map(\.text).joined(separator: "\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                Toast.show("未识别到文字", tone: .warning)
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let preview = lines.first(where: { !$0.text.isEmpty })?.text ?? text
            let truncated = preview.count > 44 ? String(preview.prefix(44)) + "…" : preview
            Toast.show("OCR 已复制：\(truncated)", tone: .success)
        }
    }

    /// 识别文字并保留每行归一化位置（Vision 坐标，左下原点）。
    /// 成功与失败都以 `Result` 在主线程回调；失败时本方法已弹 danger toast 并写好日志，
    /// 调用方只需要收尾（收起进度提示等），不必再判断错误文案。
    private func recognizeLines(_ image: NSImage, completion: @escaping (Result<[OCRLine], Error>) -> Void) {
        guard let cgImage = image.ocrPreparedCGImage else {
            Self.reportOCRFailure("无法准备识别图像（截图尺寸异常）", completion: completion)
            return
        }

        let started = Date()
        let request = Self.makeTextRecognitionRequest { request, error in
            if let error {
                Self.reportOCRFailure("Vision 回调报错：\(error.localizedDescription)", started: started, completion: completion)
                return
            }
            let lines = (request.results as? [VNRecognizedTextObservation])?
                .compactMap { obs -> OCRLine? in
                    guard let text = obs.topCandidates(1).first?.string, !text.isEmpty else { return nil }
                    return OCRLine(text: text, box: obs.boundingBox)
                } ?? []
            TranslationDebugLog.ocr("完成 行数=\(lines.count) 字符数=\(lines.reduce(0) { $0 + $1.text.count }) 耗时=\(Self.seconds(since: started))s")
            DispatchQueue.main.async { completion(.success(lines)) }
        }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try VNImageRequestHandler(cgImage: cgImage).perform([request])
            } catch {
                // 这里以前是 `try?`：perform 抛错被静默吞掉，用户既看不到 toast 也没有任何日志。
                Self.reportOCRFailure("Vision perform 抛错：\(error.localizedDescription)", started: started, completion: completion)
            }
        }
    }

    // MARK: - Vision 配置与预热

    /// 文字识别配置的唯一真相源：正式识别与启动预热共用一份，避免两处写法漂移。
    ///
    /// 语言配置为什么只留固定语言表、不再开 `automaticallyDetectsLanguage`：
    /// 两者同时设置会互相压制——实测在 `docs/screenshots` 的真实中英混排截图上，
    /// 「只开自动检测」与旧写法「自动检测 + 固定表」逐行结果一致（3 张里 2 张完全相同，
    /// translate.png 仅差一个标点），说明自动检测一旦打开，固定语言表实际被忽略，
    /// 旧写法是死配置。只留固定表后（同样 5 张截图）命中数与之持平（26/29），
    /// 却把旧写法误识的两处「顾色」「颜色·1|」纠正成「颜色」「颜色・1」，
    /// 并在 features.png 上少了一行纯噪声「C」；区域翻译的典型画面正是中文界面里夹英文，
    /// 固定 zh-Hans / zh-Hant / en-US 三语表明确覆盖这个场景，也省掉一次语种判别。
    static let recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

    private static func makeTextRecognitionRequest(
        completion: @escaping VNRequestCompletionHandler
    ) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest(completionHandler: completion)
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = Self.recognitionLanguages
        return request
    }

    private static let ocrPrewarmLock = NSLock()
    private static var ocrPrewarmStarted = false

    /// 后台预热 Vision 文字识别，全进程只做一次。
    /// 全新进程第一次识别要几十秒（文字识别模型加载 + 编译），热起来只要 0.1–0.2 秒；
    /// 启动后延迟 1.5 秒再跑、且走 utility 队列，既不阻塞启动也不跟首屏/第一次截图抢 CPU。
    func prewarmOCR() {
        Self.ocrPrewarmLock.lock()
        let alreadyStarted = Self.ocrPrewarmStarted
        Self.ocrPrewarmStarted = true
        Self.ocrPrewarmLock.unlock()
        guard !alreadyStarted else { return }

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            guard let probe = Self.makePrewarmCGImage() else {
                TranslationDebugLog.ocr("预热跳过：探测图生成失败")
                return
            }
            let started = Date()
            let request = Self.makeTextRecognitionRequest { _, error in
                if let error {
                    TranslationDebugLog.ocr("预热识别回调报错：\(error.localizedDescription)")
                }
            }
            do {
                try VNImageRequestHandler(cgImage: probe).perform([request])
                TranslationDebugLog.ocr("预热完成 耗时=\(Self.seconds(since: started))s")
            } catch {
                TranslationDebugLog.ocr("预热失败：\(error.localizedDescription)")
            }
        }
    }

    /// 预热用的极小探测图：画一行中英混排文字，确保真的把文字识别模型加载起来（空白图会走捷径）。
    private static func makePrewarmCGImage() -> CGImage? {
        let width = 480, height = 96
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
        let attributed = NSAttributedString(string: "预热 warmup 2024", attributes: [
            .font: font,
            .foregroundColor: NSColor.black
        ])
        context.textPosition = CGPoint(x: 16, y: 30)
        CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        return context.makeImage()
    }

    private static func seconds(since start: Date) -> String {
        String(format: "%.2f", Date().timeIntervalSince(start))
    }

    /// 识别失败的统一出口：日志（只记状态与错误，绝不记原文）+ danger toast + Result 回调。
    private static func reportOCRFailure(_ reason: String, started: Date? = nil,
                                         completion: @escaping (Result<[OCRLine], Error>) -> Void) {
        let elapsed = started.map { Self.seconds(since: $0) } ?? "-"
        TranslationDebugLog.ocr("失败 \(reason) 耗时=\(elapsed)s")
        DispatchQueue.main.async {
            Toast.show("OCR 失败：\(reason)", tone: .danger)
            completion(.failure(OCRFailure(reason: reason)))
        }
    }

    private func translate(rect: CGRect, image: NSImage) {
        let settings = self.settings
        let translator: Translator
        switch settings.translationEngine {
        case .deepseek:
            let deepseek = DeepSeekTranslator(apiKey: settings.deepSeekAPIKey)
            guard deepseek.isAvailable else {
                Toast.show("未配置 DeepSeek API Key，请到设置 → 翻译中填写", tone: .warning)
                return
            }
            translator = deepseek
        case .apple:
            if #available(macOS 15.0, *) {
                translator = AppleTranslator()
            } else {
                Toast.show("Apple 原生翻译需要 macOS 15 或更新版本，请改用自定义大模型", tone: .warning)
                return
            }
        }

        let ocrProgress = Toast.showPersistent("识别中…")
        recognizeLines(image) { [weak self] result in
            Toast.dismiss(ocrProgress)
            guard let self, case .success(let lines) = result else { return }   // 失败提示由 recognizeLines 统一负责
            let sources = lines.map(\.text)
            guard !sources.isEmpty else {
                Toast.show("未识别到文字", tone: .warning)
                return
            }
            let target = settings.translationTargetLanguage
            let boxes = lines.map(\.box)
            TranslationDebugLog.log("开始翻译 引擎=\(settings.translationEngine.rawValue) 目标=\(target) OCR=\(sources.count) 行")
            if let streaming = translator as? StreamingTranslator {
                self.translateStreaming(streaming, sources: sources, boxes: boxes,
                                        rect: rect, background: image, target: target)
            } else {
                // Apple 原生引擎保持原样：拿到整段结果后才建浮层。
                self.translateInOneBatch(translator, sources: sources, boxes: boxes,
                                         rect: rect, background: image, target: target)
            }
        }
    }

    /// 非流式路径（Apple 原生引擎）：整段返回后再建覆盖层，行为与本轮之前一致。
    private func translateInOneBatch(_ translator: Translator, sources: [String], boxes: [CGRect],
                                     rect: CGRect, background: NSImage, target: String) {
        Toast.show("翻译中…")
        // NSImage 非 Sendable，但只在主线程使用；装箱后跨 Task 边界。
        let bg = UncheckedSendableBox(background)
        Task {
            do {
                let translations = try await translator.translate(sources, to: target)
                let translatedLines = zip(boxes, translations).map { OCRLine(text: $1, box: $0) }
                await MainActor.run {
                    _ = self.showTranslationOverlay(rect: rect, background: bg.value, lines: translatedLines)
                }
            } catch {
                TranslationDebugLog.log("翻译失败: \(error)")
                await MainActor.run {
                    Toast.show("翻译失败：\(error.localizedDescription)", tone: .danger)
                }
            }
        }
    }

    /// 流式路径（DeepSeek）：OCR 一结束就建浮层出骨架行，随后每收到一批完整译文就替换对应行。
    /// 中途失败 / 超时不丢弃已有结果：保留已完成部分，补一条 warning toast 说明完成了多少行。
    private func translateStreaming(_ translator: StreamingTranslator,
                                    sources: [String], boxes: [CGRect],
                                    rect: CGRect, background: NSImage, target: String) {
        let overlay = showTranslationOverlay(rect: rect, background: background,
                                             lines: Self.placeholderLines(for: boxes),
                                             isTranslating: true)
        let progress = Toast.showPersistent("翻译中…")
        let partial = StreamingPartialLines(count: sources.count)
        Task {
            do {
                let translations = try await translator.translateStreaming(sources, to: target) { snapshot in
                    // 引擎保证在主线程回调；这里只刷新已有浮层，不重建窗口。
                    partial.lines = snapshot
                    overlay.update(lines: Self.translatedLines(boxes: boxes, texts: snapshot), finished: false)
                }
                await MainActor.run {
                    Toast.dismiss(progress)
                    partial.lines = translations
                    overlay.update(lines: Self.translatedLines(boxes: boxes, texts: translations), finished: true)
                }
            } catch {
                TranslationDebugLog.log("流式翻译中断: \(error)")
                await MainActor.run {
                    Toast.dismiss(progress)
                    let done = partial.lines.filter { !$0.isEmpty }.count
                    overlay.update(lines: Self.translatedLines(boxes: boxes, texts: partial.lines), finished: true)
                    Toast.show("翻译中断：\(error.localizedDescription)（已完成 \(done)/\(sources.count) 行）", tone: .warning)
                }
            }
        }
    }

    /// 骨架行：位置来自 OCR，文字先留空，由覆盖层画「…」占位。
    private static func placeholderLines(for boxes: [CGRect]) -> [OCRLine] {
        boxes.map { OCRLine(text: "", box: $0) }
    }

    private static func translatedLines(boxes: [CGRect], texts: [String]) -> [OCRLine] {
        boxes.enumerated().map { index, box in
            OCRLine(text: index < texts.count ? texts[index] : "", box: box)
        }
    }

    @discardableResult
    private func showTranslationOverlay(rect: CGRect, background: NSImage, lines: [OCRLine],
                                        isTranslating: Bool = false) -> TranslationOverlayWindow {
        let overlay = TranslationOverlayWindow(regionRect: rect, background: background,
                                               lines: lines, isTranslating: isTranslating)
        activeTranslationOverlay = overlay
        overlay.show()
        return overlay
    }

    private func sampleColor(at point: CGPoint) -> NSColor? {
        let quartzPoint = Self.appKitPointToQuartz(point)
        let rect = CGRect(x: quartzPoint.x, y: quartzPoint.y, width: 1, height: 1)
        guard let cgImage = CGWindowListCreateImage(rect, [.optionOnScreenOnly], kCGNullWindowID, [.bestResolution]) else {
            return nil
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        return bitmap.colorAt(x: 0, y: 0)
    }

    private func ensureScreenCaptureAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        // 缺权限时不再直接甩到系统设置 + 手动重启；统一弹权限向导，走"去授权→自动返回→翻绿→重启"闭环。
        Toast.show("屏幕录制未授权，已为你打开权限向导，开启后即可使用。", tone: .warning)
        onNeedScreenRecording?()
        return false
    }

    private func format(_ color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        if settings.colorFormat == "RGB" {
            return "rgb(\(r), \(g), \(b))"
        }
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private static func appKitRectToQuartz(_ rect: CGRect) -> CGRect {
        let top = NSScreen.screens.map { $0.frame.maxY }.max() ?? rect.maxY
        return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func appKitPointToQuartz(_ point: CGPoint) -> CGPoint {
        let top = NSScreen.screens.map { $0.frame.maxY }.max() ?? point.y
        return CGPoint(x: point.x, y: top - point.y)
    }

    private static func currentMouseScreen() -> NSScreen {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
            ?? {
                fatalError("Intent Capture requires at least one display")
            }()
    }
}

/// 流式翻译的中间结果容器：只在主线程读写（`onLines` 由引擎切回主线程回调），
/// 用于中断时把已完成的部分交给覆盖层，而不是整块丢弃。
private final class StreamingPartialLines {
    var lines: [String]

    init(count: Int) {
        lines = Array(repeating: "", count: max(count, 0))
    }
}

/// OCR 失败的轻量错误类型：只为把「状态 + 错误」一路带到结果回调，不携带任何原文。
private struct OCRFailure: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

private extension NSImage {
    var pngData: Data? {
        guard let tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffRepresentation) else {
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }

    var ocrPreparedCGImage: CGImage? {
        guard let cgImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return cgImage }

        let targetWidth = max(width, 1600)
        guard targetWidth > width else { return cgImage }

        let scale = CGFloat(targetWidth) / CGFloat(width)
        let targetHeight = Int(CGFloat(height) * scale)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cgImage
        }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage() ?? cgImage
    }
}

final class ToastWindow: NSPanel {
    init(message: String, tone: FeedbackTone, image: NSImage? = nil, onPreview: (() -> Void)? = nil) {
        let hasImage = image != nil
        let size = CGSize(width: 420, height: hasImage ? 88 : 56)
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = CGPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 60)
        super.init(
            contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        level = .mainMenu
        hasShadow = true
        ignoresMouseEvents = onPreview == nil
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = ToastView(message: message, tone: tone, image: image)
        view.onPreview = onPreview
        contentView = view
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class ToastView: NSView {
    private let content: ToastContentView
    var onPreview: (() -> Void)? {
        didSet { updateTrackingAreas() }
    }

    init(message: String, tone: FeedbackTone, image: NSImage? = nil) {
        let h: CGFloat = image != nil ? 88 : 56
        content = ToastContentView(message: message, image: image, tone: tone,
                                   frame: CGRect(x: 0, y: 0, width: 420, height: h))
        super.init(frame: CGRect(x: 0, y: 0, width: 420, height: h))
        wantsLayer = true

        // 与剪贴板反馈胶囊统一的毛玻璃底 + 色调描边。
        let blur = NSVisualEffectView(frame: bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        // 无图=药丸形（更圆润），带图=大圆角。
        blur.layer?.cornerRadius = image != nil ? 22 : h / 2
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 1
        blur.layer?.borderColor = tone.color.withAlphaComponent(0.5).cgColor
        addSubview(blur)

        content.autoresizingMask = [.width, .height]
        addSubview(content)

        alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            self.animator().alphaValue = 1
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        if onPreview != nil {
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self))
        }
    }

    override func resetCursorRects() {
        if onPreview != nil, !content.thumbRect.isEmpty {
            addCursorRect(content.thumbRect, cursor: .pointingHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if content.thumbRect.contains(pt) {
            onPreview?()
        }
    }

}

private final class ToastContentView: NSView {
    let thumbRect: CGRect

    init(message: String, image: NSImage?, tone: FeedbackTone, frame: NSRect) {
        let hasImage = image != nil
        let thumbW: CGFloat = 96, thumbH: CGFloat = 68
        let thumbX = frame.width - thumbW - 14
        thumbRect = hasImage
            ? CGRect(x: thumbX, y: (frame.height - thumbH) / 2, width: thumbW, height: thumbH)
            : .zero
        super.init(frame: frame)
        wantsLayer = true

        // 色调图标（SF Symbol）
        let iconSize: CGFloat = 20
        let icon = NSImageView(frame: CGRect(x: 16, y: (frame.height - iconSize) / 2, width: iconSize, height: iconSize))
        icon.image = NSImage(systemSymbolName: tone.symbolName, accessibilityDescription: nil)
        icon.contentTintColor = tone.color
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)

        // 文本（OCR 前缀 + 蓝色内容特例）
        let textRight = hasImage ? thumbX - 10 : frame.width - 14
        let label = NSTextField(labelWithString: message)
        label.backgroundColor = .clear
        label.isBordered = false
        label.lineBreakMode = .byTruncatingTail
        label.cell?.usesSingleLineMode = true
        label.attributedStringValue = Self.attributed(for: message)
        label.frame = CGRect(x: 44, y: (frame.height - 18) / 2, width: textRight - 44, height: 18)
        addSubview(label)

        // 缩略图 + 预览提示
        if let image {
            let thumb = NSImageView(frame: thumbRect)
            thumb.image = image
            thumb.imageScaling = .scaleProportionallyUpOrDown
            thumb.wantsLayer = true
            thumb.layer?.cornerRadius = 6
            thumb.layer?.masksToBounds = true
            thumb.layer?.borderWidth = 1
            thumb.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
            addSubview(thumb)

            let hint = NSTextField(labelWithString: "点击预览")
            hint.font = .systemFont(ofSize: 9, weight: .medium)
            hint.textColor = .white
            hint.alignment = .center
            hint.wantsLayer = true
            hint.drawsBackground = true
            hint.backgroundColor = NSColor.black.withAlphaComponent(0.5)
            hint.layer?.cornerRadius = 3
            hint.layer?.masksToBounds = true
            let hw: CGFloat = 52
            hint.frame = CGRect(x: thumbRect.midX - hw / 2, y: thumbRect.minY + 4, width: hw, height: 14)
            addSubview(hint)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func attributed(for message: String) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let ocrPrefix = "OCR 已复制："
        guard message.hasPrefix(ocrPrefix) else {
            return NSAttributedString(string: message, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        }
        let result = NSMutableAttributedString(string: ocrPrefix, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        result.append(NSAttributedString(string: String(message.dropFirst(ocrPrefix.count)),
                                         attributes: [.font: font, .foregroundColor: NSColor.systemBlue]))
        return result
    }
}

enum Toast {
    private static var current: ToastWindow?
    /// 当前 toast 的句柄；常驻提示靠它判断「我这条是否还在屏上」，避免迟到的 dismiss 关掉新 toast。
    private static var currentToken: UUID?

    static func show(_ message: String, tone: FeedbackTone = .info, image: NSImage? = nil) {
        present(message, tone: tone, image: image, autoDismissAfter: 2.2)
    }

    /// 常驻提示：给耗时操作（OCR / 翻译）用，屏幕上有且只有这一条，调用方用返回的 token 收起。
    /// 与 `show` 的差别是不挂自动消失计时器——冷启动识别要几十秒，2.2 秒就消失等于没反馈。
    @discardableResult
    static func showPersistent(_ message: String, tone: FeedbackTone = .info) -> UUID {
        let token = UUID()
        present(message, tone: tone, image: nil, autoDismissAfter: nil, token: token)
        return token
    }

    /// 收起指定的常驻提示；token 已过期（被新 toast 顶掉）时什么都不做。
    static func dismiss(_ token: UUID) {
        DispatchQueue.main.async {
            guard currentToken == token else { return }
            current?.close()
            current = nil
            currentToken = nil
        }
    }

    private static func present(_ message: String, tone: FeedbackTone, image: NSImage?,
                                autoDismissAfter delay: TimeInterval?, token: UUID = UUID()) {
        DispatchQueue.main.async {
            current?.close()
            let onPreview: (() -> Void)? = image.map { img in
                { ImagePreviewPanel.show(img) }
            }
            let window = ToastWindow(message: message, tone: tone, image: image, onPreview: onPreview)
            current = window
            currentToken = token
            window.orderFrontRegardless()
            guard let delay else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if current === window {
                    window.close()
                    current = nil
                    currentToken = nil
                }
            }
        }
    }
}

final class ImagePreviewPanel: NSPanel {
    private static var shared: ImagePreviewPanel?

    static func show(_ image: NSImage) {
        shared?.close()
        let panel = ImagePreviewPanel(image: image)
        shared = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private init(image: NSImage) {
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let maxW = screen.width * 0.82
        let maxH = screen.height * 0.82
        let scale = min(maxW / image.size.width, maxH / image.size.height, 1.0)
        let size = CGSize(width: max(image.size.width * scale, 200), height: max(image.size.height * scale, 200))
        let origin = CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        super.init(
            contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        level = .floating
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = ImagePreviewView(image: image, onClose: { [weak self] in self?.close() })
    }

    override var canBecomeKey: Bool { true }
}

private final class ImagePreviewView: NSView {
    private let image: NSImage
    private let onClose: () -> Void

    init(image: NSImage, onClose: @escaping () -> Void) {
        self.image = image
        self.onClose = onClose
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.black.withAlphaComponent(0.05).setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.separatorColor.withAlphaComponent(0.3).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        onClose()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || event.keyCode == 49 {
            onClose()
        } else {
            super.keyDown(with: event)
        }
    }
}
