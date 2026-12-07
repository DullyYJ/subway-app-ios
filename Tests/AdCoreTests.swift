import XCTest
@testable import Gildongmu

/// 시작 화면 직접 광고(안드로이드 s501 AdJvmTest 와 같은 값).
final class AdCoreTests: XCTestCase {
    let NOW: Int64 = 1_796_612_400_000          // 2026-12-07 12:00 KST
    let D: Int64 = 86_400_000

    private func ads() -> [AdCore.Ad] {
        let js = "{\"v\":1,\"ads\":[" +
            "{\"id\":\"a\",\"img\":\"https://c.example/a.jpg\",\"link\":\"https://g.example/x\",\"from\":\(NOW - D),\"to\":\(NOW + D),\"cap\":2,\"bg\":\"#FFE100\",\"w\":1}," +
            "{\"id\":\"b\",\"img\":\"https://c.example/b.jpg\",\"link\":\"\",\"from\":\(NOW - D),\"to\":\(NOW + D),\"cap\":0,\"bg\":\"#FFFFFF\",\"w\":3}," +
            "{\"id\":\"later\",\"img\":\"https://c.example/l.jpg\",\"link\":\"\",\"from\":\(NOW + D),\"to\":\(NOW + 3 * D)}," +
            "{\"id\":\"bad\",\"img\":\"http://c.example/l.jpg\",\"from\":0,\"to\":\(NOW + D)}," +
            "{\"id\":\"evil\",\"img\":\"https://c.example/e.jpg\",\"link\":\"itms-apps://x\",\"from\":0,\"to\":\(NOW + D)}]}"
        return AdCore.parse(js)
    }

    func testParse() {
        let a = ads()
        XCTAssertEqual(a.count, 3)                                                   // http 그림 · 다른 앱 여는 링크는 버림
        XCTAssertEqual(a[0].bg, 0xFFFFE100); XCTAssertEqual(a[0].cap, 2); XCTAssertEqual(a[1].w, 3); XCTAssertEqual(a[2].cap, 3)
        XCTAssertTrue(AdCore.parse("").isEmpty); XCTAssertTrue(AdCore.parse("{\"v\":1,\"ads\":[]}").isEmpty); XCTAssertTrue(AdCore.parse("garbage{").isEmpty)
    }

    func testPickRules() {
        let a = ads()
        let all = Set(a.map { AdCore.file($0) })
        XCTAssertNil(AdCore.pick(a, now: NOW, have: [], saved: "", rot: 0))          // 그림을 아직 못 받았으면 고르지 않는다
        XCTAssertEqual(AdCore.pick(a, now: NOW + 2 * D, have: all, saved: "", rot: 0)?.id, "later")
        XCTAssertNil(AdCore.pick(a, now: NOW + 5 * D, have: all, saved: "", rot: 0))
        var na = 0, nb = 0
        for r in 0..<8 { let id = AdCore.pick(a, now: NOW, have: all, saved: "", rot: Int64(r))?.id; if id == "a" { na += 1 } else if id == "b" { nb += 1 } }
        XCTAssertEqual(na, 2); XCTAssertEqual(nb, 6)                                  // 비중대로(a 1 : b 3)

        let day = AdCore.day(NOW)
        var s = AdCore.bump("", day, "a"); s = AdCore.bump(s, day, "a")
        XCTAssertEqual(AdCore.counts(s, day)["a"], 2)
        for r in 0..<8 { XCTAssertNotEqual(AdCore.pick(a, now: NOW, have: all, saved: s, rot: Int64(r))?.id, "a") }          // 하루 2번 다 봤다
        XCTAssertTrue(AdCore.counts(s, day + 1).isEmpty)
        XCTAssertNotNil(AdCore.pick(a, now: NOW + D / 2, have: all, saved: s, rot: 0))
        var sb = s; for _ in 0..<50 { sb = AdCore.bump(sb, day, "b") }
        XCTAssertEqual(AdCore.pick(a, now: NOW, have: all, saved: sb, rot: 1)?.id, "b")          // cap 0 = 제한 없음
    }

    func testDayFileKeepHttps() {
        XCTAssertEqual(AdCore.day(1_796_569_200_000), AdCore.day(1_796_569_200_000 + D - 1))
        XCTAssertEqual(AdCore.day(1_796_569_200_000 - 1), AdCore.day(1_796_569_200_000) - 1)          // 날짜 경계 = 한국 자정
        var a = ads()
        XCTAssertNotEqual(AdCore.file(a[0]), AdCore.file(a[1]))
        let f0 = AdCore.file(a[0]); a[0].img = "https://c.example/a2.jpg"
        XCTAssertNotEqual(AdCore.file(a[0]), f0)                                       // 그림 주소가 바뀌면 새 파일
        XCTAssertEqual(AdCore.keep(a, now: NOW + 2 * D).count, 1)
        XCTAssertEqual(AdCore.javaHash("https://c.example/a.jpg"), -1_469_523_211)          // 자바 String.hashCode 와 같은 값(안드로이드와 같은 파일 이름 규칙)
        XCTAssertTrue(AdCore.https("https://a.b/c?d=1")); XCTAssertFalse(AdCore.https("http://a.b")); XCTAssertFalse(AdCore.https("market://details?id=x")); XCTAssertFalse(AdCore.https("https://a b"))
    }

    func testSizeGuard() {
        XCTAssertTrue(AdCore.sizeOk(1080, 480)); XCTAssertTrue(AdCore.sizeOk(6000, 2700)); XCTAssertTrue(AdCore.sizeOk(1080, 2000))
        XCTAssertFalse(AdCore.sizeOk(20000, 9000)); XCTAssertFalse(AdCore.sizeOk(8000, 7000)); XCTAssertFalse(AdCore.sizeOk(0, 10)); XCTAssertFalse(AdCore.sizeOk(-5, 10))
        XCTAssertFalse(AdCore.sizeOk(1080, 5000)); XCTAssertFalse(AdCore.sizeOk(8000, 900))
    }
}
