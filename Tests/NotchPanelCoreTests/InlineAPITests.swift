import Foundation
import Testing
import NotchPanelCore
@testable import NotchPanelUI

@MainActor
@Suite("InlineAPITests")
struct InlineAPITests {
    @Test("转写菜单仅一个千问入口，切换不复用未保存密钥，返回原区域仍可使用旧密钥")
    func menu() {
        var draft = ASRConfigurationDraft(.init(region: .international, workspaceID: "first"))
        #expect(draft.options.map(\.value) == [.builtin(.qwen), .builtin(.doubao), .add])
        draft.keyInput = UUID().uuidString
        draft.choice = .builtin(.doubao)
        #expect(draft.keyInput.isEmpty && !draft.hasSavedKey([.asrAPIKey]))
        draft.keyInput = UUID().uuidString
        draft.choice = .builtin(.qwen)
        #expect(draft.keyInput.isEmpty && draft.hasSavedKey([.asrAPIKey]))
        #expect(draft.region == .international && draft.config.workspaceID == "first")
        draft.region = .chinaMainland
        #expect(draft.config.workspaceID.isEmpty && !draft.hasSavedKey([.asrAPIKey]))
    }

    @Test("豆包旧配置默认不区分说话人，开关可单独保存并复用原密钥")
    func speakerSwitch() async throws {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let old = try JSONDecoder().decode(ASRConfig.self, from: Data(#"{"provider":"doubao","doubaoSmoothing":false}"#.utf8))
        #expect(!old.doubaoSpeakerDiarization)
        #expect(await store.saveAPIConfiguration(asr: old, asrKeyInput: UUID().uuidString,
                                                 naming: store.settings.naming, namingKeyInput: ""))
        for enabled in [true, false] {
            var draft = ASRConfigurationDraft(store.settings.asr)
            draft.config.doubaoSpeakerDiarization = enabled
            #expect(draft.hasChanges && draft.keyInput.isEmpty)
            #expect(draft.validationError(accounts: store.configuredASRAccounts) == nil)
            #expect(await store.saveAPIConfiguration(asr: draft.normalized, asrKeyInput: "",
                                                     naming: store.settings.naming, namingKeyInput: ""))
            let saved = await store.services.settingsStore.load()
            #expect(saved.asr.doubaoSpeakerDiarization == enabled)
            #expect(!saved.asr.doubaoSmoothing && store.hasASRKey)
            #expect(saved.asr == store.settings.asr)
        }
    }

    @Test("新增服务可以取消、验证、保存，修改地址清空密钥")
    func add() {
        var draft = ASRConfigurationDraft(.init())
        draft.choice = .add
        #expect(draft.validationError(accounts: []) != nil)
        draft.profile.name = "公司转写"
        draft.profile.endpoint = "wss://example.com/v1"
        draft.profile.model = "sample"
        draft.keyInput = UUID().uuidString
        #expect(draft.validationError(accounts: []) == nil)
        let saved = draft.normalized
        draft.choice = .builtin(.doubao)
        #expect(draft.config.profiles.isEmpty && draft.keyInput.isEmpty)
        var edited = ASRConfigurationDraft(saved)
        #expect(edited.options.count == 4)
        #expect(edited.hasSavedKey([saved.keyAccount]))
        edited.keyInput = UUID().uuidString
        edited.profile.endpoint += "/v2"
        #expect(edited.keyInput.isEmpty && !edited.hasSavedKey([saved.keyAccount]))
        #expect(edited.validationError(accounts: [saved.keyAccount]) != nil)
    }

    @Test("录音、暂停、转写收尾时禁止切换。空密钥不能误用千问")
    func protectActiveSession() async {
        let store = AppStore(services: MockServiceContainer.makeDefault())
        defer { store.shutdown() }
        let doubao = ASRConfig(provider: .doubao)
        let token = UUID().uuidString
        func save(_ key: String) async -> Bool {
            await store.saveAPIConfiguration(asr: doubao, asrKeyInput: key, naming: store.settings.naming, namingKeyInput: "")
        }
        store.configuredASRAccounts.insert(.asrAPIKey)
        #expect(await !save(""))
        store.isRecording = true
        #expect(await !save(token))
        store.isRecordingPaused = true
        #expect(await !save(token))
        store.isRecording = false
        store.isRecordingPaused = false
        let id = UUID()
        store.activeASRTasks[id] = Task {}
        #expect(await !save(token))
        #expect(store.settings.asr.provider == .qwen)
        store.activeASRTasks[id] = nil
        #expect(await save(token))
        #expect(store.settings.asr.provider == .doubao && store.hasASRKey)
        #expect(await store.services.settingsStore.hasSecret(for: .doubaoASRAPIKey))
    }
}
