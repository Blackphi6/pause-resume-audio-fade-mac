import Foundation

/// 画面に出る文字列を、macOS の言語設定に合わせて返す。キーは英語の文そのもの。
/// 翻訳は scripts/localizations.py が Resources/<lang>.lproj/Localizable.strings に書き出す。
/// 見つからない言語・キーは、キー（英語）がそのまま出る
func L(_ key: String, _ args: CVarArg...) -> String {
    let format = NSLocalizedString(key, bundle: .main, value: key, comment: "")
    return args.isEmpty ? format : String(format: format, arguments: args)
}
