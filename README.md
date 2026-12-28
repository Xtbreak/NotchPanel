<div align="center">
  <img src="docs/images/app-icon.png" width="104" alt="NotchPanel 图标" />
  <h1>NotchPanel</h1>
  <p><strong>从 Mac 屏幕顶部展开的原生工作台</strong></p>
  <p>记待办、录音转文字、写笔记、找回刚复制的内容。收起面板，刘海旁的小环仍能显示 AI 剩余额度。</p>
  <p>
    <a href="#界面预览">界面预览</a> ·
    <a href="#从源码运行"><strong>从源码运行</strong></a> ·
    <a href="#快捷键">快捷键</a> ·
    <a href="#数据与隐私">数据与隐私</a> ·
    <a href="https://github.com/Xtbreak/NotchPanel/issues">反馈问题</a>
  </p>
</div>

![刘海悬停预览，展示 Codex 当前会话、5 小时额度和周额度](docs/images/notch.png)

点击刘海或按 **⌘ ⇧ M** 展开工作台。开启 AI 监控后，把指针停在额度环上，就能查看当前会话、剩余额度和重置时间。没有刘海的外接显示器也能用，入口会出现在屏幕顶部中央。

## 界面预览

以下截图用 NotchPanel 的原生界面演示一档虚构播客「海风电台」的制作过程。待办、转写、波形、笔记、剪贴板素材和额度均为模拟数据。

