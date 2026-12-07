import SwiftUI
import UserNotifications
import ActivityKit

/// 설정 방식(안드로이드 ShellCore.settingsFacts · routeSettings): 기기 사실을 GET /screen/settings?f= 에 실어 보내면 엔진이 화면을 만든다.
/// 스위치(set) · 테마(sel) · 아이디(saveId/clearId) · 약관 하위 화면(pol.*)을 여기서 처리한다. 안드로이드 전용 하위 화면은 pgs 에서 빼서 엔진이 감춘다.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var screen: Screen? = nil
    @Published var error: String? = nil
    /// 하위 화면은 Host 가 들고 RootView 가 창 전체로 그린다(SetSubPage). 모델은 host 를 통해 열고 닫는다.
    weak var host: Host?
    var sub: Screen? { get { host?.setSub } set { host?.setSub = newValue } }
    var subOpen: Bool { get { host?.setSubOpen ?? false } set { host?.setSubOpen = newValue } }
    private let ud = UserDefaults.standard
    static let notif = ["arrive", "transfer", "arrive_reco"]

    /// 설정 화면 기억 열쇠: 스위치 · 글자 모양이 기기에 저장된 값(facts)에서 나오므로 그 값의 지문을 열쇠에 넣는다 — 값이 바뀌면 열쇠가 달라져
    /// 옛 화면이 뜨지 않고, 같은 값일 때만 기억한 화면을 바로 보인다(안드로이드 ShellCore.settingsKey).
    static func skey(_ f: String) -> String {
        var h: UInt64 = 5381
        for b in f.utf8 { h = (h &* 33) &+ UInt64(b) }
        return "settings|" + String(h, radix: 16)
    }
    init() { screen = ScreenCache.shared.get(Self.skey(facts())) }

    var theme: String { ud.string(forKey: "theme") ?? "pastel" }
    func facts() -> String {
        let np = SettingsModel.notif.map { "\(Json.q($0)):\(ud.string(forKey: "np_" + $0) == "0" ? 0 : 1)" }.joined(separator: ",")
        let id = ud.string(forKey: "comm_id") ?? ""
        let rl = ud.string(forKey: "ride_log_off") == "1" ? 0 : 1
        let cm = CmCore.on() ? 1 : 0
        // cmi/cmh/cmf: 출퇴근 브리핑을 설정 화면 안에 펼친다(안드로이드 ShellCore.settingsFacts). pgs: 이 앱이 열 수 있는 하위 화면(나머지 줄은 엔진이 감춘다)
        return "{\"id\":\(Json.q(id)),\"np\":{\(np)},\"ovl\":0,\"sam\":0,\"samw\":0,\"cm\":\(cm),\"cmi\":1,\"cmh\":1,\"cmv\":1,\"cmf\":\(CmCore.inlineFacts()),\"cmm\":1,\"errn\":0,\(WlCore.settingsFacts()),\"pgs\":[\"cm\",\"arr\",\"notif\",\"conv\",\"wl\"],\"rl\":\(rl),\"th\":\(Json.q(theme))}"
    }
    private func url(_ p: String? = nil) -> String {
        let f = facts().addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return Servers.base + "/screen/settings?cap=\(Servers.cap)" + (p.map { "&p=\($0)" } ?? "") + "&f=" + f
    }
    private var loadSeq = 0
    func load() async {
        loadSeq += 1
        let my = loadSeq
        let key = Self.skey(facts())
        do {
            let d = try await Net.request("GET", url(), timeout: 9)
            let sc = try Screen.parse(d)
            if my == loadSeq { screen = sc; error = nil; ScreenCache.shared.put(key, sc) }          // 더 새 요청이 나갔으면 늦게 온 옛 답은 버린다(글자를 칠 때마다 다시 받는다)
        }
        catch { if screen == nil { self.error = "설정을 받지 못했어요" } }
    }

    // MARK: 출퇴근 브리핑(안드로이드 ShellActivity.cmInlineAct · cmText · cmReload) — 저장은 CmCore, 글 · 시각은 엔진
    private var typed: [String: String] = [:]
    private var editTask: Task<Void, Never>? = nil
    private func cmAct(_ a: String, _ v: String?, _ key: String?, on: Bool, q: String?, host: Host) {
        let r = CmCore.shared.act(a, v: v, key: key, on: on, q: q)
        cmApply(r, host: host)
    }
    private func cmApply(_ r: Int, host: Host) {
        let c = CmCore.shared
        if r & CmCore.R.resched != 0 { Task { await CommuteAlarm.reschedule() }; CommuteAlarm.shareWidget() }
        if r & CmCore.R.test != 0 { host.say("브리핑을 만드는 중이에요"); Task { await CommuteAlarm.sendPreview(host: host) }; return }
        if c.sub == "tp" { loadTp(host: host); return }                 // 시각 고르기는 가운데 팝업
        if host.cmPop != nil { host.cmPop = nil }
        if r & CmCore.R.bus != 0 {
            let q = c.pkQ
            Task { await load(); if await CommuteAlarm.busSearch(q) { await load() } }          // 지하철 후보는 엔진이 바로 · 버스정류장은 찾아 오는 대로 한 번 더
            return
        }
        if r & CmCore.R.render != 0 { Task { await load() } }
    }
    private func loadTp(host: Host) {
        let c = CmCore.shared
        c.pop = true
        Task {
            if let d = try? await Net.request("GET", CommuteAlarm.pageUrl("cm", c.pageFacts()), timeout: 9), let sc = try? Screen.parse(d) { host.cmPop = sc }
        }
    }
    private func cmText(_ k: String, _ value: String, _ kind: String, host: Host) {
        typed["cmp." + k] = value
        let c = CmCore.shared
        if kind == "focus" { c.focusInline(k, value); return }
        if kind == "input" {
            guard c.inl, c.pkK == k else { return }                     // 손가락이 들어온 칸의 글자만(화면이 칸 값을 다시 넣을 때는 무시)
            editTask?.cancel()
            editTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 120_000_000)
                if Task.isCancelled { return }
                guard let self = self else { return }
                let r = CmCore.shared.onInline(k, value)
                self.cmApply(r, host: host)
            }
            return
        }
        if kind == "blur" {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)         // 후보 줄을 누른 게 아니면(그러면 이미 저장돼 있다) 친 글자를 그대로 자동 저장
                guard let self = self else { return }
                let r = CmCore.shared.blurInline(k, self.typed["cmp." + k] ?? value)
                self.cmApply(r, host: host)
            }
        }
    }
    // MARK: 남은 시간 알림 카드 · 추가/수정 팝업(안드로이드 ShellActivity.wlMainAct · wlAct · wlSync, s486) — 글 · 모양 · 시각 계산은 엔진, 여기는 값을 적고 다시 그린다
    private var wlSeq = 0
    private func wlMainAct(_ a: String, _ v: String?, _ key: String?, on: Bool, host: Host) {
        let r = WlCore.mainAct(a, v, key, on: on)
        if r == WlCore.R.toggle { wlSync(); Task { await load() }; return }
        if r == WlCore.R.full { host.say("남은 시간 알림은 6개까지 만들 수 있어요"); return }
        if r == WlCore.R.open { host.clearField("wln"); loadWl(host: host) }
    }
    private func loadWl(host: Host) {
        wlSeq += 1; let my = wlSeq
        Task {
            if let d = try? await Net.request("GET", CommuteAlarm.pageUrl("wl", WlCore.pageFacts()), timeout: 9), let sc = try? Screen.parse(d) {
                if my == wlSeq { host.wlPop = sc }
            } else if host.wlPop == nil { host.say("설정을 열지 못했어요") }
        }
    }
    private func wlAct(_ v: String, host: Host) {
        let r = WlCore.act(v, nameField: ud.string(forKey: "field.wln"))
        if r == WlCore.R.render { loadWl(host: host); return }
        if r == WlCore.R.close { wlSeq += 1; host.wlPop = nil; host.clearField("wln"); return }
        if r == WlCore.R.saved || r == WlCore.R.full {
            wlSeq += 1; host.wlPop = nil; host.clearField("wln")
            if r == WlCore.R.full { host.say("남은 시간 알림은 6개까지 만들 수 있어요") }
            wlSync(); Task { await load() }
        }
    }
    /// 내 알림 · 스위치가 바뀌었다 — 위젯이 읽는 설정을 다시 적는다(WidgetShare, 위젯이 못 읽는 기기면 그냥 지나간다).
    private func wlSync() { CommuteAlarm.shareWidget() }

    // MARK: 출퇴근 장소 고르기 팝업(지도 + 입력칸 — 안드로이드 ShellActivity.cpkOpen · cpkText · cpkFetch · cpkAct · cpkName, s491~s493)
    //   모양 · 지하철 후보 · 핀 자리는 엔진(settings.js cpk), 고르는 값은 CpkCore, 여기는 버스 · 장소 찾기와 동 이름 받기
    private var cpkSeq = 0, cpkLoadSeq = 0
    private var cpkTask: Task<Void, Never>? = nil
    private func cpkOpen(_ k: String, host: Host) {
        let g = LocationStore.shared.last.map { ($0.coordinate.latitude, $0.coordinate.longitude) }
        guard CpkCore.shared.begin(k, gps: g) else { return }
        TmapNode.pkKeep = nil
        loadCpk(host: host)
    }
    private func loadCpk(host: Host) {
        cpkLoadSeq += 1; let my = cpkLoadSeq
        Task {
            if let d = try? await Net.request("GET", CommuteAlarm.pageUrl("cpk", CpkCore.shared.pageFacts()), timeout: 9), let sc = try? Screen.parse(d) {
                if my == cpkLoadSeq, CpkCore.shared.open { host.cpkPop = sc }
            } else if host.cpkPop == nil { host.say("설정을 열지 못했어요") }
        }
    }
    private func cpkText(_ value: String, host: Host) {
        typed["cpkq"] = value
        cpkTask?.cancel()
        cpkTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self = self, CpkCore.shared.open, host.cpkPop != nil else { return }
            let r = CpkCore.shared.onText(value)
            if r & CpkCore.R.render != 0 { self.loadCpk(host: host) }                  // 지하철역 후보는 엔진이 바로
            if r & CpkCore.R.fetch != 0 { self.cpkFetch(CpkCore.shared.fetchQ(), host: host) }          // 버스정류장 · 장소는 찾아 오는 대로 한 번 더
        }
    }
    private static func enc(_ s: String) -> String {
        var cs = CharacterSet.alphanumerics; cs.insert(charactersIn: "-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: cs) ?? s
    }
    private static func suggest(_ kind: String, _ q: String, direct: String) async -> Data? {
        if let d = try? await Net.request("GET", Servers.base + "/suggest?k=\(kind)&q=\(enc(q))", timeout: 5), !d.isEmpty { return d }
        return try? await Net.request("GET", direct, timeout: 6)
    }
    private static func dnum(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String, let d = Double(s) { return d }
        return .nan
    }
    private func cpkFetch(_ q: String, host: Host) {
        cpkSeq += 1; let my = cpkSeq
        Task {
            let busDirect = Servers.bus + "/tago?url=" + Self.enc("https://apis.data.go.kr/1613000/BusSttnInfoInqireService/getSttnNoList?serviceKey=&nodeNm=\(Self.enc(q))&_type=json")
            let placeDirect = Servers.news + "/kakao-local?path=" + Self.enc("search/keyword.json") + "&qs=" + Self.enc("query=\(Self.enc(q))&size=5")
            async let bd = Self.suggest("b", q, direct: busDirect)
            async let pd = Self.suggest("p", q, direct: placeDirect)
            let (b, p) = await (bd, pd)
            var bus: [CpkCore.Cand] = [], pl: [CpkCore.Cand] = []
            if let d = b, let o = Json.obj(d) as? [String: Any],
               let items = (((o["response"] as? [String: Any])?["body"] as? [String: Any])?["items"]) as? [String: Any] {
                let it = items["item"]
                let l: [[String: Any]] = (it as? [[String: Any]]) ?? ((it as? [String: Any]).map { [$0] } ?? [])
                for m in l {
                    var c = CpkCore.Cand()
                    c.n = (m["nodenm"] as? String) ?? (m["nodeNm"] as? String) ?? ""
                    c.la = Self.dnum(m["gpslati"] ?? m["gpsLati"]); c.lo = Self.dnum(m["gpslong"] ?? m["gpsLong"])
                    if let no = m["nodeno"] { c.a = "\(no)".replacingOccurrences(of: ".0", with: "", options: [.anchored, .backwards]) }
                    bus.append(c)
                }
            }
            if let d = p, let o = Json.obj(d) as? [String: Any], let docs = o["documents"] as? [[String: Any]] {
                for m in docs {
                    var c = CpkCore.Cand()
                    c.n = m["place_name"] as? String ?? ""; c.la = Self.dnum(m["y"]); c.lo = Self.dnum(m["x"])
                    let ra = m["road_address_name"] as? String ?? "", ad = m["address_name"] as? String ?? ""
                    c.a = !ra.isEmpty ? ra : ad
                    pl.append(c)
                }
            }
            guard my == cpkSeq, CpkCore.shared.open, host.cpkPop != nil else { return }
            if CpkCore.shared.setCands(q, bus: bus, pl: pl) { loadCpk(host: host) }
        }
    }
    private func cpkAct(_ x: Host.TabAction, host: Host) {
        let r = CpkCore.shared.act(x.v, id: x.id, t: x.t, field: typed["cpkq"])
        if r & CpkCore.R.close != 0 { cpkLoadSeq += 1; host.cpkPop = nil; typed["cpkq"] = nil; return }
        if r & CpkCore.R.saved != 0 {
            cpkLoadSeq += 1; host.cpkPop = nil; typed["cpkq"] = nil
            Task { await CommuteAlarm.reschedule() }
            CommuteAlarm.shareWidget()
            Task { await load() }
            return
        }
        if r & CpkCore.R.render != 0 {
            if x.v != "cpk.clear" && x.v != "cpk.go" {          // 후보 · 지도를 골랐다 — 키보드를 내려 입력칸이 고른 이름을 받게 한다
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            typed["cpkq"] = CpkCore.shared.q
            loadCpk(host: host)
        }
        if r & CpkCore.R.name != 0, let s = CpkCore.shared.sel, let la = s.la, let lo = s.lo { cpkName(la, lo, host: host) }
    }
    /// 지도에서 누른 곳의 동 이름('○○동 부근')을 받아 이름 칸에 넣는다 — 못 받으면 '지도에서 고른 곳' 그대로(안드로이드 HcardsCore.dongUrl · parseDong).
    private func cpkName(_ la: Double, _ lo: Double, host: Host) {
        Task {
            let qs = "x=" + String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), lo) + "&y=" + String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), la)
            let u = Servers.news + "/kakao-local?path=" + Self.enc("geo/coord2regioncode.json") + "&qs=" + Self.enc(qs)
            let d = try? await Net.request("GET", u, timeout: 5)
            let dong = SettingsModel.parseDong(d)
            if CpkCore.shared.open, host.cpkPop != nil, CpkCore.shared.nameFor(la, lo, dong: dong) { typed["cpkq"] = CpkCore.shared.q; loadCpk(host: host) }
        }
    }
    /// 좌표→행정구역 답에서 동 이름 하나: 행정동(H) 3단계 > 법정동(B) 3단계 > 아무 문서 3단계 > 2단계(구·시). 못 읽으면 "".
    nonisolated static func parseDong(_ d: Data?) -> String {
        guard let d = d, let o = Json.obj(d) as? [String: Any], let docs = o["documents"] as? [Any] else { return "" }
        var h3 = "", b3 = "", any3 = "", any2 = ""
        for x in docs {
            guard let m = x as? [String: Any] else { continue }
            let t = (m["region_type"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let r3 = (m["region_3depth_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let r2 = (m["region_2depth_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            if t == "H" && h3.isEmpty { h3 = r3 }
            if t == "B" && b3.isEmpty { b3 = r3 }
            if any3.isEmpty { any3 = r3 }
            if any2.isEmpty { any2 = r2 }
        }
        let r = !h3.isEmpty ? h3 : !b3.isEmpty ? b3 : !any3.isEmpty ? any3 : any2
        return r.count > 20 ? String(r.prefix(20)) : r
    }

    // MARK: 하차 7분 전 추천 시험(안드로이드 ShellActivity.testReco · pageUrlArr) — 글은 엔진이 만들고, 앱은 그 시간대의 실제 알림과 같은 내용을 알림으로 띄워 줄 뿐
    private func arrFacts(stat: Bool, policy: Bool) -> String {
        var b = "{\"pf\":{\"nat\":true,\"nv\":true"
        if stat {
            let rl = RideLoop.shared
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            b += ",\"st\":{\"timer\":\(rl.running),\"route\":\(rl.recoInfo != nil),\"pre\":7,\"tzo\":-540,\"policy\":\(policy)"
            if let r = rl.recoInfo { b += ",\"dest\":\(Json.q(r.dest)),\"rem\":\(max(0, min(86400, Int((r.arr - now) / 1000))))" }
            if RecoFlow.sentAt > 0 { b += ",\"alertAt\":\(RecoFlow.sentAt)" }
            if !RecoFlow.stage.isEmpty { b += ",\"dg\":{\"stage\":\(Json.q(RecoFlow.stage))" + (RecoFlow.stageAt > 0 ? ",\"at\":\(RecoFlow.stageAt)" : "") + "}" }
            b += "}"
        }
        return b + "}}"
    }
    private func openArr(stat: Bool) {
        subOpen = true; if !stat { sub = nil }
        Task {
            let st = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            let policy = st == .authorized || st == .provisional || st == .ephemeral
            let f = arrFacts(stat: stat, policy: policy).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            if let d = try? await Net.request("GET", Servers.base + "/screen/settings?cap=\(Servers.cap)&p=arr&f=" + f, timeout: 9), let s = try? Screen.parse(d) { sub = s }
        }
        arrStat = stat
    }
    private var arrStat = false
    private func testReco(_ kind: String, host: Host) {
        host.say("추천 알림을 만드는 중이에요")
        Task {
            let r = await RecoFlow.send(body: RecoFlow.testBody(kind: kind, nowMs: Int64(Date().timeIntervalSince1970 * 1000)), host: host, loc: nil, notifyOnly: true)
            if !r.sent { host.say("추천을 받지 못했어요") }
            if subOpen { openArr(stat: arrStat) }          // 상태 확인을 켜 둔 채면 새 발송 단계로 다시 그린다
        }
    }
    // MARK: 알림 · 편의 기능 가운데 팝업(안드로이드 openSetPage — 첫 화면은 줄 둘, 눌러서 따로 설정). 글 · 스위치는 엔진이 만들고 iOS 에 없는 줄만 SetPop 이 다듬는다.
    private var popPage = ""
    private var backTo = ""            // 하위 화면(하차 추천 · 위젯 안내)을 닫으면 돌아올 팝업
    private var popSeq = 0
    private func popFacts() async -> (json: String, ovl: Bool, granted: Bool) {
        let np = Dictionary(uniqueKeysWithValues: SettingsModel.notif.map { ($0, ud.string(forKey: "np_" + $0) == "0" ? 0 : 1) })
        let st = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let ovl = SetPop.ovlOn(ud), gr = ActivityAuthorizationInfo().areActivitiesEnabled
        return (SetPop.facts(np: np, denied: st == .denied, ovl: ovl, granted: gr, rl: ud.string(forKey: "ride_log_off") != "1", loud: ud.string(forKey: RideAlarm.kLoud) == "1"), ovl, gr)
    }
    private func openPop(_ p: String, host: Host) {
        popPage = p
        Task { await loadPop(host: host) }
    }
    private func loadPop(host: Host) async {
        let p = popPage
        guard !p.isEmpty else { return }
        popSeq += 1; let my = popSeq
        let f = await popFacts()
        let key = Self.skey("pop|" + p + f.json)
        if host.menuPop == nil, let hit = ScreenCache.shared.get(key) { host.menuPop = hit }          // 같은 값이면 기억한 화면을 바로
        let enc = f.json.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        do {
            let d = try await Net.request("GET", Servers.base + "/screen/settings?cap=\(Servers.cap)&p=\(p)&f=" + enc, timeout: 9)
            var sc = try Screen.parse(d)
            if p == "conv" { sc = SetPop.adaptConv(sc, ovl: f.ovl, granted: f.granted) }
            sc = SetPop.frame(sc)
            guard my == popSeq, popPage == p else { return }
            ScreenCache.shared.put(key, sc)
            if host.menuPop != nil || host.tab == "community" { host.menuPop = sc }
        } catch {
            if host.menuPop == nil { host.say("설정을 열지 못했어요"); popPage = "" }
        }
    }
    func reloadPop(host: Host) { if host.menuPop != nil { Task { await loadPop(host: host) } } }
    func closePop(host: Host) { popPage = ""; popSeq += 1; host.menuPop = nil }
    /// 하위 화면을 닫는다 — 팝업에서 들어왔으면 그 팝업으로 돌아간다.
    func closeSub(host: Host) {
        subOpen = false
        if !backTo.isEmpty { let p = backTo; backTo = ""; openPop(p, host: host) }
    }
    /// '다른 앱 위에 표시' 스위치 = iOS 실시간 현황(Live Activity). 켰는데 기기 설정에서 막혀 있으면 설정 앱으로 안내한다(안드로이드 PG_NEEDPERM).
    private func setOvl(_ on: Bool, host: Host) {
        ud.set(on ? "0" : "1", forKey: SetPop.ovlOffKey)
        if !on { LiveRide.shared.end() }
        else if !ActivityAuthorizationInfo().areActivitiesEnabled {
            host.say("기기 설정 > 길동무 > 실시간 현황을 켜 주세요")
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        }
        reloadPop(host: host)
    }
    private func openSub(_ p: String) {
        subOpen = true; sub = nil
        Task { if let d = try? await Net.request("GET", url(p), timeout: 9), let s = try? Screen.parse(d) { sub = s } }
    }
    func handle(_ x: Host.TabAction, host: Host) {
        self.host = host
        switch x.a {
        case "input", "focus", "blur":
            if x.key.hasPrefix("cmp.") { cmText(String(x.key.dropFirst(4)), x.v, x.a, host: host) }
            else if x.key == "cpkq", x.a == "input" { cpkText(x.v, host: host) }
        case "set":
            if WlCore.owns("set", nil, x.key) { wlMainAct("set", nil, x.key, on: x.on, host: host); return }
            if x.key == "cm" { cmAct("set", nil, "cm", on: x.on, q: nil, host: host); return }
            if x.key == "ovl" { setOvl(x.on, host: host); return }
            if x.key.hasPrefix("n.") {
                let k = String(x.key.dropFirst(2))
                if SettingsModel.notif.contains(k) { ud.set(x.on ? "1" : "0", forKey: "np_" + k); Task { await load() }; reloadPop(host: host) }
            } else if x.key == "nloud" { ud.set(x.on ? "1" : "0", forKey: RideAlarm.kLoud); reloadPop(host: host)          // s487: 무음일 때도 소리
            } else if x.key == "rl" { ud.set(x.on ? "0" : "1", forKey: "ride_log_off"); Task { await load() }; reloadPop(host: host) }
        case "sel":
            if x.v == "dark" || x.v == "pastel" { ud.set(x.v, forKey: "theme"); Task { await load() } }
        case "call":
            if x.v.hasPrefix("cm.") || x.v.hasPrefix("pk.") || x.v.hasPrefix("tp.") {
                var q: String? = nil
                if x.v.hasPrefix("pk.save.") { q = typed["cmp." + String(x.v.dropFirst(8))] ?? "" }
                else if x.v == "pk.n" { q = x.id }
                cmAct("call", x.v, nil, on: false, q: q, host: host)
                return
            }
            if WlCore.owns("call", x.v, nil) { wlMainAct("call", x.v, nil, on: false, host: host); return }
            if x.v.hasPrefix("wl.") { wlAct(x.v, host: host); return }
            if x.v.hasPrefix("cpk.open.") { cpkOpen(String(x.v.dropFirst(9)), host: host); return }
            if x.v.hasPrefix("cpk.") { cpkAct(x, host: host); return }
            switch x.v {
            case "saveId":
                let raw = ud.string(forKey: "field.cid") ?? ""
                let e = BoardModel.idError(raw)
                if !e.isEmpty { host.say(e); return }
                let id = raw.trimmingCharacters(in: .whitespaces)
                ud.set(id, forKey: "comm_id"); host.say("아이디가 저장되었어요: " + id); Task { await load() }
            case "clearId":
                ud.set("", forKey: "comm_id"); host.clearField("cid"); host.say("아이디가 삭제되었어요"); Task { await load() }
            case "pg.back":
                if host.menuPop != nil { closePop(host: host) } else { closeSub(host: host) }
            case "pg.notif": openPop("notif", host: host)
            case "pg.conv": openPop("conv", host: host)
            case "pg.gw":
                if host.menuPop != nil { backTo = popPage; closePop(host: host) }
                subOpen = true; sub = SetPop.gwGuide()
            case "pg.arr":
                if host.menuPop != nil { backTo = popPage; closePop(host: host) }
                openArr(stat: false)
            case "arr.stat": openArr(stat: true)
            case "pol.privacy": openSub("polp")
            case "pol.location": openSub("poll")
            case "pol.opensource": openSub("polo")
            default:
                if let k = RecoFlow.testKind(x.v) { testReco(k, host: host) }
                else if x.v.hasPrefix("tab.") { host.call(x.v) } else { host.say("아직 옮기는 중이에요") }
            }
        case "web": host.say("아직 옮기는 중이에요")
        default: break
        }
    }
}

struct SettingsView: View {
    let pal: Palette
    @StateObject private var m = SettingsModel()
    @ObservedObject private var kids = KidsHub.shared
    @EnvironmentObject var host: Host
    @Environment(\.scenePhase) private var phase
    /// 길동무 키즈 줄(연결 전엔 '연결' 한 줄 · 연결 뒤엔 키즈 서버가 준 줄들)을 '개발자 도구' 카드 위에(없으면 '약관 및 정책' 위) 끼운다 — 안드로이드 ScreenCore.settingsExtra 와 같은 자리.
    private func withKids(_ s: Screen) -> Screen {
        var body = s.body
        var at = 0, dev = -1
        for (i, n) in body.enumerated() where n.t == "panel" {
            let first = n.kids.first?.str("s")
            if first == "개발자 도구", dev < 0 { dev = i }
            if first == "약관 및 정책" { at = i; break }
        }
        if dev >= 0 { at = dev }
        let extra = kids.extraNodes.enumerated().map { Node(d: $1, id: "kids\($0)") }
        body.insert(contentsOf: extra, at: min(at, body.count))
        return Screen(name: s.name, head: s.head, body: body, foot: s.foot, bg: s.bg, raw: s.raw)
    }
    var body: some View {
        ZStack {
            if let s = m.screen { ScreenBody(screen: withKids(s), pal: pal).transition(.arrival) }
            else { SkelScreen(kind: "list", pal: pal).transition(.identity) }
            if let e = m.error, m.screen == nil { RetryCard(msg: e, pal: pal) }
        }
        .arrivalFade(m.screen != nil)
        .task {
            await m.load(); kids.refreshLink()
            let args = CommandLine.arguments          // 시험용: `-setPop notif|conv|gw|arr` 로 켜면 설정 화면이 뜬 뒤 그 팝업 · 하위 화면을 바로 연다(CI 화면 확인용)
            if let i = args.firstIndex(of: "-setPop"), i + 1 < args.count {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                m.handle(Host.TabAction(tab: "community", a: "call", v: "pg." + args[i + 1], id: "", key: ""), host: host)
            }
        }
        .onReceive(host.actPublisher) { x in if x.tab == "community" { m.handle(x, host: host) } }
        .onChange(of: host.reloadTick) { _ in Task { await m.load() } }
        .onChange(of: phase) { p in if p == .active { m.reloadPop(host: host) } }          // 기기 설정에서 실시간 현황 · 알림을 바꾸고 돌아오면 팝업 상태 글을 새로
    }
}
