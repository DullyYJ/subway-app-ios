import SwiftUI
import UIKit
import ImageIO

/// 시작 화면 직접 광고(안드로이드 s501 SplashAd.java + OpenView 광고 칸, YJ: "업데이트 없이 앱 켤 때 광고 — 지금은 없지만 미래를 위해 미리 넣어 두자").
///   · 켤 때: 받아 둔 목록 + 받아 둔 그림으로 고른다(AdCore.pick) — 통신을 기다리지 않는다. 고른 게 없으면 아무것도 안 뜬다(예전 그대로).
///   · 켠 뒤 5초 지나 뒤에서: GET /app-ad 로 목록을 새로 받고(20분에 한 번까지), 아직 없는 그림만 내려받아 둔다(다음에 켤 때 쓴다). 안 쓰는 그림은 지운다.
///   · 광고를 켜고 끄는 일 · 그림 · 링크 · 기간 · 하루 횟수는 모두 서버(KV 'app-ad')가 정한다 — 앱 업데이트가 필요 없다. 보내는 것은 앱 이름(gdm)뿐.
enum SplashAd {
    private static let kCfg = "ad_cfg", kCnt = "ad_cnt", kRot = "ad_rot", kAt = "ad_at"
    private static let gap: TimeInterval = 20 * 60
    private static let maxBytes = 1536 * 1024
    private static let busy = NSLock()
    private static var running = false

    struct Pick: Identifiable { let id: String; let image: UIImage; let bg: UIColor; let link: String }

    private static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("ad", isDirectory: true)
    }
    private static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// 이번에 켤 때 보여 줄 광고. 없으면 nil. 설정 읽기 · 파일 목록 · 그림 한 장 읽기(가로 1440 안쪽으로 줄여서)뿐.
    static func pick() -> Pick? {
        let ud = UserDefaults.standard
        let ads = AdCore.parse(ud.string(forKey: kCfg) ?? "")
        if ads.isEmpty { return nil }
        let have = Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
        guard let ad = AdCore.pick(ads, now: nowMs(), have: have, saved: ud.string(forKey: kCnt), rot: Int64(ud.integer(forKey: kRot))),
              let img = load(dir.appendingPathComponent(AdCore.file(ad))) else { return nil }
        let c = ad.bg
        let bg = UIColor(red: CGFloat((c >> 16) & 0xFF) / 255, green: CGFloat((c >> 8) & 0xFF) / 255, blue: CGFloat(c & 0xFF) / 255, alpha: 1)
        return Pick(id: ad.id, image: img, bg: bg, link: ad.link)
    }
    /// 실제로 그렸을 때만 하루 횟수 · 돌림 순서를 올린다.
    static func shown(_ id: String) {
        let ud = UserDefaults.standard
        ud.set(AdCore.bump(ud.string(forKey: kCnt), AdCore.day(nowMs()), id), forKey: kCnt)
        ud.set(ud.integer(forKey: kRot) + 1, forKey: kRot)
    }
    /// 광고 링크를 연다(https 만).
    @MainActor static func open(_ link: String) {
        guard AdCore.https(link), let u = URL(string: link) else { return }
        UIApplication.shared.open(u)
    }

    /// 그림을 줄여 읽는다(머리로 크기 · 비율을 먼저 보고, 풀 때도 가로 1440 · 220만 화소 안쪽으로 — 압축 폭탄으로 메모리가 터지지 않게). 못 읽으면 nil.
    private static func load(_ u: URL) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let (w, h) = dims(src), AdCore.sizeOk(w, h) else { return nil }
        let k = min(1.0, 1440.0 / Double(w), (2_200_000.0 / Double(w * h)).squareRoot())
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(1, Int(Double(max(w, h)) * k))]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
    private static func dims(_ src: CGImageSource) -> (Int, Int)? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        return (w, h)
    }

    /// 켠 뒤 delay 초 지나 뒤에서 목록 · 그림을 새로 받아 둔다(20분 안에 받았으면 건너뛴다). 실패해도 아무 일 없다(지난 목록 그대로). 받기는 한 번에 하나만.
    static func refreshLater(_ delay: TimeInterval) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            busy.lock(); if running { busy.unlock(); return }; running = true; busy.unlock()
            await refresh()
            busy.lock(); running = false; busy.unlock()
        }
    }
    private static func refresh() async {
        let ud = UserDefaults.standard
        let now = nowMs(), at = Int64(ud.double(forKey: kAt))
        if at > 0, now - at >= 0, Double(now - at) < gap * 1000 { return }
        guard let d = try? await Net.request("GET", Servers.base + "/app-ad?app=gdm", timeout: 8), let body = String(data: d, encoding: .utf8) else { return }
        let ads = AdCore.parse(body)
        ud.set(body, forKey: kCfg); ud.set(Double(now), forKey: kAt)
        let fm = FileManager.default
        let keep = AdCore.keep(ads, now: now)
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) { try? fm.removeItem(at: dir.appendingPathComponent(f)) }          // 끝난 · 바뀐 광고 그림은 지운다
        if ads.isEmpty { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for a in ads where now < a.to {
            let to = dir.appendingPathComponent(AdCore.file(a))
            if fm.fileExists(atPath: to.path) { continue }
            await download(a.img, to)
        }
    }
    /// 그림 한 장 내려받기 — https · 그림 종류 · 1.5MB 안쪽 · 그림으로 읽히고 크기 · 비율이 맞을 때만 제 이름으로 둔다.
    private static func download(_ url: String, _ to: URL) async {
        guard AdCore.https(url), let u = URL(string: url) else { return }
        var rq = URLRequest(url: u); rq.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: rq), let h = resp as? HTTPURLResponse, h.statusCode == 200,
              (h.mimeType ?? "").lowercased().hasPrefix("image/"), !data.isEmpty, data.count <= maxBytes,
              let src = CGImageSourceCreateWithData(data as CFData, nil), let (w, hh) = dims(src), AdCore.sizeOk(w, hh) else { return }
        let tmp = to.appendingPathExtension("part")
        do { try data.write(to: tmp, options: .atomic); try FileManager.default.moveItem(at: tmp, to: to) } catch { try? FileManager.default.removeItem(at: tmp) }
    }
}

