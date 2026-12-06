import XCTest
@testable import Gildongmu

/// 남은 시간 알림(안드로이드 WlCore.java s486 과 같은 값을 내야 한다).
final class WlCoreTests: XCTestCase {
    private let keys = ["wl_items", "wl_draft", "gw_left"]
    override func setUp() { clear() }
    override func tearDown() { clear() }
    private func clear() { for k in keys { UserDefaults.standard.removeObject(forKey: k) } }

    func testCleanName() {
        XCTAssertEqual(WlCore.cleanName("  점심 먹기 시간  "), "점심 먹기")
        XCTAssertEqual(WlCore.cleanName("a\u{0007}b"), "ab")
        XCTAssertEqual(WlCore.cleanName(nil), "")
        XCTAssertEqual(WlCore.cleanName("12345 7"), "12345")          // 6글자로 자른 뒤 끝 공백 제거
    }

    func testSettingsFactsDefault() {
        XCTAssertEqual(WlCore.settingsFacts(), "\"wlc\":1,\"wleft\":0,\"wl\":[]")
    }

    func testSwitchAndAddFlow() {
        XCTAssertEqual(WlCore.mainAct("set", nil, "wleft", on: true), WlCore.R.toggle)
        XCTAssertEqual(WlCore.left(), 1)
        XCTAssertEqual(WlCore.mainAct("call", "wl.add", nil, on: false), WlCore.R.open)
        XCTAssertEqual(WlCore.draftJson(), "{\"i\":-1,\"n\":\"\",\"ap\":\"am\",\"h\":9,\"m\":0,\"d\":[]}")
        XCTAssertEqual(WlCore.act("wl.ap.pm", nameField: "점심"), WlCore.R.render)
        XCTAssertEqual(WlCore.act("wl.h.12", nameField: "점심"), WlCore.R.render)
        XCTAssertEqual(WlCore.act("wl.m.30", nameField: nil), WlCore.R.render)
        XCTAssertEqual(WlCore.act("wl.m.up", nameField: nil), WlCore.R.render)
        XCTAssertEqual(WlCore.act("wl.preset.weekday", nameField: nil), WlCore.R.render)
        XCTAssertEqual(WlCore.act("wl.day.3", nameField: nil), WlCore.R.render)          // 수요일 빼기
        XCTAssertEqual(WlCore.pageFacts(), "{\"pf\":{\"pop\":true,\"wd\":{\"i\":-1,\"n\":\"점심\",\"ap\":\"pm\",\"h\":12,\"m\":31,\"d\":[1,2,4,5]}}}")
        XCTAssertEqual(WlCore.act("wl.save", nameField: "점심"), WlCore.R.saved)
        XCTAssertEqual(WlCore.itemsJson(), "[{\"n\":\"점심\",\"t\":\"12:31\",\"d\":[1,2,4,5]}]")
        XCTAssertEqual(WlCore.draftJson(), "{\"i\":-1,\"n\":\"\",\"ap\":\"am\",\"h\":9,\"m\":0,\"d\":[]}")
    }

    func testEditDeleteAndMidnight() {
        UserDefaults.standard.set("[{\"n\":\"자정\",\"t\":\"00:05\",\"d\":[]},{\"n\":\"\",\"t\":\"13:00\",\"d\":[6,0,6,9]}]", forKey: "wl_items")
        let l = WlCore.items()
        XCTAssertEqual(l.count, 2); XCTAssertEqual(l[1].n, "일정"); XCTAssertEqual(l[1].d, [0, 6])
        XCTAssertEqual(WlCore.mainAct("call", "wl.edit.0", nil, on: false), WlCore.R.open)
        let w = WlCore.draft()
        XCTAssertEqual(w.i, 0); XCTAssertFalse(w.pm); XCTAssertEqual(w.h, 12); XCTAssertEqual(w.m, 5)          // 00:05 = 오전 12:05
        XCTAssertEqual(WlCore.act("wl.m.dn", nameField: nil), WlCore.R.render)
        XCTAssertEqual(WlCore.act("wl.save", nameField: "자정"), WlCore.R.saved)
        XCTAssertEqual(WlCore.items()[0].hm, "00:04")
        XCTAssertEqual(WlCore.mainAct("call", "wl.edit.1", nil, on: false), WlCore.R.open)
        XCTAssertEqual(WlCore.act("wl.del", nameField: nil), WlCore.R.saved)
        XCTAssertEqual(WlCore.items().count, 1)
        XCTAssertEqual(WlCore.mainAct("call", "wl.edit.5", nil, on: false), WlCore.R.none)
    }

    func testFullAndBadInputs() {
        let six = (0..<6).map { "{\"n\":\"a\($0)\",\"t\":\"0\($0):00\",\"d\":[]}" }.joined(separator: ",")
        UserDefaults.standard.set("[" + six + "]", forKey: "wl_items")
        XCTAssertTrue(WlCore.full())
        XCTAssertEqual(WlCore.mainAct("call", "wl.add", nil, on: false), WlCore.R.full)
        XCTAssertEqual(WlCore.act("wl.h.13", nameField: nil), WlCore.R.none)
        XCTAssertEqual(WlCore.act("wl.m.7", nameField: nil), WlCore.R.none)
        XCTAssertEqual(WlCore.act("wl.day.7", nameField: nil), WlCore.R.none)
        XCTAssertEqual(WlCore.act("cm.x", nameField: nil), WlCore.R.none)
        XCTAssertEqual(WlCore.act("wl.cancel", nameField: nil), WlCore.R.close)
        XCTAssertEqual(WlCore.parseHm("7:05"), 425); XCTAssertEqual(WlCore.parseHm("24:00"), -1); XCTAssertEqual(WlCore.parseHm("07:5"), -1)
        XCTAssertTrue(WlCore.owns("set", nil, "wleft")); XCTAssertTrue(WlCore.owns("call", "wl.edit.2", nil)); XCTAssertFalse(WlCore.owns("call", "wl.save", nil))
    }
}
