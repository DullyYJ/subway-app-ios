import SwiftUI
import UIKit

/// 오프닝 화면 — 앱을 켜면 2초쯤 길동무 친구들이 나와 인사한다(안드로이드 OpenView · OpenHost 를 옮긴 것, s299 · s501 광고 칸).
///
/// 무엇을 · 언제 · 어디서 하는지는 모두 OpenCore(= 엔진 대본 Resources/open.json)가 정한다. 이 뷰는 받은 모습대로 하늘 · 해/달 · 땅 · 친구 · 말풍선 · 작은 효과를 그릴 뿐이다.
/// 화면 전체는 불투명 파스텔 화이트이고 배경 그림은 친구들이 선 가로 꽉 찬 띠(화면 아래 40%) 안에만 있다(위쪽 가장자리는 바탕색으로 번진다). 제목은 바닥에서 65% 높이.
/// 그리는 동안 앱은 뒤에서 할 일을 이미 하고 있다(아무것도 기다리지 않고 · 막지 않는다 — 누르면 바로 닫힌다).
/// 광고(SplashAd 가 고른 그림)가 있으면 화면 아래 20%(홈 막대 위)를 광고 칸으로 비우고 오프닝은 그 위 칸 안에 예전 비율 그대로 그린다. 광고 칸을 누르면 닫고 링크를 연다.
struct OpenView: View {
    /// 켤 때 한 번 정하는 것: 대본 · 지금 칸(날씨 입힘) · 친구 셋 · 광고.
    struct Plan { let sc: OpenCore.Script; let slot: OpenCore.Slot; let cast: [OpenCore.Actor]; let ad: SplashAd.Pick? }

    /// 오프닝 준비(안드로이드 OpenHost.show): 대본이 없거나 망가졌으면 nil — 앱은 오프닝 없이 연다.
    static func plan(ad: SplashAd.Pick?) -> Plan? {
        guard let u = Bundle.main.url(forResource: "open", withExtension: "json"), let d = try? Data(contentsOf: u),
              let sc = OpenCore.parse(String(data: d, encoding: .utf8)) else { return nil }
        let c = Calendar.current, now = Date()
        let hour = Double(c.component(.hour, from: now)) + Double(c.component(.minute, from: now)) / 60
        let slot = OpenCore.withWeather(sc, OpenCore.slotFor(sc, hour), OpenWx.read())          // 마지막으로 받은 날씨(6시간 안)를 배경에 입힌다 — 없으면 맑은 그림 그대로
        let ud = UserDefaults.standard
        let seed = Int64(bitPattern: UInt64(DispatchTime.now().uptimeNanoseconds)) ^ Int64(now.timeIntervalSince1970 * 1000)
        let ids = OpenCore.pickIds(sc, seed: seed, prev: ud.string(forKey: "open_last") ?? "")          // 켤 때마다 친구 셋이 무작위로(방금 나온 조합은 피한다)
        ud.set(ids.joined(separator: ","), forKey: "open_last")
        return Plan(sc: sc, slot: slot, cast: OpenCore.cast(sc, slot, ids), ad: ad)
    }

    let plan: Plan
    let done: () -> Void
    @State private var t0 = Date()
    @State private var sheets: [String: CGImage] = [:]
    @State private var closed = false

    private var sc: OpenCore.Script { plan.sc }
    private var slot: OpenCore.Slot { plan.slot }

