# 微信「AI绘图」插件 · WeChatGIF 0.4.13-models-r2

> 在微信聊天里发送 `/生图 提示词`，插件调用你自己的图片生成接口（OpenAI 兼容的 `/v1/api/image-tasks` 风格接口），把结果下载后以**微信原生动图表情**发送到当前会话。

本插件是**已脱敏**的开源版本：**dylib 与源码里不内置任何服务地址、API Key、令牌或账号信息**（文档中出现的服务地址仅为配置示例，不参与编译）。接口地址与密钥由使用者在插件设置页自行填写，密钥仅保存在本机钥匙串。

- 版本：`0.4.13-models-r2`
- 架构：`arm64e`（原生 PAC，最低 iOS 15.0，ad-hoc 签名，无 entitlements）
- 适用宿主：`com.tencent.xin`（微信）
- 产物：`dist/WeChatGIF-0.4.13-models-r2.dylib`
- SHA-256：`5a61b40fb97129ba9d8037c40f49e895f994e0e85bdd40127e02876a070b8df6`

## 功能

| 功能 | 说明 |
|---|---|
| 前缀触发 | 默认触发前缀可在设置页修改；只响应**本人**发出的命令 |
| 模型选择 | 设置页可一键从当前 Base URL 的 `/models` 拉取列表，支持搜索，**点选即保存**；也保留手动填写 |
| 尺寸/比例 | 内置常用比例预设，也可自定义 `宽x高` 或 `auto` |
| 清晰度 / 画质 | `1K/2K/4K`、`low/medium/high/auto`，原样传给接口 |
| 输出格式 | 静态图 / **GIF（9 帧循环）** / 透明底 PNG |
| 余额查询 | 调用同接口的 `/balance` 显示积分余额（若服务端支持） |
| 原生动图发送 | GIF 走微信原生表情工厂（type47），失败即失败，不回落成静态图 |
| 非阻塞提示 | 生成/下载/发送各阶段以顶部浮层提示，不打断聊天 |

### 能力约束（源码内置，不是本版本新增）

- `GIF` 仅支持 `gpt-image-2.6`；
- 透明底 PNG 仅支持 `gpt-image-2.5` / `gpt-image-2.6`；
- 静态图不传 `output_format`，使用服务端默认编码；
- 已开始的任务继续使用提交时的配置快照，运行中改设置不会影响它。

## 脱敏说明（本版本重点）

相对 `0.4.13-models-r1`，本版本只做四行改动，全部与去除内置服务地址有关：

1. `WGIGetBase()` 的兜底值由某个第三方接口地址改为**空字符串**；
2. 设置页 Base URL 为空时显示「未设置」；
3. Base URL 校验失败的提示不再带任何示例域名；
4. `registerDefaults` 中 Base URL 默认为空。

改动共 4 处，全部集中在“取值/显示/提示/默认注册”这一条链上。仓库内的 `docs/CHANGES-r2.diff`
**故意遮蔽了被移除的旧地址**（不能反过来当作泄露渠道），因此用这份公开 diff 无法逐字节还原 r1；
精确 diff 已在构建前做过反向还原校验，校验结论见 `docs/BUILD-VERIFICATION.json`，原文不公开。

脱敏后的源码与二进制均**扫描不到**原供应商域名字样，也未发现任何 API Key、JWT、Bearer 值等凭据字面量；只保留 `https://` 协议判断、钥匙串 API 名称、`Bearer` 请求头名与用户输入 URL 的运行时逻辑。

> 因为默认地址被移除，**首次使用必须先到设置页填写 Base URL 和 API Key**，否则只会提示配置错误。你之前已经保存过的地址与密钥仍会照常读取。

## 快速配置（需要自备接口）

插件不绑定服务商，只要接口兼容就能用。完整的图文步骤见 **[接口配置指南](docs/CONFIG.md)**。

