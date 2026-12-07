import SwiftUI
import Combine
import CoreLocation

/// 홈 탭 — 안드로이드 HomeCore + ShellActivity 홈 흐름과 같은 순서(계산·문구·모양은 모두 엔진, 앱은 입력 상태를 실어 보내고 그리기만):
///  ① 입력 상태(출발·도착 글자 · 고른 장소 · 눌린 칸 · 후보 원자료)를 POST /screen/home 에 보낸다.
///  ② 지하철 후보는 엔진이 거르고(info.pk.u), 버스정류장·장소 후보는 앱이 받아(/suggest) 엔진에 실어 보낸다.
///  ③ [경로 탐색]: 고른 두 곳의 좌표로 GET /route-v2-app 을 받아 그대로 들고 있다가 POST /screen/result 에 실어, 나온 결과 화면을 홈 화면 아래에 이어 붙인다.
/// 이번 단계에 없는 것: 기준시각 고르기 · 경로 확정(탑승 안내) · 세부경로 시트 · 즐겨찾기 · 홈 카드(AI 승무원 · 혼잡도 · 대화) · 장면.
struct HLoc: Equatable {
    var type = "", name = "", line = "", qname = ""
    var lat = 0.0, lng = 0.0
    var ok: Bool { lat != 0 && lng != 0 && !name.isEmpty }
}

@MainActor
final class HomeModel: ObservableObject {
    static let shared = HomeModel()
    /// 설정의 알림 스위치(np_arrive · np_transfer · np_arrive_reco, "0" 이 끔)를 엔진이 아는 알림 종류 이름들로 펼친 '끈 목록'(안드로이드 RideCore.offKinds).
    static func offKinds() -> [String] {
        let ud = UserDefaults.standard; var o: [String] = []
        if ud.string(forKey: "np_arrive") == "0" { o += ["near_arrive2", "near_arrive", "arrive"] }
        if ud.string(forKey: "np_transfer") == "0" { o += ["transfer2", "transfer"] }
        if ud.string(forKey: "np_arrive_reco") == "0" { o.append("arrive_reco") }
        return o
    }
    /// 지금 찾은 경로가 지나는 노선들(결과 화면 info.sec) — 소통방이 '내가 탈 노선'을 앞에 놓는 재료.
    @Published private(set) var routeSec: [String] = []
    let fav = FavModel()
    @Published var screen: Screen? = nil
    @Published var error: String? = nil
    static let START = 0, DEST = 1
    static let keys = ["start", "dest"]

    var text = ["", ""]
    var loc: [HLoc?] = [nil, nil]
    var active = -1, last = 0
    var gps = false, routing = false
    private var pkU: [HLoc] = []
    private var busRaw: [[[String: Any]]] = [[], []], placeRaw: [[[String: Any]]] = [[], []]
    private var candQ = ["", ""], fetchedQ = ["", ""]
    // 경로 결과(받은 응답을 그대로 들고 있다가 엔진에 다시 보낸다 — 앱은 가공하지 않는다)
    private var routeRaw = "", resTab = "fast", resA = "", resB = ""
    private var resRb: Int64 = 0, resBt: Int64 = -1
    private var baseMs: Int64 = -1                      // -1 = 기준시각을 안 골랐다(지금)
    @Published var showTimePick = false
    @Published var pickDate = Date()
    private var hasRoute: Bool { routeRaw.count > 2 }
    // 결과 카드의 보조 사실(안드로이드 HomeCore.lastQs · ld2Raw · offRaw · alRaw): 지난 탐색 질의(장거리 다른 편 고르기) · 다시 받은 장거리 응답 · 공지/제보 원자료(서버가 준 글 그대로)
    private var lastQs = "", ld2Raw = "", offRaw = "", alRaw = "", noteKey = ""
    private var noteAt: Int64 = 0, notesBusy = false
    private var ldM: [String] = [], ldG: [String] = []                 // 엔진이 만든 '다시 물을 질의'(결과 info.ld)
    private var ldCache: [String: String] = [:]                       // "탐색번호|질의" → 그 편으로 다시 받은 응답
    /// 같은 출발 · 도착을 다시 찾으면 지난 결과를 먼저(안드로이드 routeSwr — 8초 안이면 그대로, 10분 안이면 먼저 보이고 뒤에서 새로).
    private var routeSwr: [String: (rb: Int64, raw: String, at: Date)] = [:]
    /// 받은 경로 응답에 장거리(열차 · 고속 · 시외버스) 경로가 있나 — 있으면 처음 찾은 결과로 고정한다(안드로이드 hasLdRoute).
    private var hasLdRoute: Bool { hasRoute && routeRaw.range(of: "\"longDist\"\\s*:\\s*true", options: .regularExpression) != nil }
    private var seq = 0, seqRoute = 0
    // 탑승 안내(경로 확정): 어느 경로로 확정했는지 기억하고, 탑승 사실(ride · lv)은 RideLoop 가 엔진 답에서 옮겨 둔 것을 쓴다
    private var rideSeq = -1, confirming = false
    private var bag = Set<AnyCancellable>()
    private var riding: Bool { RideLoop.shared.running && rideSeq == seqRoute && RideLoop.shared.rideJson.count > 2 }
    // 홈 카드 묶음(AI 승무원 · 혼잡도 · 실시간 대화): 엔진 /screen/hcards 가 정한 카드를 홈 본문 맨 아래에 붙인다
    private var aiNextAt: Int64 = 0, aiRnd = Double.random(in: 0..<1)
    private var hcKey = "", hcData: Data? = nil

