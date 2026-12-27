import AVFoundation
import UIKit

/// Keeps Rocket awake while the AI works and Rocket isn't on screen, so it hears the end the moment it happens: the
/// notification comes right away and the Lock Screen card stays true, also after hours with the phone locked. iOS puts an
/// app to sleep seconds after you leave it, unless it's playing something. So Rocket plays silence, mixed with whatever
/// else is playing, and stops as soon as the work is done or you're back. It can't help when Rocket is swiped away: then
/// Rocket's computer sends the alert itself (AlertSetup).
@MainActor
final class StayAwake {
    static let shared = StayAwake()

    /// The AI is working on something.
    var working = false { didSet { if working != oldValue { update() } } }
    /// The owner's own switch (Settings, Notifications).
    var allowed: Bool {
        get { UserDefaults.standard.object(forKey: "stayAwake") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "stayAwake"); update() }
    }

    /// Messages on their way: waking Rocket's computer can take a minute, and a message that hasn't reached it starts nothing.
    private var sending = 0 { didSet { update() } }
    func sent(_ message: () async -> Void) async {
        sending += 1
        await message()
        sending -= 1
    }

    private var away = false
    private var player: AVAudioPlayer?
    var playing: Bool { player?.isPlaying == true }
    private var rest = UIBackgroundTaskIdentifier.invalid
    private var rounds: Task<Void, Never>?

    private init() {
        let c = NotificationCenter.default
        // Started while Rocket is still on its way out: iOS lets sound go on in the background, but not always start there.
        on(c, UIApplication.willResignActiveNotification) { $0.away = true }
        on(c, UIApplication.didBecomeActiveNotification) { $0.away = false }
        // A phone call or a crash of iOS's sound service stops it: start again after.
        on(c, AVAudioSession.interruptionNotification) { $0.silence() }
        on(c, AVAudioSession.mediaServicesWereResetNotification) { $0.silence() }
    }

    private func on(_ c: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (StayAwake) -> Void) {
        c.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
            // The start of an interruption: only its end matters here.
            if let kind = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, kind == AVAudioSession.InterruptionType.began.rawValue { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                change(self)
                self.update()
            }
        }
    }

    private func update() {
        if working || sending > 0, away, allowed { play(); return }
        guard player != nil else { return }
        // It just ended: a moment to say so, save the reply and fix the Lock Screen card before iOS puts Rocket to sleep.
        if away, rest == .invalid {
            rest = UIApplication.shared.beginBackgroundTask(withName: "done") { [weak self] in MainActor.assumeIsolated { self?.sleep() } }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.sleep()
            }
        }
        silence()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func play() {
        guard player == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
            let p = try AVAudioPlayer(data: Self.nothing)
            p.numberOfLoops = -1
            guard p.play() else { return }
            player = p
        } catch { return }
        // Its live connection can die without a word on the way between Wi-Fi and mobile, so it also asks every two minutes.
        rounds = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                if !Task.isCancelled { await BackgroundWork.model?.checkIn() }
            }
        }
    }

    private func silence() {
        player?.stop()
        player = nil
        rounds?.cancel()
        rounds = nil
    }

    private func sleep() {
        guard rest != .invalid else { return }
        UIApplication.shared.endBackgroundTask(rest)
        rest = .invalid
    }

    /// Ten seconds of no sound at all, as a WAV file.
    private static let nothing: Data = {
        let rate: UInt32 = 8000, bytes = rate * 2 * 10
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); put(bytes)
        d.append(Data(count: Int(bytes)))
        return d
    }()
}
