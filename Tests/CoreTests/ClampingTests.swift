import Testing
@testable import Core

@Suite("Clamping")
struct ClampingTests {
    @Test func valueInsideRangeIsUnchanged() {
        #expect(250.0.clamped(to: LayoutLimits.sidebarWidth) == 250)
    }

    @Test func valuesOutsideRangeAreClamped() {
        #expect(10.0.clamped(to: LayoutLimits.sidebarWidth) == LayoutLimits.sidebarWidth.lowerBound)
        #expect(9_999.0.clamped(to: LayoutLimits.sidebarWidth) == LayoutLimits.sidebarWidth.upperBound)
        #expect(0.clamped(to: LayoutLimits.liveDebounceMilliseconds) == 50)
    }
}
