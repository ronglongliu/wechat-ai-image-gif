# WeChatGIF 0.4.15-gif-frames

- 产物: dist/WeChatGIF-0.4.15-gif-frames.dylib
- SHA-256: 460e0d8294524ada411b4f4ee82a3e7179067ee2696da49e8ed53cde24195f50
- 大小: 213952 字节
- 架构: arm64e (0x80000002)，最低 iOS 15.0，SDK 元数据 16.4
- 工具链: Clang 21.1.2 + Apple ld64 956.6 + rcodesign 0.29.0 ad-hoc
- 安装名: @rpath/WeChatGIF-0.4.15-gif-frames.dylib
- 静态验收: 134 个显式绑定、577 个认证重定位、pointer_format 12、51 页哈希一致、无 entitlements
- 状态: 静态通过；**未真机加载/注入/真实 API 调用**
- 源码: 见 docs/BUILD-VERIFICATION.json 的 source_sha256
- 新增: GIF 帧数 2–16 可调（gpt-image-2.6 / -flare / -sunburst），默认跟随服务端 9 帧
