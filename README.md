# NotchPanel

纯原生轻量化 macOS 刘海工作台，采用 Swift 6 + AppKit + SwiftUI + 系统 SQLite + Keychain 单进程架构，零 WebView、零 Electron，面向日常高频效率工具与 AI 额度可视化监控。

## 核心功能

- **刘海微交互与多屏常驻**
  - 每块已连接显示器独立挂载常驻刘海条，内置屏右缘 `0pt` 贴合物理刘海、左侧固定 `28pt` 指示区；外接屏在顶缘居中生成虚拟刘海条。
  - 点击或按全局快捷键唤出工作台自动跟随目标 / 鼠标所在屏幕。
  - 同心额度环按剩余额度从右侧顺时针消耗，采用四档配色（充裕蓝 ≥75%、充足绿 50–74%、一般黄 20–49%、不足红 <20%）；AI 回复完成时对应圆环拉满闪烁 2 秒后平滑收回。
  - 环心录音指示灯在开始录音时亮闪 1 下后常亮，结束录音时快闪 2 下后熄灭。
- **待办四象限**
  - 支持 P0–P3 优先级分区、自定义分类标题、截止时间提醒卡片与一键清理已完成项。
- **双音源防降音录音与 AI 转写总结**
  - 基于 macOS 14.2+ CoreAudio Process Tap 与 `AVAudioEngine` 独立双轨采集软混音，支持仅麦克风 / 系统声音 / 双音源，不触发系统自动闪避。
  - 支持暂停 / 继续、连续录音、阿里云百炼实时语音转写、OpenAI 兼容接口智能命名，以及多套可编辑预设提示词将录音一键总结写入笔记。
- **原生 Markdown 笔记**
  - 纯原生编辑器与只读排版预览，支持搜索、分组与智能命名。
- **网格剪贴板**
  - 自适应图文网格预览，支持置顶、隐私过滤（自动忽略密码管理器内容）及可切换的点击直接粘贴。
- **AI 额度监控**
  - 支持 Codex 与 Claude Code 本地只读监控、实时连接状态检测，以及单环 / 双环自定义外内环映射。

## 轻量化指标

- 应用包体积：约 7.6 MB
- 进程数：单进程常驻（零 WebKit / 浏览器子进程）
- 静置内存占用：约 33 MB 物理内存占用
- 静置 CPU 占用：约 0.0%

## 环境要求

- macOS 14.2 及以上（Apple Silicon / Intel）
- Swift 6 工具链（Xcode 或 Command Line Tools）

## 构建与运行

```bash
# 运行静态红线扫描、编译检查与全部单元测试
./scripts/check.sh

# 构建开发版或发布版应用（输出到 build/NotchPanel.app）
./scripts/build-app.sh --release

# 启动应用
open build/NotchPanel.app

# Mock 预览模式（无需真实权限与密钥即可预览交互）
open build/NotchPanel.app --args --mock --open
```

## 目录结构

- `Sources/NotchPanelCore`：领域模型、服务协议与 Mock 实现
- `Sources/NotchPanelUI`：AppKit 刘海窗口管理、SwiftUI 工作台与组件
- `Sources/NotchPanelBackend`：SQLite 存储、Keychain、全局快捷键、CoreAudio 音频管线、云端 AI 与本地 Agent 监控
- `Sources/NotchPanelApp`：应用入口与依赖组装
- `Tests/`：核心、几何与后端单元测试
- `docs/`：架构决策记录、设计红线与性能基线
