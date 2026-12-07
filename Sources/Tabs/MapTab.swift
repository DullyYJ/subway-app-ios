import SwiftUI

/// 노선도 탭(안드로이드 MapCore + ShellActivity.loadMapBody): 머리줄(/screen/map part h) + 본문(part b).
/// 버스 모드는 엔진이 서버에서 받아 줄 수 있으면(sv:1) 한 번에 오고, 못 받았으면 엔진이 info.bus.need 로 받아 올 주소를 알려 준다 —
/// 앱은 그 주소를 받아 res 에 담아 다시 보내기만 한다(최대 8바퀴). 무엇을 어떻게 그릴지는 모두 엔진이 정한다.
@MainActor
final class MapModel: ObservableObject {
    @Published var head: Screen? = nil
    @Published var body: Screen? = nil
    @Published var error: String? = nil
    @Published var view = ""                       // 엔진 info.view: metro | list | bus
    @Published var loading = false

    private let ud = UserDefaults.standard

    // 화면 기억(안드로이드 mapKey/showCached): 머리 · 본문을 모드 · 지역 · 칩(버스는 주변/즐겨찾기 · 위치 칸 약 110m)마다 따로 담아 두고, 탭을 열거나 방식을 바꿀 때 옛 화면을 먼저 보인다.
    // 버스 본문은 도착 시각이 들어 있어 받은 지 10분 안(BUS_FRESH_MS)일 때만 쓴다.
    private func hKey() -> String { "maph|" + mode + "|" + reg + "|" + flt }
    private func bKey() -> String? {
        var k = "mapb|" + mode + "|" + reg + "|" + flt
        if mode == "bus" {
            k += "|" + busView
            if busView == "near" { guard let g = gps else { return nil }; k += "|" + String(format: "%.3f,%.3f", g.0, g.1) }
        }
        return k
    }
    private func cachedBody() -> Screen? {
        guard let k = bKey(), let b = ScreenCache.shared.get(k) else { return nil }
        if mode == "bus" && (ScreenCache.shared.age(k) ?? .infinity) > 600 { return nil }
        return b
    }
    private func restore(_ s: Screen) {
        if let d = try? JSONSerialization.data(withJSONObject: s.raw) { readInfo(d) }
        view = ((s.raw["info"] as? [String: Any])?["view"] as? String) ?? ""
    }
    /// 지금 모드 · 지역 · 칩에 맞는 기억이 있으면 그 머리 · 본문을 올린다(없으면 그대로 둔다).
    private func useCache() {
        if let h = ScreenCache.shared.get(hKey()) { head = h }
        if let b = cachedBody() {
            if mode == "bus", let k = bKey() { BusCd.shared.setSourceAge(ScreenCache.shared.age(k) ?? 0) }          // 기억해 둔 옛 도착 숫자는 그 뒤 흐른 만큼 이미 줄어든 것으로 친다
            body = b; restore(b)
        }
    }
    init() {
        useCache()
        BusReorder.shared.stop()
        BusReorder.shared.commit = { [weak self] keys, perm in self?.reorder(keys, perm) }
    }
    /// 주변 정류장 카드를 끌어서 순서를 바꿨다(안드로이드 MapCore.reorderNear): 열쇠 목록을 저장해 다음 요청에 싣고(엔진이 그 순서로 그린다),
    /// 이미 받아 둔 도착정보(a · t · g 번호)는 바뀐 순서대로 옮겨 두어 다시 받는 동안 비어 보이지 않게 한 뒤 곧바로 다시 그린다.
    func reorder(_ keys: [String], _ perm: [Int]) {
        guard mode == "bus", busView == "near", keys.count == perm.count, keys.count >= 2, keys.count <= 40,
              Set(perm).count == perm.count, perm.allSatisfy({ $0 >= 0 && $0 < perm.count }), keys.allSatisfy({ !$0.isEmpty && $0.count <= 64 }) else { return }
        ud.set(Json.text(keys), forKey: "map_busord")
        func permute(_ m: inout [String: String], _ pre: String, _ stride: Int) {
            var old: [[String?]] = []
            for i in 0..<perm.count { old.append((0..<stride).map { m[pre + String(i * stride + $0)] }) }
            for j in 0..<perm.count { for q in 0..<stride { let key = pre + String(j * stride + q); if let v = old[perm[j]][q] { m[key] = v } else { m.removeValue(forKey: key) } } }
        }
        for (pre, st) in [("a", 1), ("t", 1), ("g", 4)] { permute(&busRes, pre, st); permute(&arrStash, pre, st) }
        Task { await load() }
    }

    var mode: String { ud.string(forKey: "map_mode") == "subway" ? "subway" : "bus" }
    var reg: String { let r = ud.string(forKey: "map_reg") ?? "seoul"; return ["seoul", "busan", "daegu", "gwangju", "daejeon"].contains(r) ? r : "seoul" }
    var flt: String { let f = ud.string(forKey: "map_flt") ?? "ALL"; return !f.isEmpty && f.count < 12 ? f : "ALL" }
    private var busView: String { ud.string(forKey: "map_busvw") == "fav" ? "fav" : "near" }

