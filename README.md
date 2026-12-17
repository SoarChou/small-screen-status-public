# Small Screen Status（小屏任务状态）

<img src="assets/AppIcon-preview.png" alt="Small Screen Status 图标" width="88">

面向手机大小副屏的 macOS 原生状态窗口。它把 Codex、DSH、Claude Code 会话、脚本进度和需要处理的提问放在一处，并提供计时、笔记、清单等小工具。窗口按 macOS 给出的显示区域排版，不需要调整系统分辨率；默认选择面积最小的副屏，不显示 Dock 图标。

应用安装在 `~/Applications/Small Screen Status.app`。运行时可从主屏菜单栏的叠屏图标重新显示窗口或选择副屏；再次打开应用也会重新显示窗口。

## 界面预览

![单任务的进展和耗时](assets/screenshots/spotlight.png)

![多任务总览](assets/screenshots/tasks.png)

| 待处理提问 | 小工具 · 专注计时 |
| :--- | :--- |
| [![待处理提问界面](assets/screenshots/questions.png)](assets/screenshots/questions.png) | [![专注计时界面](assets/screenshots/tools.png)](assets/screenshots/tools.png) |

待处理截图演示的是 Codex 内置提问，回答需复制到原对话提交；通过 `$small-screen-ask` 发起的新问题可以直接在小屏提交。

## 获取与安装

从 [Releases](https://github.com/SoarChou/small-screen-status-public/releases) 下载 `SmallScreenStatus-*-macOS.zip`，解压后双击 `install.command`。安装程序将独立应用放到 `~/Applications/`，默认设置为登录 Mac 后自动启动；退出 ChatGPT/Codex 不会关闭小屏。无需管理员权限。另有 `small-screen-install-*.zip`，可让 agent 使用随包附带的安装 skill。

要求 macOS 13+（Apple Silicon 或 Intel）和 Python 3.9+；默认使用 Apple Command Line Tools 提供的 `/usr/bin/python3`。分享包内已包含编译后的应用。应用使用临时签名，未经 Apple 公证；首次打开若被阻止，请按 [Apple 的说明](https://support.apple.com/102445) 在系统设置中确认。

详细步骤见 [安装说明](packaging/使用说明.md)。

## 主要功能

顶部用 macOS 原生分段控件切换任务、待处理与工具。macOS 27 及以上可按住标签横向拖动，玻璃滑块跟随指针，松开后切换页面。macOS 26 及以上的导航、主操作按钮和快捷工具组使用系统 Liquid Glass，旧系统保留兼容样式。

- **设置窗口**：右上角齿轮或菜单栏“设置…”集中调整目标显示屏、铺满／窗口模式、居中或四角位置、窗口大小、字号和登录自启。设置窗口在主屏打开，小屏断开时仍可调整。

- **快捷操作区**：任务页底部提供“记一句、产物、稍后”，番茄钟常驻并支持一键开始／暂停。待处理数量显示在顶部。`⌃⌥⌘N / P / R / B` 可呼出随手记／番茄钟／产物／提醒。随手记支持关联任务，提醒支持 5 / 15 / 30 分钟后或完成时触发；新完成任务进入产物收件箱，可手动关联文件或由脚本明确上报。菜单栏“使用旧版工具栏”可随时切回原来的工具状态栏，原有小工具仍在“工具”页。
- **任务监测**：读取当前用户的 Codex 本地任务记录，显示侧栏任务标题、状态、最近公开进展和耗时；同时支持多个任务、脚本进度、Claude Code 本地钩子上报的会话，以及配套插件上报的 DSH 会话。右上角的来源设置可分别开启 DSH 和 Claude Code 日志补读。
- **来源标识**：在列表左侧显示图标和名称，右侧单独显示任务状态。找不到本机应用或扩展图标时使用不同的系统符号。
- **任务排序**：默认先显示需要处理的会话，同类任务按本轮开始时间从新到旧排列。右侧菜单可改为最新开始、最早开始或按快捷键排序。最近结束的任务单独显示。
- **表盘与翻页**：点击表盘切换简约表盘和纯数字。右下角可在列表和逐条查看之间切换。多任务每页最多三条，字号超过 110% 时每页两条。默认每 20 秒翻页，右下角可暂停。小屏获得焦点后用左右方向键翻页，固定时可切换任务。
- **快速切换**：点击任务标题打开原对话或定位记录。点击进展小字展开全文并固定 5 分钟。全局快捷键 `⌃⌥⌘ + 1–9` 跳转对应位置，`⌃⌥⌘⇧ + 1–9` 固定监测，`⌃⌥⌘ + 0` 返回总览。
- **提醒与提问**：任务完成时，任务页底部显示一条提示。失败、计时结束和新问题仍单独弹出。已有 Codex 内置提问可复制回复并打开原对话；用 `$small-screen-ask` 新发起的问题可在小屏直接提交答案。正式权限审批仍在原应用处理。
- **本地工具**：专注计时、笔记、清单、时钟，以及可配置的本地读数和快捷入口。`⌃⌥⌘ + T` 切换任务、待处理和工具页。

更多交互和脚本上报示例见 [使用指南](docs/USAGE.md)，添加工具见 [扩展协议](docs/EXTENSIONS.md)。

## 从源码运行

需要 macOS Command Line Tools 和 Python。在仓库根目录执行；构建脚本会选择本机可用的 macOS SDK：

```sh
./scripts/build.sh
open 'build/Small Screen Status.app'
```

应用源代码在 `src/app/`，可选的 ChatGPT/Codex 启停监听器在 `src/launcher/`，Python 监测与命令行工具在 `src/cli/`，默认工具配置在 `src/config/`。`packaging/` 是安装包模板和三个 agent skill；`scripts/` 负责构建与导出；`tests/` 包含自动验证。开发和发布命令见 [开发说明](docs/DEVELOPMENT.md)。仓库不跟踪 `build/` 或 `dist/` 产物。

## 数据与兼容性

应用在本机读取 `~/.codex/` 的任务元数据和事件，不修改 Codex 配置或完整对话。笔记、草稿、计时状态、脚本状态与运行日志保存在当前用户的应用支持目录；应用本身没有遥测或联网请求。具体数据范围和清理方式见 [隐私说明](docs/PRIVACY.md)。

Codex 本地记录格式不是稳定公开 API，未来版本可能需要适配。浏览器中的 ChatGPT 对话不提供本地任务记录，因此不会出现在任务列表。DSH 跳转需运行 `dsh-small-screen-status` 插件。Claude Code 支持定位本地记录和复制 `/resume` 命令。日志补读默认关闭，在“来源”中可单独开启。DSH 压缩日志需要本机已安装 `zstd`。详见[使用指南](docs/USAGE.md)与[隐私说明](docs/PRIVACY.md)。
