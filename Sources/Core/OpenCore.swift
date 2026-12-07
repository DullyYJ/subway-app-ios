import Foundation

/// 오프닝 화면의 계산(안드로이드 OpenCore.java 를 옮긴 것 — 순수 계산, UIKit 없음). 2026-10-29 s299.
///
/// 앱을 켜면 길동무 친구들이 2초쯤 나와 인사한다(시간대 7칸 · 칸마다 다른 짧은 움직임). 무엇을 어떻게 움직일지는 엔진(engine/open.js)이 정한 대본이고,
/// 네트워크를 기다리지 않으려고 그 대본을 앱 Resources/open.json 에 넣어 두었다(안드로이드 assets/open.json 과 같은 파일). 이 타입은 그 JSON 을 읽어
///   ① 지금 시(時)가 속한 칸을 찾고(자정을 넘기는 23-07 포함) ② 켤 때마다 8마리 중 셋을 무작위로 고르고(방금 나온 조합은 피한다) ③ 칸의 자리별 연기를 그 셋에 입히고
///   ④ 시각 t(ms)에서 친구마다 어디서 무엇을 하는지 돌려준다. 글 · 색 · 움직임은 모두 대본에 있다 — 여기에는 없다.
/// 색은 0xFFRRGGBB(UInt32).
enum OpenCore {
    final class Seg { var t0 = 0.0, t1 = 0.0, x0 = 0.0, x1 = 0.0, hop = 0.0, hz = 0.0; var k = "pose", say = "", fx = ""; var p = 0, f = 1 }
    final class Actor { var id = ""; var tr: [Seg] = [] }
    /// 자리(왼쪽 · 가운데 · 오른쪽)마다의 연기 — 누가 서든 이 연기를 한다. t0 은 나타나는 시각.
    final class Role { var t0 = 0.0, hop = 0.0, hz = 0.0; var p = 0; var say = "", fx = "" }
    final class Slot {
        var id = "", ko = "", kind = "pose", fx = ""; var dark = false
        var h0 = 0.0, h1 = 0.0
        var sky0: UInt32 = 0, sky1: UInt32 = 0, sky2: UInt32 = 0, ground: UInt32 = 0, hill: UInt32 = 0
        var bg: UInt32 = 0, ink: UInt32 = 0          // 칸이 정한 화면 바탕 · 제목 글 색 — 0 이면 대본(Script)의 bg · ink
        var sun: [Double]? = nil                     // {x, y 처음, y 끝, 반지름(판 폭 비), 색}
        var moon: [Double]? = nil                    // {x, y, 반지름}
        var stars = 0, clouds = 0
        var roles: [Role] = []
        var special: [String: [Seg]] = [:]
    }
    final class Script {
        var dur = 2700, fade = 700; var brand = ""; var bg: UInt32 = 0xFFFAF9F7, ink: UInt32 = 0xFF2B2F4A
        var chars: [String] = []; var names: [String: String] = [:]; var x = [0.30, 0.50, 0.70], xs = [0.27, 0.50, 0.73]
        var slots: [Slot] = []
        var wx: [String: Wx] = [:]
    }
    /// 날씨 한 종류(엔진 대본 wx): 하늘 · 땅에 섞을 색(낮/밤) · 정도 · 해/달/별 가림 · 구름 수 · 비 · 눈 · 안개 효과 · 땅 색 바꿈(눈).
    final class Wx { var tintDay: UInt32 = 0, tintNight: UInt32 = 0, ground: UInt32 = 0, hill: UInt32 = 0; var a = 0.0, ga = 0.0; var sun = true, hasGround = false; var clouds = 0; var fx = "" }

    /// 친구 한 마리의 지금 모습. on=false 면 아직 안 나왔다.
    struct St {
        var on = false; var id = "", k = "pose", say = "", fx = ""
        var x = 0.0, hop = 0.0, tSec = 0.0, segT = 0.0, alpha = 1.0, sayA = 0.0
        var face = 1, pose = 0
    }

