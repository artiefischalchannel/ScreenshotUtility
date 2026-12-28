import AppKit
import Testing
@testable import ScreenshotUtility

struct SelectionPickerTests {
    @MainActor private final class TestPicker: PickerInput {
        var gesture = SelectionGesture()
        var image: CGRect?
        var secondary: SelectionGesture.SecondaryClick?

        func mouseDown(at point: CGPoint) { image = gesture.mouseDown(at: point) }
        func mouseDragged(to point: CGPoint) { gesture.move(to: point) }
        func mouseUp(at point: CGPoint) { image = gesture.mouseUp(at: point) }
        func rightMouseDown(at point: CGPoint) { secondary = gesture.secondaryClick(at: point) }
        func hover(at point: CGPoint) {}
        func cancel() {}
    }

    @Test @MainActor func pageScrollPassesThroughOnlyUntilTheFirstPress() {
        let picker = TestPicker()
        var locked = false
        let press = PickerFirstPress(picker: picker) { locked = true }
        let start = CGPoint(x: -215, y: 80)
        #expect(!press.handle(.scrollWheel, at: start))
        #expect(press.handle(.otherMouseDown, at: start))
        #expect(press.handle(.otherMouseUp, at: start))
        #expect(!locked)
        #expect(picker.gesture.anchor == nil)
        #expect(press.handle(.leftMouseDown, at: start))
        #expect(locked)
        #expect(press.handle(.scrollWheel, at: start))
        #expect(press.handle(.leftMouseUp, at: start))
        #expect(picker.gesture.anchor == start)
        #expect(picker.gesture.waitingForClick)
        // The panel now receives the second corner through AppKit.
        #expect(!press.handle(.leftMouseDown, at: .zero))
        #expect(picker.image == nil)
    }

    @Test @MainActor func scrollThenDragOrSecondaryClickStillUsesTheActualPressLocation() {
        let picker = TestPicker()
        let start = CGPoint(x: 20, y: 30)
        let end = CGPoint(x: 100, y: 120)
        let press = PickerFirstPress(picker: picker) {}
        #expect(!press.handle(.scrollWheel, at: .zero))
        #expect(press.handle(.leftMouseDown, at: start))
        #expect(press.handle(.leftMouseDragged, at: end))
        #expect(press.handle(.leftMouseUp, at: end))
        #expect(picker.image == CGRect(x: 20, y: 30, width: 80, height: 90))

        let other = TestPicker()
        let secondary = PickerFirstPress(picker: other) {}
        #expect(!secondary.handle(.scrollWheel, at: start))
        #expect(secondary.handle(.rightMouseDown, at: end))
        #expect(other.secondary == .fullScreen(at: end))
    }