    // 홈 카드의 [같은 길 이야기] — 전체방 최근 글(GET /talks)을 5초마다 받고, 글은 POST /react 로 보낸다(안드로이드 pollHomeTalks / sendHomeTalk)
    private var talkRows: [[Any]] = [], talkIds = Set<String>(), sinceG: Int64 = 0
    private var talkMark: String { "\(talkRows.count):\(sinceG)" }
    func pollTalks() async {
        let url = Servers.board + "/talks" + (sinceG > 0 ? "?since=\(sinceG)&limit=40" : "?limit=30")
        guard let d = try? await Net.request("GET", url, timeout: 6), let o = Json.obj(d) as? [String: Any], (o["ok"] as? Bool) == true, let ts = o["talks"] as? [[String: Any]] else { return }
        let before = talkMark
        let me = UserDefaults.standard.string(forKey: "comm_id") ?? ""
        for m in ts {
            let id = (m["id"] as? String) ?? ((m["id"] as? NSNumber).map { String($0.int64Value) } ?? "")
            if id.isEmpty || talkIds.contains(id) { continue }
            let t = (m["ts"] as? NSNumber)?.int64Value ?? 0
            if t > sinceG { sinceG = t }
            let nick = String((m["nick"] as? String ?? "").prefix(40))
            talkIds.insert(id)
            talkRows.append([nick, String((m["text"] as? String ?? "").prefix(400)), Double(t), (!me.isEmpty && me == nick) ? 1.0 : 0.0, String((m["line"] as? String ?? "").prefix(20)), id])
        }
        if talkRows.count > 300 { talkRows.removeFirst(talkRows.count - 300) }
        if before != talkMark { reloadSoon() }
    }
    func sendTalk(host: Host) {
        let me = UserDefaults.standard.string(forKey: "comm_id") ?? ""
        let t = String((UserDefaults.standard.string(forKey: "field.talk.in") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        if t.isEmpty { return }
        if me.isEmpty { host.say("설정에서 커뮤니티 아이디를 등록하면 글과 제보를 남길 수 있어요"); return }
        Task {
            let bad = await Rules.check("chat", "", [t])
            if !bad.isEmpty { host.say(bad); return }
            host.clearField("talk.in")
            let (st, data) = await Net.post(Servers.board + "/react", Json.text(["nick": me, "text": t]), timeout: 9)
            let body = String(data: data, encoding: .utf8) ?? ""
            let why = st == 200 && body.contains("\"stored\"") ? "" : (st == 0 ? "네트워크가 불안정해요" : (body.contains("filtered") ? "부적절한 표현이 있어 올리지 못했어요" : "잠시 후 다시 시도해 주세요(시간당 한도)"))
            if !why.isEmpty { host.say(why) }
            await pollTalks()
            try? await Task.sleep(nanoseconds: 1_500_000_000); await pollTalks()
        }
    }
    private func hcKeyNow() -> String {
        let fix = LocationStore.shared.last.map { String(format: "%.3f,%.3f", $0.coordinate.latitude, $0.coordinate.longitude) } ?? "-"
        return "\(resTab):\(hasRoute ? seqRoute : -1):\(nowMs() / 60000):\(aiNextAt):\(RideLoop.shared.sceneJson.hashValue):\(RideLoop.shared.hasShare ? 1 : 0):\(talkMark):\(fix)"
    }
    private func hcardsBody() -> String {
        let e = env()
        var b = "{\"cap\":\(Servers.cap),\"f\":{\"now\":\(e.ms),\"tz\":\(-e.tzo),\"th\":\"dark\""
        let sc = RideLoop.shared.sceneJson
        if sc.count > 2 { b += ",\"rd\":\(sc)" }
        if RideLoop.shared.hasShare { b += ",\"sh\":1" }
        if let l = LocationStore.shared.last { b += ",\"gps\":[\(l.coordinate.latitude),\(l.coordinate.longitude)]" } else { b += ",\"gps\":null" }
        b += ",\"r\":\(resultFacts() ?? "null")"
        b += ",\"ai\":{\"nextAt\":\(aiNextAt),\"busy\":false,\"rnd\":\(aiRnd)},\"tk\":{\"m\":\(Json.text(talkRows)),\"fold\":0,\"tzo\":\(e.tzo)}}}"
        return b
    }
    /// 1분마다 홈을 다시 그린다(카드 열쇠에 분이 들어 있다).
    func tick() { if hcKey != hcKeyNow() { reloadSoon() } }
    @Published var dlg: Screen? = nil
    private var pickCtx: (facts: String, ms: [Int64], no: [String], startTxt: String, seq: Int)? = nil
    private var legCtx: (ms: [Int64], no: [String], patch: [String: Any])? = nil          // s320: 중간 환승 버스 고르기 카드가 떠 있을 때(번호마다의 변경분)
    private var legAsked = ""
    private var pending: Task<Void, Never>? = nil

    /// 화면 확인용 실행 인자: -homeDest 명동 → 도착지 칸에 글자를 넣고 시작 · -homeRoute 1 → 서울역→명동 경로까지 자동으로 찾는다
    var demoRoute = false
    init() {
        RideLoop.shared.$lvJson.dropFirst().sink { [weak self] _ in Task { @MainActor in self?.reloadSoon() } }.store(in: &bag)
        RideLoop.shared.$rideJson.dropFirst().sink { [weak self] _ in Task { @MainActor in self?.reloadSoon() } }.store(in: &bag)
        if let d = UserDefaults.standard.string(forKey: "homeDest"), !d.isEmpty { text[1] = d; active = 1; last = 1; candQ[1] = d }
        if UserDefaults.standard.string(forKey: "homeRoute") == "1" {
            loc[0] = HLoc(type: "subway", name: "서울역", line: "1호선", qname: "", lat: 37.5547, lng: 126.9707); text[0] = "서울역"
            loc[1] = HLoc(type: "subway", name: "명동", line: "4호선", qname: "", lat: 37.5609, lng: 126.9863); text[1] = "명동"
            demoRoute = true
        }
        // 켠 직후 빈 홈(입력 없음 · 경로 없음)이면 마지막으로 받은 빈 홈을 먼저 보인다(안드로이드 showCached — 새로 받으면 바꾼다)
        if idle, let c = ScreenCache.shared.get("home|idle") { screen = c }
    }
    private var idle: Bool { text[0].isEmpty && text[1].isEmpty && !hasRoute && active < 0 && !routing }
    func startDemo(host: Host) async {
        if demoRoute { demoRoute = false; await goRoute(host: host); if UserDefaults.standard.string(forKey: "homeDetail") == "1" { openDetail() } }
    }

    // MARK: 요청
    private func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    private func env() -> (ms: Int64, tzo: Int, y: Int, m: Int, d: Int) {
        let now = Date(), c = Calendar.current.dateComponents([.year, .month, .day], from: now)
        return (nowMs(), -(TimeZone.current.secondsFromGMT(for: now) / 60), c.year ?? 2026, (c.month ?? 1) - 1, c.day ?? 1)
    }
    private func homeBody() -> String {
        let e = env()
        let key = active >= 0 ? HomeModel.keys[active] : ""
        var d = "{}"
        if active >= 0 {
            let b = busRaw[active].map { ["n": str($0["nodenm"]).isEmpty ? str($0["nodeName"]) : str($0["nodenm"]), "d": pf($0["dist"])] as [String: Any] }
            let p = placeRaw[active].map { ["n": str($0["place_name"]), "a": str($0["road_address_name"]).isEmpty ? str($0["address_name"]) : str($0["road_address_name"])] as [String: Any] }
            d = Json.text(["b": b, "p": p])
        }
        return "{\"cap\":\(Servers.cap),\"f\":{\"start\":\(Json.q(text[0])),\"dest\":\(Json.q(text[1])),\"active\":\(Json.q(key)),"
            + "\"startSet\":\(loc[0] != nil),\"destSet\":\(loc[1] != nil),\"gps\":\(gps),\"rs\":\(routing),"
            + "\"base\":{\"ms\":\(baseMs >= 0 ? String(baseMs) : "null"),\"tzo\":\(e.tzo),\"today\":[\(e.y),\(e.m),\(e.d)],\"now\":\(e.ms)}},\"d\":\(d)}"
    }
    private func resultFacts() -> String? {
        guard hasRoute else { return nil }
        let e = env()
        var f = "{\"data\":\(routeRaw),\"tab\":\(Json.q(resTab)),\"a\":\(Json.q(resA)),\"b\":\(Json.q(resB)),\"bt\":\(resBt >= 0 ? String(resBt) : "null"),\"rb\":\(resRb)"
        if ld2Raw.count > 2 { f += ",\"ld2\":\(ld2Raw)" }
        if offRaw.count > 2 { f += ",\"off\":\(offRaw)" }
        if alRaw.count > 2 { f += ",\"al\":\(alRaw)" }
        if let d = loc[1], d.ok { f += ",\"dl\":{\"la\":\(d.lat),\"lo\":\(d.lng),\"n\":\(Json.q(d.name))}" }
        if let s = loc[0], s.ok { f += ",\"me\":[\(s.lat),\(s.lng)]" }
        f += ",\"now\":\(e.ms),\"tz\":\(-e.tzo),\"th\":\"dark\",\"fav\":1"
        if riding { f += ",\"ride\":\(RideLoop.shared.rideJson)" + (RideLoop.shared.lvJson.count > 2 ? ",\"lv\":\(RideLoop.shared.lvJson)" : "") }
        return f + "}"
    }
    private func resultBody() -> String? {
        guard let f = resultFacts() else { return nil }
        return "{\"cap\":\(Servers.cap),\"r\":\(f)}"
    }
    // 세부경로 시트(안드로이드 openDetailSheet): 같은 사실에 view:detail 과 펼친 구간 번호를 실어 묻는다
    @Published var showDetail = false
    @Published var detail: Screen? = nil
    private var detOpen = Set<Int>()
    private var navKakao: [String]? = nil, navNaver: [String]? = nil
    /// 카카오맵 · 네이버지도 길찾기 앱을 열고, 앱이 없으면 웹 주소로(안드로이드 openNav). 허용된 앱 주소 모양만 연다.
    private func openNav(_ u: [String]?, host: Host) {
        guard let u = u else { return }
        let okApp = u[0].count < 1024 && !u[0].contains(" ") && (u[0].hasPrefix("kakaomap://route?") || u[0].hasPrefix("nmap://route/public?") || u[0].hasPrefix("nmap://route/walk?"))
        let web = URL(string: u[1]).flatMap { $0.scheme == "https" ? $0 : nil }
        if okApp, let app = URL(string: u[0]) {
            UIApplication.shared.open(app, options: [:]) { ok in if !ok, let w = web { UIApplication.shared.open(w) } }
        } else if let w = web { UIApplication.shared.open(w) }
    }
    func openDetail() { detOpen = []; detail = nil; showDetail = true; Task { await loadDetail() } }
    func closeDetail() { showDetail = false }
    func loadDetail() async {
        guard let f = resultFacts() else { return }
        // view · open 은 r 안에 들어간다(안드로이드 HomeCore.detailRequest 와 같다)
        let body = "{\"cap\":\(Servers.cap),\"r\":\(f.dropLast()),\"view\":\"detail\",\"open\":[\(detOpen.sorted().map(String.init).joined(separator: ","))]}}"
        if let d = try? await Net.request("POST", Servers.base + "/screen/result", body: body, timeout: 16), let s = try? Screen.parse(d) {
            detail = s
            let nav = (s.raw["info"] as? [String: Any])?["nav"] as? [String: Any]
            func pair(_ o: Any?) -> [String]? { if let a = o as? [String], a.count == 2 { return a }; return nil }
            navKakao = pair(nav?["kakao"]); navNaver = pair(nav?["naver"])
        }
    }
    private func detailAct(_ v: String, host: Host) {
        if v == "rd.close" { closeDetail() }
        else if v == "rd.confirm" { confirm(host: host) }
        else if v == "rd.stop" { if riding { stopRide(host: host); closeDetail() } }
        else if v == "rd.kakao" { openNav(navKakao, host: host) }
        else if v == "rd.naver" { openNav(navNaver, host: host) }
        else if v.hasPrefix("rd.tg."), let i = Int(v.dropFirst(6)), i >= 0, i < 40 {
            if detOpen.contains(i) { detOpen.remove(i) } else { detOpen.insert(i) }
            Task { await loadDetail() }
        } else { host.say("이 기능은 다음 단계에서 연결돼요") }
    }

    private func str(_ o: Any?) -> String {
        if let s = o as? String { return s }
        if let n = o as? NSNumber { let d = n.doubleValue; return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d) }
        return ""
    }
    private func pf(_ o: Any?) -> Double {
        if let n = o as? NSNumber { return n.doubleValue }
        if let s = o as? String { return Double(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }

    // MARK: 화면 받기
    func load() async {
        seq += 1; let my = seq
        if aiNextAt == 0 { aiNextAt = nowMs() + 5 * 60 * 1000 }
        let hb = homeBody(), rb = resultBody()
        let ck = hcKeyNow(), cb: String? = ck == hcKey ? nil : hcardsBody()
        async let hd: Data? = try? await Net.request("POST", Servers.base + "/screen/home", body: hb, timeout: 10)
        async let rd: Data? = rb == nil ? nil : (try? await Net.request("POST", Servers.base + "/screen/result", body: rb, timeout: 16))
        async let cd: Data? = cb == nil ? nil : (try? await Net.request("POST", Servers.base + "/screen/hcards", body: cb, timeout: 15))
        let (h, r, c) = await (hd, rd, cd)
        if my != seq { return }
        if let h = h { UnknownKinds.dump("home-screen.json", h) }
        if let c = c { UnknownKinds.dump("home-hcards.json", c) }
        if cb != nil, let c = c, Json.isObject(c) { hcKey = ck; hcData = c }
        guard let h = h else { if screen == nil { error = "홈 화면을 받지 못했어요" }; return }
        var sec: [String] = []
        if let r = r, let ro = Json.obj(r) as? [String: Any], let l = (ro["info"] as? [String: Any])?["sec"] as? [Any] { sec = l.compactMap { $0 as? String } }
        if sec != routeSec { routeSec = sec }
        if let r = r, let ld = ((Json.obj(r) as? [String: Any])?["info"] as? [String: Any])?["ld"] as? [String: Any] {
            ldM = (ld["m"] as? [Any] ?? []).map { $0 as? String ?? "" }; ldG = (ld["g"] as? [Any] ?? []).map { $0 as? String ?? "" }
        } else if r != nil { ldM = []; ldG = [] }
        if hasRoute { maybeFetchNotes() }
        if let s = merged(h, [r, hcData]) { screen = s; error = nil; readInfo(h); if idle { ScreenCache.shared.put("home|idle", s) } }
        else { error = "홈 화면을 읽지 못했어요" }
    }

    /// 홈 화면 아래에 결과 화면의 본문을 이어 붙인다(안드로이드 ShellCore.mergeBodies).
    private func merged(_ h: Data, _ rs: [Data?]) -> Screen? {
        guard var ho = (try? JSONSerialization.jsonObject(with: h)) as? [String: Any], var body = ho["body"] as? [[String: Any]] else { return try? Screen.parse(h) }
        for r in rs {
            guard let r = r, let ro = (try? JSONSerialization.jsonObject(with: r)) as? [String: Any], (ro["ok"] as? Bool) != false,
                  let rbody = ro["body"] as? [[String: Any]] else { continue }
            body += rbody
            if ho["sw"] == nil, let sw = ro["sw"] { ho["sw"] = sw }
        }
        ho["body"] = body
        guard let d = try? JSONSerialization.data(withJSONObject: ho) else { return try? Screen.parse(h) }
        return try? Screen.parse(d)
    }

    private func readInfo(_ h: Data) {
        pkU = []
        guard let o = (try? JSONSerialization.jsonObject(with: h)) as? [String: Any], let info = o["info"] as? [String: Any],
              let pk = info["pk"] as? [String: Any], let u = pk["u"] as? [[String: Any]] else { return }
        pkU = u.map { HLoc(type: "subway", name: str($0["name"]), line: str($0["line"]), qname: "", lat: pf($0["lat"]), lng: pf($0["lng"])) }
    }

    func reloadSoon(_ ms: UInt64 = 0) {
        pending?.cancel()
        pending = Task { if ms > 0 { try? await Task.sleep(nanoseconds: ms * 1_000_000) }; if !Task.isCancelled { await load() } }
    }

    // MARK: 입력 · 후보
    /// 입력칸 글자가 바뀜 — 직접 친 글자는 아직 '고른 장소'가 아니다(글을 고치면 고른 장소가 풀린다).
    func typed(_ key: String, _ v: String) {
        guard let f = HomeModel.keys.firstIndex(of: key) else { return }
        if v == text[f] && active == f { return }
        if v != text[f] { text[f] = v; loc[f] = nil }
        active = f; last = f
        let q = norm(text[f])
        if q != candQ[f] { candQ[f] = q; busRaw[f] = []; placeRaw[f] = [] }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            await load()                                   // 지하철 후보는 엔진이 바로 거른다
            await fetchCands(f)                            // 버스 · 장소 후보는 받아 와서 한 번 더
        }
    }

    private func norm(_ s: String) -> String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return String(t.prefix(60)) }
    private func enc(_ s: String) -> String {
        var cs = CharacterSet.alphanumerics; cs.insert(charactersIn: "-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: cs) ?? s
    }
    private func suggest(_ kind: String, _ q: String, direct: String) async -> Data? {
        if let d = try? await Net.request("GET", Servers.base + "/suggest?k=\(kind)&q=\(enc(q))", timeout: 5), !d.isEmpty { return d }
        return try? await Net.request("GET", direct, timeout: 6)
    }
    private func fetchCands(_ f: Int) async {
        let q = norm(text[f])
        guard q.count >= 2, q != fetchedQ[f] else { return }
        fetchedQ[f] = q
        let busDirect = Servers.bus + "/tago?url=" + enc("https://apis.data.go.kr/1613000/BusSttnInfoInqireService/getSttnNoList?serviceKey=&nodeNm=\(enc(q))&_type=json")
        let placeDirect = Servers.news + "/kakao-local?path=" + enc("search/keyword.json") + "&qs=" + enc("query=\(enc(q))&size=5")
        async let bd = suggest("b", q, direct: busDirect)
        async let pd = suggest("p", q, direct: placeDirect)
        let (b, p) = await (bd, pd)
        guard norm(text[f]) == q else { return }          // 그 사이 글이 바뀌었으면 버린다
        busRaw[f] = parseBus(b); placeRaw[f] = parsePlaces(p)
        if !busRaw[f].isEmpty || !placeRaw[f].isEmpty { await load() }
    }
    private func parseBus(_ d: Data?) -> [[String: Any]] {
        guard let d = d, let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let items = (((o["response"] as? [String: Any])?["body"] as? [String: Any])?["items"]) as? [String: Any] else { return [] }
        let it = items["item"]
        let l: [[String: Any]] = (it as? [[String: Any]]) ?? ((it as? [String: Any]).map { [$0] } ?? [])
        return Array(l.prefix(5))
    }
    private func parsePlaces(_ d: Data?) -> [[String: Any]] {
        guard let d = d, let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let docs = o["documents"] as? [[String: Any]] else { return [] }
        return Array(docs.filter { pf($0["x"]) != 0 && pf($0["y"]) != 0 }.prefix(5))
    }

    /// 후보 고르기(kind u 지하철 · b 버스정류장 · p 장소) — 안드로이드 HomeCore.choose.
    private func choose(_ kind: Character, _ idx: Int) -> Bool {
        let f = active >= 0 ? active : last
        var l = HLoc()
        if kind == "u" {
            guard idx >= 0, idx < pkU.count, !pkU[idx].name.isEmpty else { return false }
            l = pkU[idx]
        } else if kind == "b" {
            guard idx >= 0, idx < busRaw[f].count else { return false }
            let s = busRaw[f][idx]
            l.type = "bus"; l.name = str(s["nodenm"]).isEmpty ? str(s["nodeName"]) : str(s["nodenm"])
            l.lat = pf(s["gpslati"] ?? s["gpsLati"]); l.lng = pf(s["gpslong"] ?? s["gpsLong"])
        } else if kind == "p" {
            guard idx >= 0, idx < placeRaw[f].count else { return false }
            let s = placeRaw[f][idx]
            l.type = "address"; l.name = str(s["place_name"]); l.lat = pf(s["y"]); l.lng = pf(s["x"])
        } else { return false }
        if l.name.isEmpty { return false }
        text[f] = l.name; loc[f] = l
        candQ[f] = l.name; fetchedQ[f] = l.name; busRaw[f] = []; placeRaw[f] = []
        pkU = []; active = -1
        return true
    }

    // MARK: 노선도 탭에서 정한 출발·도착(안드로이드 HomeCore.setStation / setBusStop)
    func setPlace(_ f: Int, type: String, name: String, line: String, lat: Double, lng: Double) {
        var l = HLoc(); l.type = type; l.name = name; l.line = line; l.lat = lat; l.lng = lng
        loc[f] = l; text[f] = name; candQ[f] = name; fetchedQ[f] = name; busRaw[f] = []; placeRaw[f] = []; pkU = []
        if f == HomeModel.START { loc[1] = nil; text[1] = ""; candQ[1] = ""; fetchedQ[1] = ""; busRaw[1] = []; placeRaw[1] = [] }
        if active == f { active = -1 }
        last = f
        reloadSoon()
    }
    var bothSet: Bool { loc[0]?.ok == true && loc[1]?.ok == true }
    var isRouting: Bool { routing }
    var isRiding: Bool { riding }
    /// 좌우 밀기를 써도 되는가(안드로이드: 경로가 확정되어 결과 카드가 떠 있고 탑승 중이 아닐 때만).
    var swipeOK: Bool { hasRoute && !riding }
    func favCur() -> (String, String, String, String) {
        let a = hasRoute ? resA : text[0], b = hasRoute ? resB : text[1]
        let l0 = loc[0], l1 = loc[1]
        return (a, b, l0 != nil && l0!.type == "subway" && l0!.name == a ? l0!.line : "", l1 != nil && l1!.type == "subway" && l1!.name == b ? l1!.line : "")
    }
    func clearRoute() { routeRaw = ""; ld2Raw = ""; lastQs = ""; reloadSoon() }
    // s500 환승역(출퇴근 [출근하기] — 안드로이드 HomeCore.setVia · viaNow · withVia): 그때의 출발 · 도착 칸이 그대로일 때만 경로 질의에 &via= 를 싣는다(바꾸기 · 다시 고르기면 자연히 빠진다).
    private var via = "", viaS: HLoc? = nil, viaD: HLoc? = nil
    func setVia(_ nm: String) { via = String(nm.trimmingCharacters(in: .whitespaces).prefix(30)); viaS = loc[0]; viaD = loc[1] }
    var viaNow: String { !via.isEmpty && loc[0] != nil && loc[0] == viaS && loc[1] == viaD ? via : "" }
    private var snap: (loc: [HLoc?], text: [String])? = nil
    func pickSnap() { snap = (loc, text) }
    func pickRestore(_ startName: String) {
        guard let sn = snap else { return }
        snap = nil
        guard let l = loc[0], l.type == "bus", l.name == startName else { return }
        loc = sn.loc; text = sn.text; candQ = [text[0], text[1]]; fetchedQ = candQ; reloadSoon()
    }
    func pickDone() { snap = nil }
    func searchRoute(host: Host) { Task { await goRoute(host: host) } }

    // MARK: 눌림
    func call(_ v: String, host: Host) {
        if v == "ai.refresh" { aiNextAt = nowMs() + 5 * 60 * 1000; aiRnd = Double.random(in: 0..<1); hcKey = ""; reloadSoon(); return }
        if v == "tk.open" { host.tab = "community"; return }
        if v == "share.loc" { ShareLoc.present(host: host); return }
        if v == "tk.send" { sendTalk(host: host); return }
        if v.hasPrefix("rh.") { result(v, host: host); return }
        if v.hasPrefix("rd.") { detailAct(v, host: host); return }
        if v.hasPrefix("sg."), v.count > 5 {
            let a = Array(v)
            guard a[4] == ".", let idx = Int(String(a[5...])) else { return }
            if choose(a[3], idx) {
                reloadSoon()
                if loc[0]?.ok == true && loc[1]?.ok == true { Task { await goRoute(host: host) } }      // 두 곳이 다 정해지면 [경로 탐색]을 안 눌러도 바로 찾는다
            }
            return
        }
        switch v {
        case "rt.swap":
            text.swapAt(0, 1); loc.swapAt(0, 1)
            busRaw = [[], []]; placeRaw = [[], []]; candQ = [norm(text[0]), norm(text[1])]; fetchedQ = candQ; pkU = []; active = -1
            reloadSoon()
        case "rt.gps":
            if gps { return }
            Task { await detectGps(host: host) }
        case "rt.go", "rt.enter":
            if text[0].trimmingCharacters(in: .whitespaces).isEmpty || text[1].trimmingCharacters(in: .whitespaces).isEmpty {
                if v == "rt.go" { host.say("출발지와 도착지를 입력해 주세요") }
                return
            }
            active = -1
            Task { await goRoute(host: host) }
        case "bt.pick":
            if riding { host.say("탑승 안내 중에는 바꿀 수 없어요"); return }
            pickDate = baseMs >= 0 ? Date(timeIntervalSince1970: Double(baseMs) / 1000) : Date()
            showTimePick = true
        case "bt.now":
            baseMs = -1
            reloadSoon()
        default: break
        }
    }

    private func detectGps(host: Host) async {
        let store = LocationStore.shared
        if store.last == nil {
            store.start(); gps = true; await load()
            for _ in 0..<16 { if store.last != nil { break }; try? await Task.sleep(nanoseconds: 500_000_000) }
            gps = false
            if store.last == nil { host.say("위치를 알아내지 못했어요. 위치 권한을 확인해 주세요"); await load(); return }
        }
        guard let l = store.last else { return }
        var p = HLoc(type: "gps", name: "내 위치", line: "", qname: "내 위치", lat: l.coordinate.latitude, lng: l.coordinate.longitude)
        p.qname = "내 위치"
        loc[0] = p; text[0] = "내 위치"; candQ[0] = "내 위치"; fetchedQ[0] = "내 위치"; pkU = []
        if active == 0 { active = -1 }
        await load()
        if loc[1]?.ok == true { await goRoute(host: host) }
    }

    // MARK: 경로 찾기
    private func num(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v) }
    private func goRoute(host: Host) async {
        guard let s = loc[0], let d = loc[1], s.ok, d.ok else { host.say("출발지와 도착지를 목록에서 골라 주세요"); return }
        let picked = baseMs >= 0
        let base = picked ? baseMs : nowMs()
        var qs = "SX=\(num(s.lng))&SY=\(num(s.lat))&EX=\(num(d.lng))&EY=\(num(d.lat))&baseMs=\(base)" + (picked ? "&bf=1" : "")
            + "&SN=\(enc(String((s.qname.isEmpty ? s.name : s.qname).prefix(60))))&EN=\(enc(String((d.qname.isEmpty ? d.name : d.qname).prefix(60))))"
        let vn = viaNow
        if !vn.isEmpty { qs += "&via=" + enc(vn) }          // s500: [출근하기]가 정한 환승역
        let url = Servers.base + "/route-v2-app?" + qs
        let a = s.qname.isEmpty ? text[0] : s.qname, b = text[1]
        let bt: Int64 = picked ? base : -1, rb = nowMs()
        let sk = qs.replacingOccurrences(of: "&baseMs=\\d+", with: "", options: .regularExpression) + (picked ? "&pb=\(base)" : "")
        seqRoute += 1; let my = seqRoute
        // SWR(안드로이드 routeSwr): 같은 출발 · 도착이면 지난 결과를 0초에 먼저 — 8초 안이면 그대로 쓰고, 10분 안이면 뒤에서 새로 받아 조용히 바꾼다
        var shown = false
        if let h = routeSwr[sk] {
            let age = Date().timeIntervalSince(h.at)
            if age < 600 { setRoute(h.raw, a: a, b: b, bt: bt, rb: h.rb); shown = true; await load(); if age < 8 { lastQs = qs; return } }
            else { routeSwr[sk] = nil }
        }
        lastQs = qs
        if !shown { routing = true; rloadShow(); await load() }
        // ① 빠른 응답(&live=0 — 실시간 조회 없음)을 먼저 그리고, 엔진이 '전체를 받아라'(follow.next = full)고 하면 한 번 더(안드로이드 RouteFetchCore · goRoute)
        let d1 = try? await Net.request("GET", url + "&live=0", timeout: 15)
        guard my == seqRoute else { return }
        var fo = Self.follow(d1)
        let draw = (d1?.count ?? 0) > 2 && (fo?["draw"] as? Bool) != false
        let full1 = draw && (fo?["next"] as? String) != "full"
        var on = shown                                             // 이 찾기의 결과가 이미 떠 있나 — 떠 있으면 새 응답은 바꿔 끼우기(보던 탭 그대로)
        if draw, let d1 = d1, full1 || !shown { if await postRoute(d1, my: my, a: a, b: b, bt: bt, rb: rb, sk: full1 ? sk : nil, replace: on, host: host) { on = true } }
        if !draw || (fo?["next"] as? String) == "full" {
            let d2 = try? await Net.request("GET", url, timeout: 30)
            guard my == seqRoute else { return }
            if let d2 = d2, d2.count > 2 { _ = await postRoute(d2, my: my, a: a, b: b, bt: bt, rb: rb, sk: sk, replace: on, host: host); fo = Self.follow(d2) }
            else if !draw {
                routing = false; rload = nil; await load()
                if !shown { host.say("경로를 찾지 못했어요. 잠시 뒤에 다시 해 주세요") }
                return
            }
        }
        if bt < 0 { await retryEstimated(my: my, url: url, fo: fo) }          // 기준시각을 직접 고르지 않았을 때만(고르면 실시간 도착을 못 쓴다)
    }
    /// 응답 맨 앞의 follow 지시(엔진 route-follow.js — 그릴지 · 전체를 더 받을지 · 언제 다시 물을지). 없으면 nil(옛 엔진).
    private static func follow(_ d: Data?) -> [String: Any]? {
        guard let d = d, let o = Json.obj(d) as? [String: Any] else { return nil }
        return o["follow"] as? [String: Any]
    }
    private func setRoute(_ raw: String, a: String, b: String, bt: Int64, rb: Int64) {
        routeRaw = raw; resTab = "fast"; resA = a; resB = b; resBt = bt; resRb = rb; ld2Raw = ""
    }
    /// 받은 경로 응답을 결과로 둔다(안드로이드 postRoute). replace = 같은 찾기의 새 응답 — 보던 탭은 그대로 두고 응답만 바꾼다.
    private func postRoute(_ d: Data, my: Int, a: String, b: String, bt: Int64, rb: Int64, sk: String?, replace: Bool, host: Host) async -> Bool {
        guard my == seqRoute else { return false }
        if my == rideSeq && riding { return false }                // 이 찾기의 결과로 이미 확정했다 — 뒤늦게 온 응답이 확정을 풀지 않게
        guard let raw = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count > 2, raw.hasPrefix("{"), raw.hasSuffix("}") else {
            host.say("경로 응답을 읽지 못했어요"); return false
        }
        if replace && hasRoute { routeRaw = raw; ld2Raw = ""; resRb = rb } else { setRoute(raw, a: a, b: b, bt: bt, rb: rb) }
        if let sk = sk {
            routeSwr[sk] = (rb, raw, Date())
            if routeSwr.count > 12, let old = routeSwr.min(by: { $0.value.at < $1.value.at })?.key { routeSwr[old] = nil }
        }
        routing = false
        await load()
        rload = nil                                                // 결과가 그려진 뒤에 로딩 카드를 닫는다(안드로이드 rloadHideSoon)
        return true
    }
    /// '예상'으로 남은 버스 구간이 있으면 엔진이 준 간격(follow.retry)마다 다시 받아, 엔진이 '나아졌다(follow.better)'고 할 때만 결과를 바꾼다(안드로이드 retryEstimated).
    private func retryEstimated(my: Int, url: String, fo: [String: Any]?) async {
        guard let fo = fo, let delays = fo["retry"] as? [Any], !hasLdRoute else { return }          // 장거리 편이 든 결과는 처음 찾은 것으로 고정
        var miss = (fo["miss"] as? NSNumber)?.intValue ?? 0, applied = (fo["applied"] as? NSNumber)?.intValue ?? 0
        for dv in delays {
            guard miss > 0, let n = dv as? NSNumber else { return }
            try? await Task.sleep(nanoseconds: UInt64(max(1000, min(60000, n.int64Value))) * 1_000_000)
            guard my == seqRoute, hasRoute, !hasLdRoute else { return }
            let u = url.replacingOccurrences(of: "baseMs=\\d+", with: "baseMs=\(nowMs())", options: .regularExpression) + "&pm=\(miss)&pa=\(applied)"
            guard let b = try? await Net.request("GET", u, timeout: 30), my == seqRoute, let f2 = Self.follow(b) else { continue }
            if (f2["better"] as? Bool) == true, let raw = String(data: b, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), raw.hasPrefix("{"), raw.hasSuffix("}") {
                miss = (f2["miss"] as? NSNumber)?.intValue ?? 0; applied = (f2["applied"] as? NSNumber)?.intValue ?? 0
                routeRaw = raw; ld2Raw = ""
                await load()
            }
        }
    }
    /// 결과 카드의 공지 · 지연 제보 줄: 엔진이 알려 준 내 지하철 노선(info.sec)에 대해 서버 원자료를 받아 엔진에 다시 묻는다 — 60초 안에는 다시 받지 않는다(안드로이드 maybeFetchNotes).
    private func maybeFetchNotes() {
        let key = routeSec.joined(separator: ",") + ","
        let now = nowMs()
        guard !notesBusy, hasRoute, !routeSec.isEmpty, key != noteKey || now - noteAt > 60000 else { return }
        notesBusy = true
        let my = seqRoute, alUrl = Servers.board + "/lalerts?lines=" + enc(routeSec.joined(separator: ","))
        Task {
            async let o = try? Net.request("GET", Servers.base + "/line-notices", timeout: 6)
            async let a = try? Net.request("GET", alUrl, timeout: 6)
            let (od, ad) = await (o, a)
            notesBusy = false
            guard my == seqRoute, hasRoute else { return }
            func ok(_ d: Data?) -> String { guard let d = d, d.count < 200000, let t = String(data: d, encoding: .utf8), t.hasPrefix("{") else { return "" }; return t }
            offRaw = ok(od); alRaw = ok(ad); noteKey = key; noteAt = nowMs()
            if !offRaw.isEmpty || !alRaw.isEmpty { reloadSoon() }
        }
    }
    /// 장거리 다른 편(rh.ld.m.<번호> 수단 · rh.ld.g.<번호> 등급): 엔진이 만든 질의를 지난 탐색에 붙여 다시 받아 ld2 로 싣는다(안드로이드 ldReselect).
    private func ldReselect(_ v: String, host: Host) {
        let m = v.hasPrefix("rh.ld.m.")
        guard v.hasPrefix("rh.ld.m.") || v.hasPrefix("rh.ld.g."), let i = Int(v.dropFirst(8)), !lastQs.isEmpty else { return }
        let l = m ? ldM : ldG
        guard i >= 0, i < l.count, l[i].range(of: "^(&ld(Mode|Grade|DepTs)=[A-Za-z0-9%._~-]*){1,3}$", options: .regularExpression) != nil else { return }
        let key = "\(seqRoute)|" + l[i]
        if let c = ldCache[key] { ld2Raw = c; reloadSoon(); return }
        let my = seqRoute, url = Servers.base + "/route-v2-app?" + lastQs + l[i]
        host.say("다른 편을 찾는 중이에요")
        Task {
            let d = try? await Net.request("GET", url, timeout: 30)
            guard my == seqRoute else { return }
            if let d = d, let b = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), b.count > 2, b.hasPrefix("{"), b.hasSuffix("}") {
                ldCache[key] = b; if ldCache.count > 16 { ldCache.removeAll() }
                ld2Raw = b; await load()
            } else { host.say("다른 편을 받지 못했어요") }
        }
    }
    /// 노선 방 보기: 커뮤니티의 실시간소통에서 그 노선 방을 연다(안드로이드 goRoom).
    private func goRoom(_ line: String, host: Host) {
        let ud = UserDefaults.standard
        ud.set(line.isEmpty || line.count > 29 ? "all" : line, forKey: "chat_sel")
        ud.set("chat", forKey: "cc_mode")
        host.tab = "community"
    }

