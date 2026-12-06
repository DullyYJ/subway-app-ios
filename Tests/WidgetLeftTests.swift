import XCTest
@testable import Gildongmu

/// 위젯 남은 시간 글(안드로이드 WidgetLeft.java · WidgetGeo.setSub s485/s486/s494 · test/java/WidgetLeftJvmTest.java 와 같은 값).
final class WidgetLeftTests: XCTestCase {
    let M: Int64 = 60000
    var H: Int64 { 60 * M }
    func ev(_ k: String, _ at: Int64, _ n: String = "") -> WidgetLeft.Ev { WidgetLeft.Ev(kind: k, at: at, name: n) }
    func line(_ now: Int64, _ l: [WidgetLeft.Ev]) -> String { WidgetLeft.next(now, l)?.line ?? "null" }

    func testNext() {
        let l = [ev("morn", 10 * H + 7 * H + 30 * M), ev("eve", 10 * H + 18 * H + 30 * M), ev("morn", 34 * H + 7 * H + 30 * M)]
        XCTAssertEqual(line(10 * H, l), "출근까지 07시간30분")
        XCTAssertEqual(line(10 * H + 7 * H + 30 * M, l), "퇴근까지 11시간00분")
        XCTAssertEqual(line(10 * H + 17 * H + 59 * M + 30000, l), "퇴근까지 00시간31분")
        XCTAssertEqual(line(10 * H + 18 * H + 30 * M, l), "출근까지 13시간00분")
        XCTAssertEqual(line(100 * H, l), "null")
        XCTAssertEqual(line(1, []), "null")
        XCTAssertEqual(line(10 * H, [ev("eve", 40 * H), ev("morn", 20 * H), ev("eve", 30 * H)]), "출근까지 10시간00분")
        XCTAssertEqual(line(0, [ev("morn", 100 * H + 5 * M)]), "출근까지 100시간05분")
        XCTAssertEqual(WidgetLeft.next(10 * H, l)?.lines, "출근까지\n07시간30분")
    }

    func testMyItems() {
        let c = [ev("morn", 7 * H + 30 * M), ev("c", 12 * H, "점심"), ev("eve", 18 * H + 30 * M), ev("c", 15 * H + 30 * M, "")]
        XCTAssertEqual(line(6 * H, c), "출근까지 01시간30분")
        XCTAssertEqual(line(8 * H, c), "점심까지 04시간00분")
        XCTAssertEqual(line(13 * H, c), "일정까지 02시간30분")
        XCTAssertEqual(line(15 * H + 30 * M, c), "퇴근까지 03시간00분")
        XCTAssertEqual(WidgetLeft.next(8 * H, c)?.lines, "점심까지\n04시간00분")
        XCTAssertEqual(WidgetLeft.next(8 * H, c)?.toEve, false); XCTAssertEqual(WidgetLeft.next(16 * H, c)?.toEve, true)
    }

    func testBodyParseSig() {
        XCTAssertEqual(WidgetLeft.reqBody(nowMs: 5, morn: "07:30", eve: "18:30", days: [1, 2, 9], wl: "[]"),
                       "{\"op\":\"wscene\",\"nowMs\":5,\"on\":false,\"mOn\":true,\"eOn\":true,\"morn\":\"07:30\",\"eve\":\"18:30\",\"days\":[1,2],\"left\":true}")
        XCTAssertTrue(WidgetLeft.reqBody(nowMs: 5, morn: "07:30", eve: "18:30", days: [], wl: "[{\"n\":\"a\",\"t\":\"12:00\",\"d\":[]}]").hasSuffix(",\"wl\":[{\"n\":\"a\",\"t\":\"12:00\",\"d\":[]}]}"))
        XCTAssertEqual(WidgetLeft.sig(morn: "07:30", eve: "18:30", days: [1, 5], wl: nil), "L|07:30|18:30|0100010")
        let d = Data("{\"ok\":true,\"lt\":[{\"k\":\"morn\",\"at\":100},{\"k\":\"c\",\"at\":200,\"nm\":\" \"},{\"k\":\"x\",\"at\":300},{\"k\":\"eve\",\"at\":0}]}".utf8)
        let l = WidgetLeft.parse(d)
        XCTAssertEqual(l, [ev("morn", 100), ev("c", 200, "일정")])
        XCTAssertEqual(WidgetLeft.parse(WidgetLeft.toJson(l!)!), l)
        XCTAssertNil(WidgetLeft.parse(Data("{\"ok\":false}".utf8)))
    }

    func testGeoSub() {
        let hs: [(Double, Double)] = [(250, 110), (180, 70), (110, 40), (320, 150), (180, 40), (250, 60)]
        let vs: [(Double, Double)] = [(110, 110), (110, 250), (70, 160), (150, 300), (180, 200), (110, 180)]
        for v in [false, true] {
            for z in (v ? vs : hs) {
                let base = GwGeo.of(vertical: v, W: z.0, H: z.1), g = GwGeo.of(vertical: v, W: z.0, H: z.1)
                g.setSub(true, lines: v ? 2 : 1)
                XCTAssertGreaterThanOrEqual(g.subT, g.clkB - 0.01)
                XCTAssertLessThanOrEqual(g.subT + g.subH, g.H + 0.01)
                XCTAssertLessThanOrEqual(g.ground, g.subT + 0.01)
                XCTAssertLessThanOrEqual(g.textDp, base.textDp + 0.001)
                g.setSub(false, lines: 1)
                XCTAssertEqual(g.clkT, base.clkT); XCTAssertEqual(g.textDp, base.textDp); XCTAssertEqual(g.stageY, base.stageY); XCTAssertEqual(g.ground, base.ground); XCTAssertEqual(g.subH, 0)
                g.setSub(true, lines: v ? 2 : 1); g.setCommute(true)
                XCTAssertEqual(g.subH, 0); XCTAssertEqual(g.subT, 0)
            }
        }
        let v1 = GwGeo.of(vertical: true, W: 300, H: 300); v1.setSub(true, lines: 2)
        XCTAssertEqual(v1.subLines, 1); XCTAssertEqual(v1.subTs, 26)
        let v2 = GwGeo.of(vertical: true, W: 160, H: 300); v2.setSub(true, lines: 2)
        XCTAssertTrue(v2.subLines == 1 && v2.subTs * v2.subEm1 <= v2.W - 8 + 0.01 && v2.subTs > 13)
        let v3 = GwGeo.of(vertical: true, W: 70, H: 160); v3.setSub(true, lines: 2)
        XCTAssertEqual(v3.subLines, 2)
        v2.setSubEm(12, 6)
        XCTAssertLessThanOrEqual(v2.subTs * 12, v2.W - 8 + 0.01)
        XCTAssertLessThan(abs(v1.subT - v1.ground - 6), 0.01)
        let h1 = GwGeo.of(vertical: false, W: 250, H: 110); h1.setSub(true, lines: 1)
        XCTAssertTrue(h1.subLines == 1 && h1.subTs > 13)
        let off = GwGeo.of(vertical: false, W: 250, H: 110)
        XCTAssertFalse(off.sub); XCTAssertEqual(off.subH, 0)
    }
}
