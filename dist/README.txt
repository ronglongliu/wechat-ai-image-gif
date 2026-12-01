# WeChatGIF 0.4.17-hud-autohide

- 产物: dist/WeChatGIF-0.4.17-hud-autohide.dylib
- SHA-256: 7e453a06395f3fbf268b42f170a36ca94cf84807f37022cb60e8cc3248ebd91e
- 大小: 214128 字节
- 架构: arm64e (0x80000002)，最低 iOS 15.0，SDK 元数据 16.4
- 工具链: Clang 21.1.2 + Apple ld64 956.6 + rcodesign 0.29.0 ad-hoc
- 安装名: @rpath/WeChatGIF-0.4.17-hud-autohide.dylib
- 静态验收: 137 个显式绑定、593 个认证重定位、pointer_format 12、51 页哈希一致、无 entitlements
- 状态: 静态通过；**未真机加载/注入/真实 API 调用**
- 修复: 失败状态 5 秒后自动淡出（成功 2.5 秒），不再常驻遮挡
