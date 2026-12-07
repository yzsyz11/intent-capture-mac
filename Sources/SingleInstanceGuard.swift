import AppKit
import Foundation

/// 单实例守卫：同一 bundle id 在本机只允许一个实例常驻。
///
/// 为什么需要：多份 bundle id 相同、路径不同的副本（同 hash 拷贝）曾被同时启动，
/// 每个实例都会挂一遍 `NSEvent.addGlobalMonitorForEvents` 中键监听与剪贴板监听，
/// 而 Carbon 全局热键只有先注册的那个实例能成功——结果是一次中键被处理多次、
/// 快捷键行为取决于谁先启动。`Info.plist` 的 `LSMultipleInstancesProhibited`
/// 只约束 LaunchServices 的常规启动路径（Finder / `open` 同一个 bundle），
/// 不同路径的副本仍可能各自启动，所以启动早期再加一道运行时检查。
enum SingleInstanceGuard {
    /// 已有同 bundle id 的其它实例在跑时：激活它，并返回 true。
    /// 调用方（`main.swift`）应立即退出，不再注册全局热键 / 中键监听 / 剪贴板监听。
    static func activateExistingInstanceIfNeeded() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let peers = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != currentPID }
        guard let existing = peers.first else { return false }

        NSLog("IntentCapture 单实例：已有同 bundle id 实例在运行 pid=%d，激活它并退出本进程。",
              existing.processIdentifier)
        // 激活失败也照常退出：宁可让用户手动点状态栏，也不允许两个实例同时抢全局输入监听。
        _ = existing.activate(options: [.activateIgnoringOtherApps])
        return true
    }
}