    @Test @MainActor func disablingTheTapRestoresPanelInputAndCancellationReleasesClicks() {
        let picker = TestPicker()
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            var locked = false
            let press = PickerFirstPress(picker: picker) { locked = true }
            #expect(!press.handle(type, at: .zero))
            #expect(locked)
            #expect(!press.handle(.leftMouseDown, at: .zero))
        }
        let cancelled = PickerFirstPress(picker: picker) {}
        cancelled.stop()
        #expect(!cancelled.handle(.rightMouseDown, at: .zero))
        #expect(picker.gesture.anchor == nil)
        #expect(picker.secondary == nil)
    }

    @Test func secondaryClickBeforeAnyCornerChoosesTheClickedDisplay() {
        var selection = SelectionGesture()
        let click = CGPoint(x: -720, y: 250)
        #expect(selection.secondaryClick(at: click) == .fullScreen(at: click))
        #expect(selection.anchor == nil)
    }

    @Test func secondaryClickFinishesTheBoxAtTheClickAndRequestsScrolling() {
        var selection = SelectionGesture()
        let anchor = CGPoint(x: 450, y: 420)
        #expect(selection.mouseDown(at: anchor) == nil)
        #expect(selection.mouseUp(at: anchor) == nil)
        selection.move(to: CGPoint(x: 220, y: 215))
        let choice = selection.secondaryClick(at: CGPoint(x: 200, y: 210))
        let expected = CGRect(x: 200, y: 210, width: 250, height: 210)
        #expect(choice == .scrolling(expected))
        #expect(selection.box == expected)
    }

    @Test func anEmptyBoxNeverBecomesAFullScreenShot() {
        var selection = SelectionGesture()
        let anchor = CGPoint(x: 30, y: 40)
        #expect(selection.mouseDown(at: anchor) == nil)
        #expect(selection.mouseUp(at: anchor) == nil)
        #expect(selection.secondaryClick(at: anchor) == nil)
        #expect(selection.secondaryClick(at: CGPoint(x: 30, y: 300)) == nil)
        #expect(selection.waitingForClick)
        #expect(selection.anchor == anchor)
        let result = selection.mouseDown(at: CGPoint(x: 130, y: 280))
        #expect(result == CGRect(x: 30, y: 40, width: 100, height: 240))
    }

    @Test func secondaryPressWhileDraggingDoesNotInterruptTheDrag() {
        var selection = SelectionGesture()
        #expect(selection.mouseDown(at: CGPoint(x: 80, y: 90)) == nil)
        selection.move(to: CGPoint(x: 300, y: 320))
        #expect(selection.secondaryClick(at: CGPoint(x: 300, y: 320)) == nil)
        let result = selection.mouseUp(at: CGPoint(x: 310, y: 330))
        #expect(result == CGRect(x: 80, y: 90, width: 230, height: 240))
    }

    @Test func scrollingBoxUsesTheFrontWindowAndClipsTheRegionToIt() throws {
        let front = ScrollTargetPicker.Candidate(id: 12, pid: 90, app: "Front", frame: CGRect(x: 100, y: 80, width: 300, height: 200))
        let back = ScrollTargetPicker.Candidate(id: 14, pid: 92, app: "Back", frame: CGRect(x: 0, y: 0, width: 600, height: 500))
        let box = ScrollTargetPicker.OutlinedBox(CGRect(x: 20, y: 30, width: 350, height: 300), candidates: [front, back])
        let target = try #require(box.target)
        #expect(target.windowID == front.id)
        #expect(target.pid == front.pid)
        #expect(target.region == CGRect(x: 100, y: 80, width: 270, height: 200))
        #expect(target.scrollPoint == CGPoint(x: 235, y: 240))
    }

    @Test func scrollingRequiresEnoughAreaInsideOneWindowAndAllowsRetry() throws {
        let window = ScrollTargetPicker.Candidate(id: 1, pid: 91, app: "Example", frame: CGRect(x: 100, y: 100, width: 500, height: 500))
        var selection = SelectionGesture()
        let start = CGPoint(x: 20, y: 20)
        #expect(selection.mouseDown(at: start) == nil)
        #expect(selection.mouseUp(at: start) == nil)
        for end in [CGPoint(x: 80, y: 80), CGPoint(x: 160, y: 230), CGPoint(x: 290, y: 155)] {
            let action = selection.secondaryClick(at: end)
            guard case .scrolling(let rect) = action else { Issue.record("Expected a scroll request"); return }
            #expect(ScrollTargetPicker.OutlinedBox(rect, candidates: [window]).target == nil)
        }
        #expect(selection.anchor == start)
        let retry = selection.secondaryClick(at: CGPoint(x: 300, y: 400))
        let box = try #require(selection.box)
        #expect(retry == .scrolling(box))
        #expect(ScrollTargetPicker.OutlinedBox(box, candidates: [window]).target?.region == CGRect(x: 100, y: 100, width: 200, height: 300))
    }

    @Test func tapThenMovePreviewsWithoutHoldingAndSecondPressCommits() {
        var selection = SelectionGesture()
        let start = CGPoint(x: 190, y: 120)
        #expect(selection.mouseDown(at: start) == nil)
        selection.move(to: CGPoint(x: 188, y: 118))
        #expect(selection.box == nil)
        #expect(selection.mouseUp(at: CGPoint(x: 188, y: 118)) == nil)
        #expect(selection.waitingForClick)
        #expect(selection.anchor == start)
        #expect(selection.box == nil)
        selection.move(to: CGPoint(x: 290, y: 200))
        #expect(selection.box == CGRect(x: 190, y: 120, width: 100, height: 80))
        selection.move(to: CGPoint(x: 120, y: 220))
        #expect(selection.box == CGRect(x: 120, y: 120, width: 70, height: 100))
        let result = selection.mouseDown(at: CGPoint(x: 110, y: 58))
        #expect(result == CGRect(x: 110, y: 58, width: 80, height: 62))
        #expect(selection.mouseUp(at: CGPoint(x: 113, y: 62)) == nil)
    }

    @Test func holdingAndDraggingStillTakesTheShotOnRelease() {
        var selection = SelectionGesture()
        #expect(selection.mouseDown(at: CGPoint(x: 180, y: 140)) == nil)
        selection.move(to: CGPoint(x: 300, y: 40))
        #expect(selection.box == CGRect(x: 180, y: 40, width: 120, height: 100))
        #expect(!selection.waitingForClick)
        let result = selection.mouseUp(at: CGPoint(x: 310, y: 44))
        #expect(result == CGRect(x: 180, y: 44, width: 130, height: 96))
    }

    @Test func emptyClicksKeepTheFirstCornerAndAllowAPreciseSmallBox() {
        var selection = SelectionGesture()
        let point = CGPoint(x: 60, y: 30)
        #expect(selection.mouseUp(at: point) == nil)
        #expect(selection.mouseDown(at: point) == nil)
        #expect(selection.mouseUp(at: point) == nil)
        #expect(selection.mouseDown(at: point) == nil)
        #expect(selection.mouseUp(at: point) == nil)
        #expect(selection.mouseDown(at: CGPoint(x: 60, y: 300)) == nil)
        #expect(selection.mouseUp(at: CGPoint(x: 60, y: 300)) == nil)
        #expect(selection.mouseDown(at: CGPoint(x: 62, y: 32)) == CGRect(x: 60, y: 30, width: 2, height: 2))
    }

    @Test func fractionalCoordinatesAndNegativeOriginsGiveWholePointCaptureBounds() {
        var selection = SelectionGesture()
        let start = CGPoint(x: -312.5, y: -120.5)
        #expect(selection.mouseDown(at: start) == nil)
        #expect(selection.mouseUp(at: start) == nil)
        let end = CGPoint(x: -410.5, y: -230.5)
        selection.move(to: end)
        #expect(selection.box == CGRect(x: -411, y: -231, width: 99, height: 111))
        let preview = selection.box
        #expect(selection.mouseDown(at: end) == preview)
    }

    @Test @MainActor func fullScreenChoosesOnlyTheDisplayUnderThePointer() {
        let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let left = CGRect(x: -1920, y: -100, width: 1920, height: 1080)
        let above = CGRect(x: 0, y: -1200, width: 1600, height: 1200)
        let frames = [main, left, above]
        #expect(CaptureOverlay.fullScreen(at: .zero, frames: frames) == main)
        #expect(CaptureOverlay.fullScreen(at: CGPoint(x: -1, y: 0), frames: frames) == left)
        #expect(CaptureOverlay.fullScreen(at: CGPoint(x: 80, y: -500), frames: frames) == above)
        #expect(CaptureOverlay.fullScreen(at: .zero, frames: []) == nil)
    }
}
