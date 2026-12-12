# Intent Capture

轻量原生 macOS 效率工具：**鼠标中键长按弹出环形菜单**，一个手势直达截图、OCR、取色、区域翻译，常驻菜单栏、不打扰。

> A lightweight native macOS capture utility — long-press the mouse middle button to open a radial action menu for screenshot, OCR, color-pick and region-translate.

原作者 / Original author: **[yzsyz11](https://github.com/yzsyz11)** · © 2026

**最新版本：[v0.1.2](https://github.com/yzsyz11/intent-capture-mac/releases/tag/v0.1.2)** · Apple Silicon · macOS 13+

## v0.1.2 更新

这次更新主要改善 OCR、区域翻译和日常操作的稳定性：

- **OCR 状态更清楚**：识别期间显示“识别中…”，失败给出提示；启动后在后台预热识别引擎。
- **DeepSeek 翻译边生成边显示**：已完成的译文逐行更新，中断时保留已完成部分并提示进度。
- **API Key 存入 macOS 钥匙串**：启动时迁移旧存储；设置页留空不再误删已保存的 Key。
- **日常操作修复**：支持录制 ⌘ 组合快捷键、剪贴板文本回填、统一提示反馈，并增加单实例保护。

完整更新公告与升级说明见 [CHANGELOG](CHANGELOG.md)。

---

## ✨ 特色

- **中键长按环形菜单**——按住中键，动作环绕光标绽放，滑动选中、松手执行；短按直接跑默认动作。这是最顺手的地方，用过就回不去。
- **框选即所得**——截图复制 / 保存 / 保存并复制、区域 OCR 复制文字、屏幕取色复制 HEX·RGB，不开任何笨重编辑器。
- **区域翻译**——框选屏幕任意区域，原地浮层给出译文；DeepSeek 在线引擎支持逐行流式显示，Apple 原生翻译需要 macOS 15+。
- **剪贴板拓展坞**——历史预览、编辑、固定、批量删除、搜索与键盘导航；选择文本条目时尝试回填之前聚焦的输入框。
- **权限引导向导**——首启/升级自动引导开通权限，一键修复，省心。
- **常驻菜单栏 + 全局快捷键 + 自定义主题色**。

## 📸 截图

| 中键长按 · 环形动作菜单 | 原位置区域翻译 |
|---|---|
| ![环形菜单](docs/screenshots/radial.png) | ![区域翻译](docs/screenshots/translate.png) |

| 剪贴板拓展坞（文本 / 图片 / 色值） | 权限引导向导 |
|---|---|
| ![剪贴板](docs/screenshots/clipboard.png) | ![向导](docs/screenshots/onboarding.png) |

| 功能与翻译引擎设置 | 保存位置与色值格式 |
|---|---|
| ![功能](docs/screenshots/features.png) | ![保存位置](docs/screenshots/save-location.png) |

## 🚀 快速上手

1. 从 [最新 Release](https://github.com/yzsyz11/intent-capture-mac/releases/latest) 下载 `IntentCapture-mac-arm64.dmg`，拖 `IntentCapture.app` 进「应用程序」。GitHub 自动提供的 Source code 压缩包是源码，不是安装包。
2. 首次打开按下面「首次打开」一节绕过 Gatekeeper。
3. 打开后按向导开通两项权限（辅助功能 + 屏幕录制）。
4. **按住鼠标中键**试试——环形菜单会绽放，滑到想要的动作松手即可；**短按中键**直接执行默认动作。

### 从旧版本升级

1. 从菜单栏退出正在运行的 Intent Capture。
2. 下载新 DMG，将其中的 App 拖入「应用程序」，选择替换旧版本，然后重新打开。
3. 若系统提示钥匙串访问，请确认应用来源后按提示授权；已有 DeepSeek API Key 会尝试从旧存储迁移，确认写入成功后才删除旧存储。
4. 若中键或截图失效，打开 App 内「权限设置向导」检查辅助功能与屏幕录制权限，并按提示重新授权或重启 App。

应用没有内置自动更新器，后续版本请从 Releases 下载。当前安装包仅支持 Apple Silicon，不提供 Intel 版本。

### 翻译与数据

- DeepSeek 翻译需要自行配置 API Key 和网络连接；识别出的选区文字会发送到 DeepSeek 服务。
- Apple 原生翻译需要 macOS 15+，首次使用可能需要按系统提示下载语言包；此引擎仍以完整结果返回。
- API Key 保存在 macOS 钥匙串中。剪贴板历史保存在本机，未加密，请避免长期保留敏感内容。
- 翻译调试日志已移除主动记录原文、译文和 API Key 的内容，主要记录状态、行数、字符数和耗时。
- 剪贴板回填依赖目标应用暴露可编辑的辅助功能焦点；不支持的应用会降级为复制，随后可手动粘贴。

## 🔓 首次打开（重要）

本应用为自签、未经 Apple 公证，首次打开会被 Gatekeeper 拦下。用下面任一方法放行（**方法 1 已实测可用**）：

**方法 1 · 系统设置放行（推荐）**
1. 先**双击一次** `IntentCapture.app`，会弹「无法打开」，点「完成」。
2. 打开「系统设置」→「隐私与安全性」，**向下滚到「安全性」一节**。
3. 会看到一行「已阻止使用 IntentCapture…」，点右侧「**仍要打开**」。
4. 弹窗里再点一次「**仍要打开**」，按提示输入密码。之后正常双击即可。

**方法 2 · 右键打开**
在「应用程序」里右键（Control 点按）`IntentCapture.app` →「打开」→ 再点「打开」。

**方法 3 · 终端去隔离**（若提示「已损坏」）
```bash
xattr -dr com.apple.quarantine /Applications/IntentCapture.app
```

## 🔐 权限

| 权限 | 用途 | 位置 |
|---|---|---|
| 辅助功能 | 鼠标中键全局监听 | 系统设置 → 隐私与安全性 → 辅助功能 |
| 屏幕录制 | 截图 / 取色 / OCR | 系统设置 → 隐私与安全性 → 屏幕录制 |

App 内「权限设置向导」会带你走完，屏幕录制授权后需重启一次 App 生效。

## 💻 环境要求

- Apple Silicon Mac
- macOS 13 或更高

## 🛠 从源码构建（可选）

```bash
xcode-select --install            # 一次性：命令行工具
bash scripts/verify-macos.sh      # 回归检查、测试与 Swift 类型检查
bash scripts/package-macos.sh     # 构建 .app 与 .dmg → release/
bash scripts/check-package.sh     # 检查包结构、代码签名与 DMG 完整性
```

跨版本保留系统权限依赖稳定签名身份，先运行一次：

```bash
bash scripts/create-signing-identity.sh
```

打包脚本优先使用已有的 `IntentCapture Local Signing` 自签身份，也可通过 `CODESIGN_IDENTITY` 指定身份；找不到时回退为 ad-hoc 签名。自签不等于 Apple Developer ID 签名或公证，跨机器安装仍需按首次打开说明放行。

### 维护者发布步骤

目前采用本机打包、上传 Release 的方式，普通 `git push` 不会自动生成安装包。

1. 更新 `Info.plist` 中的应用版本与构建号，同步本 README 和 `CHANGELOG.md`。
2. 运行上述验证、打包和包检查命令，在 Mac 上检查新包的实际运行。
3. 将本次改动提交并推送，在相同提交上创建对应的 `v` 前缀版本标签与 GitHub Release。
4. 上传新生成的 `release/IntentCapture-mac-arm64.dmg` 和 SHA256 校验文件，填写本版更新公告后发布。

包检查脚本会显示 Gatekeeper 评估结果，但允许未经公证的包继续检查；“包检查通过”不表示已通过 Apple 公证。

## 📄 许可与署名

基于 [MIT 许可](LICENSE) 开源：**你可以自由使用、修改、再分发，但必须保留原作者 yzsyz11 的版权署名。** 抹去署名或冒充原作者属于违反许可。

原作者：[yzsyz11](https://github.com/yzsyz11)　·　欢迎 star、fork、提 issue。