    var body: some View {
        GeometryReader { g in
            let nb = g.safeAreaInsets.bottom
            TimelineView(.animation) { tl in
                Canvas { ctx, size in
                    draw(&ctx, size, tl.date.timeIntervalSince(t0) * 1000, nb)
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { v in
                let total = g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom
                let ad = plan.ad
                let onAd = ad != nil && !(ad?.link.isEmpty ?? true) && v.location.y >= adTop(total, g.size.width, nb)
                close()
                if onAd, let l = ad?.link { SplashAd.open(l) }          // 광고 칸을 눌렀다 — 오프닝을 닫고 링크를 연다(그 밖은 닫기만)
            })
            .ignoresSafeArea()
        }
        .onAppear {
            t0 = Date()
            if let a = plan.ad { SplashAd.shown(a.id) }
            loadSheets()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(0, sc.dur)) * 1_000_000)
                close()
            }
        }
    }

    private func close() { if closed { return }; closed = true; done() }

    /// 대본에 나오는 시트만 뒤에서 읽는다(걷기 `<id>` · 자세 `<id>_pose` · 잠 `<id>_sleep`). 아직 못 읽었으면 그 친구만 잠시 안 보일 뿐 시간표는 그대로 흐른다.
    private func loadSheets() {
        var keys = Set<String>()
        for a in plan.cast { for g in a.tr { if g.k == "sleep" { keys.insert(a.id + "_sleep") } else { keys.insert(a.id); keys.insert(a.id + "_pose") } } }
        let list = Array(keys)
        Task.detached(priority: .userInitiated) {
            var out: [String: CGImage] = [:]
            for k in list {
                guard let u = Bundle.main.url(forResource: Chars.file(k), withExtension: "webp", subdirectory: "chars3d"),
                      let d = try? Data(contentsOf: u), let ui = UIImage(data: d), let cg = ui.cgImage else { continue }
                out[k] = cg
            }
            let got = out
            await MainActor.run { sheets = got }
        }
    }

    private func adH(_ HF: CGFloat, _ W: CGFloat) -> CGFloat { plan.ad == nil ? 0 : min(HF * 0.20, W * 0.6) }
    private func adTop(_ HF: CGFloat, _ W: CGFloat, _ nb: CGFloat) -> CGFloat { plan.ad == nil ? .infinity : HF - adH(HF, W) - nb }

    // ───────────── 그리기 ─────────────
    private func col(_ c: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((c >> 16) & 255) / 255, green: Double((c >> 8) & 255) / 255, blue: Double(c & 255) / 255, opacity: a * Double((c >> 24) & 255) / 255)
    }
    private func pageBg() -> UInt32 { slot.bg != 0 ? slot.bg : sc.bg }
    private func circle(_ c: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
        c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
    }
    private func text(_ c: inout GraphicsContext, _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Color, bold: Bool = true, sys: Bool = false) {
        let f: Font = sys ? .system(size: size, weight: bold ? .bold : .regular) : Typo.font(size, bold: bold)
        c.draw(Text(s).font(f).foregroundColor(color), at: CGPoint(x: x, y: y), anchor: .center)
    }
    private static func frac(_ v: Double) -> Double { v - floor(v) }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Double, _ nb: CGFloat) {
        if OpenCore.done(sc, t) || closed { return }
        let W = size.width, HF = size.height
        if W < 8 || HF < 8 { return }
        let aH = adH(HF, W), nbA = plan.ad == nil ? 0 : nb
        let H = HF - aH - nbA
        let ph = H * 0.40, pt = H - ph, fh: CGFloat = 40          // 띠는 화면(광고 칸 위) 아래 40% · 바닥에 닿는다
        let gy = ph - 106, charH = min(min(W, 420) * 0.30, 108) * 0.70
        let bgA = OpenCore.bgAlpha(sc, t), fgA = OpenCore.fgAlpha(sc, t)
        if bgA <= 0 { return }
        ctx.fill(Path(CGRect(x: 0, y: 0, width: W, height: HF)), with: .color(col(pageBg(), bgA)))          // 불투명 바탕(밤에는 칸이 정한 색)
        if fgA <= 0 { return }
        ctx.drawLayer { l in
            l.opacity = fgA
            drawTitle(&l, W, H)
            var band = l
            band.translateBy(x: 0, y: pt); band.clip(to: Path(CGRect(x: 0, y: 0, width: W, height: ph)))
            drawSky(&band, W, ph, gy, t); drawGround(&band, W, ph, gy); feather(&band, W, fh)
            var act = l
            act.translateBy(x: 0, y: pt)
            for (i, a) in plan.cast.enumerated() { drawActor(&act, a, OpenCore.at(a, t), W, gy, charH, i) }
            if let ad = plan.ad { drawAd(&l, ad, W, H, aH, nbA) }
        }
    }

    /// 광고 칸: 바탕색으로 채우고 그림을 칸 안에 맞춰 가운데 · 왼쪽 위에 작은 '광고' 표시.
    private func drawAd(_ c: inout GraphicsContext, _ ad: SplashAd.Pick, _ W: CGFloat, _ top: CGFloat, _ h: CGFloat, _ nb: CGFloat) {
        c.fill(Path(CGRect(x: 0, y: top, width: W, height: h + nb)), with: .color(Color(ad.bg)))
        let bw = ad.image.size.width, bh = ad.image.size.height
        if bw > 0, bh > 0 {
            let k = min(W / bw, h / bh), dw = bw * k, dh = bh * k
            c.draw(Image(uiImage: ad.image), in: CGRect(x: (W - dw) / 2, y: top + (h - dh) / 2, width: dw, height: dh))
        }
        let lw = Typo.width("광고", 10, true) + 10, lh: CGFloat = 16, lx: CGFloat = 8, ly = top + 8
        c.fill(Path(roundedRect: CGRect(x: lx, y: ly, width: lw, height: lh), cornerRadius: 4), with: .color(Color.black.opacity(0.45)))
        text(&c, "광고", lx + lw / 2, ly + lh / 2, 10, .white)
    }

    /// 띠의 위쪽 가장자리를 바탕색으로 번지게 해 하늘이 바탕과 갈라진 느낌을 없앤다(윤곽선 없음).
    private func feather(_ c: inout GraphicsContext, _ W: CGFloat, _ fh: CGFloat) {
        let bg = pageBg()
        c.fill(Path(CGRect(x: 0, y: 0, width: W, height: fh)),
               with: .linearGradient(Gradient(colors: [col(bg), col(bg, 0)]), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: fh)))
    }

    // ───────────── 하늘 · 해 · 달 · 별 · 구름 (띠 안 좌표) ─────────────
    private func drawSky(_ c: inout GraphicsContext, _ W: CGFloat, _ H: CGFloat, _ gy: CGFloat, _ t: Double) {
        let R = gy / 0.62
        c.fill(Path(CGRect(x: 0, y: 0, width: W, height: H)),
               with: .linearGradient(Gradient(stops: [.init(color: col(slot.sky0), location: 0), .init(color: col(slot.sky1), location: 0.55), .init(color: col(slot.sky2), location: 1)]),
                                     startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: H * 0.82)))
        let tt = t / 1000
        for k in 0..<max(0, slot.stars) {          // 별(자리는 번호로 고정, 반짝임만 시간으로)
            let sx = Self.frac(Double(k) * 0.6180339 + 0.13) * W, sy = Self.frac(Double(k) * 0.4142135 + 0.07) * gy * 0.9, tw = 0.45 + 0.55 * abs(sin(tt * 2.1 + Double(k) * 1.7))
            circle(&c, sx, sy, 1.0 + CGFloat(k % 3) * 0.5, Color.white.opacity(200 * tw / 255))
        }
        if let sun = slot.sun {
            let sy = OpenCore.sunY(slot, t, sc) * R, sx = sun[0] * W, r = sun[3] * W, cc = UInt32(sun[4]) | 0xFF000000
            circle(&c, sx, sy, r * 1.7, col(cc, 0x33 / 255.0)); circle(&c, sx, sy, r * 1.3, col(cc, 0x55 / 255.0)); circle(&c, sx, sy, r, col(cc))
        }
        if let m = slot.moon {
            let mx = m[0] * W, my = m[1] * R, r = m[2] * W
            circle(&c, mx, my, r * 1.8, col(0xFFFFF3C4, 0x33 / 255.0)); circle(&c, mx, my, r, col(0xFFFFF3C4))
            circle(&c, mx + r * 0.42, my - r * 0.18, r * 0.86, col(slot.sky0 | 0xFF000000))          // 초승달
            circle(&c, mx, my, r, col(0xFFFFF3C4, 0x33 / 255.0))
        }
        let eve = slot.id == "evening"
        for k in 0..<max(0, slot.clouds) {          // 구름: 천천히 흘러간다
            let kk = Double(k), w = Double(W), g = Double(gy)
            let cy: Double = 40 + (g - 40) * (0.04 + 0.15 * Double(k % 4) + Double(k % 2) * 0.03)
            let run: Double = Self.frac(kk * 0.37 + 0.1) * 1.3 * w + tt * (8 + 5 * kk)
            let cx: Double = run.truncatingRemainder(dividingBy: w * 1.4) - w * 0.2
            let s: Double = 40 + 12 * Double(k % 3)
            let cc = col(eve ? 0xFFFFD9C0 : 0xFFFFFFFF, (eve ? 0x66 : 0xB0) / 255.0)
            circle(&c, cx, cy, s * 0.32, cc); circle(&c, cx + s * 0.30, cy - s * 0.10, s * 0.38, cc); circle(&c, cx + s * 0.62, cy, s * 0.30, cc)
            c.fill(Path(roundedRect: CGRect(x: cx - s * 0.2, y: cy, width: s * 1.05, height: s * 0.30), cornerRadius: s * 0.15), with: .color(cc))
        }
        weatherFx(&c, W, H, tt)
    }

    /// 날씨 효과(대본 wx.fx): 비 · 눈 · 안개. 시각만으로 계산한다.
    private func weatherFx(_ c: inout GraphicsContext, _ W: CGFloat, _ H: CGFloat, _ tt: Double) {
        let fx = slot.fx
        if fx == "rain" {
            var p = Path()
            for k in 0..<46 {
                let u = Self.frac(Double(k) * 0.6180339 + 0.21), ph = Self.frac(tt * (1.5 + 0.5 * Double(k % 3)) + Double(k) * 0.137)
                let w = Double(W) + 40
                let x: Double = (u * w + ph * 18).truncatingRemainder(dividingBy: w) - 20, y: Double = ph * (Double(H) + 30) - 15
                p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x - 4, y: y + 12))
            }
            c.stroke(p, with: .color(slot.dark ? col(0xFFB8C8FF, 0x66 / 255.0) : col(0xFF7A93C9, 0x88 / 255.0)), lineWidth: 1.2)
        } else if fx == "snow" {
            for k in 0..<40 {
                let u = Self.frac(Double(k) * 0.6180339 + 0.33), ph = Self.frac(tt * (0.22 + 0.07 * Double(k % 4)) + Double(k) * 0.173)
                circle(&c, u * W + sin(tt * 1.3 + Double(k)) * 8, ph * (H + 12) - 6, 1.3 + Double(k % 3) * 0.6, Color.white.opacity(0xDD / 255.0))
            }
        } else if fx == "fog" {
            for k in 0..<3 {
                let w = Double(W)
                let cx: Double = (tt * (6 + 3 * Double(k)) + Double(k) * w * 0.45).truncatingRemainder(dividingBy: w * 1.5) - w * 0.25, cy: Double = Double(H) * (0.45 + 0.16 * Double(k))
                c.fill(Path(ellipseIn: CGRect(x: cx - W * 0.6, y: cy - 22, width: W * 1.2, height: 44)), with: .color(slot.dark ? col(0xFFC8D2F0, 0x22 / 255.0) : Color.white.opacity(0x55 / 255.0)))
            }
        }
    }

    private func drawGround(_ c: inout GraphicsContext, _ W: CGFloat, _ H: CGFloat, _ gy: CGFloat) {
        c.fill(Path(ellipseIn: CGRect(x: -W * 0.2, y: gy - 26, width: W * 0.82, height: 86)), with: .color(col(slot.hill)))
        c.fill(Path(ellipseIn: CGRect(x: W * 0.35, y: gy - 18, width: W * 0.90, height: 78)), with: .color(col(slot.hill)))
        c.fill(Path(CGRect(x: 0, y: gy, width: W, height: H - gy)), with: .color(col(slot.ground)))
        c.fill(Path(CGRect(x: 0, y: gy, width: W, height: 2)), with: .color(Color.black.opacity(0x22 / 255.0)))
    }

    /// 제목: 대본의 brand 글 한 줄 — 화면 가로 가운데 · 바닥에서 65% 높이(위에서 35%)에, 대본의 글 색으로.
    private func drawTitle(_ c: inout GraphicsContext, _ W: CGFloat, _ H: CGFloat) {
        if sc.brand.isEmpty { return }
        text(&c, sc.brand, W / 2, H * 0.35, min(24, W * 0.068), col(slot.ink != 0 ? slot.ink : sc.ink))
    }

    // ───────────── 친구 ─────────────
    private func sprite(_ c: inout GraphicsContext, _ img: CGImage, _ idx: Int, _ dst: CGRect, _ alpha: Double, flip: Bool, about x: CGFloat) {
        let cx = idx % 4, cy = idx / 4
        guard let cell = img.cropping(to: CGRect(x: cx * 256, y: cy * 256, width: 256, height: 256)) else { return }
        var l = c
        l.opacity = alpha
        if flip { l.translateBy(x: x, y: 0); l.scaleBy(x: -1, y: 1); l.translateBy(x: -x, y: 0) }
        l.draw(Image(decorative: cell, scale: 1), in: dst)
    }

    private func drawActor(_ c: inout GraphicsContext, _ a: OpenCore.Actor, _ s: OpenCore.St, _ W: CGFloat, _ gy: CGFloat, _ charH: CGFloat, _ idx: Int) {
        if !s.on || s.alpha <= 0.01 { return }
        let x = s.x * W, footBase = gy + charH * 0.10
        if s.k == "sleep" {
            let sl = GwSim.sleepCfg(a.id)
            let cell = sl[0] * charH, left = x - sl[1] * cell, tp0 = footBase - sl[2] * cell
            c.fill(Path(ellipseIn: CGRect(x: x - cell * 0.32, y: footBase - 3, width: cell * 0.64, height: 7)), with: .color(Color.black.opacity(0x33 / 255.0 * s.alpha)))
            if let b = sheets[a.id + "_sleep"] {
                let fr = ((Int(floor(s.segT * sl[3] + Double(idx) * 5)) % 16) + 16) % 16
                sprite(&c, b, fr, CGRect(x: left, y: tp0, width: cell, height: cell), s.alpha, flip: false, about: x)
            }
            let ax = x - sl[1] * cell + sl[4] * cell, ay = footBase - sl[2] * cell + sl[5] * cell          // 잠든 입가에서 Z 가 떠오른다
            nameTag(&c, a.id, x, footBase, charH, s.alpha)
            effects(&c, s, ax - charH * 0.04, ay - charH * 0.10, charH, idx)
            if !s.say.isEmpty && s.sayA > 0.02 { bubble(&c, s.say, x, tp0 + cell * 0.10 - charH * 0.30, W, s.sayA) }
            return
        }
        let f = GwSim.cfg(a.id)
        let sc2 = charH * f[5] / (f[1] - f[0]), lift = f[4] * charH / 58
        let footY = footBase - lift - s.hop * charH, top = footY - (f[1] - f[0]) * sc2
        let k = max(0.55, 1 - s.hop * 0.9)
        c.fill(Path(ellipseIn: CGRect(x: x - charH * 0.40 * k, y: footBase - charH * 0.05, width: charH * 0.80 * k, height: charH * 0.12)), with: .color(Color.black.opacity(0x30 / 255.0 * s.alpha)))
        let walk = s.k == "walk"
        let hasPose = sheets[a.id + "_pose"] != nil
        var b = sheets[walk ? a.id : a.id + "_pose"]
        if b == nil && !walk { b = sheets[a.id] }          // 자세 시트를 못 읽었으면 걷기 시트의 첫 칸으로
        if let b = b {
            let idxc = walk ? ((Int(floor(s.segT * f[3])) % 16) + 16) % 16 : (hasPose ? max(0, min(7, s.pose)) : 0)
            let sz = 256 * sc2, left = x - f[2] * sc2, tp0 = footY - f[1] * sc2
            sprite(&c, b, idxc, CGRect(x: left, y: tp0, width: sz, height: sz), s.alpha, flip: s.face < 0, about: x)
        }
        nameTag(&c, a.id, x, footBase, charH, s.alpha)
        effects(&c, s, x, top, charH, idx)
        if !s.say.isEmpty && s.sayA > 0.02 { bubble(&c, s.say, x, top - 6 - (s.fx.isEmpty ? 0 : charH * 0.30), W, s.sayA) }          // 떠오르는 효과가 글을 가리지 않게 효과가 있으면 한 뼘 위로
    }

    /// 이름표: 친구 발밑에 둥근 작은 상자 + 이름(대본의 names). 친구가 나타나는 만큼 함께 진해진다.
    private func nameTag(_ c: inout GraphicsContext, _ id: String, _ x: CGFloat, _ footBase: CGFloat, _ charH: CGFloat, _ al: Double) {
        guard let nm = sc.names[id], !nm.isEmpty else { return }
        let bw = Typo.width(nm, 11.5, true) + 16, bh: CGFloat = 20, top = footBase + charH * 0.09 + 9
        c.fill(Path(roundedRect: CGRect(x: x - bw / 2, y: top, width: bw, height: bh), cornerRadius: bh / 2), with: .color(Color.white.opacity(200 / 255.0 * al)))
        text(&c, nm, x, top + bh / 2, 11.5, col(sc.ink, al))
    }

    /// 말풍선: 머리 위에 둥근 상자 + 꼬리. 가장자리에서 잘리지 않게 안으로 민다.
    private func bubble(_ c: inout GraphicsContext, _ txt: String, _ cx: CGFloat, _ yBottom: CGFloat, _ W: CGFloat, _ al: Double) {
        let bw = Typo.width(txt, 12.5, true) + 22, bh: CGFloat = 28
        let l = max(8, min(W - bw - 8, cx - bw / 2)), t = yBottom - 7 - bh
        let fill = Color.white.opacity(235 / 255.0 * al)
        c.fill(Path(roundedRect: CGRect(x: l, y: t, width: bw, height: bh), cornerRadius: 14), with: .color(fill))
        let tx = max(l + 14, min(l + bw - 14, cx))
        var p = Path(); p.move(to: CGPoint(x: tx - 5, y: t + bh - 1)); p.addLine(to: CGPoint(x: tx + 5, y: t + bh - 1)); p.addLine(to: CGPoint(x: tx, y: t + bh + 7)); p.closeSubpath()
        c.fill(p, with: .color(fill))
        text(&c, txt, l + bw / 2, t + bh / 2, 12.5, col(0xFF2B2B3A, al))
    }

    /// 작은 효과: 머리 위로 떠오르는 하트 · 반짝이 · 음표 · 잎 · 음식 · zzz. 시각만으로 계산한다.
    private func effects(_ c: inout GraphicsContext, _ s: OpenCore.St, _ x: CGFloat, _ top: CGFloat, _ charH: CGFloat, _ idx: Int) {
        let fx = s.fx
        if fx.isEmpty { return }
        for k in 0..<3 {
            let ph = (s.segT * 0.75 + Double(k) / 3 + Double(idx) * 0.23).truncatingRemainder(dividingBy: 1)
            let a = min(1, ph / 0.2) * min(1, (1 - ph) / 0.35), sway = sin(ph * 6.3 + Double(k)) * 6
            let fx0 = x + Double(k - 1) * charH * 0.26 + sway, fy0 = top + charH * 0.30 - ph * charH * 0.75
            switch fx {
            case "heart": text(&c, "♥", fx0, fy0, 15, col(0xFFFF5C8A, a), sys: true)
            case "spark": text(&c, "✦", fx0, fy0, 11 + 5 * CGFloat((k + idx) % 2), col(0xFFFFD84A, a), sys: true)
            case "note": text(&c, k % 2 == 0 ? "♪" : "♫", fx0, fy0, 16, col(0xFF6C63FF, a), sys: true)
            case "leaf":
                let lx = x + charH * 0.20 + Double(k) * 5, ly = top + charH * 0.55 + ph * charH * 0.30
                let ang = (30 * Double(k) - 20) * Double.pi / 180
                let tr = CGAffineTransform(translationX: lx, y: ly).rotated(by: ang).translatedBy(x: -lx, y: -ly)
                c.fill(Path(ellipseIn: CGRect(x: lx - 3, y: ly - 1.8, width: 6, height: 3.6)).applying(tr), with: .color(col(0xFF4FB45A, 230 / 255.0 * a)))
            case "food": text(&c, k == 0 ? "🍙" : k == 1 ? "🥕" : "🍖", fx0, fy0, 15, Color.white.opacity(a), sys: true)
            case "zzz": text(&c, "Z", x + charH * 0.10 + ph * charH * 0.30, top + charH * 0.10 - ph * charH * 0.55, 10 + 4 * ph + Double(k), col(0xFF8A96FF, a), sys: true)
            default: break
            }
        }
    }
}
