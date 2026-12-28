import Foundation
import Testing
@testable import ScreenshotUtility

struct ScrollCaptureHUDTests {
    private let size = CGSize(width: 262, height: 36)
    private let screen = CGRect(x: 0, y: 50, width: 1280, height: 720)

    @Test func centersStatusOutsideTheSelectedRegion() {
        let area = CGRect(x: 230, y: 140, width: 320, height: 330)
        let frame = ScrollCaptureHUD.statusFrame(size: size, area: area, visibleFrame: screen)
        #expect(frame.midX == area.midX)
        #expect(frame.minY > area.maxY)
        #expect(screen.contains(frame))
    }

    @Test func movesBelowWhenThereIsNoRoomAboveAndRespectsDisplayEdges() {
        let left = CGRect(x: -1440, y: -220, width: 1440, height: 880)
        for x in [left.minX, left.maxX - 140] {
            let area = CGRect(x: x, y: left.maxY - 190, width: 140, height: 190)
            let frame = ScrollCaptureHUD.statusFrame(size: size, area: area, visibleFrame: left)
            #expect(frame.maxY < area.minY)
            #expect(left.contains(frame))
        }
    }

    @Test func fullHeightSelectionsUseAvailableSideSpace() {
        for x in [screen.minX, screen.maxX - 600] {
            let area = CGRect(x: x, y: screen.minY, width: 600, height: screen.height)
            let frame = ScrollCaptureHUD.statusFrame(size: size, area: area, visibleFrame: screen)
            #expect(!frame.intersects(area))
            #expect(screen.contains(frame))
        }
    }

    @Test func fullDisplaySelectionKeepsStatusVisibleAndClearOfTheOutline() {
        let frame = ScrollCaptureHUD.statusFrame(size: size, area: screen, visibleFrame: screen)
        #expect(screen.insetBy(dx: 2, dy: 2).contains(frame))
        #expect(frame.midX == screen.midX)
        #expect(frame.minY > screen.midY)
    }
}
