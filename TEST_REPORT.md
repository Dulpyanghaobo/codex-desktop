# SOMNIS Studio 1.1.0 本机验收记录

## 2026-12-16 · GitHub 下载包

- Release 在签名前移除临时副本里的调试符号和本机构建路径。解压后的应用与 `dist/SOMNIS Studio.app` 逐文件一致，通过 `codesign --verify --deep --strict`。通过 LaunchServices 启动正式包，退出后观察到的 8 个进程全部结束。
- 两次合计 68 项测试通过。第一轮运行账户、沙箱等 67 项，随后单独运行真实 Codex 回合，确认一次命令审批、流式输出、恢复会话和停止任务。
- Apple Silicon 下载包 `SOMNIS-Studio-macOS-arm64.zip` 的 SHA-256 为 `1c0c2d40857992ebd65e3c2d4002b2622542637b2f82ca2f0f1ce987f2300646`。本机临时签名，未公证。没有在其他 Mac 上测试首次打开。

## 2026-12-15 · 应用验收

Apple Silicon · 构建号 2

**正式包可启动。68 项测试通过，无失败、无跳过。** 其中应用状态测试 10 项、核心测试 58 项，包含真实 Codex、只读账户和项目沙箱测试。另对独立项目的修改运行了 12 个 Swift 用例。下方保留 1.0 的原始验收记录，旧版本截图与测试数量仅代表当时的版本。

## 本轮复测

| 检查 | 结果 |
| --- | --- |
| 本机环境 | macOS 27.2.1 arm64，Swift 6.4，Xcode 27.0（27A266a），Command Line Tools 27.2.0.0.1792721180 |
| 本机协议 | 对 Homebrew CLI 0.174.0 和当前 App Server 0.177.4 分别导出实验性 JSON Schema。`Scripts/verify-protocol.sh` 各核对 60 个方法及 229 个字段 |
| 应用构建 | `./build.sh ui-test` 与 `./build.sh release` 成功。`source Scripts/toolchain.sh` 后执行 `xcrun swift build -c release -Xswiftc -warnings-as-errors` 通过 |
| 正式包 | `plutil -lint`、`codesign --verify --deep --strict` 通过，Mach-O arm64。检查可执行文件不包含 QA 截图、驱动或归档测试入口 |
| 启动与退出 | `Scripts/verify-launch.sh` 经 LaunchServices 打开 `dist/SOMNIS Studio.app` 并正常退出，跟踪 8 个进程，退出后无残留 |
| 自动化 | `SOMNIS_LIVE_TESTS=1 Scripts/test.sh` 两个 XCTest 目标均通过。测试日志只显示账户查询类别及通过状态，不打印账户邮箱、余额和历史统计 |
| 真实开发 | 新建临时目录，标记文件读取、命令审批、流式回复、断开后按官方历史恢复、停止、暂停与清除目标、Skills 和 MCP 发现、归档及恢复均通过。审批仅对明确匹配测试目录和读取临时标记的单一命令放行 |
| 隔离 | 窗口使用单独的 QA 包 ID、偏好与临时索引，精简 PATH 启动。截图限定为本进程窗口。正式包未编入驱动。未修改用户的 Codex 配置和系统设置 |

## 用量与设置

