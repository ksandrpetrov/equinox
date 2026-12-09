import SwiftUI

enum SettingsSearchFilter {
    static func matches(searchText: String, bundle: Bundle = .equinox, keywords: String...) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return keywords
            .flatMap { keyword in
                [keyword, bundle.localizedString(forKey: keyword, value: keyword, table: nil)]
            }
            .contains { candidate in
                candidate.localizedCaseInsensitiveContains(query) ||
                    query.localizedCaseInsensitiveContains(candidate)
            }
    }
}

extension View {
    /// macOS NavigationSplitView + unified toolbar can render scroll content under the title bar.
    func settingsToolbarScrollWorkaround() -> some View {
        contentMargins(.top, 1, for: .scrollContent)
    }
}

struct SettingsSection<Content: View>: View {
    let title: String?
    var subtitle: String? = nil
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsDesign.sectionHeaderBottomPadding) {
            if let title {
                VStack(alignment: .leading, spacing: EquinoxDesign.spacingXS) {
                    Text(title)
                        .font(EquinoxDesign.sectionHeaderFont())
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, EquinoxDesign.spacingMD)
            .padding(.vertical, EquinoxDesign.spacingXS)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(EquinoxDesign.ColorToken.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: EquinoxDesign.cardRadius, style: .continuous))
        }
    }
}

struct SettingsFooter: View {
    let text: String
    var style: Style = .secondary

    enum Style {
        case secondary
        case error
    }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(style == .error ? EquinoxDesign.ColorToken.errorText : EquinoxDesign.ColorToken.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsSearchEmptyState: View {
    @Environment(\.dismissSearch) private var dismissSearch
    let tab: SettingsTab

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(String(localized: "No Results", bundle: .equinox, comment: "Settings search empty"))
                    .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
            } icon: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
        } description: {
            Text(String(
                format: String(localized: "Search is limited to “%@”.", bundle: .equinox, comment: "Current settings search scope"),
                tab.title
            ))
            .font(.body)
            .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button(String(localized: "Clear Search", bundle: .equinox, comment: "Show all settings in this section")) {
                dismissSearch()
            }
        }
        .padding(SettingsDesign.detailPadding)
    }
}

struct SettingsDetailScaffold<Content: View>: View {
    let tab: SettingsTab
    var showsNoResults = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            if showsNoResults {
                SettingsSearchEmptyState(tab: tab)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: SettingsDesign.sectionSpacing) {
                        content()
                    }
                    .frame(maxWidth: SettingsDesign.maxSectionWidth, alignment: .leading)
                    .padding(SettingsDesign.detailPadding)
                    .frame(maxWidth: .infinity)
                }
                .settingsToolbarScrollWorkaround()
            }
        }
        .navigationTitle(tab.title)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SettingsRow<Control: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    var subtitle: String? = nil
    var controlLabel: String? = nil
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: EquinoxDesign.spacingMD) {
            VStack(alignment: .leading, spacing: EquinoxDesign.spacingMicro) {
                Text(title)
                    .foregroundStyle(isEnabled ? Color.primary : EquinoxDesign.ColorToken.textSecondary)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
                .settingsControlLabel(controlLabel ?? title, subtitle: subtitle)
        }
        .padding(.vertical, SettingsDesign.rowVerticalPadding)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(EquinoxDesign.ColorToken.separator)
            .frame(height: EquinoxDesign.hairlineWidth)
    }
}

struct SettingsSegmentedPicker: View {
    let label: String
    let options: [String]
    @Binding var selection: Int

    init(label: String = "", options: [String], selection: Binding<Int>) {
        self.label = label
        self.options = options
        self._selection = selection
    }

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options.indices, id: \.self) { i in
                Text(options[i]).tag(i)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel(label.isEmpty ? String(localized: "Options", bundle: .equinox, comment: "Segmented picker") : label)
        .accessibilityValue(options.indices.contains(selection) ? options[selection] : "")
    }
}
