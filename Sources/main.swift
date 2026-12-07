import AppKit

// 单实例：已有同 bundle id 的实例在跑就激活它并退出。
// 必须在创建 AppDelegate 之前，避免第二个实例重复注册全局热键（Carbon 只有首个成功）
// 和中键 / 剪贴板全局监听（每个实例都会各挂一份，导致一次操作触发多次）。
if SingleInstanceGuard.activateExistingInstanceIfNeeded() {
    exit(EXIT_SUCCESS)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
