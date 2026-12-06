import Foundation
import AVFoundation
import AudioToolbox

/// s487 '무음일 때도 소리'(안드로이드 RideService.loudIfSilent 의 iOS 판).
/// 아이폰은 무음 스위치 상태를 앱이 알 수 없고 알림 소리는 무음에서 나지 않는다. 그래서 켜 두면 하차 · 환승 알림이 올 때
/// 앱이 직접(오디오 재생 길 — 무음 스위치의 영향을 받지 않음) 4초 알람 소리를 울리고 진동도 한 번 준다. 알림 소리는 빼서 두 번 울리지 않는다.
/// 탑승 안내 중에는 위치 받기로 앱이 살아 있으므로 뒤에서도 울린다(Info.plist UIBackgroundModes: audio).
@MainActor
enum RideAlarm {
    nonisolated static let kLoud = "ride_loud"
    static let sec = 4.0
    private static var player: AVAudioPlayer? = nil
    private static var stopTask: Task<Void, Never>? = nil

    static func on() -> Bool { UserDefaults.standard.string(forKey: kLoud) == "1" }

    static func ring() {
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, mode: .default, options: [.duckOthers])
            try s.setActive(true)
        } catch { AudioServicesPlayAlertSound(SystemSoundID(1005)); return }          // 오디오를 못 켜면 시스템 알림음(무음이면 진동)
        guard let p = try? AVAudioPlayer(data: tone(sec: sec)) else { return }
        player?.stop()
        player = p
        p.volume = 1
        p.play()
        AudioServicesPlayAlertSound(kSystemSoundID_Vibrate)
        stopTask?.cancel()
        stopTask = Task {
            try? await Task.sleep(nanoseconds: UInt64((sec + 0.3) * 1_000_000_000))
            if Task.isCancelled { return }
            player?.stop(); player = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    /// 알람 소리(WAV, 16bit 모노 22.05kHz): 0.5초마다 '삐-삐' 두 번(880Hz · 0.12초), 끝은 부드럽게 줄여 딸깍 소리가 나지 않게. 순수 함수 — 시험한다.
    nonisolated static func tone(sec: Double, rate: Int = 22050) -> Data {
        let n = max(1, Int(sec * Double(rate)))
        var pcm = [Int16](repeating: 0, count: n)
        let beep = 0.12, period = 0.5, ramp = 0.008
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            let ph = t.truncatingRemainder(dividingBy: period)
            var a = 0.0
            for st in [0.0, 0.18] where ph >= st && ph < st + beep {
                let x = ph - st
                a = min(1, x / ramp, (beep - x) / ramp)
            }
            pcm[i] = Int16(max(-32767, min(32767, a * 0.8 * 32767 * sin(2 * .pi * 880 * t))))
        }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2))
        pcm.withUnsafeBufferPointer { b in for v in b { u16(UInt16(bitPattern: v)) } }
        return d
    }
}
