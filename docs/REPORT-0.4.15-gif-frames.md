# WeChatGIF 0.4.15-gif-frames 交付报告

## 变更

- 设置页新增「GIF 帧数（2–16）」：跟随服务端（默认，不发字段）或手动 2–16。
- GIF 请求在手动选择时才附加 `frame_count`，tasks 与标准两种请求体一致；静态图/透明底不发送。
- GIF 模型校验由仅 `gpt-image-2.6` 扩展到 `gpt-image-2.6`、`-flare`、`-sunburst`（官方文档说明三者均支持 GIF）。
- 输出格式行显示实际帧数；旧偏好与 Keychain 项目保持不变。

## 依据

OpenAI 图像生成指南：GIF 通过 `output_format: "gif"` 启用，`frame_count` 取值 2–16（默认 9），`frame_duration_ms` 20–2000 ms；`frame_count` 仅对 GIF 生效。第三方页面所称 2–64 属非官方口径，本版本按官方 2–16 限制。

## 验证

- `python3 -m unittest discover -s tests`：15 项通过（新增帧数范围、仅 GIF 发送、模型族、设置行映射）。
- 离线编译/链接/签名：arm64e、134 个显式 SDK 绑定、577 个认证对象重定位、`pointer_format=12`、51 页签名哈希一致、无 entitlements。
- 未真机加载、未注入、未调用真实接口。
