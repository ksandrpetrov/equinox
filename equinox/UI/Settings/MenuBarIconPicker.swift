import SwiftUI

struct MenuBarIconPicker: View {
    @Bindable var prefs: PreferencesStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        SettingsRow(title: String(localized: "Date style", bundle: .equinox, comment: "Appearance of the menu bar date")) {
            Picker("", selection: $prefs.menuBarIconType) {
                ForEach(MenuBarIconStyle.allCases, id: \.rawValue) { style in
                    Label {
                        Text(style.title)
                    } icon: {
                        if let icon = MenuBarIconRenderer.previewImage(
                            text: String(AppearancePreview.sampleDay.day), iconStyle: style,
                            colorScheme: colorScheme, scale: displayScale
                        ) {
                            Image(nsImage: icon).renderingMode(.template)
                        }
                    }
                    .tag(style.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }
}

private extension MenuBarIconStyle {
    var title: String {
        switch self {
        case .minimal: String(localized: "Minimal", bundle: .equinox, comment: "Menu bar icon style")
        case .classic: String(localized: "Classic", bundle: .equinox, comment: "Menu bar icon style")
        case .compact: String(localized: "Compact", bundle: .equinox, comment: "Menu bar icon style")
        }
    }
}