    // ───────────── 읽기 ─────────────
    static func parse(_ json: String?) -> Script? {
        guard let json = json, let d = json.data(using: .utf8), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        let sc = Script()
        sc.dur = Int(num(m["dur"], 2700)); sc.fade = Int(num(m["fade"], 700)); sc.brand = m["brand"] as? String ?? ""
        if m["bg"] is String { sc.bg = col(m["bg"]) }
        if m["ink"] is String { sc.ink = col(m["ink"]) }
        sc.x = three(m["x"], sc.x); sc.xs = three(m["xs"], sc.xs)
        if let wo = m["wx"] as? [String: Any] {
            for (key, v) in wo {
                guard let q = v as? [String: Any], let ti = q["tint"] as? [Any], ti.count >= 2 else { continue }
                let w = Wx(); w.tintDay = col(ti[0]); w.tintNight = col(ti[1]); w.a = num(q["a"], 0)
                w.sun = (q["sun"] as? Bool) != false; w.clouds = Int(num(q["clouds"], 0)); w.fx = q["fx"] as? String ?? ""
                if q["ground"] is String { w.hasGround = true; w.ground = col(q["ground"]); w.hill = col(q["hill"]); w.ga = num(q["ga"], 0.8) }
                sc.wx[key] = w
            }
        }
        var cl: [String] = []
        for c in (m["chars"] as? [Any]) ?? [] { if let s = c as? String, !s.isEmpty, !cl.contains(s) { cl.append(s) } }
        if cl.count < 3 { return nil }
        sc.chars = cl
        if let no = m["names"] as? [String: Any] { for (k, v) in no { if let s = v as? String { sc.names[k] = s } } }
        guard let so = m["slots"] as? [Any] else { return nil }
        var out: [Slot] = []
        for e in so {
            guard let s = e as? [String: Any] else { continue }
            let sl = Slot()
            sl.dark = (s["dark"] as? Bool) == true; sl.id = s["id"] as? String ?? ""; sl.ko = s["ko"] as? String ?? ""
            sl.kind = (s["kind"] as? String) == "sleep" ? "sleep" : "pose"
            sl.h0 = num(s["h0"], 0); sl.h1 = num(s["h1"], 0)
            guard let sk = s["sky"] as? [Any], sk.count >= 3 else { return nil }
            sl.sky0 = col(sk[0]); sl.sky1 = col(sk[1]); sl.sky2 = col(sk[2])
            sl.ground = col(s["ground"]); sl.hill = col(s["hill"])
            if s["bg"] is String { sl.bg = col(s["bg"]) }
            if s["ink"] is String { sl.ink = col(s["ink"]) }
            if let q = s["sun"] as? [String: Any] { sl.sun = [num(q["x"], 0.5), num(q["y0"], 0.3), num(q["y1"], 0.3), num(q["r"], 0.08), Double(col(q["c"]))] }
            if let q = s["moon"] as? [String: Any] { sl.moon = [num(q["x"], 0.5), num(q["y"], 0.2), num(q["r"], 0.06)] }
            sl.stars = Int(num(s["stars"], 0)); sl.clouds = Int(num(s["clouds"], 0))
            var rl: [Role] = []
            for r in (s["roles"] as? [Any]) ?? [] {
                guard let rm = r as? [String: Any] else { continue }
                let rr = Role(); rr.t0 = num(rm["t0"], 0); rr.p = Int(num(rm["p"], 0)); rr.hop = num(rm["hop"], 0); rr.hz = num(rm["hz"], 2)
                rr.say = rm["say"] as? String ?? ""; rr.fx = rm["fx"] as? String ?? ""
                rl.append(rr)
            }
            if rl.count < 3 { continue }
            sl.roles = rl
            if let spo = s["special"] as? [String: Any] {
                for (key, v) in spo {
                    guard let l = v as? [Any] else { continue }
                    var sg: [Seg] = []
                    for t in l {
                        guard let tm = t as? [String: Any] else { continue }
                        let g = Seg(); g.t0 = num(tm["t0"], 0); g.t1 = num(tm["t1"], g.t0)
                        g.hop = num(tm["hop"], 0); g.hz = num(tm["hz"], 2); g.p = Int(num(tm["p"], 0)); g.f = num(tm["f"], 1) < 0 ? -1 : 1
                        g.k = tm["k"] as? String ?? "pose"; g.say = tm["say"] as? String ?? ""; g.fx = tm["fx"] as? String ?? ""
                        sg.append(g)
                    }
                    if !sg.isEmpty { sl.special[key] = sg }
                }
            }
            out.append(sl)
        }
        if out.isEmpty { return nil }
        sc.slots = out
        return sc
    }
    private static func three(_ o: Any?, _ d: [Double]) -> [Double] {
        guard let l = o as? [Any], l.count >= 3 else { return d }
        return (0..<3).map { num(l[$0], d[$0]) }
    }
    private static func num(_ o: Any?, _ d: Double) -> Double { (o as? NSNumber)?.doubleValue ?? d }
    /// '#rrggbb' · '#rgb' → 0xFFRRGGBB (잘못된 글은 검정).
    static func col(_ o: Any?) -> UInt32 {
        guard var h = (o as? String)?.trimmingCharacters(in: .whitespaces) else { return 0xFF000000 }
        if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return 0xFF000000 }
        return 0xFF000000 | v
    }

    // ───────────── 고르기 ─────────────
    /// 시(0~24 실수)가 속한 칸. 칸 범위는 [h0, h1) · 자정을 넘기는 칸은 h0 > h1. 어디에도 안 맞으면 첫 칸.
    static func slotFor(_ sc: Script, _ hour: Double) -> Slot {
        let h = (hour.truncatingRemainder(dividingBy: 24) + 24).truncatingRemainder(dividingBy: 24)
        for s in sc.slots { if s.h0 < s.h1 ? (h >= s.h0 && h < s.h1) : (h >= s.h0 || h < s.h1) { return s } }
        return sc.slots[0]
    }
    /// 켤 때마다 나올 세 친구(왼쪽 · 가운데 · 오른쪽)를 무작위로 고른다. 8마리 중 서로 다른 셋 — 방금 나온 조합(prev: "a,b,c")은 되도록 피한다(안드로이드와 같은 난수열).
    static func pickIds(_ sc: Script, seed: Int64, prev: String?) -> [String] {
        var rnd = JRandom(mix(seed))
        var best: [String] = []
        for _ in 0..<8 {
            var pool = sc.chars, pick: [String] = []
            for _ in 0..<3 { pick.append(pool.remove(at: rnd.nextInt(pool.count))) }
            best = pick
            if prev == nil || !sameTrio(pick, prev!) { break }
        }
        return best
    }
    private static func sameTrio(_ a: [String], _ prev: String) -> Bool {
        let pv = prev.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard pv.count == 3 else { return false }
        return a.allSatisfy { pv.contains($0) }
    }
    static func mix(_ s: Int64) -> Int64 {
        var z = UInt64(bitPattern: s) &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Int64(bitPattern: z ^ (z >> 31))
    }

    /// 마지막으로 받은 날씨(wk: clear · cloudy · overcast · rain · snow · fog)를 칸의 하늘 · 땅 · 해/달/별 · 구름 · 효과에 입힌 새 칸. 모르는 날씨 · 빈 값이면 칸 그대로.
    static func withWeather(_ sc: Script, _ s: Slot, _ wk: String?) -> Slot {
        guard let wk = wk, let w = sc.wx[wk] else { return s }
        let r = Slot(); r.id = s.id; r.ko = s.ko; r.kind = s.kind; r.dark = s.dark; r.h0 = s.h0; r.h1 = s.h1; r.roles = s.roles; r.special = s.special; r.ink = s.ink
        let t = s.dark ? w.tintNight : w.tintDay
        r.bg = s.bg == 0 ? 0 : mixc(s.bg, t, w.a)
        r.sky0 = mixc(s.sky0, t, w.a); r.sky1 = mixc(s.sky1, t, w.a); r.sky2 = mixc(s.sky2, t, w.a)
        r.ground = w.hasGround ? mixc(s.ground, w.ground, w.ga) : mixc(s.ground, t, w.a * 0.45)
        r.hill = w.hasGround ? mixc(s.hill, w.hill, w.ga) : mixc(s.hill, t, w.a * 0.45)
        r.sun = w.sun ? s.sun : nil; r.moon = w.sun ? s.moon : nil; r.stars = w.sun ? s.stars : 0
        r.clouds = max(s.clouds, w.clouds); r.fx = w.fx
        return r
    }
    /// a(0~1)만큼 c1 쪽으로 섞은 색(0xFFRRGGBB).
    static func mixc(_ c0: UInt32, _ c1: UInt32, _ a0: Double) -> UInt32 {
        let a = max(0, min(1, a0)); var out: UInt32 = 0xFF000000
        for sh: UInt32 in [16, 8, 0] {
            let v = Double((c0 >> sh) & 255) * (1 - a) + Double((c1 >> sh) & 255) * a
            out |= UInt32(max(0, min(255, v.rounded()))) << sh
        }
        return out
    }

    /// 칸의 자리별 연기를 고른 친구 셋에 입힌다. 전용 동작이 있는 친구는 칸의 special 로 자기 자리의 연기를 바꾼다(말풍선은 자리의 것을 이어받는다).
    static func cast(_ sc: Script, _ s: Slot, _ ids: [String]) -> [Actor] {
        let xs = s.kind == "sleep" ? sc.xs : sc.x
        var out: [Actor] = []
        for i in 0..<3 {
            let r = s.roles[i], a = Actor(); a.id = ids[i]
            if let sp = s.special[ids[i]] {
                a.tr = sp.enumerated().map { (j, q) -> Seg in
                    let g = Seg(); g.t0 = q.t0 + (j == 0 ? r.t0 : 0); g.t1 = q.t1; g.x0 = xs[i]; g.x1 = xs[i]; g.hop = q.hop; g.hz = q.hz; g.k = q.k; g.p = q.p; g.f = q.f; g.fx = q.fx; g.say = q.say
                    if j == 0 && g.say.isEmpty { g.say = r.say }
                    return g
                }
            } else {
                let g = Seg(); g.t0 = r.t0; g.t1 = Double(sc.dur); g.x0 = xs[i]; g.x1 = xs[i]; g.k = s.kind; g.p = r.p; g.hop = r.hop; g.hz = r.hz; g.fx = r.fx; g.say = r.say
                a.tr = [g]
            }
            out.append(a)
        }
        return out
    }

    // ───────────── 시각 t(ms) 의 모습 ─────────────
    /// 전체 진하기: 끝나기 fade ms 전부터 서서히 사라지고, dur 이 지나면 0.
    static func alpha(_ sc: Script, _ t: Double) -> Double {
        if t >= Double(sc.dur) { return 0 }
        if t <= Double(sc.dur - sc.fade) { return 1 }
        return max(0, min(1, (Double(sc.dur) - t) / Double(max(1, sc.fade))))
    }
    /// 배경의 진하기: 전체 진하기를 부드럽게(ease) 다듬은 값.
    static func bgAlpha(_ sc: Script, _ t: Double) -> Double { let a = alpha(sc, t); return a * a * (3 - 2 * a) }
    /// 글 · 친구 · 해/달의 진하기: 사라지는 구간의 앞쪽 절반에 먼저 사라진다.
    static func fgAlpha(_ sc: Script, _ t: Double) -> Double { let a = max(0, min(1, (alpha(sc, t) - 0.5) / 0.5)); return a * a * (3 - 2 * a) }
    static func done(_ sc: Script, _ t: Double) -> Bool { t >= Double(sc.dur) }
    /// 해의 높이(하늘 기준 0~1): 처음→끝으로 천천히 움직인다. 해가 없으면 -1.
    static func sunY(_ s: Slot, _ t: Double, _ sc: Script) -> Double {
        guard let sun = s.sun else { return -1 }
        let u = max(0, min(1, t / Double(max(1, sc.dur - sc.fade)))), e = u * u * (3 - 2 * u)
        return sun[1] + (sun[2] - sun[1]) * e
    }

    private static let sayMs = 1700.0
    static func at(_ a: Actor, _ t: Double) -> St {
        var r = St(); r.id = a.id
        guard let first = a.tr.first else { return r }
        if t < first.t0 { r.on = true; r.x = first.x0; r.k = first.k; r.face = first.f; r.pose = first.p; r.alpha = 0; return r }
        var cur = a.tr[a.tr.count - 1]
        for s in a.tr where t >= s.t0 && t < s.t1 { cur = s; break }
        r.on = true; r.k = cur.k; r.pose = cur.p; r.face = cur.f; r.fx = t >= cur.t0 && t < cur.t1 + 1 ? cur.fx : ""
        let span = max(1, cur.t1 - cur.t0), u = max(0, min(1, (t - cur.t0) / span))
        r.x = cur.x0 + (cur.x1 - cur.x0) * u; r.segT = (t - cur.t0) / 1000; r.tSec = t / 1000
        if cur.hop > 0 { r.hop = abs(sin(Double.pi * cur.hz * r.segT)) * cur.hop }
        r.alpha = min(1, (t - first.t0) / 320)
        for s in a.tr where !s.say.isEmpty && t >= s.t0 && t - s.t0 < sayMs {          // 말풍선: 말하기 시작한 뒤 1.7초 동안(가장 나중 것)
            r.say = s.say; let ts = t - s.t0; r.sayA = min(1, ts / 160) * min(1, (sayMs - ts) / 260)
        }
        return r
    }
}

/// 오프닝 배경용 '마지막으로 받은 날씨' 보관(안드로이드 OpenWx). 앱이 엔진 장면(/scene)의 답을 받을 때마다 날씨 종류를 적어 두고, 다음에 켤 때 오프닝이 읽는다.
/// 날씨를 지어내지 않는다: 값이 없거나 6시간이 지났으면 빈 글 → 오프닝은 맑은 그림 그대로.
enum OpenWx {
    private static let kWk = "open_wk", kAt = "open_wk_at"
    static let maxAge: TimeInterval = 6 * 3600
    static func save(_ wk: String) {
        guard !wk.isEmpty else { return }
        UserDefaults.standard.set(wk, forKey: kWk); UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: kAt)
    }
    static func read() -> String {
        let at = UserDefaults.standard.double(forKey: kAt), age = Date().timeIntervalSince1970 - at
        if at <= 0 || age < 0 || age > maxAge { return "" }
        return UserDefaults.standard.string(forKey: kWk) ?? ""
    }
}
