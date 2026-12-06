import Foundation

/// 남은 시간 알림(내가 만드는 시각 목록) 저장과 추가·수정 팝업의 임시 값 — 안드로이드 native/shell/WlCore.java(s486)를 옮긴 것.
///
/// ★ 원칙: "모든 계산은 엔진이, 앱은 그림만." 카드 · 팝업 글 · 요일 글 · 시각 글과 '이름까지 00시간00분' 에 쓸 다음 시각(요일 · 되풀이)은
///   엔진(settings.js · commute-alarm.js cmWidgetLeft)이 정한다. 여기는 ① 항목 목록과 팝업에서 고르는 중인 값(초안)을 저장소에 적고
///   ② 눌림에 따라 그 값을 바꾸고 ③ 엔진에 보낼 사실(JSON)을 만들 뿐이다. 이름 6글자 자르기 같은 입력 정리만 한다(엔진도 같은 규칙으로 다시 정리).
/// 항목 하나 = { 이름(최대 6글자) · 시작 시각(HH:MM) · 요일(0=일 … 6=토, 비면 매일) }, 최대 6개.
enum WlCore {
    static let kItems = "wl_items", kDraft = "wl_draft"
    /// 위젯 남은 시간 글 켬/끔(안드로이드 GwCore.K_LEFT). 설정 카드의 스위치 wleft 가 이 값이다.
    static let kLeft = "gw_left"
    static let max = 6, nameMax = 6
    /// 눌림 결과
    enum R { static let none = 0, render = 1, close = 2, saved = 3, open = 4, full = 5, toggle = 6 }

    struct Item: Equatable {
        var n = ""; var min = 0; var d: [Int] = []
        var hm: String { two(min / 60) + ":" + two(min % 60) }
    }
    /// 팝업에서 고르는 중인 값. i = 수정 중인 항목 번호(새로 만들면 -1).
    struct Draft: Equatable {
        var i = -1; var n = ""; var pm = false; var h = 9; var m = 0; var d: [Int] = []
        var min24: Int { (pm ? (h % 12) + 12 : (h % 12)) * 60 + m }
    }

