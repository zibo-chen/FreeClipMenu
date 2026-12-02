import FreeClipCore
import XCTest
@testable import FreeClipMenu

final class AppPreferencesTests: XCTestCase {
    func testSystemLanguageSelectsPackagedTranslations() {
        let chinese = AppStrings(preferredLanguages: ["zh-CN", "en-GB"])
        let english = AppStrings(preferredLanguages: ["en-GB", "zh-CN"])

        XCTAssertEqual(chinese("打开蓝牙设置"), "打开蓝牙设置")
        XCTAssertEqual(english("打开蓝牙设置"), "Open Bluetooth Settings")
        XCTAssertEqual(english("左耳%@", english("双击")), "Left ear: Double Tap")
        XCTAssertEqual(english.promptLanguages("zh-CN,en-GB"), "Simplified Chinese, British English")
        XCTAssertEqual(chinese.promptLanguages("zh-CN,en-GB"), "简体中文、英式英语")
    }

    func testEnglishCoversEveryProtocolChoiceAndFallbackValue() {
        let strings = AppStrings(language: .english, preferredLanguages: ["zh-CN"])

        for setting in Setting.allCases {
            for choice in setting.choices {
                XCTAssertNotEqual(strings.label(for: setting, value: choice.id), choice.title)
            }
        }
        XCTAssertEqual(strings.label(for: .eq, value: nil), "Unavailable")
        XCTAssertEqual(strings.label(for: .eq, value: 0xEE), "Unknown (0xEE)")
        XCTAssertEqual(strings(BluetoothFailure.noDevice.localizedDescription), "Connect your earbuds in Bluetooth settings.")
    }

    @MainActor
    func testAppearanceAndLanguagePersistIndependently() throws {
        let suite = "AppPreferencesTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.appearance, .system)
        XCTAssertEqual(preferences.language, .system)
        XCTAssertNil(preferences.appearance.native)

        preferences.appearance = .dark
        preferences.language = .english
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.appearance.native?.name, .darkAqua)
        XCTAssertEqual(reloaded.strings("外观"), "Appearance")

        reloaded.appearance = .system
        XCTAssertNil(AppPreferences(defaults: defaults).appearance.native)
        XCTAssertEqual(AppPreferences(defaults: defaults).language, .english)
    }
}
