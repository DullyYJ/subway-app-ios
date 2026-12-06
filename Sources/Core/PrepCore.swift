import Foundation

/// 출퇴근 준비 — 출발지 구역 판정 (안드로이드 native/shell/PrepCore.java s490 을 옮긴 것). 위치 · 시계 · 네트워크를 쓰지 않는다(단위 시험).
///
/// 브리핑 알림의 [출근 준비]/[퇴근 준비]를 누르면 그때부터 위치를 확인하고, 출발지 구역(반경 cm_rad, 기본 200m)을 기준으로
///   · 누를 때 구역 안이면 → 구역을 '나가는' 순간 · 밖이면 → '들어오는' 순간 경로 · 소요시간 · 도착시각을 알리고 위치 확인을 끈다.
///   · 출발지를 비워 둔 사람(현재 위치 기준)은 구역이 없으니 곧바로 알린다.
/// 경로 · 소요시간 · 알림 글은 엔진(POST /commute-brief, eta:1)이 만든다. 여기는 거리 · 방향 · 판정 · 대기 글 한 줄 · 저장만.
enum PrepCore {
    static let kState = "prep_state"
    static let maxMs: Int64 = 90 * 60000                  // 대기 최대 90분
    static let modeNone = 0, modeEnter = 1, modeExit = 2
    /// onFix 결과
    enum R { static let wait = 0, fire = 1, skip = 2, expire = 3 }
    static let farM = 2000.0, nearM = 500.0
    static let ivMs: Int64 = 15000, ivFarMs: Int64 = 60000, ivNearMs: Int64 = 10000
    static let hits = 2                                   // 판정 쪽 점이 연속 2번이면 확정(GPS 튐 한 번으로는 울리지 않는다)

    /// 대기 상태. 저장소에 JSON 한 줄로 둔다.
    struct St: Equatable {
        var kind = "morn", name = ""
        var t0: Int64 = 0, exp: Int64 = 0
        var lat = 0.0, lng = 0.0
        var rad = CmCore.radDef, mode = 0, hits = 0
        var lastD = -1.0
    }

    static func arm(_ kind: String, _ name: String?, _ lat: Double, _ lng: Double, _ rad: Int, _ nowMs: Int64) -> St {
        var s = St()
        s.kind = kind == "eve" ? "eve" : "morn"
        s.name = name ?? ""
        s.lat = lat; s.lng = lng; s.rad = rad > 0 ? rad : CmCore.radDef
        s.t0 = nowMs; s.exp = nowMs + maxMs
        return s
    }

