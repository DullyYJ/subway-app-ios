import XCTest
@testable import Gildongmu

/// 출퇴근 장소 고르기 팝업(안드로이드 CpkCore.java s491 과 같은 값을 내야 한다).
final class CpkCoreTests: XCTestCase {
    private let keys = ["cm_from", "cm_to", "cm_efrom", "cm_eto", "cm_from_g", "cm_to_g", "cm_efrom_g", "cm_eto_g"]
    override func setUp() { clear() }
    override func tearDown() { clear() }
    private func clear() { for k in keys { UserDefaults.standard.removeObject(forKey: k) } }

    func testBeginEmptyAndFacts() {
        let c = CpkCore()
        XCTAssertFalse(c.begin("zz", gps: nil))
        XCTAssertTrue(c.begin("from", gps: (37.5, 127.0)))
        XCTAssertNil(c.sel)
        XCTAssertEqual(c.pageFacts(), "{\"pf\":{\"pop\":true,\"cpk\":{\"k\":\"from\",\"q\":\"\",\"gps\":{\"la\":37.500000,\"lo\":127.000000},\"bus\":[],\"pl\":[]}}}")
    }

    func testBeginReadsSavedPoint() {
        CmCore.setPlace("to", "우리집", (37.1, 127.2), kind: 2)
        XCTAssertEqual(CmCore.placeJson("to"), "{\"nm\":\"우리집\",\"lat\":37.1,\"lng\":127.2,\"pt\":true}")
        let c = CpkCore()
        c.begin("to", gps: nil)
        XCTAssertEqual(c.sel?.s, "m"); XCTAssertEqual(c.sel?.la, 37.1); XCTAssertEqual(c.q, "우리집")
        CmCore.setPlace("from", "정류장", (37.0, 127.0))
        XCTAssertEqual(CmCore.placeJson("from"), "{\"nm\":\"정류장\",\"lat\":37.0,\"lng\":127.0,\"bus\":true}")
    }

    func testTextFetchAndStaleCands() {
        let c = CpkCore(); c.begin("from", gps: nil)
        XCTAssertEqual(c.onText("강"), CpkCore.R.render)
        XCTAssertEqual(c.onText("강남"), CpkCore.R.render | CpkCore.R.fetch)
        XCTAssertEqual(c.fetchQ(), "강남")
        XCTAssertEqual(c.onText("강남"), CpkCore.R.none)
        var a = CpkCore.Cand(); a.n = "강남역"; a.la = 37.49; a.lo = 127.02
        var bad = CpkCore.Cand(); bad.n = "영점"; bad.la = 0; bad.lo = 0
        XCTAssertFalse(c.setCands("강", bus: [a], pl: nil))
        XCTAssertTrue(c.setCands("강남", bus: [a, bad], pl: [a]))
        XCTAssertEqual(c.bus.count, 1); XCTAssertEqual(c.pl.count, 1)
        XCTAssertEqual(c.act("cpk.go", id: nil, t: nil, field: nil), CpkCore.R.render)          // 첫 장소 후보
        XCTAssertEqual(c.sel?.s, "p"); XCTAssertEqual(c.q, "강남역")
        XCTAssertEqual(c.act("cpk.save", id: nil, t: nil, field: nil), CpkCore.R.saved)
        XCTAssertEqual(CmCore.placeGeo("from")?.2, 2)
    }

    func testSubwayAndMapNaming() {
        let c = CpkCore(); c.begin("from", gps: nil)
        XCTAssertEqual(c.act("cpk.u", id: "서울역", t: "37.554678|126.970606|", field: nil), CpkCore.R.render)
        XCTAssertEqual(c.sel?.s, "u")
        XCTAssertEqual(c.act("cpk.map", id: nil, t: "37.1|127.1|", field: nil), CpkCore.R.render)          // 친 글(서울역)이 있으면 이름을 지킨다
        XCTAssertEqual(c.sel?.nm, "서울역"); XCTAssertFalse(c.nameAuto)
        _ = c.act("cpk.clear", id: nil, t: nil, field: nil)
        XCTAssertEqual(c.act("cpk.map", id: nil, t: "37.2|127.2|", field: nil), CpkCore.R.render | CpkCore.R.name)
        XCTAssertEqual(c.q, CpkCore.mapName)
        XCTAssertFalse(c.nameFor(37.3, 127.2, dong: "역삼1동"))
        XCTAssertTrue(c.nameFor(37.2, 127.2, dong: "역삼1동"))
        XCTAssertEqual(c.q, "역삼1동 부근")
        XCTAssertEqual(c.act("cpk.save", id: nil, t: nil, field: nil), CpkCore.R.saved)
        XCTAssertEqual(CmCore.place("from"), "역삼1동 부근")
        XCTAssertEqual(CmCore.placeGeo("from")?.2, 2)
        XCTAssertEqual(c.act("cpk.map", id: nil, t: "abc", field: nil), CpkCore.R.none)
        XCTAssertNil(CpkCore.xy("0|0|"))
    }

    func testTypedNameOverridesSubway() {
        let c = CpkCore(); c.begin("eTo", gps: nil)
        _ = c.act("cpk.u", id: "시청", t: nil, field: nil)
        XCTAssertEqual(c.act("cpk.save", id: nil, t: nil, field: "회사"), CpkCore.R.saved)          // 고른 뒤 다른 이름을 쳤다 — 이름만(엔진이 찾는다)
        XCTAssertEqual(CmCore.place("eTo"), "회사"); XCTAssertNil(CmCore.placeGeo("eTo"))
        XCTAssertEqual(SettingsModel.parseDong("{\"documents\":[{\"region_type\":\"B\",\"region_3depth_name\":\"역삼동\"},{\"region_type\":\"H\",\"region_3depth_name\":\"역삼1동\"}]}".data(using: .utf8)), "역삼1동")
    }
}
