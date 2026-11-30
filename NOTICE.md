# 第三方组件、参考项目与 AI 辅助声明

本文件说明本仓库使用到的**外部代码/工具/资料**，以及开发过程中的 AI 辅助情况。目的不是把别人的成果算作自己的，也不夸大"完全原创"。

## 一、运行时依赖（打包进 dylib 的内容）

**没有任何第三方开源代码被打包进本 dylib。**

`dist/WeChatGIF-0.4.13-models-r2.dylib` 仅链接以下 Apple 系统框架/库（由 iOS 提供，本仓库不再分发）：

| 库 | 用途 |
|---|---|
| `Foundation` / `UIKit` | 基础对象模型、设置界面 |
| `Security` | 通过 Keychain 读写 API Key |
| `ImageIO` / `CoreGraphics` | 解码 GIF、生成动画 `UIImage`、读取尺寸 |
| `QuartzCore` | 浮层提示的圆角/图层 |
| `libSystem` / `libobjc` | 系统运行时 |

微信侧的 `CEmoticonMgr`、`CMessageMgr`、`WeixinContentLogicController` 等**不是开源代码**，本仓库不包含其实现，仅在运行时通过 Objective-C runtime 调用其公开 selector。

## 二、构建与验证工具（仅构建机使用，未随仓库分发）

| 工具 | 上游仓库 | 许可证 | 用途 |
|---|---|---|---|
| LLVM / Clang | https://github.com/llvm/llvm-project | Apache-2.0 WITH LLVM-exception | 编译 Objective-C 源码为 arm64e 目标文件 |
| ld64（Apple） | https://github.com/apple-oss-distributions/ld64 | APSL-2.0 | 链接 arm64e Mach-O、生成 chained fixups |
| ldid | https://github.com/ProcursusTeam/ldid | 以该仓库为准 | 签名/entitlements 交叉核对（本次构建机为 iSH，最终改用 rcodesign 签名） |
| rcodesign（apple-platform-rs） | https://github.com/indygreg/apple-platform-rs | 以该仓库为准 | 对 dylib 做 ad-hoc 签名 |
| iOS SDK `.tbd` 存根 | https://github.com/xybp888/iOS-SDKs | 以该仓库为准 | 提供系统库导出符号表用于静态链接 |
| llvm-objdump | 同 LLVM | Apache-2.0 WITH LLVM-exception | 反汇编核验 PAC 指令与符号桩 |

上述工具都是**构建期**依赖，不进入发布产物；它们的许可证由各自仓库约束，本仓库不再分发其二进制。

## 三、实现思路与资料参考（未复制代码）

| 来源 | 用途 | 是否包含代码 |
|---|---|---|
| 作者早期仓库 https://github.com/ronglongliu/wechat-native-gif-send-methods （MIT） | 微信原生 GIF/表情消息（type47）发送方法的公开说明，本插件的发送链路沿用该思路 | 思路同源，本仓库为独立实现 |
| Theos 文档 https://theos.dev/docs/rootless | rootless 越狱环境下插件路径与加载约定 | 否 |
| Apple 开源头文件与 Mach-O 格式文档 | Mach-O 加载命令、chained fixups、代码签名结构 | 否 |

如果你的项目或文档被本仓库使用但未列出，请开 issue 指出，我会补上。

## 四、AI 辅助开发声明

本项目在开发过程中使用了 AI 编码助手，具体包括：

- **OpenAI Codex**：参与部分源码的实现与审查，包括设置页「获取模型并选择」功能的模型列表拉取/筛选逻辑、代码静态扫描与本次**脱敏改动**的复核。
- AI 生成的改动均经过维护者人工审阅、按统一门禁（源码哈希、diff 反向还原、二进制扫描、Mach-O/签名静态核验）验收后才会并入。
- AI 助手**不使用**任何真实密钥、账号或用户数据；构建过程中未调用真实的生图/模型接口。

因此：本项目的设计与最终代码由维护者负责，AI 仅作为辅助工具；出现问题时责任在维护者，而非上游开源项目或 AI 提供方。

## 五、许可兼容性说明

- 本仓库以 MIT 许可发布自有代码；
- 未包含 GPL/AGPL 代码，因此不触发传染性条款；
- 若你重新分发本 dylib，请保留本 NOTICE 与 LICENSE，并自行确认所在地区法律与微信用户协议的要求。
