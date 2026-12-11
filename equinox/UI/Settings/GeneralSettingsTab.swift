import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsTab: View {
    var searchText: String = ""
    @Bindable var appState: AppState
    @Bindable var prefs: PreferencesStore
    var loginStatus: () -> SMAppService.Status = { LaunchAtLogin.status }
    var setLoginEnabled: (Bool) throws -> SMAppService.Status = LaunchAtLogin.setEnabled
    @State private var launchAtLoginStatus = SMAppService.Status.notRegistered
    private enum LoginAction { case toggle, reset }
    @State private var launchAtLoginError: (action: LoginAction, cause: any Error)?
    @State private var showResetConfirmation = false
    @State private var isResetting = false

    var body: some View {
        let showsStartup = SettingsSearchFilter.matches(
            searchText: searchText, keywords: "Startup", "Launch at login", "Open Equinox when you sign in"
        )
        let showsPanel = SettingsSearchFilter.matches(
            searchText: searchText, keywords: "Panel", "Pin panel by default", "Keep the calendar panel open as a floating window"
        )
        // A reset can switch the interface language while its search is still active.
        let showsReset = SettingsSearchFilter.matches(
            searchText: searchText, bundle: .equinoxStrings(for: .russian),
            keywords: "Advanced", "Reset", "Reset All Settings to Defaults", "Default Settings",
            "Your calendars and events will stay intact."
        )
        let showsPreferences = showsLanguage || showsStartup || showsPanel
        SettingsDetailScaffold(tab: .general, showsNoResults: !showsPreferences && !showsReset) {
            if showsPreferences {
                SettingsSection {
                    if showsLanguage {
                        let label = String(localized: "Language", bundle: .equinox, comment: "App language picker")
                        SettingsRow(title: label) {
                            Picker("", selection: $prefs.language) {
                                ForEach(AppLanguage.allCases, id: \.self) { language in
                                    Text(language.title).tag(language)
                                }
                            }
                            .labelsHidden()
                            .frame(width: EquinoxDesign.ControlWidth.settingsPicker, alignment: .trailing)
                        }
                    }
                    if showsStartup {
                        if showsLanguage { SettingsDivider() }
                        SettingsLabeledToggle(
                            title: String(localized: "Open Equinox when you sign in", bundle: .equinox, comment: "Launch at login toggle"),
                            isOn: Binding(
                                get: { LaunchAtLogin.isRegistered(launchAtLoginStatus) },
                                set: { updateLaunchAtLogin($0) }
                            )
                        )
                        loginFeedback(for: .toggle)?.padding(.bottom, SettingsDesign.rowVerticalPadding)
                    }
                    if showsPanel {
                        if showsLanguage || showsStartup { SettingsDivider() }
                        SettingsLabeledToggle(
                            title: String(localized: "Pin panel by default", bundle: .equinox, comment: ""),
                            subtitle: String(localized: "Keep the calendar panel open as a floating window", bundle: .equinox, comment: ""),
                            isOn: Binding(
                                get: { appState.isPinned },
                                set: { appState.setPinned($0) }
                            )
                        )
                    }
                }
            }

            if showsReset {
                SettingsSection {
                    SettingsRow(
                        title: String(localized: "Default Settings", bundle: .equinox, comment: "Restore app preferences"),
                        subtitle: String(localized: "Your calendars and events will stay intact.", bundle: .equinox, comment: "Scope of resetting preferences"),
                        controlLabel: String(localized: "Reset All Settings to Defaults", bundle: .equinox, comment: "Reset button accessibility label")
                    ) {
                        Button(String(localized: "Reset…", bundle: .equinox, comment: "Open the reset confirmation"), role: .destructive) {
                            showResetConfirmation = true
                        }
                        .fixedSize()
                    }
                    loginFeedback(for: .reset)?.padding(.bottom, SettingsDesign.rowVerticalPadding)
                }
            }
        }
        .sheet(isPresented: $showResetConfirmation) {
            ModalConfirmDialog(
                title: String(localized: "Reset all settings?", bundle: .equinox, comment: ""),
                confirmTitle: String(localized: "Reset", bundle: .equinox, comment: ""),
                isConfirming: isResetting,
                onConfirm: {
                    guard !isResetting else { return }
                    isResetting = true
                    Task {
                        do {
                            try await appState.resetPreferencesToDefaults()
                            launchAtLoginError = nil
                        } catch {
                            launchAtLoginError = (.reset, error)
                        }
                        launchAtLoginStatus = loginStatus()
                        showResetConfirmation = false
                        isResetting = false
                    }
                },
                onCancel: {
                    showResetConfirmation = false
                }
            ) {
                Text(String(localized: "Your shortcuts and calendar selection will reset. Your calendars and events will stay intact.",
                            bundle: .equinox, comment: "What changes when resetting Equinox preferences"))
                    .font(.body)
                    .foregroundStyle(EquinoxDesign.ColorToken.textSecondary)
            }
            .equinoxSheetPresentation(style: BackgroundStyle(rawValue: prefs.backgroundStyle) ?? .glass)
        }
        .onAppear { launchAtLoginStatus = loginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let current = loginStatus()
            if current != launchAtLoginStatus { launchAtLoginError = nil }
            launchAtLoginStatus = current
        }
    }

    private func loginFeedback(for action: LoginAction) -> SettingsFooter? {
        if let failure = launchAtLoginError, failure.action == action {
            let message = String(format: String(localized: "Could not update Launch at Login: %@", bundle: .equinox,
                                                comment: "Launch at login error"), failure.cause.localizedDescription)
            return SettingsFooter(text: message, style: .error)
        }
        guard action == .toggle, launchAtLoginStatus == .requiresApproval else { return nil }
        return SettingsFooter(text: String(localized: "Allow Equinox in System Settings → General → Login Items.",
                                           bundle: .equinox, comment: "Launch at login approval guidance"))
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            launchAtLoginStatus = try setLoginEnabled(enabled)
        } catch {
            launchAtLoginStatus = loginStatus()
            launchAtLoginError = (.toggle, error)
        }
    }

    private var showsLanguage: Bool {
        // Keep the picker visible after switching, including when the search is in the previous language.
        SettingsSearchFilter.matches(
            searchText: searchText, bundle: .equinoxStrings(for: .russian),
            keywords: "Interface", "Language", "System Default", "English", "Russian"
        )
    }
}

private extension AppLanguage {
    var title: String {
        if self == .system {
            return String(localized: "System Default", bundle: .equinox, comment: "Follow the macOS language")
        }
        // Keep both languages recognizable regardless of the current selection.
        let locale = Locale(identifier: rawValue)
        return locale.localizedString(forLanguageCode: rawValue)?.capitalized(with: locale) ?? rawValue
    }
}
