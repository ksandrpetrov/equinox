import Foundation
import Observation
import Synchronization

private final class EquinoxResourceAnchor {}

enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case english = "en"
    case russian = "ru"

    func locale(matching system: Locale) -> Locale {
        // macOS can select a different language for this app than for regional formats.
        let language = self == .system ? Bundle.equinoxResources.preferredLocalizations.first : rawValue
        guard let language, system.language.languageCode?.identifier != language else { return system }
        var components = Locale.Components(languageCode: .init(language), languageRegion: system.region)
        components.hourCycle = system.hourCycle
        return Locale(components: components)
    }
}

/// SwiftUI observes each string lookup. Errors and formatters can also read the language off the main actor.
@Observable
final class EquinoxLocalization: Sendable {
    static let shared = EquinoxLocalization()
    private let selection = Mutex(AppLanguage.system)

    var language: AppLanguage {
        access(keyPath: \.language)
        return selection.withLock { $0 }
    }

    @MainActor
    func select(_ language: AppLanguage) {
        guard language != self.language else { return }
        withMutation(keyPath: \.language) {
            selection.withLock { $0 = language }
        }
    }
}

extension Bundle {
    /// Assets and licenses always belong to the framework, even when strings come from a specific .lproj.
    static let equinoxResources = Bundle(for: EquinoxResourceAnchor.self)

    private static let languageBundles: [AppLanguage: Bundle] = {
        var bundles: [AppLanguage: Bundle] = [:]
        for language in AppLanguage.allCases where language != .system {
            if let url = equinoxResources.url(forResource: language.rawValue, withExtension: "lproj") {
                bundles[language] = Bundle(url: url)
            }
        }
        return bundles
    }()

    static var equinox: Bundle {
        equinoxStrings(for: EquinoxLocalization.shared.language)
    }

    static func equinoxStrings(for language: AppLanguage) -> Bundle {
        languageBundles[language] ?? equinoxResources
    }
}

/// Public documentation URLs shared by Settings and the submission checklist.
enum EquinoxDocumentation {
    static let privacyPolicy = URL(string: "https://github.com/ksandrpetrov/equinox/blob/main/PRIVACY.md")!
    static let support = URL(string: "https://github.com/ksandrpetrov/equinox/blob/main/SUPPORT.md")!
}
