# WeChatGIF 0.4.14-api-modes 离线交付报告

## 交付内容

- 新版本 Objective-C 源码：`src/WeChatGIF-0.4.14-api-modes.m`
- 离线契约测试：`tests/test_offline_contract.py`
- 用户说明：`README.md`、`docs/CONFIG.md`
- 源码差异：`docs/CHANGES-0.4.14-api-modes.diff`

本次以公开快照中的 `src/WeChatGIF-0.4.13-models-r2.m` 为基线；基线 SHA-256 为 `ba527ce402a44f02747f87f92274dc00f09ec2d6792a6ebcb89afd232cea6dd7`。旧源码、`LICENSE`、`NOTICE.md` 与历史验证材料保留。

## 实现摘要

- 设置页增加可持久化模式选项 `auto`、`tasks`、`openai`，显示当前值与选项勾选；缺少新偏好时默认 `auto`。既有偏好键和 Keychain account `api-key` 沿用。
- 标准路由使用 `POST /v1/images/generations`：Base URL 裸 host 补 `/v1`，已有 `/v1` 与自定义前缀均保留；tasks 仍去掉结尾 `/v1` 后使用原生成/轮询 URL；`/models` 逻辑不变。
- 标准请求含 model/prompt/size/quality/n=1；透明底附 `background=transparent`，不传 `client_task_id`、`resolution` 或强制 `response_format`。GIF `output_format` 明确作为上游可选扩展，收到的内容仍必须是真 GIF。
- 标准响应支持 `data[0].url`、`data[0].b64_json`；base64 在解码前限制长度并检查严格/规范编码，图片继续受 25 MiB、文件签名与格式检查。标准图片文件使用本地任务 UUID 命名。
- 自动模式仅在明确路由错误或方法不支持时最多回退一次；对鉴权、额度、服务错误、模型错误、网络不确定、成功证据与未知响应不回退，也不重试自动/标准 POST。手动 tasks 保留旧提交重试行为和原有模型限制。
- 原有本人命令校验、触发聊天固定、快照、任务轮询、微信原生 GIF 工厂与 `void` 发送 ABI 保留。

## 离线验证

运行命令：`python3 -m unittest discover -s tests -v`

结果：**11 项通过**。检查覆盖 URL 路径/输入边界、三模式与旧 Keychain 键、设置行映射、标准请求字段、tasks 轮询路径、自动回退状态矩阵、图片 base64/签名边界、任务快照字段，以及本人校验和原生 GIF 发送调用形态。

这些是源码约束与 Python 离线契约测试。Python 预期模型只帮助覆盖输入/状态矩阵，不能证明 Objective-C 实际执行。**本轮未编译 0.4.14、未运行 iOS host、未调用任何 API、未安装/注入到设备、未更改服务或推送仓库。** 上一版 r2 的构建记录及 Minis 提供的 r2 构建结果只适用于原 r2 源码，不构成本版本构建验证。

## 交付后事项与限制

- Minis 应使用其原生 Clang 21、Apple ld64 与 rcodesign 对 0.4.14 单独编译、链接和静态验收；不得将 r2 的 PAC/绑定/签名结果沿用为新版本证据。
- 0.4.14 尚无真实 Objective-C 运行、iOS 编译、设备兼容性或付费接口端到端证据。
- 自动模式无已验证路由缓存；每条命令仅按安全规则尝试 tasks，符合门禁时同一任务最多一次标准 fallback。


新版本源码 SHA-256：9cb526818f4aa5bca56e32721e6b070ec8197ab3c4c7dd8e9e4978a5a8435408。
## 维护者构建补记（2026-12-01，Minis 本机离线）

- 交付源码已由维护者用 Clang 21 + Apple ld64 + rcodesign 离线编译、链接、ad-hoc 签名并做静态验收：arm64e、MH_DYLIB、TWOLEVEL/NOUNDEFS、`pointer_format=12`、PAC 签 LR/认证调用/认证返回、133→134 个显式 SDK 绑定、546 个认证对象重定位、51 页签名哈希匹配、无 entitlements。产物 `WeChatGIF-0.4.14-api-modes.dylib`，SHA-256 见 `dist/` 或 `docs/BUILD-VERIFICATION.json`。
- 本地编译时发现并只修复了一处编译期类型错误（`id` 上访问 `obj.count`，改为先窄化为 `NSDictionary *dict`），行为不变；对应契约测试同步改为断言 `dict.count!=1`。除此之外源码按交付内容发布。
- **仍未在真机加载、注入、调用真实接口或验证设备兼容性**；上述静态 PASS 不等于运行/功能验收。
- 0.4.13-models-r2 的历史 `BUILD-VERIFICATION.json` 已被替换为本版本的记录；旧版二进制仍可作为 Release `v0.4.13-models-r2` 获取。