    // MARK: 경로 탐색 로딩 카드(안드로이드 rloadShow — 카드 모양 · 글 · 뛰어가는 캐릭터는 엔진 /screen/dlg kind:rload 가 정한다. 앱은 보이고 숨기기만 한다)
    @Published var rload: Screen? = nil
    private var rloadCache: Screen? = nil
    func rloadPrefetch() async {
        guard rloadCache == nil else { return }
        let body = "{\"cap\":\(Servers.cap),\"f\":{\"kind\":\"rload\"}}"
        if let sc = try? await Net.screen("/screen/dlg", body: body) { rloadCache = sc }
    }
    private func rloadShow() {
        guard let c = rloadCache else { Task { await rloadPrefetch() }; return }          // 아직 못 받았으면 이번엔 카드 없이 — 다음부터
        rload = c
        let mine = seqRoute
        Task { try? await Task.sleep(nanoseconds: 50_000_000_000); if seqRoute == mine { rload = nil } }          // 어떻게 끝나든 50초 뒤엔 닫는다
    }

    /// 결과 화면의 눌림(rh.*): 탭 바꾸기 · 닫기만 이번 단계. 확정 · 세부경로 · 즐겨찾기 · 안내 종료는 다음 단계.
    private func result(_ v: String, host: Host) {
        if v.hasPrefix("rh.tab.") { resTab = String(v.dropFirst(7)); reloadSoon() }
        else if v == "rh.close" { if riding { host.say("경로를 확정해 안내 중이에요. 안내를 끝낸 뒤에 새로 찾을 수 있어요"); return }; clearRoute() }       // 확정한 경로는 닫아서 풀 수 없다 — [안내 종료]나 도착으로만
        else if v.hasPrefix("rh.ld.") { ldReselect(v, host: host) }
        else if v.hasPrefix("rh.room."), let i = Int(v.dropFirst(8)), i >= 0, i < routeSec.count { goRoom(routeSec[i], host: host) }
        else if v == "rh.detail" { openDetail() }
        else if v == "rh.confirm" { confirm(host: host) }
        else if v == "rh.fav" { fav.hostRef = host; fav.show(cur: favCur()) }
        else if v == "rh.stop" { stopRide(host: host) }
        else if v == "rh.slot" { slot(host: host) }
        else { host.say("이 기능은 다음 단계에서 연결돼요") }
    }

