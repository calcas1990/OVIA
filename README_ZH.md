<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Assets/ovia-wordmark-white.png" type="image/png">
    <source media="(prefers-color-scheme: light)" srcset="Docs/Assets/ovia-wordmark-black.png" type="image/png">
    <img src="Docs/Assets/ovia-wordmark-black.png" alt="OVIA" width="160" height="61">
  </picture>
</p>

<p align="center"><sub>APPLICATION LAUNCHER &nbsp; / &nbsp; FOR MAC</sub></p>

<p align="center">
  <sub><a href="README.md">English</a> &nbsp;·&nbsp; 简体中文</sub>
</p>

<br>

<h1 align="center">更轻盈的启动方式。</h1>
<p align="center">按你的直觉排列每一款应用。<br>专为 Apple Silicon Mac 打造的原生离线应用启动台。</p>
<p align="center"><sub>OVIA 1.0.0 &nbsp; / &nbsp; APPLE SILICON &nbsp; / &nbsp; macOS 26 &middot; 27</sub></p>
<p align="center"><a href="#installation"><strong>下载与构建</strong></a> &nbsp;·&nbsp; <a href="#organize">双窗口整理</a> &nbsp;·&nbsp; <a href="#technical">架构与细节</a></p>

<p align="center">
  <img src="Docs/Assets/readme/hero.webp" alt="OVIA 浅色与深色 Liquid Glass 概览" width="100%">
</p>

<br><br>

<p align="center"><sub>01 &nbsp; / &nbsp; THREE LAUNCH MODES</sub></p>
<h2 align="center">一次唤起，三种原生形态</h2>
<p align="center">选择最顺手的呈现方式。单击程序坞图标、菜单栏图标与全局快捷键始终指向同一启动模式，<br>互斥切换，干净克制。</p>

<img src="Docs/Assets/readme/fullscreen-light.webp" alt="OVIA 全屏通透磨砂模式" width="100%">
<p align="center"><sub>FULL SCREEN &nbsp; / &nbsp; 原生窗口后方实时强磨砂背景、加大居中搜索胶囊、协调紧凑图标行距，自动避让刘海与菜单栏安全区</sub></p>

<p align="center"><img src="Docs/Assets/readme/window-light.webp" alt="OVIA 窗口模式 浅色" width="49%"> <img src="Docs/Assets/readme/window-dark.webp" alt="OVIA 窗口模式 深色" width="49%"></p>
<p align="center"><sub>WINDOW &nbsp; 浅色与深色 &nbsp; / &nbsp; 连续大圆角 Liquid Glass（深色零黑边）、原生红黄绿按钮与八向边缘缩放，开合弹簧对标系统原生「App」</sub></p>

<p align="center"><img src="Docs/Assets/readme/expanded-panel.webp" alt="OVIA 程序坞展开模式" width="52%"></p>
<p align="center"><sub>EXPANDED &nbsp; / &nbsp; 垂直高度锁定静态程序坞边缘（免疫放大跳动），底部指针实时追踪 OVIA 图标；整理态支持 <code>+</code> / <code>-</code> 一键增删与气泡内拖拽排序</sub></p>

<br><br>

<p align="center"><sub>02 &nbsp; / &nbsp; INSTANT INTERACTION</sub></p>
<h2 align="center">唤起即搜，跨页随手分组</h2>
<p align="center">打开即可直接打字搜索（支持拼音与首字母匹配），按一次 <code>Esc</code> 清空检索，再按一次收起。<br>拖拽应用或文件夹停靠左右边缘，短暂首延迟后持续按住可连续翻越多页，亦可在拖拽途中直接拨动鼠标滚轮或触控板双指翻页。</p>

<p align="center"><img src="Docs/Assets/readme/folder-open.webp" alt="OVIA 文件夹展开态" width="88%"></p>
<p align="center"><sub>NATIVE FOLDERS &nbsp; / &nbsp; 全屏与窗口界面正居中展开、中心滞回防逃跑建组、原地重命名、拖出流畅不断链、2&rarr;1 自动解散，全程支持 <code>⌘Z</code> 撤销</sub></p>

<br><br>