    // 지하철 노선도 그림(앱에 들어 있는 데이터) · 역 팝업(엔진이 그린다)
    @Published var metro: MetroData? = nil
    @Published var stnScreen: Screen? = nil
    @Published var showStn = false
    func loadMetro() async {
        if metro != nil { return }
        guard let url = Bundle.main.url(forResource: "metro_native", withExtension: "bin") else { return }
        let m = await Task.detached(priority: .userInitiated) { () -> MetroData? in
            guard let d = try? Data(contentsOf: url) else { return nil }
            return MetroData.load(gz: d)
        }.value
        metro = m
    }
    func tapStation(_ name: String, line: String = "") {
        let n = name.filter { !$0.isWhitespace }
        guard !n.isEmpty else { return }
        showStn = true; stnScreen = nil; stnLine = line; pickName = ""; stnName = n; ttMode = false
        let body = "{\"cap\":\(Servers.cap),\"f\":{\"part\":\"stn\",\"stn\":\(Json.q(n)),\"sl\":\(Json.q(line)),\"reg\":\(Json.q(reg)),\"th\":\"dark\"}}"
        Task {
            if let d = try? await Net.request("POST", Servers.base + "/screen/map", body: body, timeout: 10), let s = try? Screen.parse(d) {
                readStn(d); stnScreen = s
            } else { showStn = false }
        }
    }
    private func readStn(_ d: Data) {
        pickName = ""; pickLine = ""; pickLa = 0; pickLo = 0
        guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let i = o["info"] as? [String: Any] else { return }
        ttLines = (i["lines"] as? [Any] ?? []).map { String(describing: $0) }
        if let m = i["msg"] as? [String: Any] { msgS = m["s"] as? String ?? ""; msgE = m["e"] as? String ?? ""; msgE2 = m["e2"] as? String ?? "" }
        if let p = i["pick"] as? [String: Any] {
            pickName = p["name"] as? String ?? ""; pickLine = p["line"] as? String ?? ""
            pickLa = (p["la"] as? NSNumber)?.doubleValue ?? 0; pickLo = (p["lo"] as? NSNumber)?.doubleValue ?? 0
        }
    }
    static func fill(_ t: String, _ n: String) -> String { t.replacingOccurrences(of: "{n}", with: n) }
    /// 역 팝업 단추(출발 · 도착 · 시간표)
    func sheetAct(_ v: String, host: Host) {
        let home = HomeModel.shared
        if v == "mp.close" { showStn = false; ttMode = false; return }
        if v == "mp.tt" { openTimetable(); return }
        if v.hasPrefix("mt.") { ttAct(v); return }
        if v == "mp.start" || v == "mp.dest" {
            guard !pickName.isEmpty else { return }
            showStn = false
            if home.isRiding { host.say("탑승 안내 중에는 바꿀 수 없어요"); return }
            if v == "mp.start" {
                home.setPlace(HomeModel.START, type: "subway", name: pickName, line: pickLine, lat: pickLa, lng: pickLo)
                let t = MapModel.fill(msgS, pickName); if !t.isEmpty { host.say(t) }
            } else {
                home.setPlace(HomeModel.DEST, type: "subway", name: pickName, line: pickLine, lat: pickLa, lng: pickLo)
                if home.bothSet {
                    let t = MapModel.fill(msgE, pickName); if !t.isEmpty { host.say(t) }
                    host.tab = "home"
                    Task { try? await Task.sleep(nanoseconds: 400_000_000); home.searchRoute(host: host) }
                } else { let t = MapModel.fill(msgE2, pickName); if !t.isEmpty { host.say(t) } }
            }
            return
        }
    }

    private var busRes: [String: String] = [:]
    // 역 검색 · 내 위치의 가장 가까운 역(엔진 info.find · info.near) — 노선도를 그 역으로 옮긴다(안드로이드 R_FIND · R_LOC · MetroMapView.centerOn)
    var findName = "", nearName = ""
    @Published var metroFocus: (name: String, n: Int)? = nil
    private var focusN = 0
    private func focusMetro(_ name: String) -> Bool {
        guard view == "metro", let md = metro, md.findLabel(name) >= 0 else { return false }
        focusN += 1; metroFocus = (name, focusN); return true
    }
    // 버스 정류장 · 도착정보(안드로이드 MapCore): 방향 이름 표 · 다시 받기 횟수 · 새로고침 표시
    private var svFail = 0, retryN = 0, emptyN = 0, failShow = false, stopsFresh = false
    private static var freshCell = "", freshAt = Date.distantPast
    private var ordRaw: String { let s = ud.string(forKey: "map_busord") ?? "[]"; return s.hasPrefix("[") && s.count < 6000 ? s : "[]" }
    /// TAGO 줄의 '→ ○○방향' 이름 표({"정류장id|노선id":"이름"}): 엔진이 info.nx 로 준 이름만 기기에 두고 다음 요청에 실어 보낸다(안드로이드 nxJson · nxTake, 최대 400).
    private var nxKeys: [String] = [], nxVal: [String: String] = [:], nxLoaded = false
    private func nxLoad() {
        if nxLoaded { return }; nxLoaded = true
        guard let raw = ud.string(forKey: "bnx"), raw.count < 60000, let m = Json.obj(Data(raw.utf8)) as? [String: Any] else { return }
        for (k, v) in m { if let t = v as? String, nxKeys.count < 400 { nxKeys.append(k); nxVal[k] = t } }
    }
    private func nxJson() -> String { nxLoad(); return "{" + nxKeys.compactMap { k in nxVal[k].map { "\(Json.q(k)):\(Json.q($0))" } }.joined(separator: ",") + "}" }
    private func nxTake(_ m: [String: Any]) {
        nxLoad()
        for (k, v) in m {
            guard let t = v as? String, k.count <= 80, t.count <= 40 else { continue }
            nxKeys.removeAll { $0 == k }; nxKeys.append(k); nxVal[k] = t
        }
        while nxKeys.count > 400 { nxVal[nxKeys.removeFirst()] = nil }
        ud.set("{" + nxKeys.compactMap { k in nxVal[k].flatMap { $0.isEmpty ? nil : "\(Json.q(k)):\(Json.q($0))" } }.joined(separator: ",") + "}", forKey: "bnx")          // 빈 이름(이번엔 못 알아냄)은 이번 실행 동안만
    }
    /// 공공 API 가 '비어 있음'을 준 도착정보 칸 수(안드로이드 emptyArrCount · NetPost.busEmpty).
    private var emptyArrCount: Int {
        busRes.filter { e in e.key.range(of: "^[af][0-9]{1,3}$", options: .regularExpression) != nil && e.value.count <= 4000
            && (e.value.contains("\"totalCount\":0") || e.value.contains("\"totalCount\": 0") || e.value.contains("\"items\":\"\"")) }.count
    }
    static let emptyWait: [Double] = [1.5, 3, 4.5, 8, 8, 12]
    /// 받은 뒤: 서버가 몇 곳을 못 받았으면 1.5 · 3 · 4.5초 뒤 다시(세 번까지), 다 받았는데 '비어 있음'인 곳이 남았으면 보이는 동안 조용히 다시(여섯 번까지) — 안드로이드 s362 · s454.
    private func afterBusLoad() {
        guard mode == "bus" else { return }
        if svFail > 0 && retryN < 3 {
            retryN += 1; let w = 1.5 * Double(retryN), mine = seq
            Task { try? await Task.sleep(nanoseconds: UInt64(w * 1e9)); if mine == seq, mode == "bus", !loading, UIApplication.shared.applicationState == .active { busRefresh() } }
        } else if svFail == 0 {
            retryN = 0
            guard emptyArrCount > 0, emptyN < MapModel.emptyWait.count else { if emptyArrCount == 0 { emptyN = 0 }; return }
            let w = MapModel.emptyWait[emptyN]; emptyN += 1; let mine = seq
            Task { try? await Task.sleep(nanoseconds: UInt64(w * 1e9)); if mine == seq, mode == "bus", !loading, !busRefreshing, UIApplication.shared.applicationState == .active, emptyArrCount > 0 { busRefresh() } }
        }
    }
    /// s451: 지도를 2초 꾹 눌러 고른 곳(위도, 경도) — 있으면 엔진이 그 주변 100m 정류장을 찾는다. 앱을 끄면 사라지고, 내 위치(새로고침 · 📍)를 누르면 버린다.
    private var busPin: (Double, Double)? = nil
    private var busSel = -1

