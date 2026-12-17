<div align="center">

<img src="Assets/source/IntentCaptureAppIcon-A-transparent.png" width="96" height="96" alt="iCap App Icon" />

# iCap

**一按中键，直达意图。**

轻量原生 macOS 液态玻璃效率工具（原 Intent Capture）<br/>
鼠标中键长按呼出环形轮盘，一个手势直达截图、OCR、取色、原位流式翻译与剪贴板复用，常驻菜单栏、不打扰。

<sub>A lightweight native macOS Liquid Glass capture utility — long-press the mouse middle button to summon a radial wheel for screenshot, OCR, color-picking, live in-place translation, and clipboard recall.</sub>

<p>
  <a href="https://github.com/yzsyz11/iCap/releases/latest">
    <img src="https://img.shields.io/badge/Release-v0.2.0-14B8E4?style=for-the-badge" alt="Release v0.2.0" />
  </a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20·%20Apple%20Silicon-1C1C1E?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 13+ Apple Silicon" />
  <img src="https://img.shields.io/badge/UI-Liquid%20Glass-0A84FF?style=for-the-badge" alt="Liquid Glass UI" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-30D158?style=for-the-badge" alt="MIT License" />
  </a>
</p>

<p>
  <a href="https://github.com/yzsyz11/iCap/releases/latest"><strong>⬇️ 下载 v0.2.0 安装包（DMG）</strong></a>
  &nbsp;·&nbsp;
  <a href="#-核心体验">🎯 核心体验</a>
  &nbsp;·&nbsp;
  <a href="#-快速上手">🚀 快速上手</a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md">📝 更新日志</a>
</p>

<br/>

<img src="docs/screenshots/hero-showcase.png" width="100%" alt="iCap Liquid Glass 全景预览" />

</div>

---

## ✨ v0.2.0 · 正式更名 `iCap` & Liquid Glass 全面焕新

> 原项目 **Intent Capture** 现正式更名为更简短好记的 **`iCap`**；底层 Bundle ID（`local.intentcapture.mac`）、钥匙串存储与剪贴板历史路径保持完全兼容，老用户升级零数据断层。完整变更见 [CHANGELOG.md](CHANGELOG.md)。

- **原生 Liquid Glass 液态玻璃体系**：全面遵循 Apple macOS 设计规范，macOS 26+ 原生启用 `NSGlassEffectView`，macOS 13–15 自动退化为高精磨砂与连续细描边。
- **黑白双配色一键切换**：外观页新增「跟随系统 / 浅色（白）/ 深色（黑）」全局主题切换，搭配 8 款光泽强调色珠与系统自定义取色器实时生效。
- **环形轮盘与翻译覆层升级**：光学玻璃中键轮盘带 Q 弹扇区外扩与指向光弧；原位区域翻译自动采样背景明暗以 94%+ 高遮盖玻璃卡片消除重影，配独立悬浮液态控制胶囊。
- **无缝悬浮剪贴板拓展坞**：解决叠层阴影与顶缘白线，呈现通透一体的单层液态玻璃悬浮条。
- **钥匙串防连弹优化**：进程内安全缓存 DeepSeek API Key，图标渲染只查存在性不读密文，告别反复弹窗确认。

---

## 🎯 核心体验

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🌀 中键环形液态轮盘</h3>
      <p><strong>短按中键</strong>直接执行默认动作；<strong>长按中键</strong>在光标四周绽放 6 扇区 Q 弹光学玻璃轮盘，滑动微弹选中、中心透镜实时反馈，松手即执行——用过就回不去。</p>
      <img src="docs/screenshots/radial.png" width="100%" alt="中键环形液态轮盘" />
    </td>
    <td width="50%" valign="top">
      <h3>🌐 原位流式区域翻译</h3>
      <p>框选屏幕任意外文区域，自动感知底色明暗并以高遮盖磨砂卡片原位覆盖译文。DeepSeek 引擎支持逐行流式生成，悬浮控制胶囊一键<strong>对照原文</strong>或<strong>复制译文</strong>；亦支持 Apple 原生翻译（macOS 15+）。</p>
      <img src="docs/screenshots/translate.png" width="100%" alt="原位流式区域翻译" />
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌓 黑白双主题与自定义强调色</h3>
      <p>全新悬浮侧边栏主窗，一键切换<strong>浅色（白）/ 深色（黑）/ 跟随系统</strong>，自由定制全局强调色，顶部实时呈现后台中键监听状态与快捷入口。</p>
      <img src="docs/screenshots/appearance.png" width="100%" alt="黑白双主题与自定义强调色" />
    </td>
    <td width="50%" valign="top">
      <h3>📋 底部悬浮剪贴板拓展坞</h3>
      <p><code>⌘D</code> 随叫随到，悬停于 macOS Dock 之上。支持文本 / 图片 / 链接 / 色值历史预览、搜索、编辑、置顶固定、批量删除、<code>1–9</code> 键盘直选，并自动回填此前聚焦的输入框。</p>
      <img src="docs/screenshots/clipboard.png" width="100%" alt="底部悬浮剪贴板拓展坞" />
    </td>
  </tr>
</table>

---

## ⚡ 六大原子动作

