import AppKit
import Foundation

enum AppThemeMode: String, CaseIterable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色（白）"
        case .dark: return "深色（黑）"
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard
    /// 进程内 API Key 缓存：避免同一次会话里界面刷新反复触发钥匙串 ACL 弹窗。
    private var cachedDeepSeekAPIKey: String?
    private var didAttemptKeychainRead = false
    /// 默认截图目录：当前用户下载文件夹里的「截图」子目录（通用，不写死用户名）。
    private let defaultSaveDirectory = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads/截图", isDirectory: true)

    private init() {}

    var recentAction: CaptureAction {
        get {
            let raw = defaults.string(forKey: "recentAction") ?? CaptureAction.screenshotCopy.rawValue
            return CaptureAction(rawValue: raw) ?? .screenshotCopy
        }
        set { defaults.set(newValue.rawValue, forKey: "recentAction") }
    }

    var actionHotkey: HotkeyDefinition {
        get { HotkeyDefinition(rawValue: defaults.string(forKey: "actionHotkey") ?? "control+option+s") ?? .defaultAction }
        set { defaults.set(newValue.rawValue, forKey: "actionHotkey") }
    }

    var panelHotkey: HotkeyDefinition {
        get { HotkeyDefinition(rawValue: defaults.string(forKey: "panelHotkey") ?? "control+option+w") ?? .defaultPanel }
        set { defaults.set(newValue.rawValue, forKey: "panelHotkey") }
    }

    var clipboardDockHotkey: HotkeyDefinition {
        get { HotkeyDefinition(rawValue: defaults.string(forKey: "clipboardDockHotkey") ?? "command+d") ?? .defaultClipboardDock }
        set { defaults.set(newValue.rawValue, forKey: "clipboardDockHotkey") }
    }

    var saveDirectory: URL {
        get {
            if let value = defaults.string(forKey: "saveDirectory") {
                return URL(fileURLWithPath: value, isDirectory: true)
            }
            return defaultSaveDirectory
        }
        set { defaults.set(newValue.path, forKey: "saveDirectory") }
    }

    var colorFormat: String {
        get { defaults.string(forKey: "colorFormat") ?? "HEX" }
        set { defaults.set(newValue, forKey: "colorFormat") }
    }

    var middleClickEnabled: Bool {
        get {
            if defaults.object(forKey: "middleClickEnabled") == nil {
                return true
            }
            return defaults.bool(forKey: "middleClickEnabled")
        }
        set { defaults.set(newValue, forKey: "middleClickEnabled") }
    }

    var clipboardHistoryEnabled: Bool {
        get {
            if defaults.object(forKey: "clipboardHistoryEnabled") == nil {
                return true
            }
            return defaults.bool(forKey: "clipboardHistoryEnabled")
        }
        set { defaults.set(newValue, forKey: "clipboardHistoryEnabled") }
    }

    /// 点击剪贴板条目：聚焦到可编辑输入框时直接填入（合成 ⌘V），否则仅复制。默认开。
    var clipboardPasteIntoField: Bool {
        get {
            if defaults.object(forKey: "clipboardPasteIntoField") == nil {
                return true
            }
            return defaults.bool(forKey: "clipboardPasteIntoField")
        }
        set { defaults.set(newValue, forKey: "clipboardPasteIntoField") }
    }

    /// 是否已完成首次启动引导；首启弹主页引导，之后常驻菜单栏静默，不再主动弹窗。
    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: "hasLaunchedBefore") }
        set { defaults.set(newValue, forKey: "hasLaunchedBefore") }
    }

    // MARK: - 权限历史（三态判定 + 升级引导触发）

    /// 是否曾观察到该权限已生效。用于区分「从没授过」与「曾授过但现在失效（僵尸）」。
    func hasEverGranted(_ kind: PermissionKind) -> Bool {
        defaults.bool(forKey: "perm.everGranted.\(kind.storageKey)")
    }

    /// 判定为已生效时回写：置历史标记 + 记录当前构建签名。
    func markGranted(_ kind: PermissionKind, signature: String) {
        defaults.set(true, forKey: "perm.everGranted.\(kind.storageKey)")
        defaults.set(signature, forKey: "perm.lastSig.\(kind.storageKey)")
    }

    /// 上次判为已生效时的构建签名；与当前签名不同即说明重装/重签，多为僵尸成因。
    func lastGrantedSignature(_ kind: PermissionKind) -> String {
        defaults.string(forKey: "perm.lastSig.\(kind.storageKey)") ?? ""
    }

    /// 上次引导见过的构建签名；与当前不同 = 装了新版，用于升级时自动弹一次引导。
    var onboardingLastSeenBuild: String {
        get { defaults.string(forKey: "onboarding.lastSeenBuild") ?? "" }
        set { defaults.set(newValue, forKey: "onboarding.lastSeenBuild") }
    }

    /// 向导内授权屏幕录制需重启时置位；重启后据此自动重开向导，避免"退出并重新打开"把向导弄没了。
    var onboardingResumeAfterRestart: Bool {
        get { defaults.bool(forKey: "onboarding.resumeAfterRestart") }
        set { defaults.set(newValue, forKey: "onboarding.resumeAfterRestart") }
    }

    /// 全局主题强调色（十六进制），应用于侧边栏高亮、按钮描边与中键轮盘。
    static let defaultAccentHex = "#14B8E4"

    var accentHex: String {
        get { defaults.string(forKey: "accentColor") ?? Self.defaultAccentHex }
        set { defaults.set(newValue, forKey: "accentColor") }
    }

    var accentColor: NSColor {
        get { NSColor(hexString: accentHex) ?? NSColor(hexString: Self.defaultAccentHex)! }
        set { accentHex = newValue.hexString }
    }

    /// 全局主题配色（跟随系统 / 浅色白 / 深色黑）。
    var themeMode: AppThemeMode {
        get { AppThemeMode(rawValue: defaults.string(forKey: "appThemeMode") ?? "") ?? .system }
        set {
            defaults.set(newValue.rawValue, forKey: "appThemeMode")
            applyThemeAppearance()
        }
    }

    func applyThemeAppearance() {
        NSApp?.appearance = themeMode.appearance
    }

    // MARK: - 区域翻译

    /// 翻译引擎：`deepseek`（在线，需 key）/ `apple`（原生，macOS 15+，即将支持）。默认 DeepSeek。
    var translationEngine: TranslationEngine {
        get { TranslationEngine(rawValue: defaults.string(forKey: "translationEngine") ?? "") ?? .deepseek }
        set { defaults.set(newValue.rawValue, forKey: "translationEngine") }
    }

    /// 目标语言（直接作为提示词里的语言名，默认简体中文）。
    var translationTargetLanguage: String {
        get { defaults.string(forKey: "translationTargetLanguage") ?? "中文（简体）" }
        set { defaults.set(newValue, forKey: "translationTargetLanguage") }
    }

    /// DeepSeek API Key 的 Keychain 账户名（service 沿用 `KeychainStore` 里的 bundle id，保持不变）。
    static let deepSeekAPIKeyAccount = "deepseek.apiKey"
    /// 旧版本明文存 UserDefaults 用的键。只用于一次性迁移，迁完立即删除。
    private static let legacyDeepSeekAPIKeyDefaultsKey = "deepSeekAPIKey"

    /// DeepSeek API Key：存 Keychain（generic password），不再明文落 UserDefaults。
    ///
    /// 迁移：首次读取时若 Keychain 里没有，而 UserDefaults 还留着旧版明文值，
    /// 就把它写进 Keychain 并删掉 UserDefaults 里的明文（此后只以 Keychain 为准）。
    /// 注意：`AppSettings.init` 里原来"每次启动删一次 Keychain 项"的清理已经移除——
    /// 那条逻辑会让 Key 永远存不住，与这里冲突。
    var deepSeekAPIKey: String {
        get {
            if didAttemptKeychainRead {
                return cachedDeepSeekAPIKey ?? ""
            }
            didAttemptKeychainRead = true
            if let stored = KeychainStore.read(account: Self.deepSeekAPIKeyAccount) {
                let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    cachedDeepSeekAPIKey = trimmed
                    return trimmed
                }
            }
            let legacy = (defaults.string(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !legacy.isEmpty else {
                cachedDeepSeekAPIKey = ""
                return ""
            }
            KeychainStore.write(legacy, account: Self.deepSeekAPIKeyAccount)
            if KeychainStore.read(account: Self.deepSeekAPIKeyAccount) == legacy {
                defaults.removeObject(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey)
                NSLog("IntentCapture 设置: API Key 已从 UserDefaults 迁移到 Keychain")
            } else {
                NSLog("IntentCapture 设置: API Key 迁移到 Keychain 未成功，暂时保留旧存储")
            }
            cachedDeepSeekAPIKey = legacy
            return legacy
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                NSLog("IntentCapture 设置: 收到空 API Key 写入，保留已存 Key")
                return
            }
            KeychainStore.write(trimmed, account: Self.deepSeekAPIKeyAccount)
            defaults.removeObject(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey)
            cachedDeepSeekAPIKey = trimmed
            didAttemptKeychainRead = true
        }
    }

    /// 显式清除 API Key：**唯一**会删除 Key 的入口，只有用户在设置页点「清除」并确认后才会调用。
    func clearDeepSeekAPIKey() {
        KeychainStore.delete(account: Self.deepSeekAPIKeyAccount)
        defaults.removeObject(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey)
        cachedDeepSeekAPIKey = ""
        didAttemptKeychainRead = true
        NSLog("IntentCapture 设置: API Key 已按用户要求清除")
    }

    /// 是否已经存过 Key（只看存在性，不取出内容）。
    /// 设置页用它区分「从没填过」与「有但这次没读出来」，避免把读失败当成用户清空。
    var hasStoredDeepSeekAPIKey: Bool {
        if KeychainStore.contains(account: Self.deepSeekAPIKeyAccount) { return true }
        let legacy = (defaults.string(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !legacy.isEmpty
    }

    /// 启动早期主动跑一次 Key 迁移。
    ///
    /// 迁移逻辑本身在 `deepSeekAPIKey` 的 getter 里，但那条路径只有「打开设置页」或
    /// 「发起一次翻译」才会被走到：用户装上后只看不翻，旧版明文就会长期躺在 plist 里。
    /// 这里在启动时主动读一次，让第一次启动就完成迁移并删掉 UserDefaults 里的明文。
    /// 失败时（钥匙串不可用 / 被拒授权）getter 会保留旧值，下次启动再试，不会丢 Key。
    func migrateLegacyAPIKeyIfNeeded() {
        guard let legacyRaw = defaults.string(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey) else { return }
        let legacy = legacyRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !legacy.isEmpty else {
            // 旧版留下的空值/纯空格没有迁移价值，直接清掉。
            defaults.removeObject(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey)
            return
        }

        _ = deepSeekAPIKey   // 读一次即触发 getter 里的迁移（内含写入校验）

        if defaults.string(forKey: Self.legacyDeepSeekAPIKeyDefaultsKey) == nil {
            NSLog("IntentCapture 设置: 启动时完成 API Key 明文迁移")
        } else {
            NSLog("IntentCapture 设置: 启动时 API Key 迁移未完成，保留旧值待下次重试")
        }
    }

    /// 翻译调试日志开关：开启后把请求/返回/错误写进日志文件，便于排查错译漏译。
    var translationDebugLogEnabled: Bool {
        get { defaults.bool(forKey: "translationDebugLogEnabled") }
        set { defaults.set(newValue, forKey: "translationDebugLogEnabled") }
    }

    func buildFileURL() throws -> URL {
        try FileManager.default.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "capture-\(formatter.string(from: Date())).png"
        return saveDirectory.appendingPathComponent(name)
    }
}

extension NSColor {
    /// 从 "#RRGGBB" 生成 sRGB 颜色；便于主题色在存储与选中比较时无损往返。
    convenience init?(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                  green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255,
                  alpha: 1)
    }

    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return AppSettings.defaultAccentHex }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
