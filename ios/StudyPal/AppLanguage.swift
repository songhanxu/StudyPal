import Foundation
import SwiftUI

enum AppLanguageOption: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return L("跟随系统（按地区/语言自动设置）", "Follow System (Auto by Region & Language)")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    var shortName: String {
        switch self {
        case .system: return L("跟随系统", "System")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

enum ResolvedAppLanguage: String, Equatable {
    case zhHans = "zh-Hans"
    case en = "en"

    var locale: Locale {
        Locale(identifier: rawValue)
    }

    var isEnglish: Bool { self == .en }

    var acceptLanguageHeader: String {
        self == .en ? "en-US,en;q=0.9" : "zh-Hans-CN,zh-Hans;q=0.9"
    }

    var speechLocaleIdentifier: String {
        self == .en ? "en-US" : "zh-CN"
    }

    static func detectFromSystem() -> Self {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
        if preferred.hasPrefix("zh") {
            return .zhHans
        }
        if preferred.hasPrefix("en") {
            return .en
        }
        let region = Locale.current.region?.identifier.uppercased() ?? ""
        if ["CN", "HK", "TW", "MO"].contains(region) {
            return .zhHans
        }
        return .en
    }
}

/// Manages app-wide language selection (Auto by Region/System, Simplified Chinese, English)
/// with instant live switching across SwiftUI views, AI prompts, speech recognition, and API headers.
@MainActor
final class AppLanguageManager: ObservableObject {
    nonisolated static let defaultsKey = "studypal.appLanguage"

    @Published var option: AppLanguageOption {
        didSet {
            UserDefaults.standard.set(option.rawValue, forKey: Self.defaultsKey)
        }
    }

    init() {
        if let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
           let saved = AppLanguageOption(rawValue: raw) {
            self.option = saved
        } else {
            self.option = .system
        }
    }

    var resolved: ResolvedAppLanguage {
        switch option {
        case .system: return ResolvedAppLanguage.detectFromSystem()
        case .zhHans: return .zhHans
        case .en: return .en
        }
    }

    var locale: Locale { resolved.locale }
    var isEnglish: Bool { resolved.isEnglish }

    /// Thread-safe snapshot for non-MainActor layers (AIService, API client, errors, speech).
    nonisolated static var currentResolved: ResolvedAppLanguage {
        if let raw = UserDefaults.standard.string(forKey: defaultsKey),
           let opt = AppLanguageOption(rawValue: raw) {
            switch opt {
            case .system: return ResolvedAppLanguage.detectFromSystem()
            case .zhHans: return .zhHans
            case .en: return .en
            }
        }
        return ResolvedAppLanguage.detectFromSystem()
    }

    nonisolated static var prefersMainlandChinaMirror: Bool {
        let region = Locale.current.region?.identifier.uppercased() ?? ""
        if region == "CN" { return true }
        return currentResolved == .zhHans && region.isEmpty
    }
}

/// Lightweight bilingual helper that tracks the live selected AppLanguageManager setting.
func L(_ zh: String, _ en: String) -> String {
    AppLanguageManager.currentResolved == .en ? en : zh
}
