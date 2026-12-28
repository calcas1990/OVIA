<div align="center">

<br>

# OVIA

**更轻盈的启动方式。**

macOS 26 / 27 &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; SwiftUI &amp; AppKit &nbsp;·&nbsp; MIT

[English](README.md) &nbsp;|&nbsp; 简体中文

<br>

</div>

---

## 设计哲学

应用启动台应当像系统原本的一部分，而不是叠加其上的冗余外壳。

OVIA 遵循克制的工程美学：原生 Liquid Glass 材质、匀称连续的几何轮廓、直接跟手的交互手感、零后台打扰与完全离线的数据主权。不联网、不遥测、不轮询扫描、不默认索取敏感权限。

---

## 三种模式

OVIA 提供三种互斥的启动方式，由唯一启动模式驱动。单击程序坞图标、菜单栏图标与全局快捷键始终保持同一行为。

| 模式 | 定位 | 默认网格 |
| :--- | :--- | :--- |
| **全屏模式** | 覆盖当前桌面空间，自动避开屏幕安全区与刘海 | `7 × 5` |
| **窗口模式** | 连续大圆角 Liquid Glass 窗口，内置原生红黄绿按钮与八向缩放 | `6 × 4` |
| **展开模式** | 贴近程序坞图标展开的纯净图标玻璃气泡 | 仅由你添加 |

---

## 核心特性

- **首启即用的原生排布** — 首次启动自动识别 macOS 系统应用、实用工具、iWork 与游戏，即刻呈现实用且熟悉的默认分页。
- **原生拖拽建组与自动解散** — 拖拽图标至另一图标中心悬停即可建组；组内仅剩一个应用时自动解散，全程支持 `⌘Z` 撤销。
- **连续惯性翻页与柔边渐隐** — 触控板滑动跟手并预测惯性位移，离散滚轮防连跳，边界带柔和橡胶带回弹与两侧光学渐隐。
- **唤起即可直接搜索** — 窗口与全屏模式唤起时自动聚焦搜索框，无需鼠标点击即可打字；`Esc` 首次清空、再次收起，方向键与回车即可流畅启动。
- **双窗口整理与一键收回/放回** — 按 `⌘E` 进入双窗口整理。待整理区配备阻尼回弹与上下柔边渐隐；左侧胶囊内置「全部放回（系统软件在前、第三方软件自然排序在后）」「全部收回」「保存为预设」「取消」「完成」。
- **真正的 Liquid Glass** — 全程采用 `NSGlassEffectView` 与 SwiftUI `.glassEffect`，绝不使用伪模糊填充；完整适配浅色、深色、降低透明度与减少动态效果。
- **8 国语言开箱即用** — 默认跟随系统语言，非支持语种严格回退英文。内置 English、简体中文、繁體中文、日本語、한국어、Deutsch、Français 与 Español。
- **可选「拇指与三指」手势** — 默认关闭。仅在开启时动态加载 `MultitouchSupport.framework`，关闭后彻底反注册释放（后台 `0.0%` CPU）。
- **轻量常驻实测表现** — 待机内存约 `47 MiB`，空闲 CPU `0.0%`，零网络请求、零统计遥测、零第三方包依赖。

---

## 安装指南

1. 下载或自行编译 `OVIA-1.0.0-arm64.dmg`。
2. 将 **OVIA.app** 拖入 **Applications（应用程序）**。
3. 从应用程序或聚焦搜索启动 OVIA。

> **自编译 / 未公证版本的首次打开说明**
>
> 本地构建采用 ad-hoc 签名并开启 Hardened Runtime（不含 Developer ID 与 Apple 公证）。若 macOS Gatekeeper 阻止首次打开，请在「系统设置 → 隐私与安全性」中点击「仍要打开」，或右键 **OVIA.app → 打开**。

---

## 触控板手势配置

「拇指与三指」手势默认关闭，确保 OVIA 启动时不申请任何敏感权限。

1. 打开「设置 → 唤起」，开启「拇指与三指聚拢唤起 / 张开收起」。
2. 按提示点击「前往授权…」，在系统设置中授予「输入监控」权限。
3. 点击「打开触控板设置…」，前往「触控板 → 更多手势」关闭系统自带的「显示桌面」，以免与张开收起手势冲突。

关闭开关后，OVIA 会立即反注册回调并释放所有触控设备句柄，保持后台 `0.0%` CPU 占用。

---

## 从源码构建与测试

需要 macOS 26.0+、Apple Silicon（`arm64`）以及 Xcode 26+（Swift 5 语言模式，零外部依赖）。

```sh
# 静态分析
./script/build_and_run.sh analyze

# Debug 单元与界面生命周期测试
./script/build_and_run.sh test

# Release 压力测试（仅用于验证，勿用于分发）
./script/build_and_run.sh stress

# 独立 Release 构建
./script/build_and_run.sh release

# 封装并校验国际版 UDZO DMG 安装镜像
./Scripts/package.sh
```

构建产物默认输出至 `.build-output`（可通过 `OVIA_OUTPUT_DIR` 覆盖），测试临时数据默认位于系统临时目录（可通过 `OVIA_TEST_ROOT` 覆盖）。

---

## 开源贡献与多语言翻译

欢迎提交 Issue 与 Pull Request，具体规范与验证清单请参阅 [CONTRIBUTING.md](CONTRIBUTING.md)。

新增一种界面语言只需添加一个翻译文件：

1. 将 `OVIA/Resources/en.lproj/Localizable.strings` 复制为 `OVIA/Resources/<locale>.lproj/Localizable.strings` 并翻译全部词条。
2. 在 `OVIA.xcodeproj/project.pbxproj` 的 `knownRegions` 以及 `OVIA/Core/Localization.swift` 的 `AppLanguage` 中注册该语种。
3. 运行 `./script/build_and_run.sh test`，确保键集合 100% 对齐且格式占位符一致。

---

## 许可与声明

- **源代码**：采用 [MIT License](LICENSE) 开源许可。
- **品牌资产**：**OVIA** 名称、字标与应用图标保留品牌及商标权利，不得用于同名分发或商业冒充。
