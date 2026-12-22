import NotchPanelBackend
import Testing

@Suite("BackendPlaceholderTests")
struct BackendPlaceholderTests {
    @Test("占位模块版本非空")
    func placeholderVersionExists() {
        #expect(!NotchPanelBackendModule.version.isEmpty)
    }
}
