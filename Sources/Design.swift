import AppKit

/// 全局 Liquid Glass 设计令牌：跟随系统浅/深外观与用户强调色自适应折射。
/// 间距、同心圆角、字阶、三级玻璃色值与动效参数集中管理。
enum Design {

    /// 间距刻度（8pt 节奏）。
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
        static let xxl: CGFloat = 24
    }

    /// Apple 同心圆角刻度（R_in = R_out - Padding）。
    enum Radius {
        static let window: CGFloat = 24   // 主窗口 / 引导窗外框
        static let sidebar: CGFloat = 18  // 内嵌悬浮液态玻璃侧边栏
        static let card: CGFloat = 16     // 分组卡 / 动作卡 / 状态胶囊
        static let nav: CGFloat = 11      // 侧边栏选中滑块
        static let tile: CGFloat = 10     // 图标徽章 / 引擎选择块
        static let field: CGFloat = 9     // 输入框 / 快捷键胶囊
    }

    /// 窗口布局尺寸（740×520 呼吸比例）。
    enum Layout {
        static let windowWidth: CGFloat = 740
        static let windowHeight: CGFloat = 520
        static let sidebarInset: CGFloat = 10
        static let sidebarWidth: CGFloat = 196
        static let contentOriginX: CGFloat = sidebarInset + sidebarWidth
        static let contentWidth: CGFloat = windowWidth - contentOriginX
        static let contentInset: CGFloat = Spacing.xxl
        static let cardWidth: CGFloat = contentWidth - contentInset * 2
        static let rowHeight: CGFloat = 32
        static let navItemHeight: CGFloat = 36
        static let navItemGap: CGFloat = 4
        static let statusBarHeight: CGFloat = 56
    }

    /// 字体层级（SF Pro / 苹方）。
    enum Font {
        static let pageTitle = NSFont.systemFont(ofSize: 21, weight: .semibold)
        static let pageSubtitle = NSFont.systemFont(ofSize: 12, weight: .regular)
        static let groupHeader = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        static let rowTitle = NSFont.systemFont(ofSize: 13, weight: .medium)
        static let rowLabel = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        static let secondary = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        static let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
    }

    /// 外观感知色板：所有手动绘制 / CALayer 颜色均通过外观判定动态派生，避免暗色模式对比度错位。
    enum Color {
        static func isDark(_ appearance: NSAppearance? = NSApp?.effectiveAppearance) -> Bool {
            let match = (appearance ?? NSAppearance.currentDrawing()).bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua
        }

        static let windowBackground = NSColor.windowBackgroundColor
        static let cardFill = NSColor.controlBackgroundColor
        static let cardBorder = NSColor.separatorColor
        static let separator = NSColor.separatorColor
        static let textPrimary = NSColor.labelColor
        static let textSecondary = NSColor.secondaryLabelColor
        static let textTertiary = NSColor.tertiaryLabelColor
        static let statusBarFill = NSColor.labelColor.withAlphaComponent(0.05)
        static let tileFill = NSColor.labelColor.withAlphaComponent(0.06)
        static let switchOff = NSColor.labelColor.withAlphaComponent(0.18)

        /// 液态玻璃内层卡片底色（浅色透亮白玻璃 / 深色通透微光玻璃）。
        static func glassCardFill(dark: Bool) -> NSColor {
            dark ? NSColor.white.withAlphaComponent(0.075)
                 : NSColor.white.withAlphaComponent(0.76)
        }

        /// 液态玻璃外框极细描边。
        static func glassCardBorder(dark: Bool) -> NSColor {
            dark ? NSColor.white.withAlphaComponent(0.12)
                 : NSColor.black.withAlphaComponent(0.08)
        }

        /// 1px 顶部高光折射边（Specular Rim Highlight）。
        static func specularRim(dark: Bool) -> NSColor {
            dark ? NSColor.white.withAlphaComponent(0.22)
                 : NSColor.white.withAlphaComponent(0.95)
        }

        /// 次级交互胶囊 / 键帽 / 微底色。
        static func subtleFill(dark: Bool) -> NSColor {
            dark ? NSColor.white.withAlphaComponent(0.09)
                 : NSColor.black.withAlphaComponent(0.055)
        }

        /// 内部分隔线。
        static func hairline(dark: Bool) -> NSColor {
            dark ? NSColor.white.withAlphaComponent(0.09)
                 : NSColor.black.withAlphaComponent(0.075)
        }

        static var accent: NSColor { AppSettings.shared.accentColor }

        /// 主题色深阶（用于液态渐变与实心按钮保证白色文字对比度）。
        static var actionTint: NSColor {
            guard let rgb = accent.usingColorSpace(.sRGB) else { return .systemBlue }
            let luma = 0.213 * rgb.redComponent + 0.715 * rgb.greenComponent + 0.072 * rgb.blueComponent
            return rgb.blended(withFraction: max(0, 1 - 0.44 / max(luma, 0.01)), of: .black) ?? rgb
        }

        static var accentDeep: NSColor {
            guard let rgb = accent.usingColorSpace(.sRGB) else { return .systemBlue }
            return rgb.blended(withFraction: 0.24, of: .black) ?? rgb
        }

        static func accentTint(_ a: CGFloat) -> NSColor { accent.withAlphaComponent(a) }
    }

    /// 动效参数（Apple 弹簧节奏，遵循系统减少动态效果设置）。
    enum Motion {
        static let pageResponse: Double = 0.30
        static let springResponse: Double = 0.28
        static var reduceMotion: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }
}

/// 全局反馈语气：主 Toast 与剪贴板 Dock 胶囊共用的单一颜色/图标真相源。
enum FeedbackTone {
    case success   // 已完成：复制 / 保存 / 更新 / 开启 / 切换
    case info      // 中性：操作指引、进行中
    case warning   // 需留意：空结果、需用户处理
    case danger    // 失败 / 已取消
    case delete    // 删除（红色，垃圾桶图标）

    var color: NSColor {
        switch self {
        case .success: return .systemGreen
        case .info: return .systemBlue
        case .warning: return .systemOrange
        case .danger, .delete: return .systemRed
        }
    }

    var symbolName: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .danger: return "xmark.circle.fill"
        case .delete: return "trash.circle.fill"
        }
    }
}