    // 화면에서 읽은 것(info): 정류장 · 노선 · 즐겨찾기 규칙 · 지방 노선 목록
    var stops: [[String: Any]] = []
    var rts: [Int: [[String]]] = [:]
    var favMax = 12, aliasMax = 10
    var favTxAdd = "", favTxRm = "", favTxFull = ""
    var regionStns: [(String, String)] = []
    var msgS = "", msgE = "", msgE2 = ""
    var pickName = "", pickLine = "", pickLa = 0.0, pickLo = 0.0
    var stnLine = ""
    @Published var aliasEdit: AliasEdit? = nil
    @Published var routeOpen = false
    @Published var ttMode = false
    var stnName = ""
    var ttLines: [String] = [], ttDks: [String] = [], ttDays: [String] = []
    var ttLine = "", ttDay = "", ttDk = "", ttState = "loading", needLine = "", needDay = "", ttAsked = ""
    var ttRes: [String: String] = [:]
    var ttSeq = 0, ttNeed = false
    let route = BusRoute()
    var pkBusName = "", pkBusId = ""
    struct AliasEdit: Identifiable { let id = UUID(); let key: String; let name: String; let cur: String }

    var favRaw: String { let s = ud.string(forKey: "map_busfav") ?? "[]"; return s.hasPrefix("[") ? s : "[]" }
    var alRaw: String { let s = ud.string(forKey: "map_busal") ?? "{}"; return s.hasPrefix("{") ? s : "{}" }
    private var favList: [[String: Any]] { ((try? JSONSerialization.jsonObject(with: Data(favRaw.utf8))) as? [[String: Any]]) ?? [] }
    private var aliasMap: [String: String] { ((try? JSONSerialization.jsonObject(with: Data(alRaw.utf8))) as? [String: String]) ?? [:] }