    /// 시각 시트의 [확인]: 고른 시각(초는 0)으로 두고, 결과를 보는 중이면 그 시각으로 다시 찾는다.
    func commitBase(host: Host) {
        let t = floor(pickDate.timeIntervalSince1970 / 60) * 60
        baseMs = Int64(t * 1000); showTimePick = false
        if hasRoute, loc[0]?.ok == true, loc[1]?.ok == true { Task { await goRoute(host: host) } } else { reloadSoon() }
    }

    // MARK: 경로 확정 · 탑승 안내 (안드로이드 ShellActivity.startRide / rideCommit)
    private func startBody(_ facts: String, pickMs: Int64 = 0, pickNo: String = "") -> String {
        var f = facts
        let off = HomeModel.offKinds()
        if !off.isEmpty, f.hasSuffix("}") { f = String(f.dropLast()) + ",\"allowed\":{" + off.map { "\(Json.q($0)):false" }.joined(separator: ",") + "}}" }
        if pickMs > 0 { f = String(f.dropLast()) + ",\"pick\":{\"ms\":\(pickMs)" + (pickNo.isEmpty ? "" : ",\"no\":\(Json.q(pickNo))") + "}}" }
        return "{\"cap\":\(Servers.cap),\"r\":\(f)}"
    }
    func confirm(host: Host) {
        guard hasRoute, !riding, !confirming, let facts = resultFacts() else { return }
        confirming = true
        let my = seqRoute
        LocationStore.shared.start()
        host.say("탑승 안내를 준비하고 있어요")
        Task {
            let body = startBody(facts)
            // 첫 구간이 버스면 고를 차가 있는지(/ride/buspick)를 시작 요청과 동시에 묻는다 — 기다림을 늘리지 않는다
            async let st = try? Net.request("POST", Servers.base + "/ride/start", body: body, timeout: 12)
            async let pk = try? Net.request("POST", Servers.base + "/ride/buspick", body: body, timeout: 6)
            let (sd, pd) = await (st, pk)
            confirming = false
            guard my == seqRoute, hasRoute else { return }
            let txt = sd.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if !txt.isEmpty, let pd = pd, let o = Json.obj(pd) as? [String: Any] {
                var ms: [Int64] = [], no: [String] = []
                if let items = (o["info"] as? [String: Any])?["items"] as? [[String: Any]] {
                    for x in items { if let m = (x["ms"] as? NSNumber)?.int64Value { ms.append(m); no.append(x["no"].map { "\($0)" } ?? "") } }
                }
                if (o["ask"] as? Bool) != true, let a = o["auto"] as? [String: Any], let am = (a["ms"] as? NSNumber)?.int64Value, am > 0 {
                    await startPicked(startBody(facts, pickMs: am, pickNo: a["no"].map { "\($0)" } ?? ""), seq: my, host: host); return      // 오는 버스가 하나뿐 — 묻지 않고 그 버스로
                }
                if (o["ask"] as? Bool) == true, !ms.isEmpty, (o["dlg"] as? [String: Any]) != nil, let sc = try? Screen.parse(pd) {
                    pickCtx = (facts, ms, no, txt, my); dlg = sc; return                // 탈 버스 고르기 카드
                }
            }
            commit(txt, seq: my, host: host)
        }
    }
    // s320 (YJ: 중간에 버스로 환승할 때, 추천 버스와 5분 안에 오는 다른 번호가 있으면 사용자가 고르게): 환승 대기 · 승차 대기 중인 버스 구간을 한 번만 엔진에 묻는다(안드로이드 ShellActivity.legAsk · legOpen).
    //   엔진이 고를 것이 있다고 하면(ask) 탈 버스 고르기 카드를 띄우고, 고른 번호의 변경분(엔진이 번호마다 만든 patch)을 달리는 안내에 끼운다. 앱은 계산하지 않는다.
    //   b = RideLoop.$board 가 막 알린 값(@Published 는 값이 들어가기 전에 알리므로 RideLoop.board 를 지금 읽지 않는다).
    func legAsk(host: Host, board b: RideLoop.Board) {
        guard riding, RideLoop.shared.running, hasRoute, b.j >= 0, b.i >= 2, dlg == nil, offCtx == nil, legCtx == nil, pickCtx == nil, var f = resultFacts() else { return }
        let key = "\(seqRoute)#\(b.j)"
        guard key != legAsked else { return }
        legAsked = key
        if f.hasSuffix("}") {
            f = String(f.dropLast()) + ",\"leg\":\(b.j),\"now\":\(nowMs())"
            let arr = RideLoop.shared.arrText
            if arr.count > 2, arr != "null" { f += ",\"arr\":\(arr)" }
            f += "}"
        }
        let body = "{\"cap\":\(Servers.cap),\"r\":\(f)}"
        let my = seqRoute
        Task {
            guard let d = try? await Net.request("POST", Servers.base + "/ride/buspick", body: body, timeout: 7), d.count > 2,
                  let o = Json.obj(d) as? [String: Any], (o["ask"] as? Bool) == true,
                  let patch = (o["leg"] as? [String: Any])?["patch"] as? [String: Any], !patch.isEmpty else { return }
            guard my == seqRoute, riding else { return }
            guard dlg == nil, offCtx == nil, legCtx == nil, pickCtx == nil else { legAsked = ""; return }          // 다른 카드가 떠 있었다 — 다음에 다시 묻는다
            var ms: [Int64] = [], no: [String] = []
            if let items = (o["info"] as? [String: Any])?["items"] as? [[String: Any]] {
                for x in items { if let m = (x["ms"] as? NSNumber)?.int64Value { ms.append(m); no.append(x["no"].map { "\($0)" } ?? "") } }
            }
            guard !ms.isEmpty, (o["dlg"] as? [String: Any]) != nil, let sc = try? Screen.parse(d) else { return }
            legCtx = (ms, no, patch); dlg = sc
        }
    }
    // 경로 이탈 확인(안드로이드 ShellActivity.rerouteAsk): 엔진이 확정한 경로를 크게 벗어났다고 알리면(RideLoop.offAt) 한 번 묻는다.
    //   카드 글 · 단추는 엔진(/screen/dlg kind:offroute) — [역까지 이동]=dl.bp.0(역 이름이 있을 때만) · [다시 찾기]=dl.bp.1 · [계속 안내]=닫기.
    private var offAskedAt: Int64 = 0, offCtx: String? = nil
    /// at = RideLoop.$offAt 이 막 알린 값(@Published 는 값이 들어가기 전에 알리므로 RideLoop.offAt 을 지금 읽지 않는다).
    func rerouteAsk(host: Host, at: Int64) {
        guard riding, RideLoop.shared.running, at > 0, at != offAskedAt, dlg == nil, offCtx == nil else { return }
        offAskedAt = at
        Task {
            let stn = RideLoop.shared.offStn                                       // 이 줄이 돌 때는 값이 이미 들어가 있다
            let body = "{\"cap\":\(Servers.cap),\"f\":{\"kind\":\"offroute\",\"stn\":\(Json.q(stn))}}"
            let sc = try? await Net.screen("/screen/dlg", body: body)
            guard RideLoop.shared.running, RideLoop.shared.offAt == at, dlg == nil, offCtx == nil else { return }
            if let sc = sc { offCtx = stn; dlg = sc } else { offAskedAt = 0 }          // 카드를 못 받았다 — 같은 이탈을 다음 걸음에 다시 묻는다
        }
    }
    private func offAnswer(_ v: String, stn: String, host: Host) {
        if v == "dl.bp.0", !stn.isEmpty { RideLoop.shared.act("detour"); host.say("\(stn)까지 안내할게요") }
        else if v == "dl.bp.1" { rerouteFromHere(host: host) }
    }
    /// [다시 찾기]: 지금 위치를 출발지로 같은 도착지까지 새로 찾는다(자동 확정은 하지 않는다). 위치를 못 잡으면 안내를 그대로 둔다.
    private func rerouteFromHere(host: Host) {
        guard riding, let dest = loc[1], dest.ok else { host.say("도착지를 찾지 못해 다시 찾을 수 없어요"); return }
        host.say("지금 위치에서 경로를 다시 찾는 중이에요")
        Task {
            let store = LocationStore.shared
            store.start()
            var fix: CLLocation? = nil
            for _ in 0..<12 {                                                      // 최대 6초 — 30초 안에 잡은 위치면 바로 쓴다
                if let l = store.last, abs(l.timestamp.timeIntervalSinceNow) < 30 { fix = l; break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            guard let l = fix, riding else { host.say("현재 위치를 찾지 못해 지금 안내를 그대로 이어가요"); return }
            RideLoop.shared.stop(); rideSeq = -1                                   // 지난 안내를 조용히 끝낸다
            routeRaw = ""; ld2Raw = ""; lastQs = ""; baseMs = -1
            var p = HLoc(type: "gps", name: "내 위치", line: "", qname: "내 위치", lat: l.coordinate.latitude, lng: l.coordinate.longitude)
            p.qname = "내 위치"
            loc[0] = p; text[0] = "내 위치"; candQ[0] = "내 위치"; fetchedQ[0] = "내 위치"; pkU = []; active = -1
            host.tab = "home"
            await goRoute(host: host)
        }
    }
    /// 카드의 눌림: dl.bp.N → N 번째 버스로 다시 시작 · dl.ok → 경로 시각대로 시작 · 그 밖(dl.close · 바깥)은 취소.
    func dlgAct(_ v: String, host: Host) {
        if let c = legCtx {                                                       // 중간 환승 버스 고르기: 고른 번호의 변경분을 달리는 안내에 끼운다(고르지 않으면 계획대로)
            legCtx = nil; dlg = nil
            if v.hasPrefix("dl.bp."), let i = Int(v.dropFirst(6)), i >= 0, i < c.ms.count, i < c.no.count, let p = c.patch[c.no[i]] as? [String: Any] {
                if RideLoop.shared.busSwap(patch: p, pickMs: c.ms[i]) { host.say("\(c.no[i])번 버스를 따라갈게요") }
            }
            return
        }
        if let stn = offCtx { offCtx = nil; dlg = nil; offAnswer(v, stn: stn, host: host); return }
        guard let c = pickCtx else { dlg = nil; return }
        dlg = nil; pickCtx = nil
        if v.hasPrefix("dl.bp."), let i = Int(v.dropFirst(6)), i >= 0, i < c.ms.count {
            Task { await startPicked(startBody(c.facts, pickMs: c.ms[i], pickNo: c.no[i]), seq: c.seq, host: host) }
        } else if v == "dl.ok" { commit(c.startTxt, seq: c.seq, host: host) }
        else { host.say("탑승 안내를 시작하지 않았어요") }
    }
    private func startPicked(_ body: String, seq my: Int, host: Host) async {
        host.say("고른 버스로 탑승 안내를 준비하고 있어요")
        let d = try? await Net.request("POST", Servers.base + "/ride/start", body: body, timeout: 12)
        commit(d.flatMap { String(data: $0, encoding: .utf8) } ?? "", seq: my, host: host)
    }
    /// 엔진이 만든 탑승 state(/ride/start 응답 {ok, state, text})를 받아 안내 루프를 켠다.
    private func commit(_ txt: String, seq my: Int, host: Host) {
        guard my == seqRoute, hasRoute, !riding else { return }
        guard !txt.isEmpty, let o = Json.obj(Data(txt.utf8)) as? [String: Any], (o["ok"] as? Bool) == true, let st = o["state"] as? [String: Any] else {
            let msg = ((Json.obj(Data(txt.utf8)) as? [String: Any])?["msg"] as? String) ?? ""
            host.say(msg.isEmpty ? "탑승 안내를 시작하지 못했어요" : msg); return
        }
        rideSeq = my
        RideLoop.shared.start(stateJson: Json.text(st), text: (o["text"] as? String) ?? "")
        saveSnap()
        let secs = routeSec
        Task { await Rules.myLines(secs) }
        host.say("\(optName(resTab)) 경로로 확정했어요")
        if showDetail { closeDetail() }
        reloadSoon()
    }
    // MARK: 앱이 꺼졌다 켜져도 탑승 안내 잇기 — 안드로이드 HomeCore.rideSnapshot · restoreRide + ShellActivity.restoreRideCard
    static let snapKey = "ride.snap"
    private var restoreTried = false
    /// 확정한 경로 카드(경로 응답 · 고른 탭 · 출발/도착)를 적어 둔다. 안내 루프 쪽 저장본(RideLoop.savedRide)과 함께 있어야 되살린다.
    private func saveSnap() {
        guard hasRoute else { return }
        var m: [String: Any] = ["raw": routeRaw, "tab": resTab, "a": resA, "b": resB, "bt": resBt, "rb": resRb]
        if let d = loc[1], d.ok { m["dl"] = ["la": d.lat, "lo": d.lng, "n": d.name] as [String: Any] }
        if let s = loc[0], s.ok { m["me"] = [s.lat, s.lng] }
        UserDefaults.standard.set(Json.text(m), forKey: Self.snapKey)
    }
    /// 앱이 켜질 때 한 번: 안내가 아직 살아 있으면(30분 안 · 도착 예정 + 10분 안) 경로 카드와 안내 루프를 되살린다.
    func restoreRideIfAny() {
        guard !restoreTried else { return }
        restoreTried = true
        guard !hasRoute, !RideLoop.shared.running, let saved = RideLoop.savedRide(),
              let snap = UserDefaults.standard.string(forKey: Self.snapKey), let m = Json.obj(Data(snap.utf8)) as? [String: Any],
              let raw = m["raw"] as? String, raw.count > 2, raw.hasPrefix("{"), raw.hasSuffix("}"),
              let tab = m["tab"] as? String, ["fast", "less", "cheap", "walk", "comfort"].contains(tab) else { return }
        let a = (m["a"] as? String) ?? "", b = (m["b"] as? String) ?? ""
        routeRaw = raw; resTab = tab; resA = a; resB = b
        resBt = (m["bt"] as? NSNumber)?.int64Value ?? -1; resRb = (m["rb"] as? NSNumber)?.int64Value ?? 0; baseMs = resBt
        if let d = m["dl"] as? [String: Any], let la = (d["la"] as? NSNumber)?.doubleValue, let lo = (d["lo"] as? NSNumber)?.doubleValue, let n = d["n"] as? String {
            loc[1] = HLoc(type: "restored", name: n, line: "", qname: "", lat: la, lng: lo); text[1] = n
        }
        if let me = m["me"] as? [NSNumber], me.count == 2 {
            loc[0] = HLoc(type: "restored", name: a.isEmpty ? "출발" : a, line: "", qname: "", lat: me[0].doubleValue, lng: me[1].doubleValue); text[0] = a.isEmpty ? "출발" : a
        }
        seqRoute += 1; rideSeq = seqRoute
        RideLoop.shared.start(stateJson: saved.state, text: saved.text)
        saveSnap()
        reloadSoon()
    }
    private func optName(_ t: String) -> String { ["fast": "최단시간", "less": "최소환승", "cheap": "최저요금", "walk": "최소도보", "comfort": "편한"][t] ?? "선택한" }
    /// 안내 종료 = 여정 종료 — 도착지를 넣기 전 첫 홈 화면으로(안드로이드 stopRide / endJourney).
    private func stopRide(host: Host) {
        RideLoop.shared.stop(); UserDefaults.standard.removeObject(forKey: Self.snapKey)
        rideSeq = -1; routeRaw = ""; ld2Raw = ""; lastQs = ""; text = ["", ""]; loc = [nil, nil]; active = -1
        busRaw = [[], []]; placeRaw = [[], []]; candQ = ["", ""]; fetchedQ = ["", ""]; pkU = []
        reloadSoon()
        host.say("여정을 끝냈어요. 새 도착지를 넣어 주세요")
    }
    /// 버튼 줄 오른쪽 칸: 도착 = 안내 종료 · 탑승/환승 = 엔진에 눌렀다고 알린다(누를 수 있을 때만).
    private func slot(host: Host) {
        guard riding else { return }
        let r = RideLoop.shared
        if r.rowSlot == "arrive" { stopRide(host: host) }
        else if r.rowSlot == "board" || r.rowSlot == "transfer" {
            if r.rowCan { r.press() } else { host.say("앞 구간을 내린 뒤에 눌러 주세요") }
        }
    }
}

struct HomeTab: View {
    let pal: Palette
    @StateObject private var m = HomeModel.shared
    @EnvironmentObject var host: Host
    var body: some View {
        ZStack {
            if let s = m.screen { ScreenBody(screen: s, pal: pal, swipe: SwipeCfg(tab: "home", host: host, ok: { m.swipeOK && m.dlg == nil && !m.showDetail && !m.showTimePick })).transition(.arrival) }
            else { SkelScreen(kind: "cards", pal: pal).transition(.identity) }
            if let e = m.error, m.screen == nil { RetryCard(msg: e, pal: pal) }
            if m.showDetail { DetailSheet(m: m, pal: pal) }
            if m.showTimePick { TimePickCard(m: m, pal: pal) { m.commitBase(host: host) } }
            if let d = m.dlg { DlgCard(screen: d, pal: pal) { m.dlgAct($0, host: host) } }
            if let r = m.rload { DlgCard(screen: r, pal: pal) { _ in } }          // 경로 탐색 로딩 카드(바깥을 눌러도 안 닫힌다)
            FavLayer(fav: m.fav, pal: pal)
        }
        .arrivalFade(m.screen != nil)
        .task { LocationStore.shared.start(); await m.rloadPrefetch(); await m.load(); await m.startDemo(host: host) }
        // s497: 앱이 뒤에 있으면(탑승 안내 · 출퇴근 준비로 살아 있어도) 홈 박자 · 새 대화 받기는 쉰다 — 앞으로 오면 다음 박자에 이어서
        .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 30_000_000_000); if UIApplication.shared.applicationState == .active { m.tick() } } }
        .task { while !Task.isCancelled { if UIApplication.shared.applicationState == .active { await m.pollTalks() }; try? await Task.sleep(nanoseconds: 5_000_000_000) } }
        .onReceive(host.actPublisher) { x in
            guard x.tab == "home" else { return }
            if x.a == "input" { m.typed(x.key, x.v) }
            else if x.a == "field" { m.fav.fieldEvent(key: x.key, value: x.v, kind: x.id, host: host) }
            else if x.a == "call" {
                if x.v.hasPrefix("dl.") { m.dlgAct(x.v, host: host) }
                else if x.v.hasPrefix("fv.") { m.fav.act(x.v, host: host, home: m) }
                else { m.call(x.v, host: host) }
            }
        }
        .onReceive(RideLoop.shared.$offAt) { at in m.rerouteAsk(host: host, at: at) }
        .onReceive(RideLoop.shared.$board) { b in m.legAsk(host: host, board: b) }
        .onChange(of: host.reloadTick) { _ in Task { await m.load() } }
    }
}