    static func two(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
    private static var ud: UserDefaults { .standard }
    private static func get(_ k: String, _ d: String) -> String { ud.string(forKey: k) ?? d }
    private static func put(_ k: String, _ v: String) { ud.set(v, forKey: k) }

    static func left() -> Int { get(kLeft, "0") == "1" ? 1 : 0 }

    /// 이름 정리: 제어문자 뺌 · 앞뒤 공백 뺌 · 최대 6글자(유니코드 코드포인트 단위 — 자바 codePointCount 와 같다). 비면 "".
    static func cleanName(_ raw: String?) -> String {
        guard let raw = raw else { return "" }
        var sc = String.UnicodeScalarView()
        for u in raw.unicodeScalars where u.value >= 0x20 && u.value != 0x7f { sc.append(u) }
        var s = String(sc).trimmingCharacters(in: .whitespaces)
        if s.unicodeScalars.count > nameMax {
            s = String(String.UnicodeScalarView(s.unicodeScalars.prefix(nameMax))).trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    // MARK: 항목 목록
    static func items() -> [Item] {
        guard let d = get(kItems, "[]").data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: d) as? [Any] else { return [] }
        var out: [Item] = []
        for x in arr {
            if out.count >= max { break }
            guard let m = x as? [String: Any] else { continue }
            let mi = parseHm(m["t"] as? String ?? "")
            if mi < 0 { continue }
            var it = Item()
            let nm = cleanName(m["n"] as? String)
            it.n = nm.isEmpty ? "일정" : nm; it.min = mi
            if let ds = m["d"] as? [Any] { for dv in ds { if let n = dv as? NSNumber { addDay(&it.d, n.intValue) } } }
            it.d.sort()
            out.append(it)
        }
        return out
    }
    static func addDay(_ d: inout [Int], _ v: Int) { if v >= 0, v <= 6, !d.contains(v) { d.append(v) } }
    static func parseHm(_ s: String) -> Int {
        let p = s.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, (1...2).contains(p[0].count), p[1].count == 2,
              p[0].allSatisfy({ $0.isASCII && $0.isNumber }), p[1].allSatisfy({ $0.isASCII && $0.isNumber }),
              let h = Int(p[0]), let m = Int(p[1]), h <= 23, m <= 59 else { return -1 }
        return h * 60 + m
    }
    static func itemsJson(_ list: [Item]) -> String {
        "[" + list.map { "{\"n\":\(Json.q($0.n)),\"t\":\"\($0.hm)\",\"d\":\(daysJson($0.d))}" }.joined(separator: ",") + "]"
    }
    static func itemsJson() -> String { itemsJson(items()) }
    static func daysJson(_ d: [Int]) -> String { "[" + d.map { String($0) }.joined(separator: ",") + "]" }
    static func full() -> Bool { items().count >= max }

    // MARK: 초안(팝업에서 고르는 중)
    static func draft() -> Draft {
        var w = Draft()
        guard let d = get(kDraft, "{}").data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return w }
        if let i = (m["i"] as? NSNumber)?.intValue { w.i = (i >= -1 && i < max) ? i : -1 }
        w.n = cleanName(m["n"] as? String)
        w.pm = (m["ap"] as? String) == "pm"
        if let h = (m["h"] as? NSNumber)?.intValue, h >= 1, h <= 12 { w.h = h }
        if let mi = (m["m"] as? NSNumber)?.intValue, mi >= 0, mi <= 59 { w.m = mi }
        if let ds = m["d"] as? [Any] { for dv in ds { if let n = dv as? NSNumber { addDay(&w.d, n.intValue) } } }
        w.d.sort()
        return w
    }
    static func draftJson(_ w: Draft) -> String {
        "{\"i\":\(w.i),\"n\":\(Json.q(w.n)),\"ap\":\"\(w.pm ? "pm" : "am")\",\"h\":\(w.h),\"m\":\(w.m),\"d\":\(daysJson(w.d))}"
    }
    static func draftJson() -> String { draftJson(draft()) }
    private static func putDraft(_ w: Draft) { put(kDraft, draftJson(w)) }

    /// 팝업을 연다: idx = -1 새로 · 0~ 그 항목 수정. 못 열면(가득 참 · 없는 번호) false.
    @discardableResult
    static func begin(_ idx: Int) -> Bool {
        var w = Draft()
        if idx < 0 { if full() { return false } }
        else {
            let l = items()
            guard idx < l.count else { return false }
            let it = l[idx]
            w.i = idx; w.n = it.n; w.m = it.min % 60
            let h24 = it.min / 60
            w.pm = h24 >= 12; w.h = (h24 % 12) == 0 ? 12 : (h24 % 12); w.d = it.d
        }
        putDraft(w)
        return true
    }

    /// 엔진 팝업 화면(p=wl)에 보내는 기기 사실.
    static func pageFacts() -> String { "{\"pf\":{\"pop\":true,\"wd\":\(draftJson())}}" }
    /// 설정 첫 화면 사실에 붙는 조각: 카드를 그려 달라(wlc) · 스위치 · 내 알림 목록(안드로이드 ShellCore.settingsFacts).
    static func settingsFacts() -> String { "\"wlc\":1,\"wleft\":\(left()),\"wl\":\(itemsJson())" }

    // MARK: 눌림
    /// 설정 첫 화면의 눌림이 이 카드의 것인가(스위치 wleft · 추가 · 수정).
    static func owns(_ a: String, _ v: String?, _ key: String?) -> Bool {
        if a == "set" { return key == "wleft" }
        guard a == "call", let v = v else { return false }
        return v == "wl.add" || v.hasPrefix("wl.edit.")
    }
    /// 설정 첫 화면의 눌림: 스위치 → toggle(저장) / [+ 추가] · 항목 → open(팝업 열기) · 가득 차서 못 열면 full.
    static func mainAct(_ a: String, _ v: String?, _ key: String?, on: Bool) -> Int {
        if a == "set", key == "wleft" { put(kLeft, on ? "1" : "0"); return R.toggle }
        guard a == "call", let v = v else { return R.none }
        if v == "wl.add" { return begin(-1) ? R.open : R.full }
        if v.hasPrefix("wl.edit.") { let i = num(v, 8); return i >= 0 && begin(i) ? R.open : R.none }
        return R.none
    }
    /// 팝업의 눌림. nameField = 이름 입력칸의 지금 글(없으면 nil) — 눌릴 때마다 초안에 먼저 옮긴다.
    static func act(_ v: String?, nameField: String?) -> Int {
        guard let v = v, v.hasPrefix("wl.") else { return R.none }
        var w = draft()
        if let f = nameField { w.n = cleanName(f) }
        if v == "wl.cancel" { put(kDraft, "{}"); return R.close }
        if v == "wl.save" {
            var l = items()
            var it = Item()
            it.n = w.n.isEmpty ? "일정" : w.n; it.min = w.min24; it.d = w.d
            if w.i >= 0, w.i < l.count { l[w.i] = it }
            else if l.count < max { l.append(it) }
            else { return R.full }
            put(kItems, itemsJson(l)); put(kDraft, "{}")
            return R.saved
        }
        if v == "wl.del" {
            var l = items()
            if w.i >= 0, w.i < l.count { l.remove(at: w.i); put(kItems, itemsJson(l)) }
            put(kDraft, "{}")
            return R.saved
        }
        if v.hasPrefix("wl.day.") {
            let d = num(v, 7)
            guard d >= 0, d <= 6 else { return R.none }
            if let k = w.d.firstIndex(of: d) { w.d.remove(at: k) } else { w.d.append(d) }
        } else if v == "wl.preset.weekday" { w.d = [1, 2, 3, 4, 5] }
        else if v == "wl.preset.weekend" { w.d = [0, 6] }
        else if v == "wl.preset.all" { w.d = [0, 1, 2, 3, 4, 5, 6] }
        else if v == "wl.ap.am" { w.pm = false }
        else if v == "wl.ap.pm" { w.pm = true }
        else if v.hasPrefix("wl.h.") { let h = num(v, 5); guard h >= 1, h <= 12 else { return R.none }; w.h = h }
        else if v == "wl.m.dn" { w.m = (w.m + 59) % 60 }
        else if v == "wl.m.up" { w.m = (w.m + 1) % 60 }
        else if v.hasPrefix("wl.m.") { let m = num(v, 5); guard m >= 0, m <= 55, m % 5 == 0 else { return R.none }; w.m = m }
        else { return R.none }
        w.d.sort()
        putDraft(w)
        return R.render
    }
    static func num(_ v: String, _ from: Int) -> Int {
        guard v.count > from, let n = Int(v.dropFirst(from)) else { return -1 }
        return n
    }
}