    func readInfo(_ d: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let i = o["info"] as? [String: Any] else { return }
        findName = ((i["find"] as? [String: Any])?["name"] as? String).map { String($0.prefix(40)) } ?? ""
        nearName = ((i["near"] as? [String: Any])?["name"] as? String).map { String($0.prefix(40)) } ?? ""
        if let nx = i["nx"] as? [String: Any] { nxTake(nx) }
        for k in busRes.keys where k.range(of: "^r[0-9]{1,3}$", options: .regularExpression) != nil { busRes.removeValue(forKey: k) }          // 노선 경유 정류장 목록(큰 본문)은 엔진이 이름만 뽑은 뒤 버린다
        svFail = 0
        if let br = i["bres"] as? [String: Any] {          // 서버가 정류장 · 도착정보를 받아 줬다 — 본문을 모아 두고 다음 갱신 · 즐겨찾기에 쓴다(안드로이드 addBusRes)
            for (k, v) in br {
                guard let t = v as? String, k.count <= 4 else { continue }
                if k.range(of: "^[tu][0-9]{1,3}$", options: .regularExpression) != nil, t.isEmpty { busRes.removeValue(forKey: k); continue }          // 못 받은 경유노선은 다음에 엔진이 다시 부탁한다
                if ["tp", "gg", "tn", "d1"].contains(k), !t.isEmpty, t != busRes[k] { for x in busRes.keys where x.range(of: "^[tu][0-9]{1,3}$", options: .regularExpression) != nil { busRes.removeValue(forKey: x) } }
                busRes[k] = t
            }
            svFail = (i["svf"] as? NSNumber)?.intValue ?? 0
        }
        if let rs = i["rs"] as? [[Any]] { regionStns = rs.compactMap { $0.count == 2 ? (String(describing: $0[0]), String(describing: $0[1])) : nil } } else { regionStns = [] }
        stops = Array((i["stops"] as? [[String: Any]] ?? []).prefix(40))
        if let fp = i["favp"] as? [String: Any] {
            favMax = (fp["max"] as? NSNumber)?.intValue ?? favMax; aliasMax = (fp["al"] as? NSNumber)?.intValue ?? aliasMax
            favTxAdd = fp["add"] as? String ?? ""; favTxRm = fp["rm"] as? String ?? ""; favTxFull = fp["full"] as? String ?? ""
        }
        rts = [:]
        if let r = i["rts"] as? [String: Any] {
            for (k, v) in r { if let ik = Int(k), let arr = v as? [[Any]] { rts[ik] = arr.prefix(40).compactMap { $0.count >= 3 ? $0.prefix(3).map { String(describing: $0) } : nil } } }
        }
    }
    private func toggleFav(_ i: Int, host: Host) -> Bool {
        guard i >= 0, i < stops.count, let id = stops[i]["id"] as? String, !id.isEmpty else { return false }
        var fl = favList
        if let at = fl.firstIndex(where: { ($0["id"] as? String) == id }) { fl.remove(at: at); if !favTxRm.isEmpty { host.say(favTxRm) } }
        else {
            if fl.count >= favMax { if !favTxFull.isEmpty { host.say(favTxFull) }; return false }
            fl.append(stops[i]); if !favTxAdd.isEmpty { host.say(favTxAdd) }
        }
        if let d = try? JSONSerialization.data(withJSONObject: fl), let s = String(data: d, encoding: .utf8) { ud.set(s, forKey: "map_busfav") }
        return true
    }
    func setAlias(_ key: String, _ text: String) {
        guard !key.isEmpty else { return }
        var m = aliasMap
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(aliasMax))
        if t.isEmpty { m.removeValue(forKey: key) } else { m[key] = t }
        if let d = try? JSONSerialization.data(withJSONObject: m), let s = String(data: d, encoding: .utf8) { ud.set(s, forKey: "map_busal") }
        Task { await load() }
    }
    func aliasFor(_ i: Int) -> AliasEdit? {
        guard i >= 0, i < stops.count, let id = stops[i]["id"] as? String, !id.isEmpty else { return nil }
        return AliasEdit(key: id, name: stops[i]["nm"] as? String ?? "", cur: aliasMap[id] ?? "")
    }
    private var seq = 0
    var gps: (Double, Double)? { LocationStore.shared.last.map { ($0.coordinate.latitude, $0.coordinate.longitude) } }

    // MARK: 요청
    private func facts(_ part: String, q: String = "") -> String {
        var f = "{\"part\":\(Json.q(part)),\"mode\":\(Json.q(mode)),\"reg\":\(Json.q(reg)),\"flt\":\(Json.q(flt)),\"th\":\"dark\""
        if !q.isEmpty { f += ",\"q\":\(Json.q(String(q.prefix(20))))" }          // 역 검색어 → 엔진 info.find(노선도에서 찾아갈 역)
        if let g = gps { f += ",\"gps\":[\(g.0),\(g.1)]" }
        return f + "}"
    }
    private func headBody(q: String = "") -> String { "{\"cap\":\(Servers.cap),\"f\":\(facts("h", q: q))}" }
    private func bodyBody() -> String {
        var f = facts("b")
        if mode == "bus" {
            f.removeLast()
            // svo: 쓸 만한 도착정보가 오면 서버가 일찍 돌려준다(s464) · nf: 새로고침 — 정류장 목록을 보관본 없이 · fl: 세 번 다시 받아도 빈 곳은 '다시 시도 ›' 로 · nx: 방향 이름 표(s468)
            f += ",\"bus\":{\"vw\":\(Json.q(busView)),\"sel\":\(busSel),\"sv\":1,\"svb\":300,\"svo\":1" + (stopsFresh ? ",\"nf\":1" : "") + (failShow ? ",\"fl\":1" : "")
                + ",\"fav\":\(favRaw),\"nx\":\(nxJson()),\"al\":\(alRaw),\"ord\":\(ordRaw)"
            if let g = gps { f += ",\"lat\":\(g.0),\"lng\":\(g.1)" }
            if let p = busPin { f += ",\"pin\":[\(p.0),\(p.1)]" }
            f += ",\"res\":{" + busRes.map { "\(Json.q($0.key)):\(Json.q($0.value))" }.joined(separator: ",") + "}}}"
        }
        return "{\"cap\":\(Servers.cap),\"f\":\(f)}"
    }

    // MARK: 받기
    func load(quiet: Bool = false) async {
        seq += 1; let my = seq
        loading = true; defer { if my == seq { loading = false } }
        if mode == "bus" { failShow = retryN >= 3 }
        if quiet && mode == "bus" { stashArrivals() }          // 조용한 갱신: 보던 도착정보는 챙겨 두고 새로 받는다(못 받으면 되돌린다 — 비어 버린 채 "도착정보 없음"이 되지 않게)
        var hd: Data? = nil
        if !quiet { hd = try? await Net.request("POST", Servers.base + "/screen/map", body: headBody(), timeout: 8) }          // 조용한 갱신은 본문(도착정보)만 — 머리줄은 그대로
        if my != seq { return }
        if let hd = hd, let s = try? Screen.parse(hd) { head = s; ScreenCache.shared.put(hKey(), s) }
        var last: Data? = nil
        for round in 0..<8 {
            guard let d = try? await Net.request("POST", Servers.base + "/screen/map", body: bodyBody(), timeout: 10) else { break }
            if my != seq { return }
            last = d
            let need = readNeed(d)
            if need.isEmpty || round == 7 { break }
            // 엔진이 받아 오라고 한 주소를 동시에 받아 res 에 담는다
            let got = await withTaskGroup(of: (String, String).self) { g -> [(String, String)] in
                for n in need { g.addTask { (n.0, await MapModel.busGet(n.1)) } }
                var out: [(String, String)] = []
                for await x in g { out.append(x) }
                return out
            }
            for (k, v) in got {
                if quiet, v.isEmpty, MapModel.isArrKey(k), let o = arrStash[k], Date().timeIntervalSince(arrStashAt) < 45 { busRes[k] = o }          // 공공 API 가 잠깐 비어 와도 45초 안에 받은 값은 그대로(안드로이드 KEEP_OLD_MS)
                else { busRes[k] = v }
            }
        }
        if my != seq { return }
        guard let d = last, let s = try? Screen.parse(d) else {
            if mode == "bus" { busFailAt = Date(); busRes.merge(arrStash) { cur, _ in cur }; arrStash = [:] }          // 받기가 실패했다 — 8초 뒤 다시(박자를 기다리지 않는다)
            if body == nil { error = "노선도를 받지 못했어요" }; return
        }
        if mode == "bus" { BusCd.shared.setSourceAge(0); busAt = Date(); busFailAt = nil; busLL = gps; arrStash = [:]; MapModel.busSession = true }
        body = s; error = nil
        readInfo(d)
        afterBusLoad()
        view = ((((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["info"] as? [String: Any])?["view"] as? String) ?? ""
        if busSel < 0, busPin == nil, readNeed(d).isEmpty, let k = bKey() { ScreenCache.shared.put(k, s) }          // 정류장을 골라 펼친 화면 · 아직 덜 받은 화면은 담지 않는다
    }

    // MARK: 버스 도착정보 자동 갱신 — 안드로이드 busTick · busArrCheck · busLocCheck · busStaleKick · busRefresh
    // s454/s461: 가장 빨리 오는 차가 가까울수록 자주 다시 받는다(2분 안 15초 · 5분 안 30초 · 그 밖 90초). 박자 확인은 5초마다 — 받기에 실패했거나 엔진이 정한 유통기한이 지난 숫자가 있으면 8초 뒤 곧바로 다시,
    // 다른 탭을 다녀왔거나 앱을 다시 켰을 때 15초가 넘었으면 곧바로. 위치는 30초마다 재확인해 55m(0.0005°) 넘게 움직였으면 새 자리의 정류장 · 도착정보를 받는다. 받은 지 10분이 넘으면 무조건 새로.
    // 타고 가는 중(탑승 확정 뒤)에는 멈춘다(서버 요청 0 — 승차 대기 중에는 계속).
    private var busAt = Date.distantPast, busFailAt: Date? = nil, busLocAt = Date.distantPast
    private var busLL: (Double, Double)? = nil
    private var busRefreshing = false, busRefAt = Date.distantPast
    private var arrStash: [String: String] = [:], arrStashAt = Date.distantPast
    static let arrGapNear: TimeInterval = 15, arrGapMid: TimeInterval = 30, arrGapFar: TimeInterval = 90, arrRetry: TimeInterval = 8, arrResume: TimeInterval = 15, busFresh: TimeInterval = 600
    nonisolated static func arrGap(_ rem: Double) -> TimeInterval { rem <= 120 ? 15 : rem <= 300 ? 30 : 90 }          // = arrGapNear · Mid · Far
    /// 도착정보 열쇠(안드로이드 ARR_KEY [afgh][0-9]{1,3}).
    nonisolated static func isArrKey(_ k: String) -> Bool {
        guard let f = k.first, "afgh".contains(f) else { return false }
        let r = k.dropFirst(); return (1...3).contains(r.count) && r.allSatisfy { $0.isASCII && $0.isNumber }
    }
    private func stashArrivals() {
        if arrStash.isEmpty { arrStash = busRes.filter { MapModel.isArrKey($0.key) }; arrStashAt = busAt }
        for k in busRes.keys where MapModel.isArrKey(k) { busRes.removeValue(forKey: k) }
    }
    private var busAboard: Bool { RideLoop.shared.running && !RideLoop.shared.lvJson.contains("\"wait\"") }
    private func busRefresh() {
        if busRefreshing && Date().timeIntervalSince(busRefAt) < 20 { return }
        busRefreshing = true; busRefAt = Date(); busAt = busRefAt
        Task { await load(quiet: true); busRefreshing = false }
    }
    /// 5초마다(앞에 있을 때만) 부른다.
    func busBeat() {
        guard mode == "bus", body != nil, !loading, !busAboard else { return }
        let now = Date()
        if now.timeIntervalSince(busAt) > MapModel.busFresh { busRefresh(); return }
        if busView == "near", busPin == nil, now.timeIntervalSince(busLocAt) >= 30 {          // 위치 재확인 — 그대로면 아무것도 받지 않는다(숫자는 기기에서 줄어들기만 한다)
            busLocAt = now
            if let g = gps, let o = busLL, abs(g.0 - o.0) > 0.0005 || abs(g.1 - o.1) > 0.0005 { busRes = [:]; busSel = -1; busRefresh(); return }
        }
        if busHeld { return }          // s505: 다른 탭을 다녀왔다 — 받은 지 5분까지는 시간만 줄인다(위치가 바뀌면 위에서 새로 받는다)
        if let f = busFailAt, now.timeIntervalSince(f) >= MapModel.arrRetry { busRefresh(); return }
        guard let b = body else { return }
        let sc = BusCd.shared.scan(b.body, now: now)
        if sc.stale && now.timeIntervalSince(busAt) >= MapModel.arrRetry { busRefresh(); return }
        guard let r = sc.minRem else { return }          // 도착 숫자가 없으면 건너뛴다
        if now.timeIntervalSince(busAt) >= MapModel.arrGap(r) { busRefresh() }
    }
    /// 앱이 앞으로 돌아왔을 때: 마지막으로 받은 지 15초가 넘었으면 박자를 기다리지 않고 곧바로 조용히 다시 받는다.
    func busStaleKick() {
        guard mode == "bus", body != nil, !loading, !busAboard, !busRefreshing, !busHeld, Date().timeIntervalSince(busAt) >= MapModel.arrResume else { return }
        busRefresh()
    }

    // s505 (YJ: "앱에서 한번 훑어서 있는 데이터는 그대로 쓰고 다른 탭을 다녀와도 시간만 줄어들어도 돼 · 약 5분 유지 후 다시 불러와도 되고" — 안드로이드 busHold · busRestoreHeld):
    //   다른 탭(아래 탭 · 버스/지하철)을 다녀오면 이번 실행에서 받아 둔 같은 자리 · 같은 보기(주변/즐겨찾기) 화면으로 시간만 줄이고, 받은 지 5분이 될 때까지는 다시 받지 않는다(그 뒤 평소 박자).
    //   위치가 55m 넘게 바뀌면 · 당겨서 새로고침하면 그대로 새로 받는다. 버스 탭에 머물러 보는 동안의 박자(15 · 30 · 90초)는 예전과 같다. 앱을 새로 켰을 때는 붙들지 않는다.
    static let busHoldSec: TimeInterval = 300
    static var busSession = false                  // 이번 실행에서 버스 도착정보를 받은 적이 있다(앱을 새로 켠 직후의 옛 화면은 붙들지 않는다)
    private var busHoldAt: Date? = nil             // 이 시각(busAt)에 받은 도착정보를 들고 있는 중 — 그 뒤 새로 받으면(busAt 이 바뀌면) 저절로 풀린다
    private var busHeld: Bool { busHoldAt != nil && busHoldAt == busAt && Date().timeIntervalSince(busAt) < MapModel.busHoldSec }
    /// 기억해 둔 버스 화면이 받은 지 5분 안이면 다시 받지 않고 그 화면에서 시간만 줄인다. 그렇게 했으면 true(아니면 예전처럼 받는다).
    func holdCached() -> Bool {
        guard mode == "bus", MapModel.busSession, head != nil, body != nil, busSel < 0, busPin == nil, let k = bKey(),
              let age = ScreenCache.shared.age(k), age >= 0, age < MapModel.busHoldSec else { return false }
        busAt = Date().addingTimeInterval(-age); busHoldAt = busAt; busLL = gps; busLocAt = Date(); busFailAt = nil
        return true
    }

    /// 엔진 답의 info.bus.need: [{k, url}] — 받아 올 주소(최대 64).
    private func readNeed(_ d: Data) -> [(String, String)] {
        guard mode == "bus", let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let i = o["info"] as? [String: Any],
              let b = i["bus"] as? [String: Any], let n = b["need"] as? [[String: Any]] else { return [] }
        return n.prefix(64).compactMap { x in
            guard let k = x["k"] as? String, let u = x["url"] as? String else { return nil }
            return (String(k.prefix(4)), String(u.prefix(600)))
        }
    }

    /// 공공 API 주소를 버스 전용 프록시(/tago)로 받는다. 안 되면 route-v2 의 /bus-tago 로 한 번 더. 허용 호스트가 아니면 빈 글.
    nonisolated static func busGet(_ raw: String) async -> String {
        if raw.hasPrefix(Servers.news + "/bus-stops?"), raw.count < 200, raw.range(of: "^[A-Za-z0-9:/._?=&%-]+$", options: .regularExpression) != nil {
            if let d = try? await Net.request("GET", raw, timeout: 9), let s = String(data: d, encoding: .utf8), s.count > 2 { return s }
            return ""
        }
        guard raw.range(of: "^https?://(apis\\.data\\.go\\.kr|ws\\.bus\\.go\\.kr)/", options: .regularExpression) != nil,
              let enc = raw.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else { return "" }
        for base in [Servers.bus + "/tago?url=", Servers.base + "/bus-tago?url="] {
            if let d = try? await Net.request("GET", base + enc, timeout: 8), let s = String(data: d, encoding: .utf8), s.count > 2 { return s }
        }
        return ""
    }

    // MARK: 눌림
    func cat(_ v: String) {
        if v.hasPrefix("m:") { ud.set(v.dropFirst(2) == "subway" ? "subway" : "bus", forKey: "map_mode"); busRes = [:]; body = nil; BusReorder.shared.stop() }
        else if v.hasPrefix("r:") { ud.set(String(v.dropFirst(2)), forKey: "map_reg"); ud.set("ALL", forKey: "map_flt") }
        else if v.hasPrefix("f:") { ud.set(String(v.dropFirst(2)), forKey: "map_flt") }
        else { return }
        useCache()          // 본 적 있는 칸이면 그 화면을 먼저(새로 받으면 바꾼다)
        if v == "m:bus", holdCached() { return }          // s505: 버스/지하철을 다녀왔다 — 받아 둔 도착정보로 시간만 줄인다
        Task { await load() }
    }
    func call(_ v: String, host: Host) {
        if v == "mp.vw.near" || v == "mp.vw.fav" {
            let nv = String(v.dropFirst(6)); if nv == busView { return }
            ud.set(nv, forKey: "map_busvw"); busSel = -1; retryN = 0; emptyN = 0; BusReorder.shared.stop(); useCache(); Task { await load() }
        } else if v == "mp.find" {
            let q = (ud.string(forKey: "field.mq") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard q.filter({ !$0.isWhitespace }).count >= 2 else { return }
            Task { await findStation(q, host: host) }
        } else if v == "mp.loc" && mode != "bus" {
            Task { await nearestStation(host: host) }
        } else if v == "mp.rt" {          // 카드의 '다시 시도 ›': 도착정보 · 경유노선만 비우고(정류장 목록은 둔다) 다시 받는다
            failShow = false; retryN = 0; emptyN = 0
            for k in busRes.keys where MapModel.isArrKey(k) || k.range(of: "^[tu][0-9]{1,3}$", options: .regularExpression) != nil { busRes.removeValue(forKey: k) }
            Task { await load() }
        } else if v == "mp.rf" || v == "mp.loc" {
            busPin = nil; busSel = -1; retryN = 0; emptyN = 0
            LocationStore.shared.start()
            if busView == "fav" && v == "mp.rf" { busRes = [:]; Task { await load() }; return }          // 즐겨찾기 새로고침: 도착정보를 다시 받는다
            // 새로고침 · 📍: 정류장 목록도 보관본 없이 다시 조회 — 같은 칸(약 110m)을 1분 안에 또 누르면 방금 받은 것을 쓴다(공공 API 보호, 안드로이드 setBusLocFresh)
            let cell = gps.map { "\(Int(($0.0 * 1000).rounded()))_\(Int(($0.1 * 1000).rounded()))" } ?? ""
            if cell != MapModel.freshCell || Date().timeIntervalSince(MapModel.freshAt) >= 60 { MapModel.freshCell = cell; MapModel.freshAt = Date(); stopsFresh = true }
            busRes = [:]; Task { await load() }
        } else if v.hasPrefix("mp.lp.") {          // 지도 2초 꾹 → 그 주변 100m 정류장(좌표는 앱이 붙이고 무엇을 할지는 엔진이 정한다)
            guard mode == "bus", busView == "near", let u = v.dropFirst(6).firstIndex(of: "_"),
                  let la = Double(v.dropFirst(6)[..<u]), let lo = Double(v.dropFirst(6)[v.dropFirst(6).index(after: u)...]),
                  abs(la) <= 85, abs(lo) <= 180 else { return }
            busPin = (la, lo); busRes = [:]; busSel = -1; Task { await load() }
        } else if v.hasPrefix("mp.pc.") || v.hasPrefix("mp.pm."), let i = Int(v.dropFirst(6)) {
            busSel = i; Task { await load() }
        } else if v.hasPrefix("mp.fv."), let i = Int(v.dropFirst(6)) {
            if toggleFav(i, host: host) { Task { await load() } }
        } else if v.hasPrefix("mp.al."), let i = Int(v.dropFirst(6)) {
            aliasEdit = aliasFor(i)
        } else if v.hasPrefix("br.") {
            if routeOpen { brAct(v, host: host) } else { openRoute(v) }
        } else if v.hasPrefix("mr."), let i = Int(v.dropFirst(3)), i >= 0, i < regionStns.count {
            tapStation(regionStns[i].0, line: regionStns[i].1)
        } else if v == "mp.close" || v == "mp.start" || v == "mp.dest" || v == "mp.tt" || v.hasPrefix("mt.") {
            sheetAct(v, host: host)
        } else { host.say("이 기능은 다음 단계에서 연결돼요") }
    }

    /// 역 검색(머리줄 입력칸 mq · 엔터 = mp.find): 엔진에 검색어를 실어 머리줄을 다시 받고, 엔진이 고른 역(info.find)으로 노선도를 옮겨 그 역 팝업을 연다.
    private func findStation(_ q: String, host: Host) async {
        guard let d = try? await Net.request("POST", Servers.base + "/screen/map", body: headBody(q: q), timeout: 8) else { host.say("'\(q)' 역을 찾지 못했어요"); return }
        if let s = try? Screen.parse(d) { head = s }
        readInfo(d)
        if findName.isEmpty || !focusMetro(findName) { host.say("'\(q)' 역을 찾지 못했어요") }
    }
    /// 지하철 노선도의 '📍 내 위치': 지금 위치를 확인해 엔진이 고른 가장 가까운 역(info.near)으로 옮긴다.
    private func nearestStation(host: Host) async {
        host.say("내 위치 확인 중...")
        let st = LocationStore.shared
        st.start()
        var fix = st.last.flatMap { abs($0.timestamp.timeIntervalSinceNow) < 60 ? $0 : nil }
        for _ in 0..<12 where fix == nil {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let l = st.last, abs(l.timestamp.timeIntervalSinceNow) < 60 { fix = l }
        }
        if fix == nil {
            host.say(st.status == .denied || st.status == .restricted ? "위치 권한이 필요해요" : "현재 위치를 찾지 못했어요"); return
        }
        guard let d = try? await Net.request("POST", Servers.base + "/screen/map", body: headBody(), timeout: 8) else { host.say("현재 위치를 찾지 못했어요"); return }
        readInfo(d)
        if !nearName.isEmpty && focusMetro(nearName) { host.say(nearName + " (가장 가까운 역)") } else { host.say("가까운 역을 지도에서 찾지 못했어요") }
    }
}

private struct StnTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
private struct StnHKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct MapTab: View {
    let pal: Palette
    @StateObject private var m = MapModel()
    @EnvironmentObject var host: Host
    @Environment(\.scenePhase) private var phase
    // 역 팝업 끌기(안드로이드 stnSheetBox · 웹 _nmDragDismiss): 위로 끌면 시간표가 손가락을 따라 자라 오르고, 아래로 끌면 시트가 손가락을 따라 내려가다 놓으면 닫힌다.
    @State private var stnBaseH: CGFloat = 0        // 팝업이 가만히 있을 때 높이(끌기 기준)
    @State private var stnGrow: CGFloat = 0         // 위로 끌어 늘어난 만큼
    @State private var stnDown: CGFloat = 0         // 아래로 끌려 내려간 만큼
    @State private var stnDragging = false
    @State private var stnTop: CGFloat = 0          // 팝업 윗변의 화면 높이(끌기를 시작한 자리가 위쪽 띠인지 가릴 때)
    private func stnDrag(top: Bool) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { g in
                let dy = g.translation.height, dx = g.translation.width
                if !stnDragging {
                    guard abs(dy) > abs(dx) * 1.2 else { return }                       // 세로로 끌려야 확정(단추 · 알약 누르기는 그대로)
                    if m.ttMode && (dy < 0 || g.startLocation.y - stnTop > 72) { return }          // 시간표: 위로 끌기는 목록 스크롤, 아래로 끌어 닫기는 윗부분(제목 띠)에서 시작했을 때만 — 목록 스크롤과 안 부딪친다
                    stnDragging = true
                }
                if dy < 0 && !m.ttMode { stnGrow = max(0, min(UIScreen.main.bounds.height * 0.62 - stnBaseH, -dy)); stnDown = 0 }
                else if dy > 0 { stnDown = dy; stnGrow = 0 }
            }
            .onEnded { g in
                guard stnDragging else { return }
                stnDragging = false
                let dy = g.translation.height, fling = g.predictedEndTranslation.height - dy          // 놓은 뒤 더 갈 만큼 ≈ 속도
                if dy < 0 && !m.ttMode {
                    if stnGrow >= 28 || fling < -150 { withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)) { m.openTimetable(); stnGrow = 0 } }
                    else { withAnimation(.timingCurve(0, 0, 0.58, 1, duration: 0.18)) { stnGrow = 0 } }
                } else if dy > 0 {
                    if stnDown >= (m.ttMode ? 56 : 40) || fling > 130 {
                        let h = max(1, stnBaseH), dur = 0.16 + 0.08 * max(0, 1 - Double(stnDown / h))
                        withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: dur)) { stnDown = UIScreen.main.bounds.height }
                        DispatchQueue.main.asyncAfter(deadline: .now() + dur) { m.showStn = false; m.ttMode = false; stnDown = 0; stnGrow = 0 }
                    } else { withAnimation(.timingCurve(0, 0, 0.58, 1, duration: 0.18)) { stnDown = 0 } }
                }
            }
    }
    var body: some View {
        VStack(spacing: 0) {
            if let h = m.head { VStack(spacing: 0) { ForEach(h.head + h.body) { NodeView(node: $0, pal: pal) } } }
            ZStack {
                if let s = m.body { ScreenBody(screen: s, pal: pal, swipe: SwipeCfg(tab: "map", host: host), onPull: m.mode == "bus" ? { host.reloadTick += 1 } : nil).transition(.arrival) }
                else { SkelScreen(kind: "map", pal: pal).transition(.identity) }
                if m.view == "metro", let md = m.metro {
                    MetroMapView(data: md, filter: md.filterIndex(m.flt), focus: m.metroFocus) { m.tapStation($0) }
                }
                if m.showStn {
                    ZStack(alignment: .bottom) {
                        Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { m.showStn = false }
                        Group {
                            if let s = m.stnScreen { ScreenBody(screen: s, pal: pal, eager: !m.ttMode) } else { ProgressView().frame(height: 120) }
                        }
                        .frame(maxWidth: 520)
                        // 시간표는 화면 62% 높이로 고정하고 목록이 그 안을 채워 스크롤한다(안 그러면 목록이 첫 줄만 보이고 잘린다). 역 팝업은 내용 높이(최대 520).
                        .frame(minHeight: m.ttMode ? UIScreen.main.bounds.height * 0.62 : (stnGrow > 0 ? stnBaseH + stnGrow : nil),
                               maxHeight: m.ttMode ? UIScreen.main.bounds.height * 0.62 : (stnGrow > 0 ? stnBaseH + stnGrow : 520), alignment: .top)
                        .fixedSize(horizontal: false, vertical: !m.ttMode && stnGrow == 0)
                        .background(GeometryReader { Color.clear.preference(key: StnHKey.self, value: m.ttMode || stnGrow > 0 ? 0 : $0.size.height) })
                        .onPreferenceChange(StnHKey.self) { if $0 > 0 { stnBaseH = $0 } }
                        .background(GeometryReader { Color.clear.preference(key: StnTopKey.self, value: $0.frame(in: .global).minY) })
                        .onPreferenceChange(StnTopKey.self) { if !stnDragging { stnTop = $0 } }
                        .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.3), value: m.ttMode)          // 시간표가 열리면 시트가 62% 높이까지 부드럽게(안드로이드 animSheetH 120~300ms)
                        .background(pal.color("card") ?? .black)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20))
                        .offset(y: stnDown)
                        .simultaneousGesture(stnDrag(top: false))
                        .sheetIn()
                    }
                }
                if m.routeOpen { RouteSheet(route: m.route, pal: pal) { m.closeRoute() } }
                if let ae = m.aliasEdit {
                    AliasCard(edit: ae, pal: pal, maxLen: m.aliasMax, onSave: { m.setAlias(ae.key, $0); m.aliasEdit = nil }, onClose: { m.aliasEdit = nil })
                }
                if let e = m.error, m.body == nil { RetryCard(msg: e, pal: pal) }
            }
            .arrivalFade(m.body != nil)
        }
        .background(pal.color("bg") ?? Color(.systemBackground))
        .task {
            LocationStore.shared.start(); await m.loadMetro()
            if !m.holdCached() { await m.load() }          // s505: 다른 탭을 다녀왔다 — 받은 지 5분 안이면 기억해 둔 화면에서 시간만 줄인다
            // 확인용(-mapStn 강남 [-mapTt 1]): 그 역의 팝업(과 시간표)을 자동으로 연다 — 캐릭터 놀이터 · 팝업 모양 확인
            if let n = UserDefaults.standard.string(forKey: "mapStn"), !n.isEmpty {
                m.tapStation(n)
                if UserDefaults.standard.bool(forKey: "mapTt") { try? await Task.sleep(nanoseconds: 9_000_000_000); m.openTimetable() }
            }
        }
        .onReceive(host.actPublisher) { x in
            guard x.tab == "map" else { return }
            if x.a == "cat" { m.cat(x.v) } else if x.a == "call" { m.call(x.v, host: host) }
        }
        .onChange(of: host.reloadTick) { _ in Task { await m.load() } }
        .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000_000); if UIApplication.shared.applicationState == .active { m.busBeat() } } }          // 버스 도착정보 자동 갱신(5초마다 판단)
        .onChange(of: phase) { p in if p == .active { m.busStaleKick() } }
    }
}