/// 세부경로 시트: 바깥은 0.82 어둡게(누르면 닫힘) · 카드색 바탕 · 위쪽 모서리 20 · 위에서 10 띄움 · 폭 최대 520. (웹 transitDetail)
struct DetailSheet: View {
    @ObservedObject var m: HomeModel
    let pal: Palette
    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.82).ignoresSafeArea().onTapGesture { m.closeDetail() }
            Group {
                if let s = m.detail { ScreenBody(screen: s, pal: pal) }
                else { ZStack { (pal.color("card") ?? .black); Text("경로를 불러오는 중...").font(Typo.font(13)).foregroundColor(pal.color("sub") ?? .gray) } }
            }
            .frame(maxWidth: 520).frame(maxHeight: .infinity)
            .background(pal.color("card") ?? .black)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20))
            .padding(.top, 10)
            .sheetIn()
        }
    }
}


/// 엔진이 만든 안내창(screen.dlg): 흐린 바탕 + 가운데 카드. 너비 w(최대 화면-2·mx) · 높이 최대 maxh · 모서리 r · 흐림 dim. 바깥을 누르면 dl.close.
struct DlgCard: View {
    let screen: Screen
    let pal: Palette
    let act: (String) -> Void
    var slide = false          // 처음 설치 안내(위치 · 배터리 …)처럼 위에서 미끄러져 내려앉는 창(안드로이드 slidePop)
    @StateObject private var open = PostOpen()
    @State private var shown = false                                  // 열릴 때: 바탕이 서서히 어두워지고 카드가 0.9배에서 1배로 커지며 나타난다(안드로이드 Material 안내창 기본 움직임)
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var d: [String: Any] { screen.raw["dlg"] as? [String: Any] ?? [:] }
    private func n(_ k: String, _ def: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, (d[k] as? NSNumber)?.doubleValue ?? def)) }
    /// 안내창 너비 맞춤(fit): 글 줄마다 (좌우 여백 + 줄 글 너비) 중 가장 큰 값 — 안드로이드 ScreenCore 의 L.fitW. 못 구하면 0.
    private var fitW: CGFloat {
        var fw: CGFloat = 0
        for node in screen.head + screen.body + screen.foot where node.t == "text" {
            let size = CGFloat(node.num("size", 14)), bold = node.bool("bold")
            let lw = (node.str("s") ?? "").components(separatedBy: "\n").map { Typo.width($0, size, bold) }.max() ?? 0
            fw = max(fw, CGFloat(node.pad.l + node.pad.r) + lw)
        }
        return fw
    }
    var body: some View {
        GeometryReader { g in
            let w0 = min(n("w", 320, 120, 480), g.size.width - 2 * n("mx", 16, 0, 80))
            let w = (d["fit"] as? Bool) == true && fitW > 0 ? min(w0, ceil(fitW) + 2) : w0
            ZStack {
                Color.black.opacity(shown || reduce ? (slide ? 0.68 : n("dim", 0.5, 0, 0.85)) : 0).ignoresSafeArea().onTapGesture { act(((d["tap"] as? [String: Any])?["v"] as? String) ?? "dl.close") }          // 바깥을 누르면 엔진이 정한 행동(dl.no …)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(screen.head) { NodeView(node: $0, pal: pal) }
                        ForEach(screen.body) { NodeView(node: $0, pal: pal) }
                        ForEach(screen.foot) { NodeView(node: $0, pal: pal) }
                    }
                }
                .environmentObject(open)
                .frame(width: w).frame(maxHeight: g.size.height * n("maxh", 0.85, 0.3, 0.95))
                .fixedSize(horizontal: false, vertical: true)
                    .background(pal.color((d["fill"] as? String) ?? "") ?? pal.color("card") ?? .black)
                    .clipShape(RoundedRectangle(cornerRadius: n("r", 16, 0, 40)))
                    .overlay { if let lc = (d["line"] as? String), !lc.isEmpty, let c = pal.color(lc) { RoundedRectangle(cornerRadius: n("r", 16, 0, 40)).strokeBorder(c, lineWidth: 1) } }          // 카드 테두리(1dp) — 엔진이 line 을 줄 때만
                    .scaleEffect(shown || reduce || slide ? 1 : 0.9).opacity(shown || reduce ? 1 : 0).offset(y: shown || reduce || !slide ? 0 : -34)
                    .position(x: g.size.width / 2, y: g.size.height * n("top", 0.5, 0.1, 0.9))
            }
        }
        .onAppear { withAnimation(slide ? .timingCurve(0.22, 1, 0.36, 1, duration: 0.44) : .easeOut(duration: 0.15)) { shown = true } }
    }
}


