import Testing
@testable import ScreenshotUtility

@Suite struct CaptureResultTests {
    @Test func missingOutputIsNotSilentlyTreatedAsEscape() {
        #expect(CaptureResult.from(exitStatus: 0, outputExists: false) == .failed(0))
        #expect(CaptureResult.from(exitStatus: 1, outputExists: false) == .failed(1))
    }

    @Test func onlySuccessfulOutputIsCopiedAndOtherFailuresStayVisible() {
        #expect(CaptureResult.from(exitStatus: 0, outputExists: true) == .saved)
        #expect(CaptureResult.from(exitStatus: 2, outputExists: false) == .failed(2))
        #expect(CaptureResult.from(exitStatus: 2, outputExists: true) == .failed(2))
    }
}
