import Foundation

/// 출퇴근 장소 고르기 팝업(지도 + 입력칸)의 고르는 중인 값 — 안드로이드 native/shell/CpkCore.java(s491)를 옮긴 것.
///
/// ★ 원칙: "모든 계산은 엔진이, 앱은 그림만." 팝업 모양(제목 · 입력칸 · 후보 줄 · 지도 · 핀 자리 · 단추)과 지하철역 후보 · 역 좌표는 엔진(settings.js 'cpk')이 정한다.
///   여기는 ① 고르는 중인 값(칸 · 친 글자 · 고른 곳)과 앱이 찾아 온 버스정류장 · 장소 후보를 들고 ② 눌림에 따라 바꾸고 ③ 엔진에 보낼 사실(JSON)을 만들고 ④ [저장]이면 CmCore 에 적는다.
/// 고른 곳의 종류(s): u = 지하철역(이름만 저장) · b = 버스정류장("위도,경도,1") · p = 장소(카카오 장소 검색) · m = 지도에서 누른 곳 — p · m 은 지점("위도,경도,2", 엔진에 pt:true).
final class CpkCore {
    static let shared = CpkCore()
    enum R { static let none = 0, render = 1, fetch = 2, saved = 4, close = 8, name = 16 }
    static let candMax = 5
    static let mapName = "지도에서 고른 곳"

    /// 고른 곳. la/lo 가 없으면(nil) 지하철역 이름만 — 지도 핀은 엔진이 역 표에서 찾는다.
    struct Sel: Equatable {
        var nm = "", s = "u"; var la: Double? = nil, lo: Double? = nil
        var hasGeo: Bool { la != nil && lo != nil }
    }
    struct Cand: Equatable { var n = "", a = ""; var la = 0.0, lo = 0.0 }

    var k = "from", q = ""
    var sel: Sel? = nil
    var gps: (Double, Double)? = nil
    var bus: [Cand] = [], pl: [Cand] = []
    /// 지도에서 누른 곳의 이름을 아직 모름(앱이 동 이름을 받아 오면 붙인다) — 그동안은 '지도에서 고른 곳'.
    var nameAuto = false
    private var fetchedQ = ""
    /// 팝업이 열려 있나(설정 화면이 띄운 동안).
    var open = false

    static func isPk(_ k: String) -> Bool { CmCore.pk.contains(k) }

