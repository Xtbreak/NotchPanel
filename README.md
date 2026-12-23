# NotchPanel

纯原生轻量化 macOS 刘海工作台，采用 Swift 6、AppKit、SwiftUI、系统 SQLite 与 Keychain 单进程架构，零 WebView、零 Electron，聚焦日常高频效率工具与本地 AI 额度可视化监控。

## 项目来源与技术基础

- **重构来源**：本项目重构自开源 Electron 贴顶工作台 [TO-DO Panel](https://github.com/xiaopu-ai/TO-DO-Panel)（MIT License）。在延续其贴顶刘海唤出、四象限待办、实时转写录音、笔记、剪贴板与本机 AI 监控等核心工作流理念的基础上，面向 macOS 进行从零原生重写，并主动裁减首页 Bento 多组件、链接收藏、密钥库与跨平台包体等重模块，换取更低内存占用与即时响应体验。
- **架构灵感**：整体轻量化工程取向参考了本地原生 macOS 单进程常驻工具（如「浮引」等原生悬浮工作台架构思路），坚持单进程、零浏览器内核、按需渲染动画与最小权限边界。
- **核心技术栈**：基于 Swift 6 严格并发模型、AppKit 无激活悬浮面板与多屏几何管理、SwiftUI 声明式工作台、系统 `libsqlite3` 本地 WAL 数据库、macOS Keychain 安全存储、CoreAudio Process Tap 与 `AVAudioEngine` 双轨音频采集开发。
- **开发方式**：本项目采用前后端分层协作方式开发，界面交互、窗口系统与领域模型由 Antigravity 负责，本地存储、音频采集、系统热键、云端转写与 AI 监控后端由 Codex CLI 协作实现并通过自动化测试门禁验收。

## 核心功能

- **刘海微交互与多屏常驻**
  - 每块已连接显示器独立挂载常驻刘海条，内置屏右缘 `0pt` 贴合物理刘海、左侧固定 `28pt` 指示区；外接屏自动探测系统菜单栏高度并在顶缘居中生成虚拟刘海条。
  - 点击或按全局快捷键唤出工作台自动跟随目标或鼠标所在屏幕；同时提供系统菜单栏常驻图标作为兜底入口。
  - 同心额度环按剩余额度从右侧顺时针消耗，采用四档配色（充裕蓝 ≥75%、充足绿 50–74%、一般黄 20–49%、不足红 <20%）；AI 回复完成时对应圆环拉满闪烁 2 秒后平滑收回。
  - 环心录音指示灯在开始录音时亮闪 1 下后常亮，结束录音时快闪 2 下后熄灭。
- **待办四象限**
  - 支持 P0–P3 优先级分区、自定义分类标题、跨象限拖拽、双击行内编辑、自绘深色浮层日历与默认当天 23:30 截止时间。
  - 按截止时间排序，行内显示剩余时间进度条与逾期红标，到期触发刘海下方提醒卡片。
  - 支持监听本地 `todo-inbox/` 目录，供本机脚本或 AI 助手写入 JSON 自动追加并去重导入待办。
- **双音源防降音录音与 AI 转写总结**
  - 基于 macOS 14.2+ CoreAudio Process Tap 与 `AVAudioEngine` 独立双轨采集软混音，支持仅麦克风、系统声音与双音源模式，不触发系统自动闪避。
  - 紧凑单行录音控制条搭配 5 层纯原生流光声波动画（闲置态自动卸载保持 0% CPU），支持暂停继续、连续录音、进度拖拽、倍速播放、行内重命名与在访达中定位音频文件。
  - 支持阿里云百炼实时语音转写、OpenAI 兼容接口智能命名，以及多套可自定义提示词将录音一键总结写入笔记。
- **原生 Markdown 笔记**
  - 纯原生编辑器与只读排版预览，支持搜索、分组与智能命名。
- **网格剪贴板**
  - 自适应图文网格预览，支持全部、文本、图片与已置顶筛选，隐私过滤自动忽略密码管理器内容，可在设置中开关点击快捷粘贴。
- **AI 额度监控与数据管理**
  - 支持 Codex 与 Claude Code 本地只读监控、实时连接状态检测，以及单环或双环自定义外内环映射。
  - 支持在设置中切换与迁移自定义本地数据目录。

## 轻量化指标

- 应用包体积：约 8.9 MB
- 进程数：单进程常驻，零 WebKit 或浏览器子进程
- 静置内存占用：约 33 MB 物理内存
- 静置 CPU 占用：约 0.0%

## 环境要求

- macOS 14.2 及以上
- Swift 6 工具链（Xcode 或 Command Line Tools）

## 构建与运行

```bash
# 运行静态红线扫描、编译检查与全部单元测试
./scripts/check.sh

# 构建发布版应用（输出到 build/NotchPanel.app）
./scripts/build-app.sh --release

# 启动应用
open build/NotchPanel.app

# Mock 预览模式，无需真实权限与密钥即可预览交互
open build/NotchPanel.app --args --mock --open
```

## 目录结构

- `Sources/NotchPanelCore`：领域模型、服务协议与 Mock 实现
- `Sources/NotchPanelUI`：AppKit 刘海窗口管理、菜单栏入口与 SwiftUI 工作台
- `Sources/NotchPanelBackend`：SQLite 存储、自定义目录与待办收件箱、Keychain、全局快捷键、CoreAudio 音频管线、云端 AI 与本地 Agent 监控
- `Sources/NotchPanelApp`：应用入口与依赖组装
- `Tests/`：核心、几何与后端单元测试
- `docs/`：架构决策记录、设计红线与性能基线

## 声明与致谢

- **致谢与开源合规声明**：本项目的设计理念与核心工作流灵感来源于开源项目 [TO-DO Panel](https://github.com/xiaopu-ai/TO-DO-Panel)（MIT License，Copyright © 2026 TO-DO Panel contributors），特此向原作者 [xiaopu-ai](https://github.com/xiaopu-ai) 及社区贡献者致谢；同时感谢「浮引」等 macOS 原生轻量化工具在单进程与低占用架构方向上带来的启发。
- **独立项目声明**：NotchPanel 为独立发起的 macOS 原生重构项目，与 TO-DO Panel 官方及上述参考软件均无隶属、背书或合作关系。本项目所有代码均基于原生 Swift / AppKit / SwiftUI 从零编写，未复用原 Electron 工程代码与品牌视觉资产。
- **数据与隐私声明**：待办、笔记、录音音频与剪贴板历史默认全部保存在本机，无自建云端服务器或遥测上报。语音转写、智能命名与总结仅在用户自行填写 API Key 并开启开关后直连对应服务商，所有密钥均由 macOS Keychain 加密存储；AI 额度监控仅只读解析本机日志或接收本机回环上报。
- **第三方商标说明**：文档与界面中提及的 macOS、Codex、Claude Code、阿里云百炼、DeepSeek、OpenAI 等名称与商标均归各自权利人所有。
