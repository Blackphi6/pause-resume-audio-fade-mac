"""画面に出る文字列の翻訳表（英語・日本語・簡体字・繁体字）。
ここが唯一の元データで、`python3 scripts/localizations.py` が Resources/<lang>.lproj/Localizable.strings を作り直す。
キーは英語の文そのもの（コードでは L("...") で呼ぶ）。%@ と %d の数と順序は、4 言語で同じにすること
（チェック: `python3 scripts/localizations.py --check`）。
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LANGS = [("en", 0), ("ja", 1), ("zh-Hans", 2), ("zh-Hant", 3)]

# key: (en, ja, zh-Hans, zh-Hant)
T = {
    # --- メニュー ---
    "Allow system audio recording…": ("Allow system audio recording…", "システム音声の録音を許可…", "允许录制系统音频…", "允許錄製系統音訊…"),
    "Enable": ("Enable", "有効にする", "启用", "啟用"),
    "Fade out (pause)": ("Fade out (pause)", "フェードアウト（一時停止）", "淡出（暂停）", "淡出（暫停）"),
    "Fade-out tooltip": (
        "A pause can't be intercepted, so the output is delayed slightly and the fade is applied backwards just before the stop. Longer is smoother but adds more audio–video lag.",
        "一時停止は横取りできないため、出力を少し遅らせて停止の直前をさかのぼってフェードします。長いほど滑らかですが、映像との音ズレが増えます。",
        "无法拦截暂停操作，因此会让输出略微延迟，并在停止前回溯进行淡出。时间越长越平滑，但音画不同步会越明显。",
        "無法攔截暫停操作，因此會讓輸出略微延遲，並在停止前回溯進行淡出。時間越長越平順，但音畫不同步會越明顯。"),
    "Fade in on resume": ("Fade in on resume", "再開時にフェードイン", "恢复时淡入", "恢復時淡入"),
    "Fade in on seek": ("Fade in on seek", "シーク時にフェードイン", "跳转时淡入", "跳轉時淡入"),
    "Fade-in length": ("Fade-in length", "フェードインの長さ", "淡入时长", "淡入時長"),
    "Don't fade smooth sounds such as speech synthesis": (
        "Don't fade smooth sounds such as speech synthesis",
        "読み上げ音声など滑らかな音にはフェードしない",
        "不对语音合成等平滑的声音淡入淡出",
        "不對語音合成等平順的聲音淡入淡出"),
    "Smooth-sounds tooltip": (
        "Sounds that start and end almost silently, such as synthesized speech or the start and end of a track, are left unfaded. This keeps the first and last syllables from being weakened. Pausing and resuming a video are still faded as before.",
        "音声合成や曲の頭・終わりのように、ほぼ無音から始まって、ほぼ無音で終わる音には、フェードを掛けません。文頭や語尾が弱くなって聞き取りづらくなるのを防ぎます。動画の一時停止・再開には、これまでどおり掛かります。",
        "对于语音合成、曲目开头和结尾这类几乎从无声开始、又几乎在无声中结束的声音，不做淡入淡出，避免句首和句尾变弱而听不清。视频的暂停与恢复仍会照常淡入淡出。",
        "對於語音合成、曲目開頭和結尾這類幾乎從無聲開始、又幾乎在無聲中結束的聲音，不做淡入淡出，避免句首和句尾變弱而聽不清。影片的暫停與恢復仍會照常淡入淡出。"),
    "Don't fade during calls": ("Don't fade during calls", "通話中はフェードしない", "通话时不淡入淡出", "通話時不淡入淡出"),
    "Calls tooltip": (
        "While the microphone is in use, fading and the audio delay are switched off and call audio passes through untouched. This keeps pauses between sentences from being mistaken for a pause.",
        "マイクが使われている間は、フェードも音の遅延も止めて、通話の音をそのまま通します。会話の合間の無音を一時停止と間違えないための設定です。",
        "麦克风使用期间，会关闭淡入淡出和声音延迟，通话声音原样通过，避免把说话间隙误认为暂停。",
        "麥克風使用期間，會關閉淡入淡出和聲音延遲，通話聲音原樣通過，避免把說話間隙誤認為暫停。"),
    "Launch at login": ("Launch at login", "ログイン時に起動", "登录时启动", "登入時啟動"),
    "Match loudness automatically": ("Match loudness automatically (Experimental)", "音量を自動でそろえる（試験的）", "自动统一音量（实验性）", "自動統一音量（實驗性）"),
    "Loudness tooltip": (
        "Plays every source at a similar loudness without moving the system volume. The audio delay becomes at least 350 ms while this is on.",
        "Mac の音量を動かさずに、どの音も同じくらいの大きさで鳴らします。有効な間は、音の遅れが 350ms 以上になります。",
        "不改变系统音量，让所有声音以相近的响度播放。开启期间音频延迟至少为 350 毫秒。",
        "不改變系統音量，讓所有聲音以相近的響度播放。開啟期間音訊延遲至少為 350 毫秒。"),
    "Waiting for audio": ("Waiting for audio", "音声を待っています", "等待音频", "等待音訊"),
    "Input %d LUFS / correction %@ dB": ("Input %d LUFS / correction %@ dB", "入力 %d LUFS / 補正 %@ dB", "输入 %d LUFS / 校正 %@ dB", "輸入 %d LUFS / 校正 %@ dB"),
    "Version %@": ("Version %@", "バージョン %@", "版本 %@", "版本 %@"),
    "Quit": ("Quit", "終了", "退出", "結束"),
    # --- フェードアウトの強さ ---
    "Off (no delay)": ("Off (no delay)", "オフ（遅延なし）", "关闭（无延迟）", "關閉（無延遲）"),
    "Short (about %dms, %dms delay)": ("Short (about %dms, %dms delay)", "短い（約%dms・遅延%dms）", "短（约 %dms，延迟 %dms）", "短（約 %dms，延遲 %dms）"),
    "Standard (about %dms, %dms delay)": ("Standard (about %dms, %dms delay)", "標準（約%dms・遅延%dms）", "标准（约 %dms，延迟 %dms）", "標準（約 %dms，延遲 %dms）"),
    "Slow (about %dms, %dms delay)": ("Slow (about %dms, %dms delay)", "ゆっくり（約%dms・遅延%dms）", "舒缓（约 %dms，延迟 %dms）", "舒緩（約 %dms，延遲 %dms）"),
    "Music (about %dms, %dms delay)": ("Music (about %dms, %dms delay)", "音楽向け（約%dms・遅延%dms）", "适合音乐（约 %dms，延迟 %dms）", "適合音樂（約 %dms，延遲 %dms）"),
    # --- 状態表示 ---
    "Stopped (disabled)": ("Stopped (disabled)", "停止中（無効）", "已停止（已禁用）", "已停止（已停用）"),
    "System audio recording is not allowed": ("System audio recording is not allowed", "システム音声の録音が許可されていません", "未允许录制系统音频", "未允許錄製系統音訊"),
    "Paused during a call (no fading)": ("Paused during a call (no fading)", "通話中のため一時停止（フェードなし）", "通话中，已暂停（不淡入淡出）", "通話中，已暫停（不淡入淡出）"),
    "Error: %@": ("Error: %@", "エラー: %@", "错误：%@", "錯誤：%@"),
    "Running": ("Running", "稼働中", "运行中", "執行中"),
    "Starting…": ("Starting…", "起動中…", "正在启动…", "正在啟動…"),
    "Output: %@ (latency %d ms)": ("Output: %@ (latency %d ms)", "出力: %@（遅延 %d ms）", "输出：%@（延迟 %d 毫秒）", "輸出：%@（延遲 %d 毫秒）"),
    "Couldn't change the login item: %@": ("Couldn't change the login item: %@", "ログイン項目を変更できませんでした: %@", "无法更改登录项：%@", "無法變更登入項目：%@"),
    "Approval needed in System Settings > General > Login Items": (
        "Approval needed in System Settings > General > Login Items",
        "システム設定 > 一般 > ログイン項目 で許可が必要です",
        "需要在“系统设置 > 通用 > 登录项”中允许",
        "需要在「系統設定 > 一般 > 登入項目」中允許"),
    # --- エラー ---
    "No output device found": ("No output device found", "出力デバイスが見つかりません", "未找到输出设备", "找不到輸出裝置"),
    "Unsupported audio format: %@": ("Unsupported audio format: %@", "未対応の音声フォーマット: %@", "不支持的音频格式：%@", "不支援的音訊格式：%@"),
    "%@ failed (OSStatus %d)": ("%@ failed (OSStatus %d)", "%@ 失敗 (OSStatus %d)", "%@失败（OSStatus %d）", "%@失敗（OSStatus %d）"),
    "Unknown device": ("Unknown device", "不明なデバイス", "未知设备", "未知裝置"),
    "Create process tap": ("Create process tap", "プロセスタップ作成", "创建进程 Tap", "建立程序 Tap"),
    "Create aggregate device": ("Create aggregate device", "集約デバイス作成", "创建聚合设备", "建立聚集裝置"),
    "Create IOProc": ("Create IOProc", "IOProc作成", "创建 IOProc", "建立 IOProc"),
    "Start device": ("Start device", "デバイス開始", "启动设备", "啟動裝置"),
    "Create bootstrap tap": ("Create bootstrap tap", "初期化タップ作成", "创建初始化 Tap", "建立初始化 Tap"),
    "Create bootstrap aggregate device": ("Create bootstrap aggregate device", "初期化集約デバイス作成", "创建初始化聚合设备", "建立初始化聚集裝置"),
    "Create bootstrap IOProc": ("Create bootstrap IOProc", "初期化IOProc作成", "创建初始化 IOProc", "建立初始化 IOProc"),
    "Wait for own process registration": ("Wait for own process registration", "自プロセスの登録待ち", "等待自身进程注册", "等待自身程序註冊"),
}


# Info.plist の文字列（権限ダイアログの説明）。InfoPlist.strings に書き出す。キーは Info.plist のキー
INFO = {
    "NSAudioCaptureUsageDescription": (
        "Used to receive audio played by other apps, apply a fade around pauses, resumes and seeks, and play it back. Your audio is never stored or sent anywhere.",
        "ほかのアプリの再生音を受け取り、一時停止・再開・シークの前後にフェードを掛けて出力するために使います。音声は保存も送信もしません。",
        "用于接收其他应用播放的声音，在暂停、恢复、跳转前后添加淡入淡出后输出。不会保存或发送任何音频。",
        "用於接收其他應用程式播放的聲音，在暫停、恢復、跳轉前後加入淡入淡出後輸出。不會儲存或傳送任何音訊。"),
}


def escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"')


def specifiers(s: str) -> list[str]:
    return re.findall(r"%[@d]", s)


def check() -> None:
    for key, values in T.items():
        base = specifiers(key)
        assert specifiers(values[0]) == base, f"英語の値とキーの書式が違う: {key}"
        for (lang, i) in LANGS:
            assert specifiers(values[i]) == base, f"書式の数・順序が違う [{lang}]: {key}"
    print(f"翻訳表: {len(T)} 件、4 言語の書式指定子が一致")


def write() -> None:
    for lang, i in LANGS:
        d = ROOT / "Resources" / f"{lang}.lproj"
        d.mkdir(parents=True, exist_ok=True)
        body = "/* 自動生成: scripts/localizations.py から作る。直接は編集しない */\n"
        body += "".join(f'"{escape(k)}" = "{escape(v[i])}";\n' for k, v in T.items())
        (d / "Localizable.strings").write_text(body, encoding="utf-8")
        info = "/* 自動生成: scripts/localizations.py から作る。直接は編集しない */\n"
        info += "".join(f'"{k}" = "{escape(v[i])}";\n' for k, v in INFO.items())
        (d / "InfoPlist.strings").write_text(info, encoding="utf-8")
    print("Resources/{en,ja,zh-Hans,zh-Hant}.lproj/{Localizable,InfoPlist}.strings を作りました")


if __name__ == "__main__":
    check()
    if "--check" not in sys.argv:
        write()
