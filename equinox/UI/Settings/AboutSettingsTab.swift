import SwiftUI

struct AboutSettingsTab: View {
    var searchText: String = ""
    @State private var showsLicenses = false

    var body: some View {
        Group {
            if SettingsSearchFilter.matches(
                searchText: searchText,
                keywords: "About", "Equinox", "Version", "MIT License", "View on GitHub", "Support", "Privacy Policy", "Licenses"
            ) {
                aboutContent
            } else {
                SettingsSearchEmptyState(tab: .about)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(SettingsTab.about.title)
        .sheet(isPresented: $showsLicenses) { licensesContent }
    }

    private var licensesContent: some View {
        VStack(alignment: .leading, spacing: EquinoxDesign.spacingMD) {
            Text(String(localized: "Licenses", bundle: .equinox, comment: "License viewer title"))
                .font(.headline)
            ScrollView {
                Text(licenseText)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button(String(localized: "Done", bundle: .equinox, comment: "Close license viewer")) {
                    showsLicenses = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(EquinoxDesign.spacingLG)
        .frame(width: SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth,
               height: SettingsDesign.windowMinHeight)
    }

    private var licenseText: String {
        guard let url = Bundle.equinoxResources.url(forResource: "Licenses", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return String(localized: "Licenses could not be loaded.", bundle: .equinox, comment: "License resource error")
        }
        return text
    }

    private var aboutContent: some View {
        VStack(spacing: SettingsDesign.sectionSpacing) {
            VStack(spacing: EquinoxDesign.spacingXS) {
                Image("AppLogo", bundle: .equinoxResources)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: EquinoxDesign.ControlWidth.aboutLogo, height: EquinoxDesign.ControlWidth.aboutLogo)
                    .accessibilityHidden(true)
                Text(String(localized: "Equinox", bundle: .equinox, comment: "App name"))
                    .font(EquinoxDesign.aboutTitleFont())
                    .accessibilityAddTraits(.isHeader)
                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                   let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                    Text("\(String(localized: "Version", bundle: .equinox, comment: "")) \(version) (\(build))")
                        .font(.callout)
                        .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
                        .textSelection(.enabled)
                }
            }

            SettingsSection {
                resourceLink(String(localized: "Support", bundle: .equinox, comment: "Support link"),
                             symbol: "questionmark.circle", destination: EquinoxDocumentation.support)
                SettingsDivider()
                resourceLink(String(localized: "View on GitHub", bundle: .equinox, comment: "Project repository"),
                             symbol: "chevron.left.forwardslash.chevron.right", destination: URL(string: "https://github.com/ksandrpetrov/equinox")!)
                SettingsDivider()
                resourceLink(String(localized: "Privacy Policy", bundle: .equinox, comment: "Privacy policy link"),
                             symbol: "hand.raised", destination: EquinoxDocumentation.privacyPolicy)
                SettingsDivider()
                Button {
                    showsLicenses = true
                } label: {
                    resourceLabel(String(localized: "Licenses", bundle: .equinox, comment: "Open license viewer"), symbol: "doc.text") {
                        Text(String(localized: "MIT License", bundle: .equinox, comment: "About license line"))
                            .font(.callout)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(SettingsDesign.detailPadding)
        .frame(maxWidth: SettingsDesign.windowMinWidth - SettingsDesign.sidebarWidth)
    }

    private func resourceLink(_ title: String, symbol: String, destination: URL) -> some View {
        Link(destination: destination) {
            resourceLabel(title, symbol: symbol) {
                Image(systemName: "arrow.up.right")
                    .font(.subheadline.weight(.medium))
                    .accessibilityHidden(true)
            }
        }
    }

    private func resourceLabel(_ title: String, symbol: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: EquinoxDesign.spacingSM) {
            Image(systemName: symbol)
                .frame(width: EquinoxDesign.ControlWidth.trailingLabel)
                .foregroundStyle(EquinoxDesign.ColorToken.actionText)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(EquinoxDesign.ColorToken.textPrimary)
            Spacer(minLength: EquinoxDesign.spacingSM)
            trailing().foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
        }
        .padding(.vertical, SettingsDesign.rowVerticalPadding)
        .contentShape(Rectangle())
    }
}
