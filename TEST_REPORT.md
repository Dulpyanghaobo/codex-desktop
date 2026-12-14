# SOMNIS Studio 1.0.0 本机验收记录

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