- 登录沿用 Codex ChatGPT 会话。分别核对 `account/rateLimits/read` 和 `account/usage/read`，本机实际返回一个周窗口、重置时间、积分、重置次数和按日 Token 记录。兼容快照与以额度池为键的结果按 ID 去重。7 天、30 天和 90 天窗口均实际切换检查过。用户余额与账号数据未纳入版本库。[用量页，隐藏数值](Screenshots/27-usage-private.png)
- 测试侧栏入口、⇧⌘U、`/usage`、⌘,、搜索 `Usage` 后回车、右上角隐藏按钮、Esc 返回和原会话草稿保留。在 820 点宽的深色窗口中复测侧栏缩窄后仍能完整显示额度和日期。检查按 Return 换行、⌘Return 提交命令。[键盘与分类侧栏](Screenshots/28-settings.png)
- 单独请求当前会话费用时 `threadUsage` 未提供。真实窗口显示「未提供」，没有将空值计成零。多额度池、用量上限、积分精度、日统计去重和账户变化期间丢弃旧请求结果由单元测试验证。最初一次实机账户读取未成功，缺少定位具体原因的日志。随后连续三次只读测试通过，补充临时故障重试及不重试鉴权、限流等错误的测试后，完整套件通过。
- 实际读取账户安全提醒、语音、记忆状态、插件、应用连接。真实窗口归档独立 `plan` 项目的一条会话，再点「恢复到侧栏」并重新打开计划。未修改外部账户偏好，未执行购买、重置、密码或家长控制操作。
- [官方用量说明](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-usage-limits) · [官方设置说明](https://learn.chatgpt.com/docs/reference/settings) · [App Server 协议](https://developers.openai.com/codex/app-server)

## 模型、生成图片、目标与计划

| 路径 | 真实结果 |
| --- | --- |
| 选择模型 | 0.174.0 的可见列表在不同查询中出现差异。0.177.4 在精简 PATH 的窗口测试中返回 GPT-6.3-Astra 为默认模型。输入 `6.3 astra` 能筛选并回车选中，草稿不被写入搜索词。[模型列表](Screenshots/21-models.png) |
| 任务入口 | 从 [新任务](Screenshots/19-new-task.png) 和 [加号](Screenshots/20-plus.png) 进入创作与开发操作。项目搜索定位到 `Clock.swift`，支持回车引用。剪贴板转换使用进程专用测试剪贴板和图像数据验证 |
| 生成与追问 | 临时 `Moonlight` 项目通过内置工具生成 1,672 × 941 PNG，2,746,205 字节。放大预览、恢复历史、用作参考图和发起图片追问均已检查。回答识别出右侧月亮和小船。[参考图草稿](Screenshots/23-reference.png) · [真实回复](Screenshots/26-image-followup.png) |
| Goal | 从 [新会话创建目标](Screenshots/22-create-goal.png)，在 `FocusLab` 验证只读目标完成和恢复。实测一次目标消耗超过所填预算，界面明确说明预算可能超出 |
| Plan 与代码 | [正式计划模式](Screenshots/25-plan.png) 返回步骤。`ClockKit` 通过「按计划实施」进入编辑草稿，确认后修改 `Clock.swift`，审批执行 `git diff --check`。磁盘差异为新增 6 行、删除 1 行。独立编译验证含 `Int.min`、`Int.max` 在内的 12 个秒数格式化用例。[实施与差异](Screenshots/24-plan-changes.png) |
| YOLO | 实际打开 [权限菜单](Screenshots/29-access.png) 和 [二次确认](Screenshots/30-yolo-confirm.png) 后取消，权限保持在项目内。仅在临时线程校验完全访问参数，不发送该模式的真实模型任务。授权隔离和请求参数用状态测试及本地协议回显验证 |

## 本机性能复测

`Scripts/benchmark.sh` 以优化编译运行固定的内存数据，列出五次运行中位数。基线和当前版本在同一台 Mac 上执行，未计入模型推理、网络和窗口绘制。数据只说明相应测试负载的变化。

| 工作负载 | 1.0 代码 | 1.1 最终复测 |
| --- | ---: | ---: |
| 8,192 个 128 字节命令输出片段 | 32.72 ms | 5.75 ms |
| 4,096 个消息片段直接写入会话 | 0.54 ms | 0.56 ms |
| JSONL 解析到 1,000 个历史条目 | 16.50 ms | 16.60 ms |

另一次 1.1 命令测试中位数为 9.45 ms。长命令输出处理明显改善，普通文本和历史解析未观察到明显提速。给连续单流片段分配 1,024 ms 的模拟到达时间，4,096 个片段合并为 42 次投递。首个片段立即提交，审批、回复、跨会话和完成事件不跨越合并边界。此项为可复现的合并策略检查，未用作真实模型输出或帧率测量。

## 验证范围

- 使用原生窗口控件和 LaunchServices，未人工双击 Finder 或代用户完成系统文件选择器的最终确认。未更改 macOS 通知授权。没有启动真实的 YOLO 命令，也没有启用额外付费速度。
- 服务端功能与账号权限可能变化。仅返回文件 ID 且没有可读图像时显示不可用提示。设置中的受托管项目提供官方入口或说明，不在本机模拟账单、密码和安全状态。截图来自本轮不同构建阶段，余额和历史趋势的原始截图仅保留在本机。
- 复验命令与用户操作路径见 [README](README.md)。

---

## 1.0.0 原始验收记录


2026-12-14 · Apple Silicon · 构建号 1

**已验证真实 Codex 会话、逐次审批、文件修改、命令输出、Git Diff、任务中断、退出恢复和继续发送。** 正式包已在这台 Mac 上启动并正常退出。下表区分实际跑过的路径和需要用户手动触发的系统交互。

## 验收清单

| 操作 | 验证结果 | 证据 |
| --- | --- | --- |
| 打开应用 | 正式包通过 `open` 和 LaunchServices 冷启动，进程已完成启动，自动找到 CLI | [首次启动](Screenshots/01-welcome.png) |
| 添加本地项目 | 原生面板可显示、定位到测试路径并取消。相同的添加入口完成项目写入，系统也成功将「计时器 Pro」目录传给冷启动的应用 | [选择项目后](Screenshots/02-composer.png) |
| 选择模型并发送 | 精简 PATH 下返回 8 个可见模型。选择实际模型和推理强度，输入需求并用 Return 提交 | [输入框](Screenshots/02-composer.png) |
| 流式对话 | 收到 `item/agentMessage/delta`，自动化测试在增量中匹配到临时文件里的随机标记，完成时未重复追加快照 | [命令审批](Screenshots/03-command-review.png) |
| 审批与修改 | 窗口分别批准读取、修改和测试。核对磁盘上仅 `clock.py` 有变化，新增两行、删除一行 | [补丁审批](Screenshots/10-patch-review.png) · [命令审批](Screenshots/11-test-review.png) |
| 查看 Git 和命令 | 工作区差异与终端 Git 结果相同，测试命令的退出码为 0，四个用例通过 | [Git Diff](Screenshots/04-git-diff.png) · [深色终端](Screenshots/05-console-dark.png) |
| 停止任务 | 用窗口的停止按钮和协议中断分别验证。服务端回报 `interrupted`，已写入的修改保留 | [窄窗口末尾](Screenshots/07-compact.png) |
| 退出并恢复 | 在等待审批时取消关闭，任务仍可操作。再确认停止并退出，重开后恢复 10 个条目和已停止状态 | [历史恢复](Screenshots/12-history-after-quit.png) |
| 继续开发 | 重启后复用上一轮的图标和文件名，发送只读追问。回答给出了 `Examples/Studio.png` 的 Markdown 引用，命令与文件修改记录均为 0 | [重开后追问](Screenshots/17-resumed-task.png) |

### 独立项目中的实际结果

界面开发前，先用 stdio 在新建的临时 Git 仓库验证了读取随机标记、改写 Python 函数、执行命令输出 `02:05` 和读取官方会话历史。随后用 Swift 客户端和原生窗口分别复验。测试项目由 `Scripts/create-fixture.sh` 创建，已有开发仓库没有作为修改对象。

窗口验收使用的独立 MinuteMark 仓库中，原函数直接返回秒数。修改后对负数归零，按分钟和秒补齐两位，3600 秒显示 `60:00`。在应用之外重新执行 `git diff --check`、`git diff --stat` 和 `/usr/bin/python3 -B -m unittest -v`，结果如下。

```text
 clock.py | 3 ++-
 1 file changed, 2 insertions(+), 1 deletion(-)

test_hour (test_clock.ClockTests) ... ok
test_minutes (test_clock.ClockTests) ... ok
test_negative (test_clock.ClockTests) ... ok
test_zero (test_clock.ClockTests) ... ok
```

## 环境及协议

| 项目 | 本机实测 |
| --- | --- |
| macOS | 27.2.1（26B131），arm64 |
| Xcode / CLT | Xcode 27.0（27A266a），Command Line Tools 27.2 |
| Swift / Git | Apple Swift 6.4，Apple Git 2.54.0 |
| CLI | `~/.nvm/versions/node/v24.18.0/bin/codex` 与 `/opt/homebrew/bin/codex` 均回报 0.174.0。正式包自动使用 Homebrew 原生程序 |
| 认证 | `codex login status` 和 `account/read` 均确认 ChatGPT 登录。未请求刷新令牌，未读取或记录登录密钥 |
| 应用 | `studio.somnis.mac`，arm64，约 5 MiB。本地 ad-hoc 签名，无公证 |

核对了 [Codex 官方仓库](https://github.com/openai/codex)、[App Server 源码和说明](https://github.com/openai/codex/tree/main/codex-rs/app-server)、[官方开发文档](https://developers.openai.com/codex/app-server) 及 [权限配置说明](https://developers.openai.com/codex/permissions)。在本机分别导出了普通与实验性 JSON Schema 和实验性 TypeScript 类型。通信以本机支持的方法、请求结构及实际响应为准。使用 `initialize` 和 `initialized` 完成握手，通过标准输入输出逐行传输 JSON，不打开服务端口。

`model/list` 在本次登录环境返回的可见列表如下。该结果是当时的快照，源码没有写入任何模型 ID。

| 模型 ID | 声明的推理档位 | 实际验证 |
| --- | --- | --- |
| `gpt-6.2-sol` | low / medium / high / xhigh / max / ultra | 当时的默认模型，完成真实任务与图片输入 |
| `gpt-6.2-astra`、`gpt-6.1-terra`、`gpt-6.1-sol`、`gpt-6-astra`、`gpt-6-sol` | low / medium / high / xhigh / max / ultra | 列表和能力字段，未逐个发送任务 |
| `gpt-6-luna`、`gpt-5.6-luna` | low / medium / high / xhigh / max | 列表和能力字段，未逐个发送任务 |

## 建包和自动化检查

| 检查 | 结果 |
| --- | --- |
| `./Scripts/verify-protocol.sh` | 核对 44 个方法与 101 个字段名。检查名称和存在性，语义由运行测试补充 |
| `./Scripts/test.sh` | 28 项通过，2 项需要显式启用的测试跳过，0 失败 |
| `SOMNIS_LIVE_TESTS=1 ./Scripts/test.sh` | XCTest 共 30 项，30 通过，0 跳过、0 失败。最后一次约 136 秒 |
| `swift build -c release -Xswiftc -warnings-as-errors --product SomnisStudio` | 通过，构建前载入 `Scripts/toolchain.sh` |
| `./build.sh` | Release 打包、资源和签名成功。`plutil -lint` 和 `codesign --verify --deep --strict` 均通过 |
| 正式二进制隔离 | 搜索 QA bundle ID、`WindowTestDriver` 和窗口测试控制字符串，正式包中均未发现 |
| `./Scripts/verify-launch.sh` | 通过系统启动正式包，观察到应用、App Server 和 3 个 Git 辅助进程，退出后 0 个残留 |

测试分布为 Git、路径与附件 5 项、模型和消息 11 项、JSONL 分包 2 项、权限和真实沙箱 3 项、传输 8 项、真实会话 1 项。传输测试的短小 shell 夹具只测试通信异常和排序。真实执行结果来自本机 CLI 和测试仓库。

- **协议与生命周期**　覆盖跨 UTF-8 边界的分包、连包、异常帧、逆序回复、取消与迟到回复、超时、256 KiB 标准错误输出、提前关闭输出、异常退出、重复审批和拒绝退出的子进程。真实测试只自动同意指定临时目录下精确匹配的 `cat note.txt`，拒绝其他请求。最终观察到 1 次审批和 1 次成功命令。整个客户端重建后，用新的临时权限配置恢复原历史并中断下一轮。
- **沙箱**　在新建测试目录内，实际调用 `command/exec` 验证只读与项目编辑配置。两个模式都能读普通项目文件，不能读取同级目录测试文件和模拟 `.env`，无法向项目外写入。只读模式拒绝新增文件，项目编辑允许项目内新增。Python 和 Git 可用。测试未使用真实凭证文件。
- **故障恢复**　定向结束 QA 自己启动的 App Server，窗口显示断开，重连后恢复 6 个历史条目。发现早期版本退出时 Git 辅助进程会滞留 10 秒以上。最终包两次独立冷启动退出后，分别约 1.09 秒和 0.36 秒清空所跟踪的 5 个进程，随后再次通过仓库脚本。应用只清理在本次启动时确认独占的进程组。回归期间曾出现进程组已清空但系统尚未回收子进程 PID 的情况，增加有时限的单独等待后，对忽略正常终止信号的测试子进程连续复测 10 次通过。
- **并行与 Git**　同一目录并行发送会提示保留草稿或新建独立 Worktree。创建 `studio/clock-view` 与 `studio/review` 两个工作目录后分别运行任务。只批准第一处修改时另一处保持干净，分别批准后两边的 `README.md` 各新增一行，内容不同且 `git diff --check` 均通过。[分支与 Worktree](Screenshots/08-branches.png) · [并行审批](Screenshots/09-parallel.png)
- **Goal 和工具库**　验证目标的设定、读取、暂停状态、清除，以及从真实会话发起的只读目标自动完成。两次集成查询分别返回 187 和 370 个 Skills 条目、8 和 10 条 MCP 服务记录。这是测试时服务端的返回条目数，未推断去重数量或全部可用性。检查技能筛选、收藏、提示词保存和插入、MCP 枚举和只对进程生效的停用覆盖。未对所有工具逐一执行操作。[目标完成](Screenshots/13-goal.png)
- **附件与预览**　真实模型识别应用图标的白色月牙和浅蓝箭头，并引用项目文件名。再次提交前会重查文件类型、路径和大小，已覆盖超限、后缀伪装、链接替换及不支持图片的模型。实际复测返回图标描述和 README.md，命令、文件修改均为 0。[深色任务和 Token 用量](Screenshots/18-usage-dark.png)已查看代码、静态 HTML、图片，验证本地 3 秒 H.264 视频播放、暂停、重播和静音。检查系统浅色和深色、宽窗口、880 × 665 窄窗口及滚动尾部。[输入附件](Screenshots/14-attachments.png) · [图片](Screenshots/15-image.png) · [视频](Screenshots/16-video.png) · [HTML](Screenshots/06-html.png)

## 复测与边界

运行以下命令可创建一个新的临时仓库并交给正式包打开，不需要选择已有开发项目。

```sh
./build.sh
project="$(./Scripts/create-fixture.sh)"
open -a "$PWD/dist/SOMNIS Studio.app" "$project"
```

在「项目内编辑」模式输入「读取 clock.py 和 test_clock.py，用 MM:SS 显示秒数，负数归零。只修改 clock.py，运行 python3 -B -m unittest -v。不联网，不提交。」按实际请求逐项检查后批准。切换右栏查看结果。再发一条任务，运行中按 ⌘.，退出后重新打开会话。不同模型或策略返回的命令和审批次数可能不同。

- 18 张 PNG 是原生 QA 窗口的直接截图，覆盖开发和回归期间的实际状态。QA 使用独立项目索引、偏好和编译条件，通过本进程窗口事件和控件执行测试，使用真实 App Server。部分早期截图与交付版的文字或控制按钮略有差别。
- 已验证 LaunchServices 打开应用和传递目录，未直接执行 Finder 物理双击。原生选择面板未接受测试程序合成的确认键，已移除不受支持的强制确认方式。最终点击「添加项目」和从 Finder 拖入的手势未做跨进程自动化。输入法选词也未做系统级回放。
- 未修改屏幕录制、辅助功能或通知权限。系统通知为用户主动启用项，未验收通知横幅和点击回跳。没有触发真实服务端的模型改派，改派事件仅做了单元测试。
- 本机实际跑通的范围限上述系统、芯片和 CLI 版本。对旧系统、其他 CLI 版本、企业策略、项目外构建缓存和第三方 MCP 进程没有作兼容性保证。显式授权可能扩大命令能力。中断与退出不会自动回滚已发生的文件修改。
