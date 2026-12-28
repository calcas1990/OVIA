# 原生 Launchpad 交互与视觉对照

依据 [Apple macOS 15 手册](https://support.apple.com/en-ie/guide/mac-mini/aside/apd2d2a58738/2024/mac/15) 和[官方示意截图](https://help.apple.com/assets/6751DB23764B24F68702812D/6751DB2EEED391E9530F09D9/en_US/4f7948b0e0fcfa43ff825a71f688d9af.png)。已查看原图。[MacMost 演示及文字稿](https://macmost.com/mac-basics-using-launchpad.html) 是早期版本，限文字稿佐证。未取得 Sonoma 可逐帧核对的原始录像。停留、速度、曲线和窗口尺寸均为 OVIA 参数。未重置 Dock。

|依据与行为|构建 2 差异和原因|修正方向与验收|
|---|---|---|
|截图为七列五行，首行 App Store 至 Notes，末行有 Other、Games。[历史重置观察](https://digitash.com/apple/macos/reset-launchpad-layout-default-macos/)称第三方靠后|Session.reconcile 把全部按名称追加，没区分系统区|稳定身份映射和[应用类别](https://developer.apple.com/documentation/bundleresources/information-property-list/lsapplicationcategorytype)，用独立目录首启、复启，核对无单成员夹和空快捷面板|
|手册确认拖入成组、拖出、再排序|旧网格到松手后才展开，原测试直接调用输入视图且解散直接改模型|中心滞回、悬停预览和提交分开，沿鼠标链测试，取消比对布局|
|手册确认双指与 ⌘←/→，AppKit 区分[惯性阶段](https://developer.apple.com/documentation/appkit/nsevent/momentumphase)|旧滚轮小增量覆盖，松手替换切片，边缘可连翻|邻页连续位移，逐次检查反向、释放和边界，硬件单列|
|[系统移动](https://developer.apple.com/documentation/appkit/nswindow/performdrag%28with%3A%29)由原始按下触发，窗口为 OVIA 扩展|顶部限定拖动，网格外留白无事件，6pt 边带与18pt角过窄|背景空白与网格分别处理，四边和角逐次验证，避开控件|
|[系统玻璃](https://developer.apple.com/documentation/appkit/nsglasseffectview)和[设计指南](https://developer.apple.com/design/human-interface-guidelines/)|圆弧描线与连续曲线不重合，TabView 标题挤占宽度|移除重复描边，统一外裁剪，侧栏列出全部设置，检查四角和中英文|
|[Dock 文件夹](https://support.apple.com/en-mide/guide/mac-help/mchl231f08fb/mac)支持网格等显示|公开无权限估算无法获知精确图标位置|保留仅用户添加，模型、授权探测和真实 Dock 分开验收|
|[磁盘映像](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)应保留可拖动对象|旧脚本未保存品牌布局，原图标小尺寸解码异常|正式 PNG 生成工作副本，逐尺寸解码、挂载后比对和 Finder 同名测试|

补充查阅 [Sonoma 时期 Launchpad 教程](https://www.youtube.com/watch?v=JQ6lBjs58iw) 的视频说明、[系统缩放指针](https://developer.apple.com/documentation/appkit/nscursor)、[HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials) 和 [Service Management 状态](https://developer.apple.com/documentation/servicemanagement/smappservice/status-swift.enum)。notFound 表示系统未找到服务，仅凭此状态无法确定安装位置，故分开检查应用目录与状态。

### 屏幕安全区域和窗口按钮

依照 [Apple NSScreen.safeAreaInsets](https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets) 读取当前屏幕的顶部遮挡范围。OVIA 在其下保留 32 pt，首次显示、重用和屏幕变化时重新读取。窗口按钮独立于搜索框，首个中心距顶部及左侧各 30 pt。这些间距是 OVIA 的视觉选择。
