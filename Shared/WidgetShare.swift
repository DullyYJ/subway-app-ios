import Foundation

/// 앱 ↔ 위젯이 같이 보는 설정(안드로이드 GwCore.configJson 의 left · wl · 출퇴근 시각). 위젯은 앱 저장소를 못 읽으므로 App Group 저장소에 적는다.
/// ★ 무료 Apple ID 사이드로드에서는 App Group 이 서명에 들어가지 않을 수 있다 — 그러면 그룹 폴더가 없고(containerURL nil) 여기는 아무것도 안 한다.
///   (위젯 남은 시간 글이 안 보일 뿐 앱 · 위젯의 다른 기능은 그대로.) 그룹이 켜진 서명이면 그대로 동작한다.
enum WidgetShare {
    static let group = "group.com.dullyyj.subway.ios"
    static var available: Bool { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil }
    static var store: UserDefaults? { available ? UserDefaults(suiteName: group) : nil }

    /// 앱: 남은 시간 글 켬/끔 · 내 알림 목록(JSON) · 출퇴근 시각/요일 을 적는다(안드로이드 wlSync · gwSync).
    static func writeLeft(on: Bool, wl: String) {
        guard let s = store else { return }
        s.set(on, forKey: "left"); s.set(wl, forKey: "wl")
        s.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "at")
    }
    static func writeCommute(morn: String, eve: String, days: [Int], on: Bool) {
        guard let s = store else { return }
        s.set(morn, forKey: "morn"); s.set(eve, forKey: "eve"); s.set(days, forKey: "days"); s.set(on, forKey: "cm")
    }

    /// 위젯: 엔진 /commute-alarm {op:'wscene', left:true} 에 실을 설정 조각. 그룹이 없거나 꺼져 있으면 nil(글 없음).
    static func leftConfig() -> (morn: String, eve: String, days: [Int], wl: String)? {
        guard let s = store, s.bool(forKey: "left") else { return nil }
        return (s.string(forKey: "morn") ?? "07:30", s.string(forKey: "eve") ?? "18:30", (s.array(forKey: "days") as? [Int]) ?? [1, 2, 3, 4, 5], s.string(forKey: "wl") ?? "[]")
    }

    /// 위젯: 엔진에서 받은 lt 목록을 그룹 저장소에 둔다(통신이 안 될 때 · 15분마다 다시 받지 않게).
    static func saveLt(sig: String, data: Data) {
        guard let s = store else { return }
        s.set(sig, forKey: "lt_sig"); s.set(data, forKey: "lt_data"); s.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "lt_at")
    }
    /// 같은 설정으로 받아 둔 목록과 받은 시각(ms). 없으면 nil.
    static func loadLt(sig: String) -> (data: Data, at: Int64)? {
        guard let s = store, s.string(forKey: "lt_sig") == sig, let d = s.data(forKey: "lt_data") else { return nil }
        return (d, (s.object(forKey: "lt_at") as? NSNumber)?.int64Value ?? 0)
    }
}
