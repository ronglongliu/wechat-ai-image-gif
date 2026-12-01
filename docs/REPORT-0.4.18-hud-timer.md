# WeChatGIF 0.4.18-hud-timer 交付报告

## 变更

- 状态胶囊加入读秒：进行中每秒刷新（`生成中… · 12s`，超一分钟为 `1m05s`）。
- 计时起点为识别到任务时；使用 `CFAbsoluteTimeGetCurrent` + 1 秒重复 `NSTimer`（common runloop modes，滚动时不中断）。
- 成功/失败时停表，末尾追加「用时 Ns」，再按 2.5 / 5 秒淡出；隐藏时也会 invalidate 计时器。
- 轮询重复文案仍不重启动画，也不会重置计时。

## 参考插件对比（com.sunkai.wxfishtts 1.7.4）

- 其 HUD 为 `FTTSGifPill`：类方法单例、可拖动、带点击回调；`+start:` 用 `CFAbsoluteTimeGetCurrent` 记起点并创建 1 秒重复 `NSTimer`，每秒刷新文案（如 `任务生成中…（%ld）`），`+stopTimer` 停止并清零。
- 结束后另有 `耗时：接口 %.1fs · 解析/下载 %.1fs · 转换 %.1fs` 的分段统计。
- 本次只移植「读秒 + 总耗时」，未引入拖动/点击与分段耗时统计。

## 验证

- 24 项离线契约测试通过（新增墙钟、1 秒定时器、common modes、起点只设一次、终态停表、隐藏停表）。
- arm64e、141 个显式 SDK 绑定、603 个认证对象重定位、`pointer_format=12`、55 页签名哈希一致、无 entitlements。
- 未真机加载、未注入、未调用真实接口。
