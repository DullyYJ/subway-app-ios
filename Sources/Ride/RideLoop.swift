import Foundation
import CoreLocation
import UserNotifications

private let rideSavedKey = "ride.saved"
private let rideMaxAge: Int64 = 30 * 60 * 1000, rideEndGrace: Int64 = 10 * 60 * 1000          // 30분 넘게 갱신 안 된 저장본은 쓰지 않는다 · 도착 예정 + 10분이 지나면 안내를 끝낸다(안드로이드 RideCore.MAX_AGE_MS · END_GRACE_MS)

/// 탑승 안내 루프(안드로이드 RideService + RideCore 의 iOS 판).
/// ★ 원칙(YJ): "모든 계산은 엔진이 한다. 앱은 그림만 그린다."
///  - 앱은 모은 위치(fixes)와 엔진이 준 state 를 그대로 POST /ride-standby 에 보낸다. state 는 해석하지 않고 들고만 있다.
///  - 돌려받은 overlay 는 다이내믹 아일랜드에, alert 는 알림으로 그리고, nextMs 만큼 쉬었다가 다시 보낸다.
///  - 경로 확정(POST /ride/start)으로 받은 state 를 start(stateJson:) 로 넘기면 시작한다(경로 화면은 다음 단계).
@MainActor
final class RideLoop: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = RideLoop()
    static let stepMin: Double = 2.0, stepMax: Double = 8.0, stepDefault: Double = 5.0
    static let sendFix = 12, maxFix = 60

    @Published private(set) var running = false
    @Published private(set) var last = OvState()
    /// 엔진 overlay.share(내 위치 공유 재료) — 탑승 중이고 재료가 있을 때만. 홈 카드의 [내 위치 공유] 버튼과 공유 그림이 쓴다.
    @Published private(set) var share: [String: Any]? = nil
    var hasShare: Bool { share != nil }
    @Published var note = ""
    /// 엔진이 알린 경로 이탈(응답 off:{at, stn}) — 이탈이 시작된 시각(없으면 0)과 그때 경로의 첫 지하철역 이름. 홈 탭이 한 번 묻는다(안드로이드 RideCore.offAt / offStn).
    @Published private(set) var offAt: Int64 = 0
    @Published private(set) var offStn = ""
    /// 결과 카드에 실어 보낼 탑승 사실(안드로이드 RideCore.rideJson / lvJson). 엔진이 준 값을 그대로 옮겨 담을 뿐이다.
    @Published private(set) var rideJson = ""
    /// s320: 다음에 탈 버스 승차 노드 i · 몇 번째 버스 구간 j(없으면 -1) — 엔진 state 의 xw · wait · eta.nodes 를 읽을 뿐이다(안드로이드 RideCore.boardCalc).
    struct Board: Equatable { var i = -1, j = -1 }
    @Published private(set) var board = Board()
    /// 칸별 도착 시각(중간 버스 질문 요청에 싣는다).
    var arrText: String { arrJson }
    private var pendingSwap = ""
    @Published private(set) var lvJson = ""
    private var text = "", rowJson = "", dtJson = "", cur = -1, posJson = "null", arrJson = "null", waitJson = ""
    private var pendingAct = ""
    /// 하차 추천: 한 여정에 한 번만 보낸다(통신이 실패하면 두 번까지 다시). 보낼 때는 엔진이 정한 reco 를 그대로 /reco-text 에 싣는다.
    private var recoSent = false, recoLive = false, recoRetry = 0, rcRetry = false
    /// 설정 > 하차 추천 '상태 확인'이 보여 줄 값: 엔진이 알려 준 도착지 · 도착 시각.
    private(set) var recoInfo: (dest: String, arr: Int64)? = nil
    private var pendingAd: RecoFlow.Ad? = nil, inFlightAd: RecoFlow.Ad? = nil, rcDisAny = false          // 엔진에 아직 못 알린 추천 줄 · 보내는 중인 줄 · 사용자가 처리한 추천
    weak var host: Host? = nil

    private let mgr = CLLocationManager()
    private var stateJson = ""
    private var fixes: [[Any]] = []          // [시각ms, 위도, 경도, 정확도 또는 null]
    private var lastSentTs: Int64 = 0
    private var task: Task<Void, Never>?

    override init() {
        super.init()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyBest
        mgr.distanceFilter = 5
        mgr.activityType = .otherNavigation
    }

    func start(stateJson: String, text: String = "") {
        stop()
        self.stateJson = stateJson; fixes = []; lastSentTs = 0; wakeNow = false
        pendingSwap = ""; board = Board()
        self.text = text; rowJson = ""; dtJson = ""; cur = -1; posJson = "null"; arrJson = "null"; waitJson = ""; pendingAct = ""; recoSent = false; recoLive = false; recoRetry = 0; rcRetry = false; recoInfo = nil; pendingAd = nil; inFlightAd = nil; rcDisAny = false
        rebuild()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        mgr.requestWhenInUseAuthorization()
        mgr.allowsBackgroundLocationUpdates = true            // 다른 앱을 쓰는 동안에도 위치를 받는다(Info.plist UIBackgroundModes: location)
        mgr.pausesLocationUpdatesAutomatically = false
        mgr.showsBackgroundLocationIndicator = true
        mgr.startUpdatingLocation()
        running = true
        PrepWatch.shared.stopForRide()                       // 탑승 안내가 시작되면 출퇴근 준비는 끈다(안드로이드 PrepService.stop)
        save()
        task = Task { [weak self] in await self?.loop() }
    }

    /// 시험용(`-demoRs`): 엔진 없이 견본 overlay 로 탑승 시트를 띄운다.
    func demoShow(_ ov: OvState) { running = true; last = ov }

    func stop() {
        Self.clearSaved()
        task?.cancel(); task = nil
        mgr.stopUpdatingLocation()
        running = false
        LivePosStore.shared.set("")
        rideJson = ""; lvJson = ""; offAt = 0; offStn = ""; board = Board(); pendingSwap = ""
        LiveRide.shared.end(); share = nil
    }

    /// 탑승 중 캐릭터 장면 재료 { here, boarded, key, nodes[{name,isOrigin,isSub,isBus,lineName}] } — 상태에서 이름·종류만 옮겨 담는다(어떤 장면을 보일지는 엔진이 정한다). 없으면 "".
    var sceneJson: String {
        guard running, let st = (try? JSONSerialization.jsonObject(with: Data(stateJson.utf8))) as? [String: Any],
              let eta = st["eta"] as? [String: Any], let nodes = eta["nodes"] as? [[String: Any]] else { return "" }
        var out: [[String: Any]] = []
        for n in nodes.prefix(80) {
            var r: [String: Any] = ["name": String(((n["name"] as? String) ?? "").prefix(24)), "lineName": String(((n["lineName"] as? String) ?? "").prefix(16))]
            if (n["isOrigin"] as? Bool) == true { r["isOrigin"] = true }
            if (n["isSub"] as? Bool) == true { r["isSub"] = true }
            if (n["isBus"] as? Bool) == true { r["isBus"] = true }
            out.append(r)
        }
        if out.count < 2 { return "" }
        let boarded = st["wait"] == nil && (eta["boarded"] as? Bool) != false
        var res: [String: Any] = ["here": max(0, cur), "boarded": boarded, "key": String(((st["tripSig"] as? String) ?? "").prefix(40)), "nodes": out]
        if let x = st["xw"] as? [String: Any], let i = x["i"] as? NSNumber { res["xw"] = i.intValue }          // s500: 환승 대기 중이면 기다리는 탑승 노드 — 장면이 내린 정류장이 아니라 다음 탈것(역 승강장)에서 기다린다(정하는 것은 엔진)
        let e = Self.sceneEta(st["etaMs"]); if e > 0 { res["eta"] = e }          // s456: 도착지 도착 예정(엔진 state.etaMs 마지막 칸, 분 단위) — 홈 브리핑이 그대로 쓴다
        return js(res)
    }
    /// state.etaMs 의 마지막 유효 칸(ms) → 분 단위로 내림. 없으면 0(안드로이드 RideCore.sceneEta — 값을 만들지 않고 옮길 뿐).
    nonisolated static func sceneEta(_ o: Any?) -> Int64 {
        guard let l = o as? [Any] else { return 0 }
        for v in l.reversed() { if let n = v as? NSNumber { let d = n.doubleValue; if d.isFinite, d > 0 { return Int64((d / 60000).rounded(.down)) * 60000 } } }
        return 0
    }
    /// s500 (YJ: "나는 991 탔는데 77로 인식해" — 안드로이드 RideCore.busJson · busNos): 안내가 따라가는 버스 번호를 버스 구간 차례대로 ["991","6"].
    /// 팝업 · 중간 환승에서 고른 번호로 엔진이 바꿔 둔 state.eta.nodes 의 lineName 을 옮겨 담을 뿐 — 결과 카드 · AI 브리핑이 이 번호로 보이게 하는 일은 엔진(result.js resRideBus)이 한다.
    private var busSrc = "", busOut = ""
    private func busJson() -> String { if stateJson != busSrc { busSrc = stateJson; busOut = Self.busNos(stateJson) }; return busOut }
    nonisolated static func busNos(_ state: String) -> String {
        guard state.count >= 3, let o = (try? JSONSerialization.jsonObject(with: Data(state.utf8))) as? [String: Any],
              let eta = o["eta"] as? [String: Any], let nodes = eta["nodes"] as? [Any] else { return "" }
        var out: [String] = [], prev: String? = nil
        for x in nodes {
            let n = x as? [String: Any]
            let bus = (n?["isBus"] as? Bool) == true && (n?["isSub"] as? Bool) != true
            var ln: String? = nil
            if bus { if let v = n?["lineName"] { ln = "\(v)" } else { ln = "null" } }
            if let l = ln, l != prev, out.count < 8 { out.append(String(l.prefix(14))) }
            prev = ln
        }
        guard !out.isEmpty, let d = try? JSONSerialization.data(withJSONObject: out), let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }

    /// 경로 카드 오른쪽 칸([탑승] · [환승])을 눌렀다 — 다음 걸음에 act 로 엔진에 알린다(안드로이드 pendingAct).
    func press() { act("press") }
    /// 엔진에 알릴 행동 한 번(press · undo · open · close · pill · detour — 안드로이드 RideCore.queueAct 와 같다).
    /// 팝업·알림에서 추천을 처리했다 — 엔진이 오버레이의 추천 줄도 같이 지우게 한다(안드로이드 RideService.recoDone).
    func recoDone() { if running { rcDisAny = true; pendingAd = nil; wake() } }
    /// 안드로이드 ovHost.act: 행동을 알리고 5초를 기다리지 않고 바로 한 걸음(탑승 · 되돌리기 · 시트 열고 닫기가 곧바로 먹는다).
    func act(_ a: String) { if ["press", "undo", "open", "close", "pill", "detour"].contains(a) { pendingAct = a; wake() } }
    private var wakeNow = false
    private func wake() { wakeNow = true }
    /// 다음 걸음까지 쉰다 — 0.2초 간격으로 깨어 보며, 행동이 들어오면(wake) 바로 끝낸다.
    private func nap(_ sec: Double) async {
        let end = Date().addingTimeInterval(sec)
        while !Task.isCancelled && !wakeNow && Date() < end { try? await Task.sleep(nanoseconds: 200_000_000) }
        wakeNow = false
    }
    var rowSlot: String { ((try? JSONSerialization.jsonObject(with: Data(rowJson.utf8))) as? [String: Any])?["slot"] as? String ?? "" }
    var rowCan: Bool { (((try? JSONSerialization.jsonObject(with: Data(rowJson.utf8))) as? [String: Any])?["can"] as? Bool) ?? false }

    private func js(_ o: Any?) -> String {
        guard let o = o, !(o is NSNull), JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }
    private func q(_ s: String) -> String { js([s]).dropFirst().dropLast().description }
    private func rebuild() {
        LivePosStore.shared.set(running ? posJson : "")
        let bj = busJson()
        rideJson = "{\"on\":1,\"text\":\(q(text))" + (dtJson.count > 2 ? ",\"dt\":\(q(text))" : "") + (rowJson.count > 2 ? ",\"row\":\(rowJson)" : "") + (bj.count > 2 ? ",\"bus\":\(bj)" : "") + "}"
        lvJson = "{\"cur\":\(cur),\"pos\":\(posJson),\"arr\":\(arrJson)\(waitJson)" + (dtJson.count > 2 ? ",\"dt\":\(dtJson)" : "") + "}"
    }
    /// 걸음 응답에서 탑승 사실(상주 글 · 줄 · 위치 · 도착 시각 · 승차 대기)을 옮겨 담는다.
    private func readFacts(_ m: [String: Any]) {
        if let on = m["ongoing"] as? [String: Any], let t = on["text"] as? String { text = t }
        if let rw = m["row"] as? [String: Any] { rowJson = js(rw) } else { rowJson = "" }
        if let c = m["curIdx"] as? NSNumber { cur = c.intValue }
        if let rc = m["reco"] as? [String: Any] {
            if let arr = (rc["arrMs"] as? NSNumber)?.int64Value { recoInfo = (RecoFlow.str(rc["dest"], 40), arr) }
            if let b = RecoFlow.body(rc) { fireReco(b, loc: Self.recoLoc(rc)) }
        }
        let off = m["off"] as? [String: Any]
        offStn = String(((off?["stn"] as? String) ?? "").prefix(24))          // 역 이름을 먼저 — offAt 을 받아 보는 쪽이 둘을 함께 읽는다
        offAt = (off?["at"] as? NSNumber)?.int64Value ?? 0
        posJson = (m["pos"] as? [String: Any]).map { js($0) } ?? "null"
        arrJson = (m["arr"] as? [Any]).map { js($0) } ?? "null"
        dtJson = (m["dt"] as? [String: Any]).map { js($0) } ?? ""
        waitJson = ""
        if let st = m["state"] as? [String: Any] {
            if let w = st["wait"] as? [String: Any], let i = (w["i"] as? NSNumber)?.intValue, i >= 1 {
                var b = ",\"wait\":{\"i\":\(i)"
                if let la = (w["lat"] as? NSNumber)?.doubleValue, let lo = (w["lng"] as? NSNumber)?.doubleValue {
                    b += ",\"lat\":\(la),\"lng\":\(lo)"
                    if let me = fixes.last, me.count >= 3, let a = me[1] as? Double, let o = me[2] as? Double { b += ",\"me\":[\(a),\(o)]" }
                }
                waitJson = b + "}"
            } else if let x = st["xw"] as? [String: Any], let i = (x["i"] as? NSNumber)?.intValue, i >= 1 { waitJson = ",\"wait\":{\"i\":\(i)}" }
        }
    }

    // MARK: 저장 · 되살림 — 안드로이드 RideService.save · RideCore.restore · deadlineMs
    /// 이 안내를 끝내야 하는 시각(ms): 엔진 state.stops 의 마지막 정류장 도착 예정(fin 이 있으면 그 중 가장 늦은 것, 없으면 가장 늦은 시각) + 10분. 모르면 0(제한 없음).
    nonisolated static func deadline(_ stateJson: String) -> Int64 {
        guard let st = (try? JSONSerialization.jsonObject(with: Data(stateJson.utf8))) as? [String: Any], let stops = st["stops"] as? [[String: Any]] else { return 0 }
        var fin: Int64 = 0, last: Int64 = 0
        for q in stops {
            guard let ms = (q["arrMs"] as? NSNumber)?.int64Value, ms > 0 else { continue }
            if (q["fin"] as? Bool) == true { fin = max(fin, ms) }
            last = max(last, ms)
        }
        let base = fin > 0 ? fin : last
        return base > 0 ? base + rideEndGrace : 0
    }
    private func save() {
        guard running, stateJson.count > 10 else { return }
        UserDefaults.standard.set(js(["state": stateJson, "text": text, "at": Int64(Date().timeIntervalSince1970 * 1000)] as [String: Any]), forKey: rideSavedKey)
    }
    nonisolated static func clearSaved() { UserDefaults.standard.removeObject(forKey: rideSavedKey) }
    /// 앱이 죽었다 다시 켜졌을 때 이어 갈 안내(30분 안 · 시한 안)가 저장돼 있으면 (엔진 state, 상주 글). 없거나 낡았으면 nil.
    nonisolated static func savedRide(now: Date = Date()) -> (state: String, text: String)? {
        guard let s = UserDefaults.standard.string(forKey: rideSavedKey), let m = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any],
              let st = m["state"] as? String, st.count > 10, let at = (m["at"] as? NSNumber)?.int64Value else { return nil }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        if nowMs - at > rideMaxAge { return nil }
        let dl = deadline(st)
        if dl > 0 && nowMs > dl { return nil }
        return (st, (m["text"] as? String) ?? "")
    }

    // MARK: 위치 모으기
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        let add: [[Any]] = locs.map { l in
            [Int64(l.timestamp.timeIntervalSince1970 * 1000), l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy > 0 ? (Int(l.horizontalAccuracy.rounded()) as Any) : (NSNull() as Any)]
        }
        Task { @MainActor in
            self.fixes.append(contentsOf: add)
            if self.fixes.count > RideLoop.maxFix { self.fixes.removeFirst(self.fixes.count - RideLoop.maxFix) }
        }
    }

    // MARK: 걸음(5초마다)
    /// POST /ride-standby 본문 { nowMs, fixes, state } — 위치는 가장 새 sendFix 개만(안드로이드 RideCore.stepBody).
    func stepBody(now: Date = Date()) -> String? {
        if !pendingSwap.isEmpty {                    // s320: 고른 버스의 변경분을 달리는 안내(state)에 끼운다 — 걸음이 도는 중에 바꾸면 그 답이 덮어쓰므로 다음 걸음을 보낼 때 끼운다
            let sw = pendingSwap; pendingSwap = ""
            if !stateJson.isEmpty { stateJson = RideLoop.applySwap(stateJson, sw) }
        }
        let tail = Array(fixes.suffix(RideLoop.sendFix))
        if let ts = tail.last?.first as? Int64 { lastSentTs = ts }
        var b = RideLoopBody.make(nowMs: Int64(now.timeIntervalSince1970 * 1000), fixes: tail, state: stateJson)
        if !pendingAct.isEmpty { b = String(b.dropLast()) + ",\"act\":\(q(pendingAct))}"; pendingAct = "" }
        inFlightAd = pendingAd
        if let ad = pendingAd {
            let nFlag = ad.n ? ",\"n\":1" : ""
            b = String(b.dropLast()) + ",\"rc\":{\"a\":\(q(ad.a)),\"b\":\(q(ad.b)),\"m\":\(q(ad.m)),\"go\":\(q(ad.go))\(nFlag)}}"
        }
        if rcDisAny { b = String(b.dropLast()) + ",\"rcDis\":-1}" }
        if rcRetry { b = String(b.dropLast()) + ",\"rcRetry\":1}"; rcRetry = false }
        return b
    }

    private func loop() async {
        while !Task.isCancelled {
            let dl = Self.deadline(stateJson)          // 안드로이드 RideService: 경로 마지막 도착 예정 + 10분이 지났는데 안 끝났으면 스스로 끝낸다(GPS 를 계속 쓰지 않게)
            if dl > 0 && Int64(Date().timeIntervalSince1970 * 1000) > dl { note = "안내 시간이 지나 안내를 끝냈어요"; stop(); return }
            var wait = RideLoop.stepDefault
            if let body = stepBody() {
                do {
                    let d = try await Net.request("POST", Servers.base + "/ride-standby", body: body)
                    wait = apply(d) ?? wait
                } catch { note = "엔진에 닿지 못했어요: \(error.localizedDescription)" }
            }
            await nap(wait)
        }
    }

    private static func shareFrom(_ o: Any?) -> [String: Any]? {
        guard let m = o as? [String: Any], let t = m["text"] as? String, !t.isEmpty, let st = m["stations"] as? [[String: Any]], !st.isEmpty else { return nil }
        return m
    }

    /// 응답을 읽어 그린다. 돌려주는 값은 다음 호출까지 쉬는 초. 읽지 못하면 nil(state 는 그대로 — 다음 호출에 다시 보낸다).
    @discardableResult
    func apply(_ data: Data) -> Double? {
        guard let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], m["error"] == nil, let st = m["state"] as? [String: Any],
              let sd = try? JSONSerialization.data(withJSONObject: st), let ss = String(data: sd, encoding: .utf8) else { return nil }
        stateJson = ss
        if inFlightAd != nil { pendingAd = nil; inFlightAd = nil }          // 엔진이 추천 줄을 받았다
        fixes.removeAll { (($0.first as? Int64) ?? 0) <= lastSentTs }          // 보낸 위치는 지운다(그 뒤 들어온 것은 남긴다)
        readFacts(m); rebuild()
        let nb = Self.boardCalc(st)
        if nb != board { board = nb }
        last = OvState.from(m["overlay"])
        share = Self.shareFrom((m["overlay"] as? [String: Any])?["share"])
        LiveRide.shared.apply(last)
        if let a = m["alert"] as? [String: Any] { notify(a) }
        if (m["done"] as? Bool) == true { stop(); return nil }
        save()          // 앱이 꺼졌다 켜져도 이어 가도록(안드로이드 RideService.save)
        let nx = (m["nextMs"] as? NSNumber)?.doubleValue ?? RideLoop.stepDefault * 1000
        return max(RideLoop.stepMin, min(RideLoop.stepMax, nx / 1000))
    }

    private static func recoLoc(_ rc: [String: Any]) -> (Double, Double)? {
        guard let lo = rc["loc"] as? [String: Any], let la = (lo["lat"] as? NSNumber)?.doubleValue, let ln = (lo["lng"] as? NSNumber)?.doubleValue else { return nil }
        return (la, ln)
    }
    private func fireReco(_ body: String, loc: (Double, Double)?) {
        guard !recoSent, !recoLive, let host = host else { return }
        recoLive = true
        Task { [weak self] in
            let r = await RecoFlow.send(body: body, host: host, loc: loc)
            guard let self = self else { return }
            self.recoLive = false
            if r.sent { self.recoSent = true; if let ad = r.ad { self.pendingAd = ad; self.rcDisAny = false } }
            else if self.recoRetry < 2 { self.recoRetry += 1; self.rcRetry = true }          // 못 받았으면(통신 실패) 다음 걸음에 엔진이 같은 추천을 다시 판정하게 한다
        }
    }

    // MARK: s320 중간 환승 버스 고르기 — 엔진이 번호마다 만든 변경분(patch)을 달리는 안내(state)에 끼운다(계산 없음)
    /// 고른 번호의 변경분을 다음 걸음에 끼운다. pickMs 가 있으면 그 차를 따라가게 bl.pickMs 로 싣는다.
    @discardableResult
    func busSwap(patch: [String: Any], pickMs: Int64) -> Bool {
        guard var bl = patch["bl"] as? [String: Any] else { return false }
        if pickMs > 0 { bl["pickMs"] = pickMs }
        var p = patch; p["bl"] = bl
        let t = js(p)
        if t.isEmpty { return false }
        pendingSwap = t
        return true
    }
    nonisolated private static func busNode(_ n: [String: Any]) -> Bool { (n["isBus"] as? Bool) == true && (n["isSub"] as? Bool) != true }
    nonisolated private static func line(_ n: [String: Any]) -> String { "\(n["lineName"] ?? "null")" }
    nonisolated static func boardCalc(_ st: [String: Any]) -> Board {
        guard let eta = st["eta"] as? [String: Any], let nodes = eta["nodes"] as? [[String: Any]] else { return Board() }
        var bi = -1
        if let w = st["wait"] as? [String: Any], let i = (w["i"] as? NSNumber)?.intValue { bi = i }
        else if let x = st["xw"] as? [String: Any], let i = (x["i"] as? NSNumber)?.intValue, (x["mode"] as? String) == "bus" { bi = i }
        if bi < 1 || bi >= nodes.count || !busNode(nodes[bi]) { return Board() }
        var j = -1
        for k in 1...bi {
            if !busNode(nodes[k]) { continue }
            let pv = nodes[k - 1]
            if k > 1, busNode(pv), line(pv) == line(nodes[k]), j >= 0 { continue }
            j += 1
        }
        let pb = nodes[bi - 1]
        if bi > 1, busNode(pb), line(pb) == line(nodes[bi]) { return Board() }          // 승차 노드가 아니다(같은 버스를 타는 중)
        return Board(i: bi, j: j)
    }
    /// 변경분 patch {bl, nodes[{i,…}], stops[{i,…}], targets[{nodeIdx,…}]} 를 state 에 끼운다(안드로이드 RideCore.applySwap). 못 읽으면 그대로.
    nonisolated static func applySwap(_ stateJson: String, _ patchJson: String) -> String {
        guard var st = (try? JSONSerialization.jsonObject(with: Data(stateJson.utf8))) as? [String: Any],
              let p = (try? JSONSerialization.jsonObject(with: Data(patchJson.utf8))) as? [String: Any],
              var cfg = st["cfg"] as? [String: Any], var eta = st["eta"] as? [String: Any], let bl = p["bl"] as? [String: Any] else { return stateJson }
        cfg["bl"] = bl
        eta["nodes"] = mergeBy(eta["nodes"], p["nodes"], "i", byPos: true)
        st["stops"] = mergeBy(st["stops"], p["stops"], "i", byPos: false)
        cfg["targets"] = mergeBy(cfg["targets"], p["targets"], "nodeIdx", byPos: false)
        st["cfg"] = cfg; st["eta"] = eta
        if var sbl = st["bl"] as? [String: Any] { sbl.removeValue(forKey: "ms"); sbl.removeValue(forKey: "arr"); st["bl"] = sbl }          // 지난 구간에서 따라간 차 기록은 버린다 — 고른 차를 따라가게
        guard let d = try? JSONSerialization.data(withJSONObject: st), let s = String(data: d, encoding: .utf8) else { return stateJson }
        return s
    }
    /// 목록(dst)의 칸을 변경분(src) 항목의 key 값과 같은 것에 덮어쓴다. byPos 면 key 값을 목록 위치로 본다(노드는 번호 = 위치).
    nonisolated private static func mergeBy(_ dst: Any?, _ src: Any?, _ key: String, byPos: Bool) -> Any? {
        guard var d = dst as? [Any], let s = src as? [Any] else { return dst }
        for x in s {
            guard let m = x as? [String: Any], let kv = (m[key] as? NSNumber)?.intValue else { continue }
            var at = -1
            if byPos { if kv >= 0 && kv < d.count && d[kv] is [String: Any] { at = kv } }
            else { for (n, y) in d.enumerated() { if let ym = y as? [String: Any], (ym[key] as? NSNumber)?.intValue == kv { at = n; break } } }
            guard at >= 0, var hit = d[at] as? [String: Any] else { continue }
            for (k, v) in m where k != key { hit[k] = v }
            d[at] = hit
        }
        return d
    }

    /// 엔진 alert {key, type, title, body, vib} → 알림(같은 key 는 한 번만).
    private var shown = Set<String>()
    private func notify(_ a: [String: Any]) {
        let key = (a["key"] as? String) ?? UUID().uuidString
        guard !shown.contains(key) else { return }
        shown.insert(key)
        let c = UNMutableNotificationContent()
        c.title = (a["title"] as? String) ?? "길동무"
        c.body = (a["body"] as? String) ?? ""
        let loud = RideAlarm.on()
        c.sound = loud ? nil : .default                       // '무음일 때도 소리'를 켰으면 앱이 직접 울린다(겹쳐 두 번 울리지 않게 알림 소리는 뺀다)
        c.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key, content: c, trigger: nil))
        if loud { RideAlarm.ring() }
    }
}

/// 엔진 요청 본문 { nowMs, fixes, state } 짓기(순수 함수 — 시험한다).
enum RideLoopBody {
    static func make(nowMs: Int64, fixes: [[Any]], state: String) -> String {
        guard let fx = try? JSONSerialization.data(withJSONObject: fixes), let fxs = String(data: fx, encoding: .utf8) else { return "{}" }
        return "{\"nowMs\":\(nowMs),\"fixes\":\(fxs),\"state\":\(state.isEmpty ? "null" : state)}"
    }
}
