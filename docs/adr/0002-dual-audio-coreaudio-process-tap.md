# ADR 0002：采用 CoreAudio Process Tap + 无闪避双轨软件混音实现双音源录音

- **状态**：已采纳
- **日期**：2026-12-22

## 背景
双音源录制（会议、课程、视频讨论）需要同时清晰采集电脑系统播放声音和本机麦克风人声。传统方案存在两大痛点：
1. 开启 `AVAudioEngine` 语音处理（VoiceProcessing / AGC）会触发 macOS 系统级自动闪避（ducking），导致外放或耳机播放音量骤降、蓝牙耳机被切入 16kHz HFP 低音质通话模式，同时把系统录制音量压低。
2. 仅依赖 `ScreenCaptureKit` 会触发更重的「屏幕录制」隐私授权提示。

## 决策
- **系统音频采集**：基于本机 macOS 14.2+ 系统自带的 `AudioHardwareCreateProcessTap` API，创建排除自身进程 PID 的全局立体声 Process Tap，挂载聚合设备采集原始立体声 PCM。仅需「系统音频录制」授权，对系统输出播放完全透明。
- **麦克风采集**：使用 `AVAudioEngine` 原始输入节点，明确禁止启用 VoiceProcessing，并在设置页提供输入设备选择器（方便佩戴蓝牙耳机听音时使用 MacBook 内置麦克风收音）。
- **双轨软件混音**：两条独立采集流分别写入无锁环形缓冲，在工作线程重采样至统一 48kHz Stereo Float32 后按独立增益与 `tanh` 软限幅混合，一路送 `AVAssetWriter` 硬件 AAC 编码输出 M4A，一路降采样 16kHz Mono Int16 供实时转写使用。

## 影响
- 彻底消除外放变哑与系统声音被麦克风压低的问题。
- 要求最低运行系统为 macOS 14.2+（本机为 macOS 27.3，完全满足）。
