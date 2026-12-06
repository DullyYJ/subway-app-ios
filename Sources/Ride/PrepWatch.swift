import Foundation
import CoreLocation
import UserNotifications

/// 출퇴근 준비 — 위치 확인 (안드로이드 PrepService.java s490 의 iOS 판).
///
/// 브리핑 알림의 [출근 준비]/[퇴근 준비](앱을 여는 단추) → arm(kind). 출발지 구역(반경 cm_rad, 기본 200m)을 기준으로
///   누를 때 안이면 '나갈 때', 밖이면 '들어올 때' 엔진 POST /commute-brief(eta:1)로 경로 · 소요시간 · 도착시각을 받아 [경로 보기] 알림으로 띄우고 끈다.
///   판정 규칙은 PrepCore, 글 · 경로는 엔진. 여기는 위치 받기 · 알림 · 수명만.
/// ★ 아이폰: '항상 허용' 없이 쓴다 — 단추로 앱이 앞에 열렸을 때 위치 받기를 시작하고(allowsBackgroundLocationUpdates, UIBackgroundModes: location)
///   앱을 내려도 파란 위치 표시와 함께 이어 받는다. 안드로이드의 '계속 떠 있는 알림'은 조용한 알림 한 장(prep.wait, [취소])으로 대신한다.
/// 끄는 때: 결과 알림을 띄움 · [취소] · 90분 지남 · 탑승 안내(RideLoop)가 시작됨. 앱이 완전히 꺼지면 되살리지 않는다(안드로이드 START_NOT_STICKY 와 같다).
@MainActor
final class PrepWatch: NSObject, CLLocationManagerDelegate {
    static let shared = PrepWatch()
    enum Why { static let ok = 0, noPerm = 1, noDest = 2, riding = 3, busy = 4, locOff = 5 }
    static let waitId = "prep.wait", resId = "prep.res"

    private(set) var running = false
    private let mgr = CLLocationManager()
    private var st: PrepCore.St? = nil
    private var kind = "morn"
    private var firing = false, curHigh = false
    private var lastEval: Int64 = 0, lastNote: Int64 = 0, lastNoteText = ""
    private var expTask: Task<Void, Never>? = nil
    private var pendingKind: String? = nil          // 위치 권한을 묻는 중 — 허용되면 이어서 켠다
    private weak var host: Host? = nil

