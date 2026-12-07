import Foundation

/// 시작 화면 직접 광고(안드로이드 s501 AdCore.java 를 옮긴 것) — 순수 계산(UIKit 없음). 서버(GET /app-ad, engine/app-ad.js)가 걸러 준 광고 목록을 읽고,
/// 이번에 켤 때 보여 줄 한 장을 고른다. 그림 내려받기 · 저장 · 그리기는 SplashAd 가 한다.
///   · 그림을 미리 받아 둔 광고만 고른다(켤 때 통신을 기다리지 않는다) · 시작 전/끝난 광고는 고르지 않는다(받아 둔 목록이 오래됐어도)
///   · 하루(한국 날짜) 횟수 제한(cap, 0 = 없음) · 여러 장이면 비중(w)대로 돌아가며
enum AdCore {
    static let kst: Int64 = 9 * 3_600_000

    struct Ad: Equatable {
        var id = "", img = "", link = ""
        var from: Int64 = 0, to: Int64 = 0
        var cap = 3, w = 1
        var bg: UInt32 = 0xFFFFFFFF
    }

    /// 서버 답(JSON) → 광고 목록. 틀린 칸은 버린다(서버가 이미 거르지만 한 번 더). 못 읽으면 빈 목록.
    static func parse(_ json: String) -> [Ad] {
        guard let d = json.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let l = o["ads"] as? [Any] else { return [] }
        var out: [Ad] = []
        for x in l {
            guard let m = x as? [String: Any] else { continue }
            var a = Ad()
            a.id = m["id"] as? String ?? ""
            a.img = m["img"] as? String ?? ""
            a.link = m["link"] as? String ?? ""
            a.from = Int64(num(m["from"], 0)); a.to = Int64(num(m["to"], 0))
            a.cap = Int(max(0, min(20, num(m["cap"], 3))))
            a.w = Int(max(1, min(10, num(m["w"], 1))))
            a.bg = color(m["bg"] as? String ?? "", 0xFFFFFFFF)
            guard a.id.range(of: "^[A-Za-z0-9_.-]{1,40}$", options: .regularExpression) != nil, https(a.img), a.link.isEmpty || https(a.link), a.to > 0, a.from < a.to else { continue }
            out.append(a)
            if out.count >= 5 { break }
        }
        return out
    }

    /// https 주소만(빈칸 · 따옴표 · 꺾쇠 없이). 다른 앱을 여는 주소(itms: · tel: 등)는 받지 않는다.
    static func https(_ u: String) -> Bool { u.count <= 500 && u.range(of: "^https://[^\\s\"'<>\\\\]+$", options: .regularExpression) != nil }

    /// 그림을 저장할 파일 이름 — 같은 광고라도 그림 주소가 바뀌면 새 파일(안드로이드와 같은 자바 hashCode).
    static func file(_ a: Ad) -> String { "ad_" + a.id + "_" + String(UInt32(bitPattern: javaHash(a.img)), radix: 16) + ".img" }
    static func javaHash(_ s: String) -> Int32 {
        var h: Int32 = 0
        for u in s.utf16 { h = h &* 31 &+ Int32(u) }
        return h
    }

    /// 한국 날짜 번호(하루 횟수 세기용).
    static func day(_ now: Int64) -> Int64 {
        let x = now + kst
        return x >= 0 ? x / 86_400_000 : (x - 86_399_999) / 86_400_000
    }

    /// 저장된 횟수 글('날짜|id:n,id:n') → 오늘 횟수(날짜가 다르면 비어 있다).
    static func counts(_ saved: String?, _ day: Int64) -> [String: Int] {
        var m: [String: Int] = [:]
        guard let s = saved, let bar = s.firstIndex(of: "|"), bar > s.startIndex, String(s[..<bar]) == String(day) else { return m }
        for p in s[s.index(after: bar)...].split(separator: ",") {
            guard let c = p.lastIndex(of: ":"), c > p.startIndex, let n = Int(p[p.index(after: c)...]) else { continue }
            m[String(p[..<c])] = n
        }
        return m
    }

    /// 한 번 보여 줬다 — 오늘 횟수를 하나 올린 새 글.
    static func bump(_ saved: String?, _ day: Int64, _ id: String) -> String {
        var m = counts(saved, day)
        m[id, default: 0] += 1
        return String(day) + "|" + m.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
    }

    /// 이번에 보여 줄 광고. have = 그림을 받아 둔 파일 이름들, saved = 횟수 글, rot = 지금까지 보여 준 횟수(돌림 순서).
    /// 시간 안 · 그림 있음 · 오늘 횟수 안 인 것들 가운데 비중(w)대로 rot 번째. 없으면 nil.
    static func pick(_ ads: [Ad], now: Int64, have: Set<String>, saved: String?, rot: Int64) -> Ad? {
        let cnt = counts(saved, day(now))
        var ok: [Ad] = [], sum = 0
        for a in ads {
            if now < a.from || now >= a.to { continue }
            if !have.contains(file(a)) { continue }
            if a.cap > 0, let n = cnt[a.id], n >= a.cap { continue }
            ok.append(a); sum += a.w
        }
        guard sum > 0 else { return nil }
        var k = ((rot % Int64(sum)) + Int64(sum)) % Int64(sum)
        for a in ok { if k < Int64(a.w) { return a }; k -= Int64(a.w) }
        return ok.first
    }

    /// 앞으로 쓸 그림 파일 이름들(지금 · 앞으로 보일 광고) — 나머지 파일은 지운다.
    static func keep(_ ads: [Ad], now: Int64) -> Set<String> { Set(ads.filter { now < $0.to }.map { file($0) }) }

    /// 보안: 그림 크기 검사(안드로이드 sampleFor). 너무 크거나(한 변 8192 · 2400만 화소 넘음) 비율이 광고 칸과 동떨어지면(세로가 가로의 2배 넘음 · 가로가 세로의 8배 넘음) false.
    static func sizeOk(_ w: Int, _ h: Int) -> Bool {
        if w <= 0 || h <= 0 || w > 8192 || h > 8192 || Int64(w) * Int64(h) > 24_000_000 { return false }
        if h > 2 * w || w > 8 * h { return false }
        return true
    }

    private static func num(_ o: Any?, _ d: Double) -> Double { (o as? NSNumber)?.doubleValue ?? d }
    static func color(_ s: String, _ d: UInt32) -> UInt32 {
        guard s.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil, let v = UInt32(s.dropFirst(), radix: 16) else { return d }
        return 0xFF000000 | v
    }
}
