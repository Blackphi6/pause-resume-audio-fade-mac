import AppKit

/// メニューバーの UI。状態表示と設定変更だけを担当し、音声処理は AppDelegate 経由で行う
final class StatusBarController: NSObject, NSMenuDelegate {
    /// メニューを開くたびに最新の状態を取りに行く
    struct Snapshot {
        var statusLine: String
        var detailLine: String?
        var permissionDenied: Bool
        var loginItemEnabled: Bool
        var loginItemNote: String?
    }

    var snapshot: () -> Snapshot = {
        Snapshot(statusLine: "", detailLine: nil, permissionDenied: false, loginItemEnabled: false, loginItemNote: nil)
    }
    var onToggleEnabled: (Bool) -> Void = { _ in }
    var onToggleAutoVolume: (Bool) -> Void = { _ in }
    /// メニューを開いている間に書き換え続ける 2 行目（入力と補正の値）
    var liveDetail: () -> String? = { nil }
    private var detailItem: NSMenuItem?
    private var liveTimer: Timer?
    var onSelectFadeOutMode: (FadeOutMode) -> Void = { _ in }
    var onToggleFadeIn: (Bool) -> Void = { _ in }
    var onToggleSeekFadeIn: (Bool) -> Void = { _ in }
    var onSelectFadeInMs: (Int) -> Void = { _ in }
    var onToggleSkipGentleEdges: (Bool) -> Void = { _ in }
    var onToggleBypassDuringCalls: (Bool) -> Void = { _ in }
    var onToggleLoginItem: (Bool) -> Void = { _ in }
    var onOpenPermissionSettings: () -> Void = {}
    var onQuit: () -> Void = {}

    private let preferences: Preferences
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// NSMenuItem の target は弱参照なので、メニューを作り直すまで保持しておく
    private var actions: [MenuAction] = []

    /// 検証用（--dump-menu）にメニューを取り出す
    var menu: NSMenu? { statusItem.menu }

    init(preferences: Preferences) {
        self.preferences = preferences
        super.init()
        if let button = statusItem.button {
            let icon = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png")
                .flatMap { NSImage(contentsOf: $0) }
                ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)
            icon?.isTemplate = true
            icon?.size = NSSize(width: 20, height: 20 * (icon!.size.height / icon!.size.width))
            button.image = icon
            button.image?.accessibilityDescription = "PauseResumeAudioFade"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuild(menu)
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuild(menu)
        // メニュー表示中は通常のタイマーが止まるので common モードに登録する
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, let text = self.liveDetail() else { return }
            self.detailItem?.title = text
        }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        liveTimer?.invalidate()
        liveTimer = nil
    }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        actions.removeAll()
        let state = snapshot()

        menu.addItem(label(state.statusLine))
        detailItem = state.detailLine.map(label)
        if let detailItem { menu.addItem(detailItem) }
        if state.permissionDenied {
            menu.addItem(action(L("Allow system audio recording…"), checked: false) { [weak self] in self?.onOpenPermissionSettings() })
        }
        menu.addItem(.separator())

        menu.addItem(action(L("Enable"), checked: preferences.enabled) { [weak self] in
            guard let self else { return }
            self.onToggleEnabled(!self.preferences.enabled)
        })
        menu.addItem(.separator())

        let fadeOut = NSMenuItem(title: L("Fade out (pause)"), action: nil, keyEquivalent: "")
        fadeOut.toolTip = L("Fade-out tooltip")
        let fadeOutMenu = NSMenu()
        for mode in FadeOutMode.allCases {
            fadeOutMenu.addItem(action(mode.title, checked: preferences.fadeOutMode == mode) { [weak self] in
                self?.onSelectFadeOutMode(mode)
            })
        }
        fadeOut.submenu = fadeOutMenu
        menu.addItem(fadeOut)

        menu.addItem(action(L("Fade in on resume"), checked: preferences.fadeInEnabled) { [weak self] in
            guard let self else { return }
            self.onToggleFadeIn(!self.preferences.fadeInEnabled)
        })
        menu.addItem(action(L("Fade in on seek"), checked: preferences.seekFadeInEnabled) { [weak self] in
            guard let self else { return }
            self.onToggleSeekFadeIn(!self.preferences.seekFadeInEnabled)
        })

        let fadeIn = NSMenuItem(title: L("Fade-in length"), action: nil, keyEquivalent: "")
        let fadeInMenu = NSMenu()
        for ms in Preferences.fadeInChoicesMs {
            fadeInMenu.addItem(action("\(ms) ms", checked: preferences.fadeInMs == ms) { [weak self] in
                self?.onSelectFadeInMs(ms)
            })
        }
        fadeIn.submenu = fadeInMenu
        menu.addItem(fadeIn)

        let gentle = action(L("Don't fade smooth sounds such as speech synthesis"), checked: preferences.skipGentleEdges) { [weak self] in
            guard let self else { return }
            self.onToggleSkipGentleEdges(!self.preferences.skipGentleEdges)
        }
        gentle.toolTip = L("Smooth-sounds tooltip")
        menu.addItem(gentle)

        let bypass = action(L("Don't fade during calls"), checked: preferences.bypassDuringCalls) { [weak self] in
            guard let self else { return }
            self.onToggleBypassDuringCalls(!self.preferences.bypassDuringCalls)
        }
        bypass.toolTip = L("Calls tooltip")
        menu.addItem(bypass)
        menu.addItem(.separator())

        let auto = action(L("Match loudness automatically"), checked: preferences.autoVolume) { [weak self] in
            guard let self else { return }
            self.onToggleAutoVolume(!self.preferences.autoVolume)
        }
        auto.toolTip = L("Loudness tooltip")
        menu.addItem(auto)
        menu.addItem(.separator())

        let login = action(L("Launch at login"), checked: state.loginItemEnabled) { [weak self] in
            self?.onToggleLoginItem(!state.loginItemEnabled)
        }
        if let note = state.loginItemNote { login.toolTip = note }
        menu.addItem(login)
        menu.addItem(.separator())

        menu.addItem(label(L("Version %@", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")))
        menu.addItem(action(L("Quit"), checked: false) { [weak self] in self?.onQuit() })
    }

    private func label(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, checked: Bool, _ handler: @escaping () -> Void) -> NSMenuItem {
        let wrapper = MenuAction(handler)
        actions.append(wrapper)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
        item.target = wrapper
        item.state = checked ? .on : .off
        return item
    }
}

private final class MenuAction: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func run() { handler() }
}