[待办](#待办) · [录音](#录音) · [笔记](#笔记) · [剪贴板](#剪贴板)

### 待办

把今晚要交的试听版放进「重要紧急」，把下期选题留在「随手备忘」。四个分区都能改名，拖动任务就能调整优先级。设置截止时间后，行内会显示剩余时间比例，到点时刘海下方会弹出提醒。

![四象限待办，按优先级安排试听版、外录和下期选题](docs/images/todo.png)

### 录音

可以单独录麦克风或系统声音，也可以同时录下自己和对方的声音。转写带时间戳时，点击任意一句就能回听原声。比如想听船长讲橘子摊的故事，点 **00:24** 这一行即可。播放时，正文会跟随进度滚动并高亮当前句。

![末班渡轮的录音详情，左侧是录音历史，右侧是波形和带时间戳的转写](docs/images/recordings.png)

### 笔记

从录音页点「总结到笔记」，可以把转写整理成纪要、摘要或行动项。也可以直接写 Markdown，用标题、列表和引用梳理剪辑顺序，按分组或关键词找回旧稿。

![末班渡轮的剪辑手记，展示 Markdown 标题、列表、引用和笔记分组](docs/images/notes.png)

### 剪贴板

按文字、图片、置顶或收藏筛选历史。给封面候选图加上收藏备注，之后搜备注就能找回。常用内容可以置顶，置顶和收藏都不占普通历史条数。只想复制时，可在「设置 → 剪贴板」关闭快捷粘贴。

![图文剪贴板展示海湾插画、封面候选、剪辑时间点和外录清单](docs/images/clipboard.png)

## 从源码运行

需要 **macOS 14.2 或更高版本**和 **Swift 6** 工具链，可使用 Xcode 或 Command Line Tools。

```bash
git clone https://github.com/Xtbreak/NotchPanel.git
cd NotchPanel
./scripts/build-app.sh --release
```

构建产物位于 `build/NotchPanel.app`。首次启动时，选一种模式即可。

| 启动方式 | 命令 |
| --- | --- |
| 先用内置示例体验界面 | `open build/NotchPanel.app --args --mock --open` |
| 正常使用本机数据 | `open build/NotchPanel.app` |

内置示例与上面的「海风电台」截图使用不同的演示数据。切换模式前，从菜单栏退出 NotchPanel。构建脚本只在项目目录中打包，不会安装到「应用程序」或修改登录项。

### 按需开启功能

- **本地录音**　在「设置 → 录音」选择仅麦克风、系统声音或双音源，根据 macOS 提示授权。本地录音无需 API Key。
- **语音转文字**　在「设置 → 录音 → 云端服务」展开对应配置，选择千问或豆包，填入密钥并测试连接。自定义服务需要支持其中一种实时转写协议，并提供 WebSocket 地址和模型名称。
- **智能命名与总结**　在同一页单独开启，填入兼容 OpenAI 接口的服务地址、模型名称和密钥。
- **AI 额度**　在「设置 → AI 监控」选择 Codex、Claude Code 或 Antigravity，可用单环或双环显示。蓝、绿、黄、红分别表示剩余额度从充裕到不足。

## 快捷键

| 操作 | 默认快捷键 |
| --- | --- |
| 展开或收起工作台 | ⌘ ⇧ M |
| 开始或停止后台录音 | 连按两次 Fn |
| 切换到待办、录音、笔记、剪贴板 | ⌘ 1、⌘ 2、⌘ 3、⌘ 4 |
| 打开设置 | ⌘ , |

前两项可以在「设置 → 常规」修改。如果全局快捷键没有响应，可先从菜单栏打开工作台，在「设置 → 权限」检查授权。切页和设置快捷键在工作台获得焦点时生效。编辑 Markdown 时，⌘ 1 到 ⌘ 3 留给编辑器使用。

## 数据与隐私

- **本机保存**　待办、笔记、录音和剪贴板历史默认保存在本机，服务密钥存放在 macOS 钥匙串。可在「设置 → 文件与数据」查看或迁移数据目录。
- **云端处理**　开启并配置转写后，录音时会向所选服务发送音频。使用智能命名或总结时，相关文字会发送给配置的模型服务。测试连接也会访问服务商。
- **额度查询**　AI 监控会读取本机日志和额度缓存，也可接收本机回环上报。定时或手动刷新可能调用 `codex app-server`、`claude` 或 `agy` 并访问服务商。可按来源改为手动刷新或停用。
- **剪贴板历史**　默认过滤带有隐私标记的内容，无法保证识别所有敏感信息。请留意复制到剪贴板的内容。

<details>
<summary>迁移数据、备份与回退</summary>

- 更换目录前先结束录音。应用会等待本地写入，检查数据库、目标已有内容和引用文件，校验通过后才切换启动路径。两边数据不同或目标损坏时请保留两份，选择新的空目录。
- 迁移后建议直接重启。选择「稍后」时，后续修改仍在原目录，不会自动同步到新副本。
- 备份时先退出应用并确认进程结束，再完整复制数据目录，保留自定义目录位置、应用偏好和旧版应用。数据包括 `notchpanel.db`、`settings.json`、录音和剪贴板图片。已有的 `todo-inbox/` 也随目录保留，当前已停用入口和自动扫描。若必须在运行中备份，请使用 SQLite 在线备份，并核对媒体文件在备份期间是否发生变化。
- 更换命名服务地址或转写区域后需要重新输入凭据。旧凭据首次使用时会绑定当时保存的地址。切换或关闭服务会取消旧任务，已经发出的网络请求无法撤回。
- 仅回退程序时，先备份数据，再换回同一签名的旧版应用。需要恢复数据时，请先在副本上核对文件和 SQLite 完整性，整体还原同一时间点的目录与偏好，避免混用不同快照的数据库和 WAL。重启后核对各页面及服务配置。

</details>

## 开发与项目结构

NotchPanel 使用 Swift 6、SwiftUI 和 AppKit，采用单进程架构。SQLite 负责本地存储，CoreAudio Process Tap 和 AVAudioEngine 负责系统声音与麦克风采集。

| 目录 | 内容 |
| --- | --- |
| [NotchPanelCore](Sources/NotchPanelCore) | 数据模型、服务协议和内存模拟实现 |
| [NotchPanelUI](Sources/NotchPanelUI) | 刘海窗口、多屏适配、菜单栏和工作台 |
| [NotchPanelBackend](Sources/NotchPanelBackend) | 存储、快捷键、录音、转写和 AI 监控 |
| [NotchPanelApp](Sources/NotchPanelApp) | 应用入口、服务组装与启动参数 |
| [Tests](Tests) | 界面、状态和后端测试 |

运行 `./scripts/check.sh` 执行静态检查、编译和测试。也可以用 `./scripts/check.sh --filter NotchHoverLayoutTests` 只检查特定测试组。另见[架构约束](docs/invariants.md)、[设计规范](docs/design-system.md)和[历史性能记录](docs/benchmarks.md)。

## 项目来源与致谢

NotchPanel 的工作流源自 [TO-DO Panel](https://github.com/xiaopu-ai/TO-DO-Panel)（MIT License，Copyright © 2026 TO-DO Panel contributors）。感谢 [xiaopu-ai](https://github.com/xiaopu-ai) 及社区贡献者。项目保留了贴顶唤出、四象限待办、录音转写和本机 AI 提醒等设计思路，并为 macOS 原生重写，未复用原项目的 Electron 工程代码与品牌素材。

轻量常驻的设计也受到「浮引」等 macOS 原生工具的启发。Antigravity 和 Codex CLI 参与了界面、窗口管理、存储、录音和云端服务的开发与测试。

NotchPanel 独立开发，与 TO-DO Panel 及相关服务商无隶属或背书关系。各产品名称及商标归其权利人所有。
