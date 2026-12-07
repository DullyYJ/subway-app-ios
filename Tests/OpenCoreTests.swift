import XCTest
@testable import Gildongmu

/// 오프닝 대본 읽기 · 고르기 · 시각별 모습(안드로이드 OpenJvmTest 와 같은 기준). 대본은 앱에 든 Resources/open.json(안드로이드 assets/open.json 과 같은 파일).
final class OpenCoreTests: XCTestCase {
    private func script() throws -> OpenCore.Script {
        let u = try XCTUnwrap(Bundle.main.url(forResource: "open", withExtension: "json"))
        return try XCTUnwrap(OpenCore.parse(String(data: try Data(contentsOf: u), encoding: .utf8)))
    }

    func testParseAndSlots() throws {
        let sc = try script()
        XCTAssertEqual(sc.slots.count, 7); XCTAssertEqual(sc.dur, 2700); XCTAssertEqual(sc.fade, 700); XCTAssertEqual(sc.brand, "우리들의 길동무")
        XCTAssertNil(OpenCore.parse("{")); XCTAssertNil(OpenCore.parse("[]")); XCTAssertNil(OpenCore.parse("{\"slots\":[]}")); XCTAssertNil(OpenCore.parse(nil))
        for h in 0..<24 {
            let exp = h >= 7 && h < 9 ? "greet" : h >= 9 && h < 11 ? "morning" : h >= 11 && h < 13 ? "lunch" : h >= 13 && h < 17 ? "afternoon" : h >= 17 && h < 20 ? "evening" : h >= 20 && h < 23 ? "night" : "sleep"
            for m in stride(from: 0, to: 60, by: 29) { XCTAssertEqual(OpenCore.slotFor(sc, Double(h) + Double(m) / 60).id, exp, "\(h):\(m)") }
        }
        XCTAssertEqual(OpenCore.slotFor(sc, 6.99).id, "sleep"); XCTAssertEqual(OpenCore.slotFor(sc, 7.0).id, "greet"); XCTAssertEqual(OpenCore.slotFor(sc, 24.5).id, "sleep"); XCTAssertEqual(OpenCore.slotFor(sc, -0.5).id, "sleep")
        XCTAssertEqual(sc.chars.count, 8); XCTAssertEqual(sc.bg, 0xFFFAF9F7); XCTAssertEqual(sc.ink, 0xFF2B2F4A)
        XCTAssertEqual(sc.names["dudung"], "두덩"); XCTAssertEqual(sc.names["bbosong"], "베비히포")
        for c in sc.chars { XCTAssertFalse((sc.names[c] ?? "").isEmpty, c) }
        for s in sc.slots {
            XCTAssertEqual(s.roles.count, 3, s.id)
            XCTAssertTrue((s.sun != nil) != (s.moon != nil), s.id)
            XCTAssertEqual(s.roles.filter { !$0.say.isEmpty }.count, 1, s.id)
            XCTAssertTrue(s.dark ? (s.bg == s.sky0 && s.ink != 0) : (s.bg == 0 && s.ink == 0), s.id)
        }
    }

    func testPickIds() throws {
        let sc = try script()
        var count: [String: Int] = [:], prev = "", repeats = 0
        for seed in 0..<2000 {
            let ids = OpenCore.pickIds(sc, seed: Int64(seed) * 7919 + 13, prev: prev)
            XCTAssertEqual(Set(ids).count, 3)
            for id in ids { XCTAssertTrue(sc.chars.contains(id)); count[id, default: 0] += 1 }
            if Set(ids) == Set(prev.split(separator: ",").map(String.init)) { repeats += 1 }
            XCTAssertEqual(ids, OpenCore.pickIds(sc, seed: Int64(seed) * 7919 + 13, prev: prev))          // 같은 seed · 이전 조합이면 같은 결과
            prev = ids.joined(separator: ",")
        }
        XCTAssertEqual(count.count, 8); XCTAssertEqual(repeats, 0)
        XCTAssertEqual(OpenCore.pickIds(sc, seed: 5, prev: nil).count, 3); XCTAssertEqual(OpenCore.pickIds(sc, seed: 5, prev: "a,b").count, 3)
    }