<a name="organize"></a>
<p align="center"><sub>03 &nbsp; / &nbsp; DUAL-WINDOW ORGANIZE MODE</sub></p>
<h2 align="center">双窗口整理，井井有条</h2>
<p align="center">按 <code>⌘E</code> 进入独立双窗口整理工作台。左侧直接以成品窗口呈现当前画布（常驻尾随空白新页支持滚轮直达），<br>右侧汇聚全部待整理应用并在标题栏集成 3 组 7 图标 Liquid Glass 操作胶囊——两边严格互斥（包含文件夹内子应用）。<br>既可点击图标右上角黑白 <code>+</code> / <code>-</code> 角标一键加入当前页或收回，也可自由跨窗拖拽，确认点击勾选按钮后方才提交。</p>

<img src="Docs/Assets/readme/organize-mode.webp" alt="OVIA 双窗口整理模式" width="100%">
<p align="center"><sub>ORGANIZE &nbsp; / &nbsp; 左侧成品画布配备 <code>-</code> 角标 &nbsp;·&nbsp; 右侧待整理区集成顶部 3 组 7 图标 Liquid Glass 操作胶囊、<code>+</code> 角标与上下柔边渐隐</sub></p>

| 胶囊操作 | 说明 |
| :--- | :--- |
| **添加应用** | 打开原生文件选择器，从任意文件夹或外接磁盘添加外部 `.app` 应用至 OVIA 目录，绝不移动或修改原应用。 |
| **刷新应用列表** | 原地重新扫描已安装应用、自定义目录与外部应用（扫描时显示原生迷你进度指示，完成后柔和点亮 2 秒提示），不破坏现有分页与文件夹。 |
| **全部放回** | 按规范顺序一键将待整理应用放回画布——macOS 系统应用排完后**强制另起新页**再排列第三方应用，两类绝不混页；仅含单类时不产生多余空页。 |
| **全部收回** | 一步将画布上全部应用收回右侧待整理区，支持单步 `⌘Z` 撤销。 |
| **保存为预设** | 将当前草稿另存为全新预设，保留原预设不变。 |
| **取消** | 弹出原生配色确认框（左侧灰色「继续整理」/ 右侧跟随系统重点色「放弃修改」，绝不染红）。 |
| **完成** | 原子提交当前画布并自动清理全部空白页；未放入画布的应用继续保留在待整理池中，绝不强塞尾页或填入手动预留空位。 |

<br><br>

<p align="center"><sub>04 &nbsp; / &nbsp; SHORTCUTS, GESTURES &amp; PERSONALIZATION</sub></p>
<h2 align="center">细腻手势，顺手直达</h2>
<p align="center">全新原生按键直录器支持直接按下键盘录入全局唤起与预设切换快捷键——涵盖 <code>⌥ + Space</code> 等单修饰键组合、裸按 <code>F1–F19</code>（如经典启动台键位 <code>F4</code>）、<br>全组合多修饰键以及<strong>双击修饰键</strong>（双击 <code>⌥</code> / <code>⌘</code> / <code>⌃</code> / <code>⇧</code>），配备防误触状态机与非侵入式冲突占用提示。<br>可选开启「App（捏拢拇指和其他三指）」触控板手势（兼容 3 / 4 / 5 指聚拢与张开），搭配 <code>0%–100%</code> 通透度调节、历史快照及 8 国语言实时切换。</p>

<p align="center"><img src="Docs/Assets/readme/settings-gesture-light.webp" alt="OVIA 触控板双栏预览卡 浅色" width="49%"> <img src="Docs/Assets/readme/settings-appearance-dark.webp" alt="OVIA 自定义遮罩不透明度 深色" width="49%"></p>
<p align="center"><sub>SHORTCUTS &nbsp; 纯矢量双栏微动效预览与只读防冲突检测 &nbsp; / &nbsp; APPEARANCE &nbsp; 自定义 0%–100% 通透度实时调节</sub></p>

<br><br>

<a name="installation"></a>
<p align="center"><sub>05 &nbsp; / &nbsp; BUILT FOR MAC</sub></p>
<h2 align="center">完全离线，轻盈克制</h2>
<p align="center">完整覆盖 macOS 原生应用、Apple Silicon iPhone / iPad 应用、顶层菜单栏工具、Web 应用、软链接替身与任意外部路径。<br>零遥测、零联网、零轮询扫描、零第三方包依赖。<br>待机内存约 <code>47 MiB</code>，空闲 CPU <code>0.0%</code>。可选触控板手势仅在开启时动态加载，关闭即彻底释放。</p>