    /// 팝업을 연다: 저장된 이름 · 좌표로 초안을 채운다. gps = 기기가 최근 알던 위치(없으면 nil) — 아무것도 없을 때 지도 가운데.
    @discardableResult
    func begin(_ key: String, gps: (Double, Double)?) -> Bool {
        guard CpkCore.isPk(key) else { return false }
        k = key; self.gps = gps; sel = nil; nameAuto = false; bus = []; pl = []; fetchedQ = ""
        q = CmCore.place(k).trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            var s = Sel(); s.nm = q
            if let g = CmCore.placeGeo(k) { s.la = g.0; s.lo = g.1; s.s = g.2 == 2 ? "m" : "b" }
            sel = s
        }
        open = true
        return true
    }

    /// 입력칸 글자가 바뀌었다. 지하철역 후보는 엔진이(다시 그리기), 버스 · 장소는 앱이 찾아 온다(fetch — 2글자 이상, 같은 글자는 다시 찾지 않는다).
    func onText(_ text: String?) -> Int {
        var t = text ?? ""
        if t.count > 60 { t = String(t.prefix(60)) }
        if t == q { return R.none }
        q = t
        var r = R.render
        let qq = q.trimmingCharacters(in: .whitespaces)
        if qq.count < 2 { bus = []; pl = []; fetchedQ = "" }
        else if qq != fetchedQ && !CmCore.isVia(k) { r |= R.fetch }          // s500: 환승역은 지하철역만(엔진 역 표) — 버스 · 장소는 찾지 않는다
        return r
    }
    /// 찾으러 갈 글자(fetch 뒤 앱이 부른다).
    func fetchQ() -> String { fetchedQ = q.trimmingCharacters(in: .whitespaces); return fetchedQ }
    /// 찾아 온 후보 — 그새 글자가 바뀌었으면 버린다(false).
    @discardableResult
    func setCands(_ forQ: String?, bus b: [Cand]?, pl p: [Cand]?) -> Bool {
        guard let f = forQ, f == q.trimmingCharacters(in: .whitespaces) else { return false }
        bus = Array((b ?? []).filter(CpkCore.ok).prefix(CpkCore.candMax))
        pl = Array((p ?? []).filter(CpkCore.ok).prefix(CpkCore.candMax))
        return true
    }
    private static func ok(_ c: Cand) -> Bool { !c.n.trimmingCharacters(in: .whitespaces).isEmpty && okGeo(c.la, c.lo) }
    static func okGeo(_ la: Double, _ lo: Double) -> Bool { la.isFinite && lo.isFinite && abs(la) <= 85 && abs(lo) <= 180 && !(la == 0 && lo == 0) }

    /// "위도|경도|" (엔진 · 지도가 실어 보내는 좌표) → (la, lo) | nil
    static func xy(_ t: String?) -> (Double, Double)? {
        guard let t = t else { return nil }
        let p = t.split(separator: "|", omittingEmptySubsequences: false)
        guard p.count >= 2, let la = Double(p[0].trimmingCharacters(in: .whitespaces)), let lo = Double(p[1].trimmingCharacters(in: .whitespaces)), okGeo(la, lo) else { return nil }
        return (la, lo)
    }

    /// 팝업 눌림. id/t = 행동의 id · t(지하철 후보 = 역 이름 · "위도|경도|", 지도 = "위도|경도|"), field = 입력칸의 지금 글(없으면 nil).
    ///   cpk.u · cpk.b.<i> · cpk.p.<i> · cpk.map · cpk.go(엔터 — 첫 후보) · cpk.clear · cpk.cancel · cpk.save
    func act(_ v: String?, id: String?, t: String?, field: String?) -> Int {
        guard let v = v, v.hasPrefix("cpk.") else { return R.none }
        if let f = field, f != q { q = f.count > 60 ? String(f.prefix(60)) : f }
        if v == "cpk.cancel" { open = false; return R.close }
        if v == "cpk.clear" { q = ""; sel = nil; bus = []; pl = []; fetchedQ = ""; nameAuto = false; return R.render }
        if v == "cpk.u" {
            let nm = (id ?? "").trimmingCharacters(in: .whitespaces)
            if nm.isEmpty || nm.count > 60 { return R.none }
            var s = Sel(); s.nm = nm; s.s = "u"
            if let g = CpkCore.xy(t) { s.la = g.0; s.lo = g.1 }
            sel = s; q = nm; nameAuto = false
            return R.render
        }
        if v.hasPrefix("cpk.b.") || v.hasPrefix("cpk.p.") {
            let isBus = v.hasPrefix("cpk.b.")
            let l = isBus ? bus : pl
            let i = CpkCore.num(v, 6)
            guard i >= 0, i < l.count else { return R.none }
            let c = l[i]
            var s = Sel(); s.nm = c.n.trimmingCharacters(in: .whitespaces); s.s = isBus ? "b" : "p"; s.la = c.la; s.lo = c.lo
            sel = s; q = s.nm; nameAuto = false
            return R.render
        }
        if v == "cpk.map" {
            guard let g = CpkCore.xy(t) else { return R.none }
            let typed = q.trimmingCharacters(in: .whitespaces)
            let keep = !typed.isEmpty && !(nameAuto && sel != nil && typed == sel!.nm)
            var s = Sel(); s.s = "m"; s.la = g.0; s.lo = g.1
            s.nm = keep ? typed : CpkCore.mapName
            sel = s; q = s.nm; nameAuto = !keep
            return nameAuto ? (R.render | R.name) : R.render
        }
        if v == "cpk.go" {                                    // 엔터: 버스 · 장소 후보 중 첫 줄(지하철 후보는 엔진이 그려 앱은 모른다 — 다시 그리기만)
            if let s = sel, q.trimmingCharacters(in: .whitespaces) == s.nm { return R.none }
            if !pl.isEmpty { return act("cpk.p.0", id: nil, t: nil, field: nil) }
            if !bus.isEmpty { return act("cpk.b.0", id: nil, t: nil, field: nil) }
            return R.render
        }
        if v == "cpk.save" {
            let typed = q.trimmingCharacters(in: .whitespaces)
            if let s = sel, typed == s.nm || typed.isEmpty || (nameAuto && s.s == "m") {
                let nm = !typed.isEmpty ? typed : s.nm
                if s.s == "u" || !s.hasGeo { CmCore.setPlace(k, nm, nil) }
                else { CmCore.setPlace(k, nm, (s.la!, s.lo!), kind: s.s == "b" ? 1 : 2) }
            } else if let s = sel, s.hasGeo, s.s == "m" {
                CmCore.setPlace(k, typed, (s.la!, s.lo!), kind: 2)          // 지도에서 고른 곳에 이름을 붙였다(예: 우리집) — 자리는 그대로
            } else { CmCore.setPlace(k, typed, nil) }                       // 고른 뒤 다른 이름을 쳤다 · 글자만 — 엔진이 이름으로 찾는다 · 비면 지움(현재 위치 기준)
            open = false
            return R.saved
        }
        return R.none
    }
    /// 지도에서 누른 곳의 이름(동 이름)을 받아 왔다 — 그 사이 다른 곳을 고르거나 이름을 고쳤으면 버린다.
    @discardableResult
    func nameFor(_ la: Double, _ lo: Double, dong: String?) -> Bool {
        guard nameAuto, var s = sel, s.s == "m", let d = dong?.trimmingCharacters(in: .whitespaces), !d.isEmpty,
              let sla = s.la, let slo = s.lo, abs(sla - la) <= 1e-7, abs(slo - lo) <= 1e-7, q.trimmingCharacters(in: .whitespaces) == s.nm else { return false }
        var nm = d + " 부근"
        if nm.count > 40 { nm = String(nm.prefix(40)) }
        s.nm = nm; sel = s; q = nm
        return true
    }

    /// 엔진 팝업 화면(cpk)에 보내는 기기 사실.
    func pageFacts() -> String {
        var b = "{\"pf\":{\"pop\":true,\"cpk\":{\"k\":\(Json.q(k)),\"q\":\(Json.q(q))"
        if let s = sel {
            b += ",\"sel\":{\"nm\":\(Json.q(s.nm)),\"s\":\(Json.q(s.s))"
            if let la = s.la, let lo = s.lo { b += ",\"la\":\(CpkCore.r6(la)),\"lo\":\(CpkCore.r6(lo))" }
            b += "}"
        }
        if let g = gps, CpkCore.okGeo(g.0, g.1) { b += ",\"gps\":{\"la\":\(CpkCore.r6(g.0)),\"lo\":\(CpkCore.r6(g.1))}" }
        b += ",\"bus\":\(CpkCore.cands(bus)),\"pl\":\(CpkCore.cands(pl))"
        return b + "}}}"
    }
    private static func cands(_ l: [Cand]) -> String {
        "[" + l.map { "{\"n\":\(Json.q($0.n)),\"a\":\(Json.q($0.a)),\"la\":\(r6($0.la)),\"lo\":\(r6($0.lo))}" }.joined(separator: ",") + "]"
    }
    static func r6(_ v: Double) -> String { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), v) }
    static func num(_ v: String, _ from: Int) -> Int {
        guard v.count > from, v.count <= from + 2, let n = Int(v.dropFirst(from)) else { return -1 }
        return n
    }
}