| 动作 | 触发方式 | 效果说明 |
| :--- | :--- | :--- |
| **截图复制** | 框选区域 | 截图直接写入系统剪贴板，随手粘贴，不开笨重编辑器 |
| **截图保存** | 框选区域 | 保存高清 PNG 至自定义目录 |
| **保存并复制** | 框选区域 | 落盘归档的同时复制到剪贴板，一步到位 |
| **OCR 复制** | 框选文字 | 后台预热 Apple Vision 引擎，毫秒级精准识别中英文本 |
| **区域翻译** | 框选外文 | 原位覆盖译文浮层，支持 DeepSeek 逐行流式与原文对照 |
| **取色复制** | 点击像素 | 精准拾取屏幕色值，支持一键复制 `HEX` / `RGB` 格式 |

---

## 🚀 快速上手

> **系统要求**：Apple Silicon Mac · macOS 13 或更高版本（macOS 26+ 自动解锁原生 Liquid Glass 材质）。

1. 前往 [**最新 Release**](https://github.com/yzsyz11/iCap/releases/latest) 下载 **`iCap-mac-arm64.dmg`**（注意：GitHub 自动生成的 Source code 压缩包是源码，不是安装包），将 **`iCap.app`** 拖入「应用程序」。
2. 首次打开若触发 Gatekeeper 拦截，展开下方「首次打开放行」完成一次性确认。
3. 打开后按内置「权限引导向导」开启 **辅助功能** 与 **屏幕录制** 两项权限。
4. **按住鼠标中键**试试看——环形轮盘绽放，滑到任意动作松手即执行；**短按中键**直达默认动作，`⌘D` 随时呼出剪贴板拓展坞。

<br/>

<details>
<summary><strong>🔓 首次打开（Gatekeeper 放行 3 种方法，实测可用）</strong></summary>

<br/>

本应用为本机自签、未经 Apple 公证，首次打开会被系统安全策略拦截，任选以下一种方式放行即可：

**方法 1 · 系统设置放行（推荐）**
1. 双击一次 `iCap.app`，弹出提示后点「完成」。
2. 打开「系统设置」→「隐私与安全性」，向下滚动到「安全性」一节。
3. 找到「已阻止使用 iCap…」一行，点击右侧「**仍要打开**」并在弹窗中再次确认。

**方法 2 · 右键打开**
在「应用程序」中按住 Control 键点按 `iCap.app` →「打开」→ 再次点「打开」。

**方法 3 · 终端移除隔离属性**（若提示「已损坏」）
```bash
xattr -dr com.apple.quarantine /Applications/iCap.app
```

</details>

<details>
<summary><strong>🔐 权限用途、隐私与钥匙串安全说明</strong></summary>

<br/>

| 权限 | 用途 | 系统设置位置 |
| :--- | :--- | :--- |
| **辅助功能** | 全局监听鼠标中键手势与剪贴板输入框回填 | 系统设置 → 隐私与安全性 → 辅助功能 |
| **屏幕录制** | 区域截图、屏幕取色、OCR 识别与区域翻译 | 系统设置 → 隐私与安全性 → 屏幕录制 |

- **关于钥匙串弹窗**：`iCap` **绝不读取**你钥匙串中的任何其他密码，仅存取本应用专属条目 `local.intentcapture.mac`（用于加密保管你的 DeepSeek API Key）。升级版本首次访问时，在系统弹窗中点击「**始终允许**」即可。
- **翻译与本地数据**：
  - DeepSeek 引擎需自行配置 API Key 并联网，仅将框选识别出的文本发送至 DeepSeek 接口。
  - Apple 原生翻译需 macOS 15+，首次使用按系统提示下载语言包后即可离线翻译。
  - 剪贴板历史保存于本机应用支持目录，未加密，建议避免长期保留敏感密码内容。
  - 调试日志默认关闭，且已剔除原文、译文与 API Key 等敏感信息。

</details>

<details>
<summary><strong>⬆️ 从旧版 Intent Capture 平滑升级</strong></summary>

<br/>

1. 从菜单栏退出正在运行的旧版 Intent Capture（或删除 `/Applications/IntentCapture.app`）。
2. 下载新版 `iCap-mac-arm64.dmg`，将 `iCap.app` 拖入「应用程序」并打开。
3. 由于底层 Bundle ID 保持 `local.intentcapture.mac` 不变，原有的 DeepSeek API Key、偏好设置与剪贴板历史均会自动继承。
4. 若中键或截图未立即生效，在菜单栏打开「权限设置向导」按提示重新勾选辅助功能与屏幕录制，并重启一次 App 即可。

</details>

<details>
<summary><strong>🛠 从源码构建与稳定签名（开发者）</strong></summary>

<br/>

```bash
xcode-select --install            # 一次性安装命令行工具
bash scripts/verify-macos.sh      # 单元测试、回归检查与 Swift 类型检查
bash scripts/package-macos.sh     # 编译构建 iCap.app 与 release/iCap-mac-arm64.dmg
bash scripts/check-package.sh     # 校验应用结构、签名与 DMG 完整性
```

如需在跨版本开发时保留 TCC 系统权限，可先在本机创建稳定自签身份：

```bash
bash scripts/create-signing-identity.sh
```

打包脚本优先使用 `IntentCapture Local Signing` 本地签名身份（也可通过 `CODESIGN_IDENTITY` 指定），未配置时自动回退为 ad-hoc 签名。

</details>

---

<div align="center">

基于 [MIT License](LICENSE) 开源 · 原作者 [**yzsyz11**](https://github.com/yzsyz11) · © 2026<br/>
<sub>你可以自由使用、修改、再分发，但必须保留原作者 yzsyz11 的版权署名。</sub>

如果 **iCap** 帮你省下了每天上百次重复点击，欢迎点一颗 ⭐ **Star**！

</div>