    static func hav(_ a1: Double, _ o1: Double, _ a2: Double, _ o2: Double) -> Double {
        let r = 6371000.0, dLa = (a2 - a1) * .pi / 180, dLo = (o2 - o1) * .pi / 180
        let h = sin(dLa / 2) * sin(dLa / 2) + cos(a1 * .pi / 180) * cos(a2 * .pi / 180) * sin(dLo / 2) * sin(dLo / 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }

    /// 위치 한 점. acc = 정확도(m, 모르면 0). 첫 좋은 점이 방향을 정한다 — 첫 점으로는 울리지 않는다.
    /// 정확도가 반경의 절반보다 나쁜 점은 판정에서 뺀다(연속 횟수도 그대로). 거리 ≤ 반경이면 안.
    static func onFix(_ s: inout St, _ lat: Double, _ lng: Double, _ acc: Double, _ nowMs: Int64) -> Int {
        if nowMs >= s.exp { return R.expire }
        if acc > Double(s.rad) / 2.0 { return R.skip }
        let d = hav(s.lat, s.lng, lat, lng)
        s.lastD = d
        let inside = d <= Double(s.rad)
        if s.mode == modeNone { s.mode = inside ? modeExit : modeEnter; s.hits = 0; return R.wait }
        let want = s.mode == modeEnter ? inside : !inside
        s.hits = want ? s.hits + 1 : 0
        return s.hits >= hits ? R.fire : R.wait
    }
    static func expired(_ s: St, _ nowMs: Int64) -> Bool { nowMs >= s.exp }

    /// 다음 위치 간격: 2km 넘게 멀면 60초 · 500m 안이면 10초 · 그 사이(또는 아직 모름) 15초.
    static func nextIntervalMs(_ distM: Double) -> Int64 {
        if distM < 0 { return ivMs }
        if distM > farM { return ivFarMs }
        if distM <= nearM { return ivNearMs }
        return ivMs
    }
    /// 구역 가까이(500m 안)는 고정밀.
    static func highAcc(_ distM: Double) -> Bool { distM >= 0 && distM <= nearM }

    static func dist(_ m: Double) -> String {
        if m < 1000 { return "\(max(10, Int((m / 10).rounded()) * 10))m" }
        return String(format: "%.1fkm", locale: Locale(identifier: "en_US_POSIX"), m / 1000)
    }
    static func title(_ s: St) -> String { s.kind == "eve" ? "퇴근 준비 중" : "출근 준비 중" }
    /// 대기 알림 한 줄.
    static func waitText(_ s: St) -> String {
        let nm = s.name.isEmpty ? "출발지" : s.name
        if s.mode == modeExit { return nm + "에서 출발하면 경로를 알려드려요" }
        if s.mode == modeEnter && s.lastD >= 0 { return nm + "까지 " + dist(s.lastD) + " · 가까워지면 경로를 알려드려요" }
        return "위치를 확인하고 있어요 · " + nm + " 기준으로 경로를 알려드려요"
    }
    static func waitText(_ name: String?, _ distM: Double) -> String {
        var s = St(); s.name = name ?? ""; s.mode = modeEnter; s.lastD = distM
        return waitText(s)
    }

    // MARK: 출발지 · 도착지(엔진 cbPair 와 같은 규칙: 출근 = from→to, 퇴근 = eFrom/eTo 를 하나라도 정했으면 (eFrom||to)→(eTo||from), 아니면 to→from)
    private static func p(_ k: String) -> String { CmCore.place(k).trimmingCharacters(in: .whitespaces) }
    /// 출발지 칸 이름(from · to · eFrom) — 저장된 좌표를 찾을 때 쓴다.
    static func originKey(_ kind: String) -> String {
        if kind != "eve" { return "from" }
        if !p("eFrom").isEmpty || !p("eTo").isEmpty { return !p("eFrom").isEmpty ? "eFrom" : "to" }
        return "to"
    }
    static func destKey(_ kind: String) -> String {
        if kind != "eve" { return "to" }
        if !p("eFrom").isEmpty || !p("eTo").isEmpty { return !p("eTo").isEmpty ? "eTo" : "from" }
        return "from"
    }
    static func originName(_ kind: String) -> String { p(originKey(kind)) }
    static func destName(_ kind: String) -> String { p(destKey(kind)) }

    // MARK: 저장 · 복원
    static func save(_ s: St) -> String {
        "{\"k\":\(Json.q(s.kind)),\"n\":\(Json.q(s.name)),\"t0\":\(s.t0),\"exp\":\(s.exp),\"lat\":\(s.lat),\"lng\":\(s.lng),\"r\":\(s.rad),\"m\":\(s.mode),\"h\":\(s.hits),\"d\":\(Int64(s.lastD.rounded()))}"
    }
    static func load(_ json: String?) -> St? {
        guard let d = (json ?? "").data(using: .utf8), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let la = m["lat"] as? NSNumber, let lo = m["lng"] as? NSNumber, let ex = m["exp"] as? NSNumber else { return nil }
        var s = St()
        s.kind = (m["k"] as? String) == "eve" ? "eve" : "morn"
        s.name = (m["n"] as? String) ?? ""
        s.t0 = (m["t0"] as? NSNumber)?.int64Value ?? 0
        s.exp = ex.int64Value
        s.lat = la.doubleValue; s.lng = lo.doubleValue
        let r = (m["r"] as? NSNumber)?.intValue ?? 0
        s.rad = r > 0 ? r : CmCore.radDef
        let md = (m["m"] as? NSNumber)?.intValue ?? 0
        s.mode = md == modeEnter || md == modeExit ? md : modeNone
        s.hits = max(0, (m["h"] as? NSNumber)?.intValue ?? 0)
        s.lastD = (m["d"] as? NSNumber)?.doubleValue ?? -1
        return s
    }
}