/// 시작 화면 광고 칸(안드로이드 OpenView 광고: 아래 20% 칸 · 바탕색 · 그림을 칸 안에 맞춰 가운데 · 왼쪽 위 작은 '광고' 표시).
/// 위쪽은 앱 바탕색에 앱 이름. 2초 또렷이 보인 뒤 0.7초 동안 녹아 사라진다. 광고 칸을 누르면 닫고 링크를 열고, 그 밖을 누르면 닫기만 한다.
struct SplashAdView: View {
    let ad: SplashAd.Pick
    let pal: Palette
    let done: () -> Void
    @State private var fade = 1.0
    @State private var closed = false

    var body: some View {
        GeometryReader { g in
            let total = g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom
            let adH = min(total * 0.20, g.size.width * 0.6)
            VStack(spacing: 0) {
                ZStack {
                    (pal.color("bg") ?? Color(.systemBackground))
                    Text("우리들의 길동무").font(Typo.font(22, bold: true)).foregroundColor(pal.color("text") ?? .primary)
                }
                .contentShape(Rectangle())
                .onTapGesture { close() }
                ZStack(alignment: .topLeading) {
                    Color(ad.bg)
                    Image(uiImage: ad.image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: adH)
                    Text("광고").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                        .padding(.horizontal, 5).frame(height: 16).background(Color.black.opacity(0.45)).cornerRadius(4)
                        .padding(8)
                }
                .frame(height: adH + g.safeAreaInsets.bottom, alignment: .top)
                .contentShape(Rectangle())
                .onTapGesture { let l = ad.link; close(); if !l.isEmpty { SplashAd.open(l) } }
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .opacity(fade)
        .onAppear {
            SplashAd.shown(ad.id)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                withAnimation(.easeOut(duration: 0.7)) { fade = 0 }
                try? await Task.sleep(nanoseconds: 700_000_000)
                close()
            }
        }
    }
    private func close() { if closed { return }; closed = true; done() }
}
