# SOMNIS Studio

一款个人使用的原生 macOS 开发工具。选择本地项目，直接和本机 Codex 对话，在同一窗口审批命令、检查文件修改和 Git Diff。应用使用 Swift 6、SwiftUI、AppKit 与 Swift Package Manager，没有第三方包依赖。

**打开 [dist/SOMNIS Studio.app](dist/SOMNIS%20Studio.app)**。在 Finder 中双击即可。当前构建适用于这台 Apple Silicon Mac，使用本地临时签名，未公证。源码部署目标为 macOS 14，实际验证环境见 [测试报告](TEST_REPORT.md)。

![实际运行的浅色窗口，左侧是独立项目，右侧是 clock.py 的 Git 差异](Screenshots/04-git-diff.png)

## 第一次使用

1. 点「打开项目文件夹」或按 ⌘O，选择一个具体的项目文件夹。也可把文件夹拖到欢迎页或应用图标上。Git 功能需要选择含 `.git` 的根目录。
2. 确认侧栏显示「Codex 已连接」。输入框下方可以选择模型、推理强度和操作范围。模型与支持的档位由当前 Codex 账户返回。
3. 输入任务，按 Return 或 ⌘Return 发送。Shift 或 Option 加 Return 换行。新任务默认「项目内编辑」，只想问问题可先选「只读」。
4. 逐项核对审批卡片里的目录、命令、文件差异及额外权限。卡片可滚动。只在认可完整内容时批准。Codex 决定哪些操作要请求审批，按钮取决于该请求支持的决定。
5. 按 ⌥⌘I 打开开发详情，切换「文件」「差异」「终端」「状态」。输出中的代码块能切换换行和复制，工具记录可展开。点项目内的文件链接可直接预览。
6. 需要中断时，点输入框右下角的停止按钮或按 ⌘.。停止会保留已发生的文件修改。退出再打开后，从侧栏选中同一条会话即可继续。

Studio 启动本机 `codex app-server --listen stdio://`，不开放网络监听端口。使用已有 Codex 登录和模型服务，发送任务、图片和执行结果仍会使用该服务的网络与额度。无需在 Studio 中提供 API Key。

## 构建与运行

使用已安装的 Xcode、Swift 6 工具链和 Codex CLI。在仓库根目录运行以下命令。

```sh
./build.sh                # 构建 Release，签名并放到 dist
./run.sh                  # 使用 LaunchServices 打开，缺少应用时先构建
./run.sh --build          # 重新构建后打开
./build.sh debug          # 调试版，使用相同正式包路径
```

退出旧版本再打开新包即可使用新代码。构建脚本只在本次进程中设置 macOS SDK 路径。`dist`、`.build` 和本地检查目录不纳入 Git，重新克隆后执行 `./build.sh` 即可生成应用。

Finder 常用的环境变量比终端少。Studio 会直接检查 Homebrew、`/usr/local/bin`、用户级安装位置、NVM 的 Node 目录、Codex.app 和继承的绝对 PATH 项。不会执行用户的登录脚本。找不到 CLI 时，用 ⌘, 打开设置，指定可信的 `codex` 可执行文件并点「应用并重新连接」。如果登录失效，请在终端通过官方 `codex login` 完成登录，再重连。

## 日常操作

| 操作 | 快捷键 |
| --- | --- |
| 新建任务 / 添加项目 | ⌘N / ⌘O |
| 聚焦输入框 / 添加附件 | ⌘L / ⇧⌘O |
| Skills、MCP 和常用提示词 | ⌘K |
| 分支与 Worktree | ⌥⌘B |
| 显示或隐藏开发详情 / 刷新项目 | ⌥⌘I / ⌘R |
| 停止任务 / 设置 | ⌘. / ⌘, |

- **项目与会话**　左栏支持筛选、折叠、分页、重命名会话及重新载入历史。右键项目可在 Finder 中打开或从侧栏移除。移除保留本地文件和官方会话。未发送草稿只保存在内存中。
- **并行开发**　多个项目或独立 Worktree 可以同时执行。当前 Studio 实例会阻止同一路径或父子目录的并行任务。遇到冲突可以保留草稿，或从当前 HEAD 新建分支和独立 Worktree，核对后再发。只复制任务文字和模型等选择，原目录的未提交修改、历史、Skill 和附件不随分支复制。
- **Git**　查看工作区、已暂存、未跟踪和本轮差异。工作区数据来自本地 Git，「本轮」在收到服务端差异后显示。可以创建、切换本地分支、列出和打开 Worktree。脏目录和有活动任务的目录不能直接切换分支。Studio 不会自动合并或删除 Worktree，也无法锁定其他编辑器或终端的写入。
- **任务通知**　侧栏与 Dock 徽标默认可用。在设置中主动打开「任务完成通知」才会请求 macOS 授权。点通知可进入会话。
- **Goal**　先完成首轮会话。服务端支持并成功返回目标状态时，会出现目标按钮。可以指定目标、可选 Token 预算、暂停、继续和清除。启动后可能自动执行多个回合。暂停保留当前回合，停止按钮会同时尝试暂停目标并中断当前任务。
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

命令使用临时权限配置和用户审批。Studio 检查官方返回的根目录、权限配置、沙箱与审批人。校验失败时停止发送。默认禁止命令联网，不授予项目外的通用读写权限，仅开放系统运行所需路径、必要的开发工具和当前项目。不会写入现有 `config.toml`，也没有「全部放行」开关。使用额外目录、网络或全局缓存的操作可能失败或请求单独授权。MCP 服务和 Codex 自身的登录、插件更新等有各自的权限与网络行为。请选择可信项目和工具，避免把密钥放进任务或提示词。

协议实现参考 [OpenAI Codex](https://github.com/openai/codex)、[App Server 源码](https://github.com/openai/codex/tree/main/codex-rs/app-server) 和 [官方协议说明](https://developers.openai.com/codex/app-server)。已对照本机 CLI 0.174.0 生成的 Schema 核实。使用了实验性接口，升级 CLI 后建议重新执行协议和集成检查。

## 验证和开发

```sh
./Scripts/verify-protocol.sh                 # 导出本机临时 Schema，检查方法与字段名
./Scripts/test.sh                            # 默认不启动真实 Codex
SOMNIS_SANDBOX_TESTS=1 ./Scripts/test.sh     # 加测本机沙箱，不发送模型任务
SOMNIS_LIVE_TESTS=1 ./Scripts/test.sh        # 含真实会话、审批、恢复、停止及沙箱
./Scripts/verify-launch.sh                   # 已构建且应用关闭时，启动正式包并检查退出
./Scripts/create-fixture.sh                  # 输出独立临时 Git 项目的绝对路径
```

真实模型测试会使用当前账户额度并留下官方测试会话，仅读取新建临时文件中的随机标记。协议检查脚本和独立 Python 示例使用开发工具自带的 Python 3，应用本身无需 Python。启动检查使用图形桌面，遇到已运行的 Studio 会退出检查。

源码位于 `Sources/SomnisStudio/{App,Stores,Views}` 和 `Sources/StudioCore/{Models,Services}`。`Resources` 存放打包信息，图标由 `Scripts/Icon.swift` 绘制。`Tests/StudioCoreTests` 包含通信、历史、权限、项目范围和 Git 回归测试。单独的 `./build.sh ui-test` 会生成隔离的 QA 包。窗口测试入口只编译进 QA 包。

另见 [开发状态](DEVELOPMENT_STATUS.md)、[验收记录和复测步骤](TEST_REPORT.md) 及 [真实窗口截图](Screenshots/)。