    func testCastAndAt() throws {
        let sc = try script()
        for s in sc.slots {
            for seed in 0..<40 {
                let ids = OpenCore.pickIds(sc, seed: Int64(seed), prev: "")
                let cast = OpenCore.cast(sc, s, ids)
                XCTAssertEqual(cast.count, 3)
                var says = 0
                for (ci, ac) in cast.enumerated() {
                    let want = (s.kind == "sleep" ? sc.xs : sc.x)[ci]
                    for g in ac.tr {
                        XCTAssertTrue(g.t0 >= 0 && g.t1 <= Double(sc.dur) && g.t1 >= g.t0)
                        XCTAssertEqual(g.x0, want, accuracy: 1e-9); XCTAssertEqual(g.x1, want, accuracy: 1e-9)
                        if !g.say.isEmpty { says += 1; XCTAssertEqual(ci, 1) }
                    }
                    for t in stride(from: 0.0, to: Double(sc.dur), by: 120) {
                        let st = OpenCore.at(ac, t)
                        XCTAssertTrue(st.on && st.alpha >= 0 && st.alpha <= 1 && st.hop >= 0 && st.hop < 0.5 && (st.face == 1 || st.face == -1))
                    }
                    XCTAssertGreaterThan(OpenCore.at(ac, ac.tr[0].t0 + 400).alpha, 0.99)          // 조용히 나타난다(0.3초)
                }
                XCTAssertEqual(says, 1, s.id)
            }
        }
        let sl0 = OpenCore.slotFor(sc, 7.5)
        let g1 = OpenCore.at(OpenCore.cast(sc, sl0, ["dolsom", "lovel", "dudung"])[1], 1000)
        XCTAssertTrue(!g1.say.isEmpty && g1.sayA > 0.9 && g1.x == 0.5)
        let gk = OpenCore.cast(sc, sl0, ["juksun", "dolsom", "bbosong"])
        XCTAssertEqual(OpenCore.at(gk[0], 300).pose, 6); XCTAssertEqual(OpenCore.at(gk[0], 800).pose, 7)          // 죽순이: 대나무를 천천히 먹는다
        XCTAssertEqual(OpenCore.at(OpenCore.cast(sc, OpenCore.slotFor(sc, 3), ["dolsom", "lovel", "dudung"])[1], 1000).k, "sleep")
    }

    func testWeatherAndFade() throws {
        let sc = try script()
        let noon = OpenCore.slotFor(sc, 12)
        XCTAssertTrue(OpenCore.withWeather(sc, noon, nil) === noon); XCTAssertTrue(OpenCore.withWeather(sc, noon, "") === noon); XCTAssertTrue(OpenCore.withWeather(sc, noon, "tornado") === noon)
        for wk in ["cloudy", "overcast", "rain", "snow", "fog"] {
            let w = try XCTUnwrap(sc.wx[wk])
            for s in sc.slots {
                let r = OpenCore.withWeather(sc, s, wk)
                XCTAssertTrue(r.id == s.id && r.kind == s.kind && r.fx == w.fx)
                XCTAssertTrue(r.sky0 != s.sky0 || r.sky1 != s.sky1 || r.sky2 != s.sky2, "\(s.id)/\(wk)")
                XCTAssertTrue(r.clouds >= s.clouds && r.clouds >= w.clouds)
                XCTAssertEqual(r.sky0 >> 24, 0xFF)
                if s.dark { XCTAssertTrue(r.bg == r.sky0 && r.ink == s.ink) } else { XCTAssertTrue(r.bg == 0 && r.ink == 0) }
            }
        }
        let snow = OpenCore.withWeather(sc, noon, "snow"); XCTAssertTrue((snow.ground >> 16) & 255 > 200 && (snow.ground >> 8) & 255 > 200)
        let rain = OpenCore.withWeather(sc, noon, "rain"); XCTAssertTrue(rain.sun == nil && rain.fx == "rain")
        XCTAssertEqual(OpenCore.mixc(0xFF000000, 0xFFFFFFFF, 0), 0xFF000000); XCTAssertEqual(OpenCore.mixc(0xFF000000, 0xFFFFFFFF, 1), 0xFFFFFFFF); XCTAssertEqual(OpenCore.mixc(0xFF102030, 0xFF102030, 0.5), 0xFF102030)
        let d = Double(sc.dur), f = Double(sc.fade)
        XCTAssertEqual(OpenCore.alpha(sc, 0), 1); XCTAssertEqual(OpenCore.alpha(sc, d - f), 1); XCTAssertEqual(OpenCore.alpha(sc, d), 0)
        XCTAssertTrue(OpenCore.done(sc, d)); XCTAssertFalse(OpenCore.done(sc, d - 1))
        var pb = 2.0, pf = 2.0
        for t in stride(from: d - f, through: d, by: 10) {          // 친구 · 글이 먼저 사라지고 배경이 뒤따른다
            let b = OpenCore.bgAlpha(sc, t), fg = OpenCore.fgAlpha(sc, t)
            XCTAssertLessThanOrEqual(b, pb + 1e-9); XCTAssertLessThanOrEqual(fg, pf + 1e-9); XCTAssertLessThanOrEqual(fg, b + 1e-9)
            pb = b; pf = fg
        }
        let mn = OpenCore.slotFor(sc, 7.5); XCTAssertGreaterThan(OpenCore.sunY(mn, 0, sc), OpenCore.sunY(mn, 2000, sc))
        XCTAssertLessThan(OpenCore.sunY(OpenCore.slotFor(sc, 1), 0, sc), 0)
    }
}
