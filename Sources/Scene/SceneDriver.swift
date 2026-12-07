import Foundation
import UIKit
import CoreGraphics
import QuartzCore

/// 네이티브 장면의 운전석 — 그림(SceneCore)·도화지(CGCv)·스프라이트·진동·손가락을 한데 묶는다. 안드로이드 SceneDriver.java 의 iOS 판.
///
///   엔진(워커 /scene) ──JSON──▶ SceneView ──apply──▶ SceneDriver ──▶ SceneCore(그림·움직임)
///                                                   │                └─▶ SceneCv ─▶ CGCv ─▶ SwiftUI Canvas(비동기 렌더)
///                                                   └─▶ 진동(SceneHaptics 무늬 → Core Haptics)
/// 이 클래스는 아무것도 '판단'하지 않는다. 엔진이 정한 장면(mode·look·cast·traits)을 SceneCore 에 넘기고, 화면 박자가 알려 주는 시각마다 update → render 를 부를 뿐이다.
/// ★ 렌더는 Canvas(rendersAsynchronously)에서 메인이 아닌 쪽으로 돌 수 있으므로, SceneCore 에 닿는 모든 입구를 한 자물쇠로 감싼다(손가락은 메인에서 온다).
final class SceneDriver: ObservableObject, SceneHost {
    static let shared = SceneDriver()

    @Published private(set) var isReady = false
    @Published private(set) var tag = ""
    @Published private(set) var hot = false
    /// 3초 꾹 누르기 인사가 진행 중인가(카드가 늘어나 있는 동안) — 카드 높이는 이 동안만 매 프레임 helloExtNow() 로 잰다.
    @Published private(set) var helloOn = false
    private var helloPlan: SceneHello.Plan?
    private var helloT0 = 0.0
    /// 캐릭터를 꾹 눌러 잡았다 → 아래 목록의 스크롤을 막아야 한다.
    var onHeld: (() -> Void)?
    /// 인사가 끝났다(스크롤 잠금을 풀 때 쓴다).
    var onHelloEnd: (() -> Void)?
    var haptics = true

    private let lock = NSRecursiveLock()
    private let cv = CGCv(nil)
    private var core: SceneCore!
    private var sheets: [String: SceneImg] = [:]
    private var introImg: SceneImg?
    private var loaded = false, loading = false
    private var density = 1.0
    private var lastT = 0.0
    private var tagNow = "", hotNow = false
    private var json = ""
    private var trainPosCache: String? = nil

    private static let IDS = SceneModel.ORDER
    private static let ACT_IDS = ["juksun", "bbosong", "dolsom", "ppopu", "lovel", "dudung", "sul", "chaeng"]      // 전용 동작 시트(<id>_act)가 있는 친구

    init() { core = SceneCore(host: self, factory: cv, rng: SysRng()) }

