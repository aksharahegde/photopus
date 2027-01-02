import Testing
@testable import Photopus

struct ZoomTests {
    @Test func percentReads() {
        #expect(Viewport.percent(1) == "100%")
        #expect(Viewport.percent(0.2345) == "23%")
        #expect(Viewport.percent(0.042) == "4.2%")
        #expect(Viewport.percent(2.4) == "240%")
    }
}
