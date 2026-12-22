# Task B3：双音源防降音录音引擎与 M4A 编码管线（Audio）

## 目标
在 `NotchPanelBackend/Audio/` 实现纯原生 macOS 14.2+ 录音引擎，支持「仅麦克风」「系统声音」「双音源」三种模式、暂停/继续、实时 16kHz PCM 分流给转写，以及停止后立刻支持连续下一条录音；严守防降音红线：电脑外放/耳机声音绝不变哑，麦克风绝不压低电脑系统声音录制音量。

## 严格范围与文件边界
- **只允许创建/修改以下文件**：
  - `Sources/NotchPanelBackend/Audio/LockFreeAudioRingBuffer.swift`（如需要可独立拆分，保持每个文件 ≤ 420 行）
  - `Sources/NotchPanelBackend/Audio/CoreAudioSystemTapCapture.swift`
  - `Sources/NotchPanelBackend/Audio/AVEngineMicCapture.swift`
  - `Sources/NotchPanelBackend/Audio/DualTrackAudioMixer.swift`
  - `Sources/NotchPanelBackend/Audio/M4AAssetRecorder.swift`
  - `Sources/NotchPanelBackend/Audio/AudioRecordingService.swift`
  - `Tests/NotchPanelBackendTests/AudioMixerTests.swift`
- **绝对禁止修改**：`Sources/NotchPanelUI/`、`Sources/NotchPanelCore/`、`Sources/NotchPanelApp/`、`Package.swift`、`scripts/`、`docs/`、`Sources/NotchPanelBackend/Storage/`、`Sources/NotchPanelBackend/SystemInput/`。
- **单文件行数上限**：每个 `.swift` 文件严格不超过 420 行（门禁 450 行硬拦截）。
- **静态门禁红线**：**严禁出现 `setVoiceProcessingEnabled(true)`**，严禁 `import WebKit`。

## 必须实现的协议与技术红线（先只读核对 `Sources/NotchPanelCore/Protocols/ServiceProtocols.swift` 与 `Models/RecordingModels.swift`）

### 1. `LockFreeAudioRingBuffer.swift` & `DualTrackAudioMixer.swift`
- **无锁单生产者单消费者环形缓冲（SPSC）**：预分配定长 `Float` 缓冲区与原子读写游标（`OSAtomic` / `Synchronization` / `stdatomic` 风格无锁操作），供 CoreAudio 实时回调线程写入，**实时回调内严禁堆分配、加锁或同步切主线程**。
- **双轨独立软件混音器（`DualTrackAudioMixer`）**：
  - 将麦克风轨与系统声音轨各自独立从源采样率/声道数线性重采样到统一的 **48kHz Stereo Float32**。
  - **防降音混音原则**：双音源模式下两轨保持独立单位增益相加，严禁任何把系统声压低的 ducking/AGC 逻辑；仅在合成后经过柔和 `tanh` 软限幅（例如在 `|x| > 0.85` 区域平滑限幅至 `[-1.0, 1.0]`），避免两轨同时响亮时削波失真或 NaN。
  - 同时输出：
    1. 48kHz Stereo Float32 帧给 `M4AAssetRecorder`；
    2. 降采样 16kHz Mono Int16 Little-Endian PCM `Data` 给实时转写流；
    3. 每轨峰值/RMS 归一化电平 `(mic, system, mixed)`。

### 2. `CoreAudioSystemTapCapture.swift`
- 基于 macOS 14.2+ `CoreAudio` `AudioHardwareCreateProcessTap`：
  - 通过 `kAudioHardwarePropertyTranslatePIDToProcessObject` 查找本进程 `AudioObjectID`，创建 `CATapDescription(stereoGlobalTapButExcludeProcesses:)`（排除本进程自身声音）。
  - 创建私有聚合设备（`kAudioAggregateDeviceIsPrivateKey = true`、`kAudioAggregateDeviceTapListKey` 启用 `kAudioSubTapDriftCompensationKey = true`），挂 `AudioDeviceCreateIOProcID` 采集立体声 Float32 PCM 写入 SPSC 环缓冲。
  - **绝不更改系统默认输出设备或调整输出音量**；停止时完整销毁 IOProc、聚合设备与 Process Tap 防止泄漏。

### 3. `AVEngineMicCapture.swift`
- 提供 `availableInputDevices() -> [AudioInputDevice]`：通过 CoreAudio 枚举全部输入设备，读取 `uid`、`name`、`isBuiltIn`（`kAudioDeviceTransportTypeBuiltIn`）及默认输入设备标记。
- 使用 `AVAudioEngine` 原始输入流（可按 `inputDeviceUID` 绑定底层 CoreAudio 输入设备），**严禁启用 VoiceProcessing / 自动闪避**，回调将 PCM 写入麦克风 SPSC 环缓冲。

### 4. `M4AAssetRecorder.swift`
- 使用 `AVAssetWriter`（`.m4a` + `kAudioFormatMPEG4AAC`，48kHz 立体声，128kbps）在后台串行队列写入 `CMSampleBuffer` / `AVAudioPCMBuffer`。
- **支持暂停/继续连续时间戳**：暂停期间停止追加样本，恢复后从上一帧结束 PTS 无缝续接，确保产出的 M4A 播放无静音断层或时间戳跳跃。
- 每次会话写入独立文件路径 `<baseDir>/recordings/rec-<yyyyMMdd-HHmmss>-<shortUUID>.m4a`，确保连续录音互不覆盖。

### 5. `AudioRecordingService.swift`
- `public final class LiveAudioRecordingService: AudioRecordingServiceProtocol, @unchecked Sendable`（注入 `baseDir: URL`）。
- 完整实现：`availableInputDevices()`、`startRecording(mode:inputDeviceUID:enablePCMStream:)`、`pauseRecording()`、`resumeRecording()`、`stopRecording()`、`pcmStream(for:)`、`stateStream`。
- **连续录音不阻塞**：`stopRecording()` 立刻解耦当前采集会话并重置状态，允许下一条 `startRecording()` 立即启动，封包收尾独立完成并返回 `CompletedRecordingFile`。

## 测试与执行约束
- **不要加载流程型技能，直接编码并测试。**
- **必须使用 Swift 6 原生 `import Testing`（`@Suite("AudioMixerTests")` / `@Test` / `#expect`），严禁 `import XCTest`。**
- `AudioMixerTests` 严禁请求真实麦克风或系统音频权限，完全基于合成波形与临时目录测试：
  1. SPSC 环缓冲读写、回绕与满缓冲不崩溃；
  2. **防降音核心验证**：向系统轨输入 440Hz 正弦波（幅值 0.45），向麦克风轨同时输入 880Hz 正弦波（幅值 0.45），验证双轨混音后两路信号能量均完整保留、系统轨未被压低；
  3. 双轨满幅值（0.9 + 0.9）叠加经软限幅后严格落在 `[-1.0, 1.0]` 且无 NaN/Inf；
  4. 44.1kHz 单声道重采样至 48kHz 立体声及 16kHz 单声道 Int16 PCM 输出校验；
  5. 真实 `M4AAssetRecorder` 在临时目录写入有效 `.m4a`（校验文件非空、含音频轨、暂停恢复后时长连续），以及连续两次录音生成两个独立有效 `.m4a` 文件。
- **唯一允许运行的测试命令**：
  `CLANG_MODULE_CACHE_PATH=$PWD/.build/clang-cache swift test --disable-sandbox --filter AudioMixerTests`