以第三方中转 [AI绘图中转站](https://tu.go2api.cc/?ref=V62KHYX7) 为例，最短路径是：

1. 在 [AI绘图中转站](https://tu.go2api.cc/?ref=V62KHYX7) 注册 → 创建 API Key → 确认有积分；
2. 插件设置页填 **Base URL**：`https://tu.go2api.cc/v1`；
3. 插件设置页填 **API Key**：直接粘贴 `sk-...`，不要自己加 `Bearer `；
4. 点「获取模型并选择」→ 搜索 `gpt-image` → 选中 `gpt-image-2.6`（发 GIF 必须用它）；
5. 输出格式选 `GIF · 9 帧循环`，在聊天里发 `/生图 一只跑步的柴犬` 验证。

> 上面两个链接带推荐码 `ref=V62KHYX7`：通过它注册作者可能获得少量返利，**不增加你的费用**，也完全不影响功能；你可以不用，换成任何兼容接口照常工作。


## 安装

需要**已越狱**设备（iOS 15.0 及以上，arm64e），且仅用于你**自己的**设备与账号。

1. 备份微信原有插件文件；
2. 用 TrollFools / 同类注入工具把 `dist/WeChatGIF-0.4.13-models-r2.dylib` 注入微信；
3. **手动在前台启动微信**（改插件后用 URL Scheme 后台拉起曾触发看门狗假崩溃）；
4. 在插件设置页填写 Base URL 与 API Key，选择模型。

注意事项：

- 不要同时加载两个版本的同一插件，也不要对已加载同款 Hook 的进程重复注入；
- 本仓库不提供自动安装脚本、不杀进程、不注销、不重启系统；
- 本构建**未在真机上做本轮功能验收**（见下文「验证状态」）。

## 从源码构建

源码是单文件 Objective-C（约 1400 行），只依赖 iOS 系统框架，无第三方运行库。

```
clang -target arm64e-apple-ios15.0 -isysroot <iPhoneOS sdk> \
  -fobjc-arc -fblocks -fobjc-exceptions \
  -fptrauth-calls -fptrauth-returns -fptrauth-intrinsics \
  -c src/WeChatGIF-0.4.13-models-r2.m -o WeChatGIF.o
# 再用支持 arm64e 的 ld64 以 -dylib -install_name @rpath/... 链接
```

说明：本次发布产物由本机离线工具链构建，链接期使用 SDK 的 `.tbd` 导出表做**显式二级绑定**（`-undefined error`，不使用 `dynamic_lookup`）。构建与校验摘要见 `docs/BUILD-VERIFICATION.json`（已去除本地路径与旧域名）。

## 验证状态

| 项目 | 状态 |
|---|---|
| 源码脱敏扫描（域名/凭据） | 通过 |
| diff 反向还原 r1 逐字节一致 | 通过 |
| 编译（0 error，6 条沿用原稿的 unused 警告） | 通过 |
| arm64e / MH_DYLIB / PAC / chained fixups | 通过（静态核验） |
| 依赖仅系统框架、无 `dynamic_lookup` | 通过 |
| ad-hoc 签名、代码页哈希、无 entitlements | 通过 |
| **真机加载 / 注入 / 实机功能回归** | **未验证** |

静态验收不等于设备可用。请在替换前备份，出现异常直接恢复旧文件。

## 免责声明

本项目仅用于个人学习与研究，与腾讯公司及微信官方无关，未获其授权或认可。使用本插件可能违反微信用户协议并带来账号风险，请自行承担。请勿用于商业分发、批量营销或任何违法用途。作者不对账号封禁、数据丢失或设备异常负责。

## 第三方组件与致谢

见 [NOTICE.md](NOTICE.md)。简要说明：

- **运行时**：本 dylib **不包含任何第三方开源代码**，只链接 Apple 系统框架（Foundation、UIKit、Security、ImageIO、CoreGraphics、QuartzCore）。
- **构建/验证工具**（未随本仓库分发）：LLVM Clang、Apple `ld64`、`ldid`、`rcodesign`、iOS SDK `.tbd` 存根。
- **实现参考**：作者早期 MIT 仓库 [`wechat-native-gif-send-methods`](https://github.com/ronglongliu/wechat-native-gif-send-methods) 中的微信原生 GIF 发送方法。
- **AI 辅助开发**：本项目部分代码（含设置页模型列表获取功能与本次脱敏改动）在 **OpenAI Codex** 辅助下完成与审查，最终代码由维护者复核。

## 许可

[MIT](LICENSE)
