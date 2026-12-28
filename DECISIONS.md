# 技术决策
窗口生命周期、重新打开事件、原生八向缩放、第一响应者与坐标交给 AppKit，控件和过渡由 SwiftUI 实现。NSPanel 覆盖当前空间，避免新建全屏空间。Dock 无需授权的定位采用触发时鼠标与可见屏幕差值估计，不访问 Dock 进程。按可见区域裁定上限。
使用真实玻璃控件和窗口后方系统材质，不分析屏幕像素，也不声明支持任意模糊半径。尊重系统辅助功能。
索引与布局独立，以 UUID 关联。数百条应用、少量预设适合带版本的 Codable 文件和有限快照，避免额外数据库依赖。图标按显示需求有界缓存。
本地非沙盒应用，以公开接口跨目录发现和启动，避免默认文件授权对话框，不申请辅助功能、录屏或完全磁盘访问。只注册用户选择的快捷键和登录项。

## 实测后定案

- P0 用相同符号的 30 个单元，连续改宽和布局 120 次，NSCollectionView 127.3 ms，SwiftUI LazyVGrid 588.0 ms，SwiftUI 直接位置布局 94.3 ms。此项是离屏对比。主网格采用直接定位，快捷面板长列表用惰性布局。
- 鼠标抬起才经 Layout.move 提交。同网格用 NSView 自己处理按压、位移、临时浮起与命中，离开网格交接 NSDraggingSession。组内少于两项在事务末尾解散。休眠状态不运行悬停定时器。没有给每个应用叠加玻璃。
- 窗口反复重建时测试进程内存持续上升，改为只短时保留最近一个窗口，跨模式释放。关闭时先 orderOut，12 秒未再次唤起便关闭和移除内容视图。编辑窗口不参与复用。
- 点击程序坞或在访达再次打开可能都会收到重新打开事件。按触发点、可视边界和边缘距离估算三角位置，不假定掌握系统程序坞内部布局。屏幕没有有效锚点时优先保持可见。
- 参考苹果公开文档 [重新打开事件](https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationshouldhandlereopen%28_%3Ahasvisiblewindows%3A%29)、[Liquid Glass](https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views)、[显示器可用范围](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe)、[登录项](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp)。以本机 SDK 和最低目标版本编译复核。

## RC2 架构定案（2026-12-27）

- **连续大圆角玻璃窗口**：采用 `GlassWindow`（`styleMask: [.borderless, .resizable]` + `NSGlassEffectView` 连续 `32–40pt` 圆角 + `standardWindowButton(_:for: .titled)` 内置真实交通灯 + 官方 macOS 15+ `NSCursor.frameResize` 八向边缘缩放），避免 `.titled` `NSThemeFrame` 在大圆角外产生直角断层或阴影残留，全程零私有 API。
- **单一互斥模式源**：以 `Preferences.launchMode` 作为唯一持久化启动模式真相源，配合 `PresentationState` 状态机与冷启动 280ms / 失焦 220ms 防抖；`Preferences` 与 `Layout` 手写 `init(from:)` 使用 `decodeIfPresent` 完整兼容 RC1 数据。
- **固定 `6×4` 网格**：窗口模式缩放全程保持固定行列（默认 `6×4`），仅等比例缩放图标、间距与四边光学留白，不再随放大无限增列。
- **展开模式三层 Dock 定位**：分离 `DockAnchor` / `QuickPanelPlacement` / `tipOffset`，通过 `UserDefaults(suiteName: "com.apple.dock")` 只读物理放大模型实现无权限基础跟随；`AccessibilityDockProbe` 仅在外部已授权时被动读取真实坐标，绝不调用 `AXIsProcessTrustedWithOptions` 弹窗。
- **拖拽与双窗口互斥整理**：移除 `cacheDisplay` 截屏，改用纯透明 `cleanDragImage` / `cleanFolderDragImage` 与原位置瞬时隐藏；引入 `DragStateTracker` 62% 中心滞回锁定防目标逃跑；新增 `PageOrigin`（`.manual` / `.automatic`），完成整理时将未整理应用自动放入新建尾页而不填入手动空位，展开模式绝不自动填补。

## 1.0.0 构建 3

- 已有行列按原值保留。首次预设以 0 表示使用模式默认，固定数值直接覆盖。系统区和后续应用分逻辑页，修改排序从不改变展开面板。
- AppKit 的 contentView 保持指向真实外壳，单独挂载 SwiftUI 宿主。将初始响应交给外壳，避免反复唤起时搜索框触发系统自动填充。首击由实际命中区域接收。11pt 边带、25pt 四角、38pt 左右圆角均是项目选择。
- 分组预览 UUID 只在成功拖放时写入。图标浮层独立于页面。连续滚动只渲染当前页及两侧邻页，以释放速度预测位移，后续惯性事件不重复翻页。
- 设置改为固定侧栏。临时路径提示移到应用程序；系统注册状态单独读取。打包使用原字标和从品牌 PNG 构建的 ICNS，只有安装映像内的两个可见对象参与拖放。
- 窗口首个按钮中心距左、上各 30 pt，独立于搜索框。27 pt 时会占用左上角 (22,22) 缩放命中点。窗口搜索框顶距 28 pt、高 48 pt。全屏搜索框顶距为当前屏幕 safeAreaInsets.top 加 32 pt，高 52 pt。
