# WeChatGIF 0.4.18 接口配置指南

插件不内置服务地址、密钥或账号。先在微信插件设置页配置 Base URL、API Key 和模型，再选接入模式。API Key 仍写入原有本机钥匙串项目 `api-key`；模式选择保存在新增的偏好键中，不覆盖原设置。

## Base URL 与路径

Base URL 必须是 HTTPS，不能含用户名、密码、查询或片段。可填写服务商提供的 API 根地址，也可以包含自定义代理路径。

| Base URL | 标准 OpenAI 图片提交 | tasks 提交 | 模型列表 |
|---|---|---|---|
| `https://host` | `/v1/images/generations` | `/api/image-tasks/generations` | `/models` |
| `https://host/v1` | `/v1/images/generations` | `/api/image-tasks/generations` | `/v1/models` |
| `https://host/custom-prefix` | `/custom-prefix/images/generations` | `/custom-prefix/api/image-tasks/generations` | `/custom-prefix/models` |

标准路径是 `/v1/images/generations`；不能把 `/api/image/generations` 当作标准 OpenAI 路径。tasks 路由会去掉 Base URL 最末尾的 `/v1`，标准路由保留它。Base URL 的末尾斜线会被规范化。`/models` 拉取逻辑不因模式改变。

## 选择接入模式

在设置页打开「接口接入模式」，当前模式显示勾选：

- **自动识别 (`auto`)**：新默认。首次命令先请求 tasks。如果服务端明确说明 tasks 路由不存在或 HTTP 方法不支持，最多回退一次到标准图片接口。它不会先做能力探测，也不会预先消耗积分。
- **手动 tasks 异步 (`tasks`)**：用于明确提供 `/api/image-tasks/generations` 与任务查询接口的服务。
- **手动 OpenAI 标准同步 (`openai`)**：用于提供 `/v1/images/generations` 的兼容服务。

自动模式仅接受 HTTP 405/501，HTTP 404 的准确路由错误文本 `Invalid URL (POST /api/image-tasks/generations)`，或 HTTP 200 中只有 error 且含该准确错误文本的响应。响应中有任务 id、图片数据或成功状态时绝不回退。通用 `invalid`/`url` 文本、模型不存在或其他业务性 404、401/403、429、5xx、超时、断网、格式未知均不会切换。一次 POST 结果不确定时不重试，避免同一提示词重复计费。若自动回退后的标准调用失败，也不会再提交第三次。

## 标准同步请求与响应

标准请求包含 `model`、`prompt`、`size`、`quality`、`n=1`。透明底增加 `background=transparent`。请求不包含 tasks 专用 `client_task_id` 和 `resolution`，也不发送 `response_format`。静态图不设置 `output_format`。

标准响应读取 `data[0].url` 或 `data[0].b64_json`。URL 沿用现有 HTTPS 图片下载链；base64 在检查编码长度上限后严格解码。两种来源最终都经过 25 MiB 大小限制、真实图片签名和所选格式校验，再进入现有微信保存/发送流程。文件名使用本地生成的 UUID，不使用未经验证的上游 ID。

GIF 参数 `output_format=gif` 只是可选上游扩展，不属于所有标准图片实现都支持的能力。GIF 结果必须具有 GIF 文件签名；静态图不会伪装成 GIF。tasks 模式保留既有 GIF 仅 `gpt-image-2.6`、透明底仅 `gpt-image-2.5` / `gpt-image-2.6` 的限制。标准模式允许手选其他模型，实际能力由上游决定。

## GIF 输出与帧数

| 字段 | 取值 | 默认 |
|---|---|---|
| `output_format` | `gif` | — |
| `frame_count` | **2–16**（整数） | 9 |
| `frame_duration_ms` | 20–2000 ms（按 10 ms 取整） | 200 |

- 三个模型都支持 GIF：`gpt-image-2.6`、`gpt-image-2.6-flare`、`gpt-image-2.6-sunburst`。
- 插件设置页「GIF 帧数」选数字才发送 `frame_count`；选「跟随服务端」则不发，由服务端用默认 9。
- 帧数与单帧尺寸、动画数量同时受模型尺寸和单次请求总像素上限约束；超限时减少帧数或缩小尺寸。
- 本版本不发送 `frame_duration_ms`，使用服务端默认节奏。

## 任务隔离与现有功能

每条命令创建不可变内存快照，固定当时的模式、endpoint、Base URL、Key、参数、格式与触发会话。修改设置不会改变已开始的任务。命令仍要求本人发出，并将图片发回发起命令的聊天。模型下拉列表仍通过 `/models` 工作。

## 本轮验证边界

0.4.18 已完成离线源码约束/契约检查与本机 arm64e 编译、链接、ad-hoc 签名静态验收（见 docs/BUILD-VERIFICATION.json）。仍未进行真机加载、注入或真实付费 API 端到端测试；静态通过不等于运行验收。
