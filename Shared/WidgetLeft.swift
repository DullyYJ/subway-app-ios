import Foundation

/// 캐릭터 시계 위젯의 '남은 시간' 글 (안드로이드 WidgetLeft.java s485/s486 + WidgetSceneCore 의 lt 부분을 옮긴 것). 앱 · 위젯이 같이 쓴다.
///
/// ★ 원칙: 어느 요일 몇 시가 출근 · 퇴근 · 내 알림인지는 엔진 POST /commute-alarm {op:'wscene', left:true} 의 lt 목록(14일치)이 정한다.
///   여기는 ① 그 요청 본문을 만들고 ② lt 를 읽고 ③ '지금 분 다음 첫 시각'을 골라 "퇴근까지 00시간00분" 글을 만들 뿐이다.
enum WidgetLeft {
    static let base = "https://route-v2.phg0643.workers.dev"
    /// 목록 한 칸: kind = morn(출근) · eve(퇴근) · c(내 알림 — name 이 이름), at = 그 시각(ms).
    struct Ev: Equatable { var kind: String; var at: Int64; var name = "" }
    struct Res: Equatable {
        var toEve: Bool; var minutes: Int64; var label: String
        var span: String { String(format: "%02lld시간%02lld분", minutes / 60, minutes % 60) }
        var line: String { label + " " + span }
        var lines: String { label + "\n" + span }
    }

    /// now(ms) 다음에 오는 첫 시각까지. 없으면 nil(글을 숨긴다). 분 아래는 버린다(시계와 같게).
    static func next(_ nowMs: Int64, _ list: [Ev]) -> Res? {
        let now = (nowMs / 60000) * 60000
        var best: Ev? = nil
        for e in list where e.at > now && (best == nil || e.at < best!.at) { best = e }
        guard let b = best else { return nil }
        let m = (b.at - now) / 60000
        if b.kind == "c" { return Res(toEve: false, minutes: m, label: (b.name.isEmpty ? "일정" : b.name) + "까지") }
        return Res(toEve: b.kind == "eve", minutes: m, label: b.kind == "eve" ? "퇴근까지" : "출근까지")
    }

    static func hasWl(_ wl: String?) -> Bool { guard let w = wl else { return false }; return w.count > 2 && w.hasPrefix("[") && w.count < 1200 }
    private static func q(_ s: String) -> String { "\"" + String(s.prefix(12).filter { $0 != "\"" && $0 != "\\" && ($0.asciiValue ?? 32) >= 32 }) + "\"" }
    /// POST /commute-alarm 본문 — 남은 시간 글만 쓰므로 on:false(출퇴근 장면 목록은 받지 않는다).
    static func reqBody(nowMs: Int64, morn: String, eve: String, days: [Int], wl: String?) -> String {
        "{\"op\":\"wscene\",\"nowMs\":\(nowMs),\"on\":false,\"mOn\":true,\"eOn\":true,\"morn\":\(q(morn)),\"eve\":\(q(eve)),\"days\":[\(days.filter { $0 >= 0 && $0 <= 6 }.map { String($0) }.joined(separator: ","))],\"left\":true"
            + (hasWl(wl) ? ",\"wl\":\(wl!)" : "") + "}"
    }
    /// 이 설정으로 받은 목록인지 가리는 서명.
    static func sig(morn: String, eve: String, days: [Int], wl: String?) -> String {
        var b = "L|\(morn)|\(eve)|"
        for i in 0..<7 { b += days.contains(i) ? "1" : "0" }
        if hasWl(wl) { b += "|w" + wl! }
        return b
    }
    /// 응답의 lt → 목록. 이상하면 nil.
    static func parse(_ d: Data) -> [Ev]? {
        guard let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], (m["ok"] as? Bool) == true, let l = m["lt"] as? [Any] else { return nil }
        var out: [Ev] = []
        for x in l.prefix(240) {
            guard let e = x as? [String: Any], let at = (e["at"] as? NSNumber)?.int64Value, at > 0 else { continue }
            let k = (e["k"] as? String) ?? ""
            if k == "morn" || k == "eve" { out.append(Ev(kind: k, at: at)) }
            else if k == "c" {
                let nm = ((e["nm"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
                out.append(Ev(kind: "c", at: at, name: nm.isEmpty ? "일정" : String(nm.prefix(12))))
            }
        }
        return out
    }
    static func toJson(_ l: [Ev]) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["ok": true, "lt": l.map { e -> [String: Any] in e.kind == "c" ? ["k": "c", "at": e.at, "nm": e.name] : ["k": e.kind, "at": e.at] }])
    }
}
