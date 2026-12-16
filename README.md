# SOMNIS Studio 1.1.0

一款个人使用的原生 macOS 开发工具。选择本地项目，直接和本机 Codex 对话，在同一窗口审批命令、检查文件修改和 Git Diff。应用使用 Swift 6、SwiftUI、AppKit 与 Swift Package Manager，没有第三方包依赖。

**[下载 Mac 应用（Apple Silicon）](https://github.com/Dulpyanghaobo/codex-desktop/releases/latest/download/SOMNIS-Studio-macOS-arm64.zip)** · [版本说明和 SHA-256 校验值](https://github.com/Dulpyanghaobo/codex-desktop/releases/latest) · [测试报告](TEST_REPORT.md)

需要搭载 Apple 芯片的 Mac 和 macOS 14 或更高版本。请先在自己的 Mac 上安装 [Codex CLI](https://developers.openai.com/codex/cli/) 并登录。应用独立开发，使用你自己的 Codex 账户、权限和额度。

解压下载的 ZIP，将 `SOMNIS Studio.app` 拖到「应用程序」，双击打开。此版本使用本地临时签名，未经 Apple 公证。若 macOS 提示无法验证开发者，请先核对下载来源和校验值，再阅读 [Apple 安全说明](https://support.apple.com/zh-cn/102445)。也可以[从源码构建](#构建与运行)，生成的应用位于 `dist/SOMNIS Studio.app`。

**查剩余额度**　点击左下角的额度行，或按 ⇧⌘U。输入框也支持 `/usage`。加号菜单可直接选生成图片、创建目标、制定计划、项目文件和工具库。

![SOMNIS Studio 新任务与加号菜单](Screenshots/20-plus.png)

## 第一次使用

1. 点「打开项目文件夹」或按 ⌘O，选择一个具体的项目文件夹。也可把文件夹拖到欢迎页或应用图标上。Git 功能需要选择含 `.git` 的根目录。
2. 确认侧栏显示「Codex 已连接」。输入框下方可以选择模型、推理强度和操作范围。模型与支持的档位由当前 Codex 账户返回。
3. 输入任务，按 Return 或 ⌘Return 发送。Shift 或 Option 加 Return 换行。新任务默认「项目内编辑」，只想问问题可先选「只读」。
4. 逐项核对审批卡片里的目录、命令、文件差异及额外权限。卡片可滚动。只在认可完整内容时批准。Codex 决定哪些操作要请求审批，按钮取决于该请求支持的决定。
5. 按 ⌥⌘I 打开开发详情，切换「文件」「差异」「终端」「状态」。输出中的代码块能切换换行和复制，工具记录可展开。点项目内的文件链接可直接预览。
6. 需要中断时，点输入框右下角的停止按钮或按 ⌘.。停止会保留已发生的文件修改。退出再打开后，从侧栏选中同一条会话即可继续。

Studio 启动本机 `codex app-server --listen stdio://`，不开放网络监听端口。使用已有 Codex 登录和模型服务，发送任务、图片和执行结果仍会使用该服务的网络与额度。无需在 Studio 中提供 API Key。

## 账户、用量和设置

点击侧栏底部的剩余百分比或按 ⇧⌘U 即可查看当前 Codex 登录账户。即使还没有添加项目，也能查看用量。按 ⌘, 回到上次打开的设置页，按 Esc 或「返回工作区」继续编辑。

- **剩余比例**　来源为 `account/rateLimits/read`。显示服务端实际提供的周期、已用和剩余百分比、本机时区的重置时间、积分余额、可用重置次数以及适用的个人用量上限。部分账户只有周额度。没有返回的窗口不会自行推算，积分也不换算成金额。可在[官方用量页](https://chatgpt.com/codex/settings/usage)核对，浏览器要登录同一个账户。
- **更新时机**　连接成功后先读取额度。回到前台、进入用量页或收到服务端增量通知时会检查新鲜度，任务结束后合并刷新。用量页右上角的刷新按钮或 ⌘R 可主动更新。读取失败会保留有时间标记的上次结果并提供重试。账户变更或断开连接会清空内存记录。
- **用量趋势**　`account/usage/read` 提供每日 Token、累计值和连续使用天数。可切换 7、30、90 天并悬停查看某日数值。时间段以服务返回的最后一个统计日为准，可能晚于实时额度更新。右侧「状态」里可单独查询当前会话的预估积分。某些计费方式不提供会话明细，此时显示「未提供」。
- **隐私**　点用量页的眼睛或打开「外观 → 隐藏账户用量和积分」，会同时隐藏侧栏比例、积分和趋势。登录邮箱另有显示开关，默认隐藏。应用不把用量结果、凭证或邮箱写入项目索引。归档、恢复会改变官方会话列表，仅对已添加项目开放。
- **设置范围**　左栏支持中文和英文关键词。账户、用量、语音列表、记忆状态、插件及应用连接来自本机 App Server。通用、外观、通知、键盘、提示词和本地存储信息属于 Studio。登录安全、家长控制、安全与健康、付款与发票、云端存储、密码管理器、浏览器、宠物和云端计算机等由官方客户端或账户页管理。对应页标明可执行的操作，附[官方设置说明](https://learn.chatgpt.com/docs/reference/settings)或账户入口。Studio 不代为付费、使用重置次数或修改这些账户偏好。

[用量页，已隐藏个人数值](Screenshots/27-usage-private.png) · [分类与快捷键](Screenshots/28-settings.png)

## 构建与运行

使用已安装的 Xcode、Swift 6 工具链和 Codex CLI。在仓库根目录运行以下命令。

```sh
./build.sh                # 构建 Release，签名并放到 dist
./run.sh                  # 使用 LaunchServices 打开，缺少应用时先构建
./run.sh --build          # 重新构建后打开
./build.sh debug          # 调试版，使用相同正式包路径
```

退出旧版本再打开新包即可使用新代码。构建脚本只在本次进程中设置 macOS SDK 路径。`dist`、`.build` 和本地检查目录不纳入 Git，重新克隆后执行 `./build.sh` 即可生成应用。

Finder 常用的环境变量比终端少。Studio 会直接检查 Homebrew、`/usr/local/bin`、用户级安装位置、NVM 的 Node 目录、Codex.app 和继承的绝对 PATH 项。自动选择时还会检查本机 Codex 已管理的当前 App Server 包，校验 Apple 签名、应用标识及开发团队，并在其版本更新或普通入口缺少可比较的版本号时优先使用。不会执行用户的登录脚本。指定可执行文件优先于自动选择。找不到 CLI 时，用 ⌘, 打开「通用」，指定可信的 `codex` 可执行文件并点「应用并重新连接」。如果登录失效，请在终端通过官方 `codex login` 完成登录，再重连。

## 模型与输入框

模型名、可用推理强度和速度选项来自 `model/list`，不会用固定列表补入不可见模型。点模型名可搜索、刷新，按方向键和 Return 选择。首次启动优先使用有效的本机偏好，随后使用服务端默认模型。历史会话优先使用其原模型。部分速度可能消耗更多额度，单次选择仅用于下一条消息。

若缺少某个模型，先核对「通用」中的 Codex 版本和路径，再刷新模型列表或重新连接。此次在本机 0.177.4 下已选择并实际使用 GPT-6.3-Astra。版本和账户变化后以当次结果为准。[模型选择](Screenshots/21-models.png)

| 输入或点击 | 效果 |
| --- | --- |
| `/image` · 生成图片 | 要求 Codex 调用内置图片工具。支持查看、放大、复制、另存和用作参考图。若工具没有提供可读结果，显示实际错误或不可用状态。 |
| `/goal` · 创建目标 | 可从新任务进入。确认后创建官方目标。预算可能超出，使用中可暂停、继续或清除。 |
| `/plan` · 制定计划 | 使用官方 Plan 模式。对已完成的计划可选「按计划实施」或「调整计划」。操作填入可编辑草稿，确认后再发送。 |
| `/attach`、`/paste`、`/files` | 选择附件、主动粘贴图片，或搜索项目内文件后引用。 |
| `/skills`、`/mcp`、`/prompts` | 打开相应工具库。 |
| `/model`、`/permissions` | 选择模型与推理选项、切换当前会话的操作范围。 |
| `/diff`、`/status`、`/usage` | 查看差异、当前任务状态、账户用量。 |

输入 `/` 后可以用方向键、Tab 或 Return 选中命令。进入生成图片或制定计划模式后可点输入框中的模式标签退出。只有明确使用粘贴图片时才读取剪贴板图片。图片输入和生成图片是独立能力，取决于实际模型、提供方和本机功能。

[创建目标](Screenshots/22-create-goal.png) · [生成并使用参考图](Screenshots/23-reference.png) · [图片追问](Screenshots/26-image-followup.png) · [计划](Screenshots/25-plan.png) · [实施后检查 Git Diff](Screenshots/24-plan-changes.png)

## 日常操作

| 操作 | 快捷键 |
| --- | --- |
| 新建任务 / 添加项目 | ⌘N / ⌘O |
| 聚焦输入框 / 添加附件 | ⌘L / ⇧⌘O |
| 搜索会话 / 账户用量 | ⇧⌘F / ⇧⌘U |
| 引用项目文件 / 粘贴图片 | ⇧⌘P / ⌥⌘V |
| Skills、MCP 和常用提示词 | ⌘K |
| 分支与 Worktree | ⌥⌘B |
| 显示或隐藏开发详情 / 刷新项目 | ⌥⌘I / ⌘R |
| 停止任务 / 设置 | ⌘. / ⌘, |

- **项目与会话**　左栏支持筛选、折叠、分页、重命名会话及重新载入历史。右键可归档没有草稿和活动任务的会话，再到设置中的「已归档的会话」按项目恢复。右键项目可在 Finder 中打开或从侧栏移除。移除保留本地文件和官方会话。未发送草稿只保存在内存中。
- **并行开发**　多个项目或独立 Worktree 可以同时执行。当前 Studio 实例会阻止同一路径或父子目录的并行任务。遇到冲突可以保留草稿，或从当前 HEAD 新建分支和独立 Worktree，核对后再发。只复制任务文字和模型等选择，原目录的未提交修改、历史、Skill 和附件不随分支复制。
- **Git**　查看工作区、已暂存、未跟踪和本轮差异。工作区数据来自本地 Git，「本轮」在收到服务端差异后显示。可以创建、切换本地分支、列出和打开 Worktree。脏目录和有活动任务的目录不能直接切换分支。Studio 不会自动合并或删除 Worktree，也无法锁定其他编辑器或终端的写入。
- **任务通知**　侧栏与 Dock 徽标默认可用。在设置中主动打开「任务完成通知」才会请求 macOS 授权。点通知可进入会话。
- **Goal**　服务端确认支持时，新任务和已有会话均可创建目标。可以指定目标、可选 Token 预算、暂停、继续和清除。启动后可能自动执行多个回合。暂停保留当前回合，停止按钮会同时尝试暂停目标并中断当前任务。
- **图片和文件**　拖入输入框或按 ⇧⌘O。每次最多 12 个附件。支持图片输入的模型可接收 PNG、JPEG、WebP、GIF，单张上限 20 MiB。真正发送前会再次检查路径、文件大小及图片格式。其他文件以项目相对路径引用。外部文件需单独确认后复制到 `StudioAttachments/`，可能出现在 Git 中。移除输入框中的引用不会删除副本。
- **工具库**　支持按项目发现、筛选、收藏和引用启用的 Skill。MCP 页列出服务状态和工具，并能重载。对适用的本地配置服务，可仅在 Studio 中停用或恢复默认，应用会在空闲时重连。插件和远端托管的服务不提供此开关。常用提示词可增删、修改并插入输入框。
- **本地预览**　文件树支持点文件开关、相对路径复制、Finder 定位和放大预览。UTF-8 文本与静态 HTML 上限 1 MiB。HTML 预览禁用 JavaScript、外部资源和文件访问。图片读取上限 48 MiB。MP4、MOV、M4V 由 AVKit 播放，编码支持以本机为准。

## 数据与权限

| 内容 | 存储位置 |
| --- | --- |
| 项目路径和常用提示词 | `~/Library/Application Support/SOMNIS Studio/workspace.json`，原子写入，权限 0600 |
| 应用创建的 Worktree | `~/Library/Application Support/SOMNIS Studio/Worktrees/` |
| 外观、面板、模型偏好、上次选中的会话、收藏和本地停用项 | `UserDefaults`，域为 `studio.somnis.mac` |
| 持久会话、消息和目标 | Codex 官方线程接口。Studio 不复制原始会话文件或登录凭证 |

官方历史按账户、项目目录查找，默认每页 40 个会话、20 个回合。已有会话在查看时加载历史，真正发送时才恢复执行。来自其他客户端且没有 Studio 权限记录的会话默认只读。终端面板显示任务命令的输出，单条长输出保留末尾并提示折叠。App Server 自身的 stderr 只计字节，不保存原文。

命令使用临时权限配置和用户审批。Studio 检查官方返回的根目录、权限配置、沙箱与审批人。校验失败时停止发送。默认禁止命令联网，不授予项目外的通用读写权限，仅开放系统运行所需路径、必要的开发工具和当前项目。不会写入现有 `config.toml`。使用额外目录、网络或全局缓存的操作可能失败或请求单独授权。MCP 服务和 Codex 自身的登录、插件更新等有各自的权限与网络行为。请选择可信项目和工具，避免把密钥放进任务或提示词。

**YOLO 完全访问**　仅在 Codex 允许 `:danger-full-access` 时提供。点「操作范围 → YOLO · 完全访问」并在[警告框](Screenshots/30-yolo-confirm.png)中单独确认。当前会话将使用 `approvalPolicy: never` 和完全访问权限，命令可直接联网、读写或删除项目以外的文件。只在充分信任任务与项目时使用。切回「只读」或「项目内编辑」即可收回。新任务和新 Worktree 不继承授权，重新连接或重启后按只读恢复。Studio 的项目浏览器、文件选择与预览仍独立校验范围。

协议实现参考 [OpenAI Codex](https://github.com/openai/codex)、[App Server 源码](https://github.com/openai/codex/tree/main/codex-rs/app-server) 和 [官方协议说明](https://developers.openai.com/codex/app-server)。已对照本机 CLI 0.174.0 和 App Server 0.177.4 生成的 Schema 核实。使用了实验性接口，升级 CLI 后建议重新执行协议和集成检查。

## 验证和开发

```sh
./Scripts/verify-protocol.sh                 # 导出本机临时 Schema，检查方法与字段名
./Scripts/test.sh                            # 默认不启动真实 Codex
SOMNIS_SANDBOX_TESTS=1 ./Scripts/test.sh     # 加测本机沙箱，不发送模型任务
SOMNIS_ACCOUNT_TESTS=1 ./Scripts/test.sh --filter testReadOnlyAccountPages
SOMNIS_LIVE_TESTS=1 ./Scripts/test.sh        # 真实会话、审批、恢复、停止、归档、账户及沙箱
./Scripts/benchmark.sh                       # 本地传输与历史处理微基准，不调用模型
./Scripts/verify-launch.sh                   # 已构建且应用关闭时，启动正式包并检查退出
./Scripts/create-fixture.sh                  # 输出独立临时 Git 项目的绝对路径
```

真实模型测试会使用当前账户额度并留下官方测试会话，读取新建临时文件中的随机标记，并在测试结束前归档再恢复该条会话。只读账户测试不发送模型任务。协议检查脚本和独立 Python 示例使用开发工具自带的 Python 3，应用本身无需 Python。启动检查使用图形桌面，遇到已运行的 Studio 会退出检查。

源码位于 `Sources/SomnisStudio/{App,Stores,Views}` 和 `Sources/StudioCore/{Models,Services}`。`Resources` 存放打包信息，图标由 `Scripts/Icon.swift` 绘制。`Tests/StudioCoreTests` 和 `Tests/StudioStateTests` 包含通信、历史、权限、项目范围、用量、窗口状态和 Git 回归测试。单独的 `./build.sh ui-test` 会生成隔离的 QA 包。窗口测试入口只编译进 QA 包。

另见 [开发状态](DEVELOPMENT_STATUS.md)、[验收记录和复测步骤](TEST_REPORT.md) 及 [真实窗口截图](Screenshots/)。