/// 기준시각 고르기: 날짜 + 시각 한 장(안드로이드는 날짜 → 시각 두 번). 바깥을 누르면 닫는다.
struct TimePickCard: View {
    @ObservedObject var m: HomeModel
    let pal: Palette
    let ok: () -> Void
    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { m.showTimePick = false }
            VStack(spacing: 8) {
                Text("기준시각").font(Typo.font(15, bold: true)).foregroundColor(pal.color("text") ?? .white).padding(.top, 14)
                DatePicker("", selection: $m.pickDate, displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical).labelsHidden().environment(\.locale, Locale(identifier: "ko_KR"))
                    .tint(pal.color("gold") ?? .yellow).padding(.horizontal, 8)
                HStack(spacing: 10) {
                    Button { m.showTimePick = false } label: {
                        Text("취소").font(Typo.font(14, bold: true)).foregroundColor(pal.color("sub") ?? .gray).frame(maxWidth: .infinity).frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12).fill(pal.color("card2") ?? .gray.opacity(0.3)))
                    }.buttonStyle(.plain)
                    Button(action: ok) {
                        Text("확인").font(Typo.font(14, bold: true)).foregroundColor(Color(hex: 0x121214)).frame(maxWidth: .infinity).frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 12).fill(pal.color("gold") ?? .yellow))
                    }.buttonStyle(.plain)
                }.padding(.horizontal, 16).padding(.bottom, 14)
            }
            .frame(maxWidth: 340)
            .background(RoundedRectangle(cornerRadius: 20).fill(pal.color("card") ?? .black))
            .padding(.horizontal, 16)
        }
    }
}

struct FavLayer: View {
    @ObservedObject var fav: FavModel
    let pal: Palette
    var body: some View { if fav.open { FavSheet(fav: fav, pal: pal) } }
}