<a name="technical"></a>

<details>
<summary>下载、安装与首次打开说明</summary>

系统要求：**Apple Silicon（`arm64`）** Mac，运行 **macOS 26 或 macOS 27**。

1. 前往 **GitHub Releases** 下载最新 `OVIA-1.0.0-arm64.dmg`（或按下方说明从源码构建）。
2. 双击打开磁盘映像，将 **OVIA.app** 拖入 **Applications（应用程序）**。
3. 从应用程序或聚焦搜索启动 OVIA。

> **ad-hoc 签名版本的首次打开说明**
>
> 发布包与本地构建均采用 ad-hoc 签名并开启 Hardened Runtime（不含 Developer ID 与 Apple 公证）。若 macOS Gatekeeper 阻止首次打开，请在「系统设置 → 隐私与安全性」中点击「仍要打开」，或右键 **OVIA.app → 打开**。

</details>

<details>
<summary>全量应用发现、手动刷新与自定义外部应用</summary>

- **与系统「应用程序」完全对齐**：完整扫描标准 macOS 应用、Apple Silicon 上的 iPhone / iPad 应用（`WrappedBundle` / `Wrapper/*.app`）、顶层菜单栏应用（`LSUIElement`）、多渠道用户子目录（`~/Applications`、Chrome / Safari Web Apps、Homebrew、Setapp 等）以及指向 `.app` 的符号链接与访达替身，按规范化真实路径与 Bundle ID 自动去重，仅过滤纯后台无界面守护进程（`LSBackgroundOnly`）与包内辅助组件。
- **手动刷新应用列表（`⌘R`）**：支持在菜单栏右键、程序坞右键、整理模式工具区、顶部 **OVIA → 刷新应用列表**（`⌘R`）或 **设置 → 整理与预设** 一键重扫，实时增量同步新安装应用、自动清理已卸载失效条目并保持现有分页与文件夹顺序不乱，提供轻量非侵入式状态反馈。
- **自定义添加与移出外部应用**：在 **设置 → 整理与预设** 或整理模式点击「添加应用」，可多选定位任意文件夹、开发构建目录或外接磁盘上的 `.app` 包（持久化保存在本地 `state.json` 并支持快照备份恢复）；随时可在设置列表或右键菜单点击「移出自定义列表」，仅从 OVIA 列表移除，绝不触碰磁盘原始 `.app` 文件。

</details>

<details>
<summary>全局快捷键直录、单功能键与双击修饰键</summary>

在「设置 → 唤起」中，可为「唤起 / 收起 OVIA」及任意布局预设绑定全局快捷键：

- **直接按下键盘录制**：打开录制弹窗自动聚焦录制框，直接按下组合键即可实时生成精致按键胶囊（录制期间自动暂停 OVIA 全局热键监听防止误触发，关闭或保存时严格对称恢复；按 `Esc` 退出录制），同时提供 `⌥ + 空格`、`F4`、`双击 ⌥` 常用预设与一键清除。
- **支持四大类触发方式**：
  - **单修饰键 + 安全键**：完整支持单独 `⌥`、`⌃`、`⌘` 搭配 `Space`（`⌥ + Space`、`⌃ + Space`、`⌘ + Space`）、`Tab`、`Return`、方向键、`F1–F19`，以及 `⌃` / `⌘` 搭配字母或数字键；严格拦截裸单键普通字符与裸 `⌥` / `⇧` + 字符，防止劫持日常打字与特殊符号输入。
  - **无修饰键单功能键**：支持裸按 `F1–F19`（含经典 Mac 启动台键位 `F4`）一键直呼。
  - **多修饰键全组合**：支持全部 2–4 个修饰键组合（`⌃⌥`、`⌃⇧`、`⌥⌘`、`⌃⌘`、`⌥⇧`、`⇧⌘`、`⌃⌥⇧`、`⌃⇧⌘`、`⌥⇧⌘`、`⌃⌥⌘`、`⌃⌥⇧⌘`）搭配任意按键。
  - **双击修饰键唤起**：支持双击 `⌥`、双击 `⌘`、双击 `⌃`、双击 `⇧`（两次敲击间隔 &le; `0.32s`、单次按压 &le; `0.28s` 长按自动取消，期间夹杂任何其他修饰键、普通按键或鼠标点击立即中止清零；基于公开 `NSEvent` `flagsChanged` 监听，不索取辅助功能权限、零 TCC 弹窗）。
