import AppKit
import FreeClipCore
import SwiftUI

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var native: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum AppLanguage: String, CaseIterable {
    case system, simplifiedChinese = "zh-Hans", english = "en"

    // Keep manual language choices recognizable in either interface language.
    func title(in strings: AppStrings) -> String {
        switch self {
        case .system: return strings("跟随系统")
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        }
    }
}

@MainActor
@Observable
final class AppPreferences {
    private let defaults: UserDefaults
    @ObservationIgnored var onAppearanceChange: (() -> Void)?

    var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "freeClipAppearance")
            onAppearanceChange?()
        }
    }

    var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: "freeClipLanguage") }
    }

    var strings: AppStrings { AppStrings(language: language) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: "freeClipAppearance").flatMap(AppAppearance.init(rawValue:)) ?? .system
        language = defaults.string(forKey: "freeClipLanguage").flatMap(AppLanguage.init(rawValue:)) ?? .system
    }
}

enum AppResources {
    static let bundle = Bundle.main.url(forResource: "FreeClipMenu_FreeClipMenu", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? .module
}

struct AppStrings {
    let locale: Locale
    private let bundle: Bundle?

    init(language: AppLanguage = .system, preferredLanguages: [String] = Locale.preferredLanguages) {
        let english = AppLanguage.english.rawValue
        let identifier = if language == .system {
            Bundle.preferredLocalizations(from: [AppLanguage.simplifiedChinese.rawValue, english],
                                          forPreferences: preferredLanguages).first ?? english
        } else {
            language.rawValue
        }
        locale = Locale(identifier: identifier)
        let resources = AppResources.bundle
        // SwiftPM's native and Xcode build systems can use different casing for the same localization.
        let localization = resources.localizations.first { $0.caseInsensitiveCompare(identifier) == .orderedSame }
        bundle = localization.flatMap { resources.url(forResource: $0, withExtension: "lproj") }
            .flatMap(Bundle.init(url:))
    }

    func callAsFunction(_ key: String, _ arguments: CVarArg...) -> String {
        let text = bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? text : String(format: text, locale: locale, arguments: arguments)
    }

    func label(for setting: Setting, value: UInt8?) -> String {
        guard let value else { return self("未读取") }
        if let choice = setting.choices.first(where: { $0.id == value }) {
            return self(choice.title)
        }
        return self("未知 (0x%02X)", Int(value))
    }

    func promptLanguages(_ codes: String) -> String {
        let names = codes.split(separator: ",").map { entry in
            let code = entry.trimmingCharacters(in: .whitespaces)
            switch code {
            case "zh-CN": return self("简体中文")
            case "en-GB": return self("英式英语")
            default: return code
            }
        }
        return names.joined(separator: self("、"))
    }
}

extension EnvironmentValues {
    @Entry var appStrings = AppStrings()
}

struct PreferencesMenu: View {
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.appStrings) private var strings

    var body: some View {
        @Bindable var preferences = preferences
        Menu {
            Picker(strings("外观"), selection: $preferences.appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { appearance in
                    Text(strings(appearance.title)).tag(appearance)
                }
            }
            .pickerStyle(.menu)
            Picker(strings("界面语言"), selection: $preferences.language) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Text(language.title(in: strings)).tag(language)
                }
            }
            .pickerStyle(.menu)
        } label: {
            PanelHeaderActionLabel(symbol: "gearshape")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(strings("应用偏好设置"))
        .help(strings("应用偏好设置"))
    }
}