    // ───────────── 스프라이트(webp 시트) 읽기: 백그라운드, 끝나면 장면을 이어서 만든다 ─────────────
    func load() {
        lock.lock(); if loaded || loading { lock.unlock(); return }; loading = true; lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var got: [String: SceneImg] = [:]; var intro: SceneImg?
            for id in Self.IDS { if let i = Self.decode(Chars.file(id)) { got[id] = i } }                         // 뽀송은 지금 신은 신발 시트
            intro = Self.decode("dudung_intro")
            for id in Self.IDS { if let i = Self.decode(Chars.file(id + "_pose")) { got[id + "_pose"] = i } }     // 자세 시트는 없어도 된다 — 걷기 시트로 대신 그린다
            for id in Self.ACT_IDS { if let i = Self.decode(Chars.file(id + "_act")) { got[id + "_act"] = i } }   // 전용 동작 시트도 없어도 된다 — 자세 시트로 대신 그린다
            if let i = Self.decode("juksun_nb") { got["juksun_nb"] = i }                                          // 대나무 없는 걷기 시트
            lock.lock()
            loading = false
            if intro == nil || got.isEmpty { lock.unlock(); return }
            sheets = got; introImg = intro; loaded = true
            core.apply(core.last())
            lock.unlock()
            DispatchQueue.main.async { [self] in isReady = true }
        }
    }
    private static func decode(_ name: String) -> SceneImg? {
        guard let u = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: "chars3d"), let d = try? Data(contentsOf: u), let ui = UIImage(data: d), let cg = ui.cgImage else { return nil }
        return CGImg(cg)
    }

    // ───────────── 엔진 답 · 크기 · 테마 ─────────────
    /// 칸 크기(pt)·화면 배율·테마. 바뀌었으면 같은 장면을 새 크기로 다시 만든다.
    func layout(_ w: Double, _ h: Double, _ scale: Double, _ dark: Bool) {
        lock.lock(); defer { lock.unlock() }
        density = scale > 0 ? scale : 1
        core.layout(w, h, density, dark)
    }
    /// 엔진이 보낸 /scene 답(JSON 글자 그대로). 같은 글자면 다시 만들지 않는다.
    @discardableResult func apply(_ js: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if js == json && core.isRunning() { return true }
        json = js; trainPosCache = nil
        let r = SceneModel.parse(js)
        if r.look.wxKnown { OpenWx.save(r.look.wk) }          // 다음에 켤 때 오프닝 배경이 쓸 마지막 날씨(엔진이 정한 종류만 — 안드로이드 OpenWx.save)
        return core.apply(r)
    }
    func stop() { lock.lock(); core.stop(); lastT = 0; lock.unlock() }
    /// 화면에 다시 나타났을 때: 시간 점프 없이 새로 시작한다.
    func resume() { lock.lock(); lastT = 0; lock.unlock() }
    func isRunning() -> Bool { lock.lock(); defer { lock.unlock() }; return core.isRunning() }
    func diag() -> String { lock.lock(); defer { lock.unlock() }; return "loaded=\(loaded) " + core.diag() }

    // ───────────── 프레임: 움직임 계산 + 그리기(Canvas 의 CGContext, 점 단위 · 맨 왼쪽 위가 장면 왼쪽 위) ─────────────
    func drawFrame(_ cg: CGContext) {
        lock.lock(); defer { lock.unlock() }
        guard loaded, core.isRunning() else { lastT = 0; return }
        let now = CACurrentMediaTime()
        let h = core.interactive() || core.helloActive()
        if h != hotNow { hotNow = h; DispatchQueue.main.async { [self] in hot = h } }
        if core.mode == "train" {                                                      // 객실 장면: 탑승 엔진의 시각표(pos.segs)와 지금 시각만 건넨다 — 달림/섬은 그 시각의 함수
            let pj = LivePosStore.shared.get()
            if pj != trainPosCache { trainPosCache = pj; core.trainPos(pj) }
            core.trainClock(Int64(Date().timeIntervalSince1970 * 1000))
        }
        if lastT > 0 { let dt = min(now - lastT, 0.1); if dt > 0 { core.update(dt) } }
        lastT = now
        cg.saveGState(); cg.scaleBy(x: CGFloat(1 / density), y: CGFloat(1 / density))      // 장면은 '화면 픽셀'로 그린다(렌더가 dpr 배로 확대)
        cv.begin(cg); core.render(cv)
        cg.restoreGState()
        let tg = core.tag()
        if tg != tagNow { tagNow = tg; DispatchQueue.main.async { [self] in tag = tg } }
    }

    // ───────────── 카드 확장 인사(s340) ─────────────
    func helloReady() -> Bool { lock.lock(); defer { lock.unlock() }; return loaded && core.isRunning() && core.mode == "idle" && helloPlan == nil }
    /// 인사를 시작한다(손가락이 올라와 있는 메인에서 부른다). 시간은 장면 계산 시계가 아니라 실제 시계로 잰다 — 카드 높이는 프레임을 건너뛰어도 매 프레임 부드럽게 변한다.
    func helloStart(_ plan: SceneHello.Plan, _ seed: Int64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard helloPlan == nil, core.startHello(plan, seed) else { return false }
        helloPlan = plan; helloT0 = CACurrentMediaTime()
        DispatchQueue.main.async { [self] in helloOn = true }
        return true
    }
    func helloActive() -> Bool { lock.lock(); defer { lock.unlock() }; return helloPlan != nil && core.helloActive() }
    func helloMs() -> Double { lock.lock(); defer { lock.unlock() }; return core.helloMs() }
    /// 한 번 톡 치면 일찍 끝낸다 — 나갈 차례(leave)로 건너뛴다.
    func helloSkip() {
        lock.lock(); defer { lock.unlock() }
        core.helloSkip()
        if let p = helloPlan, (CACurrentMediaTime() - helloT0) * 1000 < Double(p.leave) { helloT0 = CACurrentMediaTime() - Double(p.leave) / 1000 }
    }
    func helloStop() { lock.lock(); endHelloLocked(); lock.unlock() }
    private func endHelloLocked() {
        core.helloStop(); core.setStretch(0); helloPlan = nil
        DispatchQueue.main.async { [self] in helloOn = false; let f = onHelloEnd; onHelloEnd = nil; f?() }
    }
    /// 카드가 늘어난 정도 0~1(지금 실제 시계 기준). 끝났으면 인사를 마무리하고 0.
    func helloExtNow() -> Double {
        lock.lock(); defer { lock.unlock() }
        guard let p = helloPlan else { return 0 }
        let ms = (CACurrentMediaTime() - helloT0) * 1000
        if !core.helloActive() || SceneHello.done(p, ms) { endHelloLocked(); return 0 }
        return SceneHello.ext(p, ms)
    }
    /// 카드가 늘어난 높이(pt) — 장면 안에서는 디자인 좌표(÷배율)로 바꿔 인도를 그만큼 늘린다.
    func helloStretch(_ ext: Double) { lock.lock(); core.setStretch(core.k > 0 ? ext / core.k : 0); lock.unlock() }

    // ───────────── 손가락(점 단위, 장면 왼쪽 위 기준) ─────────────
    func touchDown(_ x: Double, _ y: Double) -> Bool { lock.lock(); defer { lock.unlock() }; return core.isRunning() && core.down(x, y) }
    func touchMove(_ x: Double, _ y: Double) { lock.lock(); core.move(x, y); lock.unlock() }
    func touchUp() { lock.lock(); core.up(); lock.unlock() }
    func isHeld() -> Bool { lock.lock(); defer { lock.unlock() }; return core.isHeld() }

    // ───────────── SceneHost ─────────────
    func sheet(_ id: String) -> SceneImg? { sheets[id] }
    func intro() -> SceneImg? { introImg }
    func ready() -> Bool { loaded }
    func held() { DispatchQueue.main.async { [self] in onHeld?() } }
    func haptic(_ name: String) { if haptics { SceneHapticPlayer.shared.play(name) } }
}
