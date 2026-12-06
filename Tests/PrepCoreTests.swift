import XCTest
@testable import Gildongmu

/// 출퇴근 준비 구역 판정(안드로이드 PrepCore.java s490 · test/java/PrepJvmTest.java 와 같은 값을 내야 한다).
final class PrepCoreTests: XCTestCase {
    private let keys = ["cm_from", "cm_to", "cm_efrom", "cm_eto", "cm_rad", "prep_state"]
    override func setUp() { clear() }
    override func tearDown() { clear() }
    private func clear() { for k in keys { UserDefaults.standard.removeObject(forKey: k) } }

    let LA = 37.5704, LO = 126.9768
    let T0: Int64 = 1_800_000_000_000, M: Int64 = 60000
    func north(_ lat: Double, _ dm: Double) -> Double { lat + dm / 111194.92664455873 }

    func testHavAndEnter() {
        XCTAssertLessThan(abs(PrepCore.hav(LA, LO, north(LA, 1000), LO) - 1000), 0.5)
        XCTAssertLessThan(PrepCore.hav(LA, LO, LA, LO), 1e-6)
        var s = PrepCore.arm("morn", "광화문", LA, LO, 200, T0)
        XCTAssertEqual(s.exp - s.t0, 90 * M)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 201), LO, 10, T0 + M), PrepCore.R.wait)
        XCTAssertEqual(s.mode, PrepCore.modeEnter)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 201), LO, 10, T0 + 2 * M), PrepCore.R.wait)
        XCTAssertEqual(s.hits, 0)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 199), LO, 10, T0 + 3 * M), PrepCore.R.wait)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 199), LO, 10, T0 + 4 * M), PrepCore.R.fire)
    }

    func testAccuracyAndStreak() {
        var s = PrepCore.arm("morn", "광화문", LA, LO, 200, T0)
        _ = PrepCore.onFix(&s, north(LA, 800), LO, 20, T0 + M)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 50), LO, 20, T0 + 2 * M), PrepCore.R.wait)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 50), LO, 101, T0 + 3 * M), PrepCore.R.skip)
        XCTAssertEqual(s.hits, 1)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 50), LO, 100, T0 + 4 * M), PrepCore.R.fire)
        s = PrepCore.arm("morn", "광화문", LA, LO, 200, T0)
        _ = PrepCore.onFix(&s, north(LA, 800), LO, 20, T0 + M)
        _ = PrepCore.onFix(&s, north(LA, 50), LO, 20, T0 + 2 * M)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 400), LO, 20, T0 + 3 * M), PrepCore.R.wait)
        XCTAssertEqual(s.hits, 0)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 50), LO, 20, T0 + 4 * M), PrepCore.R.wait)
    }

    func testExitAndExpire() {
        var s = PrepCore.arm("eve", "회사", LA, LO, 200, T0)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 200), LO, 10, T0 + M), PrepCore.R.wait)
        XCTAssertEqual(s.mode, PrepCore.modeExit)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 200), LO, 10, T0 + 2 * M), PrepCore.R.wait)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 201), LO, 10, T0 + 3 * M), PrepCore.R.wait)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 260), LO, 10, T0 + 4 * M), PrepCore.R.fire)
        XCTAssertEqual(PrepCore.waitText(s), "회사에서 출발하면 경로를 알려드려요")
        XCTAssertEqual(PrepCore.title(s), "퇴근 준비 중")
        s = PrepCore.arm("morn", "광화문", LA, LO, 200, T0)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 900), LO, 10, T0 + 90 * M - 1000), PrepCore.R.wait)
        XCTAssertEqual(PrepCore.onFix(&s, north(LA, 50), LO, 10, T0 + 90 * M), PrepCore.R.expire)
        XCTAssertTrue(PrepCore.expired(s, T0 + 90 * M)); XCTAssertFalse(PrepCore.expired(s, T0 + 90 * M - 1))
    }

    func testIntervalsAndText() {
        XCTAssertEqual(PrepCore.nextIntervalMs(-1), 15000)
        XCTAssertEqual(PrepCore.nextIntervalMs(2001), 60000)
        XCTAssertEqual(PrepCore.nextIntervalMs(2000), 15000)
        XCTAssertEqual(PrepCore.nextIntervalMs(501), 15000)
        XCTAssertEqual(PrepCore.nextIntervalMs(500), 10000)
        XCTAssertTrue(PrepCore.highAcc(500) && PrepCore.highAcc(0) && !PrepCore.highAcc(501) && !PrepCore.highAcc(-1))
        XCTAssertEqual(PrepCore.waitText("서울역", 543), "서울역까지 540m · 가까워지면 경로를 알려드려요")
        XCTAssertEqual(PrepCore.waitText("서울역", 1234), "서울역까지 1.2km · 가까워지면 경로를 알려드려요")
        XCTAssertEqual(PrepCore.waitText("서울역", 3), "서울역까지 10m · 가까워지면 경로를 알려드려요")
        XCTAssertEqual(PrepCore.waitText("", 300), "출발지까지 300m · 가까워지면 경로를 알려드려요")
        let s = PrepCore.arm("morn", "광화문", LA, LO, 200, T0)
        XCTAssertEqual(PrepCore.waitText(s), "위치를 확인하고 있어요 · 광화문 기준으로 경로를 알려드려요")
        XCTAssertEqual(PrepCore.title(s), "출근 준비 중")
    }

    func testSaveLoad() {
        var s = PrepCore.arm("eve", "강남 \"본사\"", LA, LO, 300, T0)
        _ = PrepCore.onFix(&s, north(LA, 900), LO, 10, T0 + M)
        _ = PrepCore.onFix(&s, north(LA, 100), LO, 10, T0 + 2 * M)
        guard var r = PrepCore.load(PrepCore.save(s)) else { return XCTFail("복원 안 됨") }
        XCTAssertEqual(r.kind, "eve"); XCTAssertEqual(r.name, "강남 \"본사\""); XCTAssertEqual(r.rad, 300)
        XCTAssertEqual(r.mode, PrepCore.modeEnter); XCTAssertEqual(r.hits, 1); XCTAssertEqual(r.exp, T0 + 90 * M)
        XCTAssertLessThan(abs(r.lat - LA), 1e-9); XCTAssertLessThan(abs(r.lng - LO), 1e-9)
        XCTAssertEqual(PrepCore.onFix(&r, north(LA, 100), LO, 10, T0 + 3 * M), PrepCore.R.fire)
        XCTAssertNil(PrepCore.load("{\"k\":\"morn\"}")); XCTAssertNil(PrepCore.load(""))
    }

    func testRadAndPlaces() {
        let ud = UserDefaults.standard
        XCTAssertEqual(CmCore.rad(), 200)
        ud.set("300", forKey: "cm_rad"); XCTAssertEqual(CmCore.rad(), 300)
        ud.set("50", forKey: "cm_rad"); XCTAssertEqual(CmCore.rad(), 200)
        ud.set("x", forKey: "cm_rad"); XCTAssertEqual(CmCore.rad(), 200)
        XCTAssertEqual(PrepCore.arm("morn", "", LA, LO, 0, T0).rad, 200)
        XCTAssertEqual(PrepCore.originName("morn"), "")
        ud.set("검단", forKey: "cm_from"); ud.set("광화문", forKey: "cm_to")
        XCTAssertEqual(PrepCore.originName("morn"), "검단"); XCTAssertEqual(PrepCore.destName("morn"), "광화문")
        XCTAssertEqual(PrepCore.originName("eve"), "광화문"); XCTAssertEqual(PrepCore.destName("eve"), "검단")
        ud.set("헬스장", forKey: "cm_eto")
        XCTAssertEqual(PrepCore.originName("eve"), "광화문"); XCTAssertEqual(PrepCore.destName("eve"), "헬스장")
        ud.set("을지로", forKey: "cm_efrom")
        XCTAssertEqual(PrepCore.originName("eve"), "을지로"); XCTAssertEqual(PrepCore.originKey("eve"), "eFrom")
        ud.set("", forKey: "cm_from")
        XCTAssertEqual(PrepCore.originName("morn"), "")
    }
}
