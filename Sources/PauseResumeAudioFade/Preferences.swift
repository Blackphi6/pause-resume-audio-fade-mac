import FadeCore
import Foundation

/// フェードアウトの強さ。一時停止は横取りできないので、出力を先読み分だけ遅らせて
/// 停止の直前をさかのぼってフェードする。長くするほど滑らかだが、映像との音ズレが増える
enum FadeOutMode: Int, CaseIterable {
    case off = 0
    case short = 50
    case standard = 100
    case long = 200
    case music = 350

    var lookaheadMs: Double { Double(rawValue) }

    /// 実際に掛かるフェードアウト長（先読み - 確定待ち15ms - 余白）。FadeProcessor の計算に合わせた表示用
    var fadeMs: Int { self == .off ? 0 : rawValue - 16 }

    var title: String {
        switch self {
        case .off: return L("Off (no delay)")
        case .short: return L("Short (about %dms, %dms delay)", fadeMs, rawValue)
        case .standard: return L("Standard (about %dms, %dms delay)", fadeMs, rawValue)
        case .long: return L("Slow (about %dms, %dms delay)", fadeMs, rawValue)
        case .music: return L("Music (about %dms, %dms delay)", fadeMs, rawValue)
        }
    }
}

/// 設定の保存。UserDefaults はアプリの Bundle ID ごとに分かれるので、Cursor 版とは干渉しない
final class Preferences {
    static let fadeInChoicesMs = [150, 300, 600, 1000, 2000]

    private let defaults: UserDefaults

    private enum Key {
        static let enabled = "enabled"
        static let fadeOutMode = "fadeOutMode"
        static let fadeInEnabled = "fadeInEnabled"
        static let seekFadeInEnabled = "seekFadeInEnabled"
        static let fadeInMs = "fadeInDurationMs"
        static let bypassDuringCalls = "bypassDuringCalls"
        static let skipGentleEdges = "skipGentleEdges"
        static let keepAliveDB = "keepAliveDB"
        static let keepAliveHz = "keepAliveHz"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.enabled: true,
            Key.fadeOutMode: FadeOutMode.standard.rawValue,
            Key.fadeInEnabled: true,
            Key.seekFadeInEnabled: true,
            Key.fadeInMs: 300,
            Key.bypassDuringCalls: true,
            Key.skipGentleEdges: true,
            "autoVolume": true,
            Key.keepAliveDB: -200.0,
            Key.keepAliveHz: 18.0,
        ])
    }

    /// 実験用（メニューには出さない）。出力に常時足す、聞こえない極低周波のレベル(dBFS)。-150 以下で無効。
    /// 設定方法: defaults write io.github.blackphi6.PauseResumeAudioFade keepAliveDB -float -50
    var keepAliveDB: Double { defaults.double(forKey: Key.keepAliveDB) }
    var keepAliveHz: Double { min(40, max(5, defaults.double(forKey: Key.keepAliveHz))) }

    /// ほぼゼロから始まって、ほぼゼロで終わる音（音声合成・曲頭曲末）にはフェードを掛けない。
    /// 掛けると文頭・語尾が弱まって聞き取りづらくなる。判定を誤ったときのために切り替えられる
    var skipGentleEdges: Bool {
        get { defaults.bool(forKey: Key.skipGentleEdges) }
        set { defaults.set(newValue, forKey: Key.skipGentleEdges) }
    }

    /// マイクが使われている間（通話中）はタップを止め、フェードも遅延も掛けない。
    /// 会話の合間の無音を「一時停止」と誤って判定してしまうため、既定で有効
    var bypassDuringCalls: Bool {
        get { defaults.bool(forKey: Key.bypassDuringCalls) }
        set { defaults.set(newValue, forKey: Key.bypassDuringCalls) }
    }

    /// どの音も同じ大きさにそろえる。既定は有効（有効だと遅延が 350ms 以上になる）。設定済みの値は変えない
    var autoVolume: Bool {
        get { defaults.bool(forKey: "autoVolume") }
        set { defaults.set(newValue, forKey: "autoVolume") }
    }

    /// 実験用（メニューには出さない）。音量の自動調整を帯域で傾ける。既定は無効。反映には再起動が要る。
    /// 設定方法: defaults write io.github.blackphi6.PauseResumeAudioFade loudnessTilt -bool true
    var loudnessTilt: Bool { defaults.bool(forKey: "loudnessTilt") }

    /// 実験用（メニューには出さない）。再生の出だしで音量を判断してゲインを固定する。既定は無効。反映には再起動が要る。
    /// 設定方法: defaults write io.github.blackphi6.PauseResumeAudioFade initialGainLock -bool true
    var initialGainLock: Bool { defaults.bool(forKey: "initialGainLock") }

    var enabled: Bool {
        get { defaults.bool(forKey: Key.enabled) }
        set { defaults.set(newValue, forKey: Key.enabled) }
    }

    var fadeOutMode: FadeOutMode {
        get { FadeOutMode(rawValue: defaults.integer(forKey: Key.fadeOutMode)) ?? .standard }
        set { defaults.set(newValue.rawValue, forKey: Key.fadeOutMode) }
    }

    var fadeInEnabled: Bool {
        get { defaults.bool(forKey: Key.fadeInEnabled) }
        set { defaults.set(newValue, forKey: Key.fadeInEnabled) }
    }

    var seekFadeInEnabled: Bool {
        get { defaults.bool(forKey: Key.seekFadeInEnabled) }
        set { defaults.set(newValue, forKey: Key.seekFadeInEnabled) }
    }

    var fadeInMs: Int {
        get { min(3000, max(100, defaults.integer(forKey: Key.fadeInMs))) }
        set { defaults.set(newValue, forKey: Key.fadeInMs) }
    }

    var fadeSettings: FadeSettings {
        var s = FadeSettings()
        s.fadeOutEnabled = fadeOutMode != .off
        s.lookaheadMs = fadeOutMode.lookaheadMs
        s.fadeOutMs = Double(fadeOutMode.fadeMs)
        s.fadeInEnabled = fadeInEnabled
        s.seekFadeInEnabled = seekFadeInEnabled
        s.fadeInMs = Double(fadeInMs)
        if !skipGentleEdges { s.gentleEdgeDB = -200 }
        return s
    }
}
