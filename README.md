# 微信「AI绘图」插件 · WeChatGIF 0.4.18-hud-timer

在微信聊天中发送 `/生图 提示词`，插件调用用户自行配置的图片接口，并将通过格式校验的结果发送到触发命令的会话。源码不包含默认 Base URL 或 API Key；Key 继续保存在原有本机钥匙串 account `api-key`。

## 接入模式

设置页「接口接入模式」支持：

- **自动识别 (`auto`)**：先提交旧 tasks 路由。只有确定的路由不存在或方法不支持才切换一次到标准 OpenAI 图片路由。网络错误、超时、鉴权、配额、服务端错误、模型错误及无法识别的响应均不切换，以免同一提示词重复计费。
- **手动 tasks 异步 (`tasks`)**：沿用旧请求、任务轮询与模型格式限制。
- **手动 OpenAI 标准同步 (`openai`)**：调用标准 `POST /v1/images/generations`，等待直接图片结果；请求超时上限 300 秒，不自动重试。

`auto` 是新安装的默认值。Base URL、模型、Key、启用状态和其他旧偏好仍按原键读取。每个任务开始时冻结接口模式、URL、请求参数、Key、格式和聊天目标；任务期间修改设置不影响已开始的请求。

## 状态提示（0.4.16 更新）

触发命令后，顶部会出现不拦截触摸的状态胶囊，按阶段更新：

| 阶段 | 显示 |
|---|---|
| 识别任务 | 「已识别生成任务，正在准备提交…」 |
| 提交 | 「正在提交（自动识别 / tasks 异步 / 标准同步）…」 |
| 自动降级 | 「已切换标准接口，继续提交…」 |
| 等待任务 | 「已提交，等待生成…」 |
| 轮询 | 「排队中…」「生成中…」 |
| 下载 / 发送 | 「正在下载生成结果…」「正在发送到微信…」 |
| 成功 | 绿色 ✓，附「用时 Ns」，2.5 秒后自动淡出 |
| 失败 | 橙色 !，附「用时 Ns」，5 秒后自动淡出 |

进行中显示旋转加载动画，并每秒刷新读秒：`生成中… · 12s`（超过 1 分钟显示 `1m05s`）。计时从「识别到任务」开始，用 `CFAbsoluteTimeGetCurrent` 记录起点、`NSTimer` 每秒刷新；成功或失败时停表并在提示后追加「用时 Ns」，随后按 2.5 / 5 秒淡出。同一条轮询文本重复刷新不会重启动画。判断「成功」只认微信发送/入队确认。

## GIF 帧数（0.4.15 新增）

设置页「GIF 帧数（2–16）」可选 2、4、6、8、9、10、12、16 或自定义 2–16 的整数，也可保持「跟随服务端」。

- 适用模型：`gpt-image-2.6`、`gpt-image-2.6-flare`（速度）、`gpt-image-2.6-sunburst`（画质）。三者都支持 GIF 输出，帧数范围相同。
- 参数：选择数字后，GIF 请求会带 `frame_count`（整数，2–16）；「跟随服务端」不发送该字段，由服务端使用默认值（当前为 9）。
- 仅 GIF 生效：静态图与透明底 PNG 不会发送 `frame_count`。
- 帧数越多，生成越慢、文件越大；官方提示需同时满足单帧尺寸与单次请求像素上限，超限时请减少帧数或缩小尺寸。
- 每帧时长由服务端默认（约 200 ms，可调范围 20–2000 ms）决定，本版本未暴露该参数。

## URL 与请求差异

- **tasks**：去掉 Base URL 末尾 `/v1`（如果有），再追加 `/api/image-tasks/generations`；轮询为 `/api/image-tasks?ids=...`。
- **OpenAI 标准**：Base URL 为 `https://host/v1` 时追加 `/images/generations`；裸 `https://host` 自动补 `/v1`；已有自定义代理路径会保留并追加 `/images/generations`，不重复补 `/v1`。例如代理 Base URL `https://host/custom-prefix` 对应 `/custom-prefix/images/generations`。
- **模型列表**仍读取 Base URL 下的 `/models`，不随模式切换。

标准请求包含 `model`、`prompt`、`size`、`quality`、`n=1`；透明底会加 `background=transparent`。不发送 tasks 专用的 `client_task_id` 或 `resolution`，也不强加 `response_format`。`output_format=gif` 是可选的上游扩展，普通 OpenAI 图片接口不保证支持；选择 GIF 后仍必须收到 GIF87a/GIF89a 文件，否则拒绝发送，不会伪造或退回静态图。标准响应支持 `data[0].url` 或严格解码的 `data[0].b64_json`；解码前检查编码大小，图像上限 25 MiB，并继续检查真实图片签名、GIF/透明 PNG 格式。

tasks 模式继续使用旧 GIF/透明底模型限制。标准模式不按旧 tasks 模型快照限制模型名；上游不支持的模型或参数由服务端返回错误。

## 安全路由回退

自动模式只在首次 tasks POST 收到 HTTP 405/501，或 HTTP 404 携带准确的 `Invalid URL (POST /api/image-tasks/generations)` 路由错误时切到标准接口。HTTP 200 只有在响应为 error-only、无 id/数据/成功状态并含同一准确路由错误时才允许切换。不会因通用的 `invalid`、`url` 字样推断路由失败。401/403、429、5xx、模型不存在、超时/断网、任何 id 或图片数据、未知响应均不会切换；自动任务 POST 与标准 POST 都不重试。tasks 手动模式保留旧提交行为。

## 现有能力与状态

本人命令校验、触发时聊天绑定、任务快照、`/models` 模型选择器、余额查询、微信原生真 GIF 发送链均保留。运行时不记录提示词、Key、聊天 ID、完整响应或认证头。

## 构建与产物（2026-12-01，维护者本机离线）

`dist/WeChatGIF-0.4.18-hud-timer.dylib` 由维护者用 Clang 21.1.2 + Apple ld64 956.6 + rcodesign 0.29.0 离线编译、链接、ad-hoc 签名并做静态验收：

| 项目 | 结果 |
|---|---|
| SHA-256 | `8c51be91776add73c3835c2e1964e48b12a6a4e9a7d2d6db7d0e6873f5e92262` |
| 大小 | 231312 字节 |
| 架构 | arm64e（subtype `0x80000002`），最低 iOS 15.0，SDK 元数据 16.4 |
| 链接 | TWOLEVEL/NOUNDEFS，`-undefined error`，141 个显式 SDK 绑定，603 个认证对象重定位 |
| PAC / 链格式 | 签 LR、认证调用、认证返回；`pointer_format=12` |
| 签名 | ad-hoc，55 页哈希匹配，无 entitlements |
| 安装名 | `@rpath/WeChatGIF-0.4.18-hud-timer.dylib` |

24 项离线契约测试通过。**仍未在真机加载、注入、调用真实接口或验证设备兼容性**；静态 PASS 不等于运行/功能验收。

0.4.13-models-r2 的二进制仍可从 Release `v0.4.13-models-r2` 获取；`docs/BUILD-VERIFICATION.json` 已更新为本版本记录，并保留历史 r2 哈希作对照。

完整配置和模式说明见 [docs/CONFIG.md](docs/CONFIG.md)；源码差异见 `docs/CHANGES-0.4.18-hud-timer.diff`，离线契约测试为 `tests/test_offline_contract.py`（`python3 -m unittest discover -s tests`）。MIT 许可见 [LICENSE](LICENSE)，第三方声明见 [NOTICE.md](NOTICE.md)。
