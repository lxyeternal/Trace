import Foundation
import TraceCore

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, ru, zhHans = "zh-Hans"
    var id: String { rawValue }

    /// Also takes the case name, "zhHans", which is easy to type by mistake.
    init?(saved: String) {
        if let language = AppLanguage(rawValue: saved) { self = language }
        else if saved == "zhHans" { self = .zhHans }
        else { return nil }
    }
}

/// In-app localisation. Keys are the English strings; other languages live in
/// `Resources/<code>.lproj/Localizable.strings`. Switching takes effect at once,
/// without relaunching.
enum L10n {
    private(set) static var table: Bundle?
    private(set) static var code = "en"

    static var isChinese: Bool { code.hasPrefix("zh") }
    static var locale: Locale { Locale(identifier: code == "ru" ? "ru_RU" : (isChinese ? "zh_CN" : "en_US")) }

    static func apply(_ language: AppLanguage) {
        switch language {
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            switch Locale(identifier: preferred).language.languageCode?.identifier {
            case "ru": code = "ru"
            case "zh": code = "zh-Hans"
            default: code = "en"
            }
        case .en, .ru, .zhHans:
            code = language.rawValue
        }
        table = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    /// `key` in a language other than the one shown.
    static func translate(_ key: String, to language: String) -> String {
        guard language != "en", let path = Bundle.main.path(forResource: language, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    /// The languages Trace speaks, with each one's name in itself.
    static let languages: [(code: String, name: String)] = [("zh-Hans", "简体中文"), ("en", "English"), ("ru", "Русский")]
}

func L(_ key: String) -> String {
    L10n.table?.localizedString(forKey: key, value: key, table: nil) ?? key
}

enum Fmt {
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 {
            let s = Int(seconds.rounded())
            if L10n.code == "ru" { return "\(s) с" }
            return L10n.isChinese ? "\(s)秒" : "\(s)s"
        }
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if L10n.code == "ru" {
            if h == 0 { return "\(m) мин" }
            return m == 0 ? "\(h) ч" : "\(h) ч \(m) мин"
        }
        if L10n.isChinese {
            if h == 0 { return "\(m)分" }
            return m == 0 ? "\(h)小时" : "\(h)小时\(m)分"
        }
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// A running clock: "23:45", "1:23:45".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// Whole hours, for where there is little room: "180h".
    static func hours(_ seconds: TimeInterval) -> String {
        let h = Int((seconds / 3600).rounded())
        if L10n.code == "ru" { return "\(h) ч" }
        return L10n.isChinese ? "\(h)小时" : "\(h)h"
    }

    /// "1 record", "5 records".
    static func records(_ count: Int) -> String {
        if L10n.code == "ru" {
            let label: String
            switch (count % 100, count % 10) {
            case (11...14, _): label = "записей"
            case (_, 1): label = "запись"
            case (_, 2...4): label = "записи"
            default: label = "записей"
            }
            return "\(count) \(label)"
        }
        return count == 1 ? L("1 record") : String(format: L("%d records"), count)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]

    /// Making a formatter takes far longer than using one, and a page asks for
    /// hundreds of times and dates.
    private static func formatter(_ format: String, isTemplate: Bool = true) -> DateFormatter {
        lock.lock(); defer { lock.unlock() }
        let locale = L10n.locale, key = "\(locale.identifier) \(format)"
        if let known = formatters[key] { return known }
        let made = DateFormatter()
        made.timeZone = .autoupdatingCurrent
        if isTemplate {
            made.locale = locale
            made.setLocalizedDateFormatFromTemplate(format)
        } else {
            made.dateFormat = format
        }
        formatters[key] = made
        return made
    }

    /// To the second below ten minutes, where "1m" would say too little.
    static func exact(_ seconds: TimeInterval) -> String {
        guard seconds < 600 else { return duration(seconds) }
        let whole = max(1, Int(seconds.rounded())), m = whole / 60, s = whole % 60
        let units = L10n.code == "ru" ? (" мин", " с") : (L10n.isChinese ? ("分", "秒") : ("m", "s"))
        return m == 0 ? "\(s)\(units.1)" : (s == 0 ? "\(m)\(units.0)" : "\(m)\(units.0) \(s)\(units.1)")
    }

    static func stretches(_ count: Int) -> String {
        count == 1 ? L("1 stretch") : String(format: L("%d stretches"), count)
    }

    /// "1 visit", "5 visits".
    static func visits(_ count: Int) -> String {
        if L10n.code == "ru" {
            switch (count % 100, count % 10) {
            case (11...14, _): return "\(count) посещений"
            case (_, 1): return "\(count) посещение"
            case (_, 2...4): return "\(count) посещения"
            default: return "\(count) посещений"
            }
        }
        return count == 1 ? L("1 visit") : String(format: L("%d visits"), count)
    }

    static func time(_ date: Date) -> String {
        formatter("HH:mm", isTemplate: false).string(from: date)
    }

    static func monthDay(_ date: Date) -> String {
        formatter("MMMd").string(from: date)
    }

    /// A day with its year.
    static func date(_ date: Date) -> String {
        formatter("yMMMd").string(from: date)
    }

    /// "12月22日 星期二": the day a page is about.
    static func dayTitle(_ date: Date) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return formatter(sameYear ? "MMMMdEEEE" : "yMMMMdEEEE").string(from: date)
    }

    static func month(_ date: Date) -> String {
        formatter("yMMMM").string(from: date)
    }

    static func year(_ date: Date) -> String {
        formatter("y").string(from: date)
    }

    static func weekday(_ date: Date) -> String {
        formatter("EEE").string(from: date)
    }

    static var shortMonths: [String] {
        let f = DateFormatter()
        f.locale = L10n.locale
        return f.shortStandaloneMonthSymbols ?? (1...12).map(String.init)
    }

    static func dateTime(_ date: Date) -> String {
        formatter("MMMd HH:mm").string(from: date)
    }

    static func day(_ date: Date) -> String {
        formatter("MMMdEEE").string(from: date)
    }
}

extension Tag {
    /// Preset tags are stored with English names and translated for display.
    var displayName: String { name(in: L10n.code) ?? (isPreset ? L(name) : name) }
}

func tagName(_ tag: Tag?) -> String {
    tag?.displayName ?? L("Untagged")
}

extension RuleField {
    var displayName: String {
        switch self {
        case .app: return L("App")
        case .category: return L("App category")
        case .path: return L("File path")
        case .url: return L("URL")
        case .title: return L("Window title")
        }
    }

    var placeholder: String {
        switch self {
        case .app: return "Xcode"
        case .category: return "developer-tools"
        case .path: return "~/Projects/MyApp"
        case .url: return "github.com"
        case .title: return "Invoice"
        }
    }
}

extension RuleOp {
    var displayName: String {
        switch self {
        case .equals: return L("is")
        case .contains: return L("contains")
        case .hasPrefix: return L("starts with")
        }
    }
}