- **冲突检测与向后兼容**：自动拦截同应用重复槽位绑定，当底层系统热键被占用（如聚焦搜索 `⌘ + Space`）时给出温和本地化提示；100% 无缝兼容旧版 `state.json` 与历史备份快照。

</details>

<details>
<summary>触控板手势与只读冲突检测</summary>

「App（捏拢拇指和其他三指）」手势**默认关闭**，确保 OVIA 启动时不申请任何敏感权限。

1. 打开「设置 → 唤起」，开启 **App** 开关。
2. 按提示授予「输入监控」权限，用于接收 3 / 4 / 5 指多点触控径向捏拢与张开手势。
3. 点击「打开触控板设置」（直达 **系统设置 → 触控板 → 更多手势**），按只读检测提示关闭可能冲突的系统「App」或「显示桌面」开关。

OVIA 严禁改写任何系统偏好或重启 Dock；设置窗口非激活时预览动效自动暂停重绘，关闭开关后立即反注册回调并释放所有设备句柄（后台 `0.0%` CPU）。

</details>

<details>
<summary>历史备份、节流去重与预设管理</summary>

- 版本化原子 JSON 写入，损坏时可自动从最近有效快照恢复。
- **自动备份节流与去重**：拖动透明度/图标大小滑块等纯外观微调不会触发备份，重复内容不落盘，实质布局变更至少间隔 5 分钟才记录一条自动快照。
- 「恢复历史版本」旁提供一键「清除」按钮（原生确认框：左灰「取消」/ 右重点色「清除历史」），并支持 JSON 预设导入导出。

</details>

<details>
<summary>从源码构建与测试</summary>

需要 macOS 26.0+（macOS 26 / 27）、Apple Silicon（`arm64`）与 Xcode 26+（Swift 5 语言模式，零外部依赖）。

```sh
# 静态分析
./Scripts/build_and_run.sh analyze

# Debug 单元、多语言与生命周期测试
./Scripts/build_and_run.sh test

# Release 压力测试（仅用于验证，勿用于分发）
./Scripts/build_and_run.sh stress

# 独立 Release 构建
./Scripts/build_and_run.sh release

# 封装并校验国际版 UDZO DMG 安装镜像
./Scripts/package.sh
```

构建产物默认输出至 `.build-output`（可通过 `OVIA_OUTPUT_DIR` 覆盖）。本文全部展示图均在隔离干净的纯英文系统应用沙盒中自动截取，仅包含 macOS 系统自带应用，**零本机第三方应用图标泄露**。

</details>

<details>
<summary>8 国语言实时切换与参与贡献</summary>

内置 **English、简体中文、繁體中文、日本語、한국어、Deutsch、Français、Español**，默认跟随系统并严格回退英文；应用内切换语言即时刷新全部窗口、菜单与默认预设标题，全量菜单与按钮清零多余省略号。

参与贡献请参阅 [CONTRIBUTING.md](CONTRIBUTING.md)。新增一种界面语言仅需三步：

1. 将 `OVIA/Resources/en.lproj/Localizable.strings` 复制为 `OVIA/Resources/<locale>.lproj/Localizable.strings` 并完成翻译。
2. 在 `OVIA.xcodeproj/project.pbxproj` 的 `knownRegions` 及 `OVIA/Core/Localization.swift` 的 `AppLanguage` 中注册该语种。
3. 运行 `./Scripts/build_and_run.sh test`，验证键集合 100% 对齐、占位符一致、无末尾省略号且界面布局无溢出。

</details>

## 许可与声明

- **源代码**：采用 [MIT License](LICENSE) 开源许可。
- **品牌资产**：**OVIA** 名称、官方字标与应用图标保留品牌及商标权利，不得用于同名分发或商业冒充。

<br>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Assets/ovia-wordmark-white.png" type="image/png">
    <source media="(prefers-color-scheme: light)" srcset="Docs/Assets/ovia-wordmark-black.png" type="image/png">
    <img src="Docs/Assets/ovia-wordmark-black.png" alt="OVIA" width="88" height="34">
  </picture>
</p>
<p align="center"><sub>OVIA &nbsp; / &nbsp; APPLICATION LAUNCHER FOR MAC</sub></p>