    override init() {
        super.init()
        mgr.delegate = self
        mgr.activityType = .fitness
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    static func noteText(_ why: Int) -> String {
        switch why {
        case Why.noPerm: return "위치 권한이 있어야 출퇴근 준비를 할 수 있어요. 설정 > 길동무 > 위치를 허용해 주세요"
        case Why.locOff: return "위치 기능이 꺼져 있어요. 켜고 다시 눌러 주세요"
        case Why.riding: return "탑승 안내 중이라 출퇴근 준비를 시작하지 않았어요"
        case Why.noDest: return "출퇴근 장소를 먼저 설정해 주세요 (설정 > 출퇴근 브리핑)"
        case Why.busy: return "이미 출퇴근 준비 중이에요"
        default: return "출퇴근 준비를 시작하지 못했어요. 다시 눌러 주세요"
        }
    }

    /// 시작해도 되나. 권한을 아직 안 물었으면 ok(켜면서 묻는다).
    func check(_ kind: String) -> Int {
        if PrepCore.destName(kind).isEmpty { return Why.noDest }
        let a = mgr.authorizationStatus
        if a == .denied || a == .restricted { return Why.noPerm }
        if !CLLocationManager.locationServicesEnabled() { return Why.locOff }
        if RideLoop.shared.running { return Why.riding }
        if running { return Why.busy }
        return Why.ok
    }

    /// 알림 단추([출근 준비]/[퇴근 준비])로 앱이 열렸다 — 켠다. 안 되면 앱 안 한 줄.
    func arm(_ k: String, host h: Host?) {
        if let h = h { host = h }
        let kk = k == "eve" ? "eve" : "morn"
        let r = check(kk)
        if r != Why.ok { say(PrepWatch.noteText(r)); return }
        if mgr.authorizationStatus == .notDetermined {
            pendingKind = kk
            FirstRun.locGate { [weak self] ok in
                guard let self = self else { return }
                if ok { self.mgr.requestWhenInUseAuthorization() } else { self.pendingKind = nil; self.say(PrepWatch.noteText(Why.noPerm)) }
            }
            return
        }
        begin(kk)
    }

    private func say(_ m: String) { host?.say(m) }

    private func begin(_ k: String) {
        kind = k; running = true; firing = false; st = nil; lastEval = 0; lastNote = 0; lastNoteText = ""
        say(k == "eve" ? "퇴근 준비를 시작했어요" : "출근 준비를 시작했어요")
        postWait(k == "eve" ? "퇴근 준비 중" : "출근 준비 중", "위치를 확인하고 있어요")
        expTask?.cancel()
        expTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(PrepCore.maxMs) * 1_000_000)
            if !Task.isCancelled { self?.finish("expire") }
        }
        Task { await self.locate() }
    }

    /// 구역 중심: 엔진이 장소 이름으로 찾아 준 출발지 좌표 → 못 받으면 저장해 둔 좌표. 출발지가 비면(현재 위치 기준) 곧바로 결과.
    private func locate() async {
        let oName = PrepCore.originName(kind)
        if oName.isEmpty { await fire(nil); return }
        var c: (Double, Double)? = nil
        var nm = oName
        let (code, d) = await Net.post(Servers.base + "/commute-brief", CmCore.briefBody(kind: kind, nowMs: PrepWatch.nowMs(), gps: nil), timeout: 10)
        guard running else { return }
        if code == 200, let rt = CmCore.parseRoute(d) { c = (rt.0.lat, rt.0.lng); if !rt.0.name.isEmpty { nm = rt.0.name } }
        if c == nil, let g = CmCore.placeGeo(PrepCore.originKey(kind)) { c = (g.0, g.1) }
        guard let o = c else { await fire(nil); return }                    // 좌표를 모른다 — 판정 없이 결과
        let s = PrepCore.arm(kind, nm, o.0, o.1, CmCore.rad(), PrepWatch.nowMs())
        st = s
        UserDefaults.standard.set(PrepCore.save(s), forKey: PrepCore.kState)
        postWait(PrepCore.title(s), PrepCore.waitText(s))
        request(-1, force: true)
    }

    /// 거리에 맞춰 정밀도를 (다시) 건다 — 바뀔 때만.
    private func request(_ d: Double, force: Bool = false) {
        let hi = PrepCore.highAcc(d)
        if !force && hi == curHigh { return }
        curHigh = hi
        mgr.desiredAccuracy = hi ? kCLLocationAccuracyBest : kCLLocationAccuracyNearestTenMeters
        mgr.distanceFilter = hi ? 10 : 30
        mgr.allowsBackgroundLocationUpdates = true            // 앱을 내려도 이어 받는다(Info.plist UIBackgroundModes: location)
        mgr.pausesLocationUpdatesAutomatically = false
        mgr.showsBackgroundLocationIndicator = true
        mgr.startUpdatingLocation()
    }

    private func onFix(_ l: CLLocation) {
        guard running, !firing, var s = st else { return }
        let now = PrepWatch.nowMs()
        if now - lastEval < PrepCore.nextIntervalMs(s.lastD) - 1000 && !PrepCore.expired(s, now) { return }      // 안드로이드 위치 요청 간격과 같게
        lastEval = now
        let r = PrepCore.onFix(&s, l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy >= 0 ? l.horizontalAccuracy : 0, now)
        if r == PrepCore.R.expire { finish("expire"); return }
        if r == PrepCore.R.fire { Task { await fire((l.coordinate.latitude, l.coordinate.longitude)) }; return }
        if r == PrepCore.R.skip { return }
        st = s
        UserDefaults.standard.set(PrepCore.save(s), forKey: PrepCore.kState)
        let t = PrepCore.waitText(s)
        if t != lastNoteText && (now - lastNote >= 60000 || s.mode == PrepCore.modeExit || lastNoteText.hasPrefix("위치를")) { postWait(PrepCore.title(s), t) }
        request(s.lastD)
    }

    /// 결과: 엔진 브리핑(eta:1)을 받아 [경로 보기] 알림으로. 실패하면 기본 글.
    private func fire(_ gps: (Double, Double)?) async {
        if firing { return }
        firing = true
        mgr.stopUpdatingLocation()
        let k = kind
        let g = gps ?? LocationStore.shared.last.map { ($0.coordinate.latitude, $0.coordinate.longitude) }
        let body = CmCore.briefBody(kind: k, nowMs: PrepWatch.nowMs(), gps: g, eta: true)
        var tb: (String, String, String)? = nil
        for _ in 0..<2 where tb == nil {
            let (code, d) = await Net.post(Servers.base + "/commute-brief", body, timeout: 10)
            if code == 200 { tb = CmCore.parseBrief(d) }
        }
        let r = tb ?? (CommuteAlarm.title(k), "브리핑을 받지 못했어요. 앱에서 확인해 보세요", k)
        let c = UNMutableNotificationContent()
        c.title = r.0; c.body = r.1; c.sound = .default
        c.categoryIdentifier = CommuteAlarm.catRes
        c.userInfo = ["cm": r.2, "t": r.0, "b": r.1, "fresh": tb != nil]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: PrepWatch.resId, content: c, trigger: nil))
        finish("fired")
    }

    /// 끈다. why = fired · user · expire · ride · perm
    func finish(_ why: String) {
        guard running else { return }
        mgr.stopUpdatingLocation()
        mgr.allowsBackgroundLocationUpdates = false
        expTask?.cancel(); expTask = nil
        UserDefaults.standard.set("", forKey: PrepCore.kState)
        running = false; st = nil; pendingKind = nil
        let c = UNUserNotificationCenter.current()
        c.removeDeliveredNotifications(withIdentifiers: [PrepWatch.waitId]); c.removePendingNotificationRequests(withIdentifiers: [PrepWatch.waitId])
        if why == "user" { say("출퇴근 준비를 멈췄어요") }
    }
    /// 탑승 안내가 시작되면 끈다.
    func stopForRide() { finish("ride") }

    /// 조용한 대기 알림 한 장(같은 id 로 바꿔 단다) — [취소].
    private func postWait(_ title: String, _ text: String) {
        lastNote = PrepWatch.nowMs(); lastNoteText = text
        let c = UNMutableNotificationContent()
        c.title = title; c.body = text; c.sound = nil
        c.interruptionLevel = .passive                        // 소리 · 화면 켜짐 없이 목록에만
        c.categoryIdentifier = CommuteAlarm.catWait
        c.userInfo = ["prep": kind]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: PrepWatch.waitId, content: c, trigger: nil))
    }

    // MARK: CLLocationManagerDelegate
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        Task { @MainActor in
            guard let k = self.pendingKind, s != .notDetermined else { return }
            self.pendingKind = nil
            if s == .authorizedWhenInUse || s == .authorizedAlways { self.arm(k, host: nil) } else { self.say(PrepWatch.noteText(Why.noPerm)) }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.onFix(l) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}          // 위치가 안 오면 90분 뒤 저절로 끝난다
}
