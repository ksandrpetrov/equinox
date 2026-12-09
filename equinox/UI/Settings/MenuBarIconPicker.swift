import SwiftUI

struct MenuBarIconPicker: View {
    @Bindable var prefs: PreferencesStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var selection: Int { prefs.menuBarIconType }

    private let styleNames = [
        String(localized: "Minimal", bundle: .equinox, comment: "Menu bar icon style"),
        String(localized: "Classic", bundle: .equinox, comment: "Menu bar icon style"),
        String(localized: "Compact", bundle: .equinox, comment: "Menu bar icon style"),
    ]

    private let columns = [
        GridItem(.flexible(), spacing: EquinoxDesign.spacingMD),
        GridItem(.flexible(), spacing: EquinoxDesign.spacingMD),
        GridItem(.flexible(), spacing: EquinoxDesign.spacingMD),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: EquinoxDesign.spacingMD) {
            ForEach(MenuBarIconStyle.allCases, id: \.rawValue) { style in
                iconButton(for: style)
            }
        }
    }

    @ViewBuilder
    private func iconButton(for style: MenuBarIconStyle) -> some View {
        let index = style.rawValue
        Button {
            prefs.menuBarIconType = index
        } label: {
            VStack(spacing: EquinoxDesign.spacingXS) {
                styleThumbnail(for: style)
                Text(styleNames[index])
                    .font(.subheadline)
                    .foregroundStyle(selection == index ? EquinoxDesign.ColorToken.actionText : EquinoxDesign.ColorToken.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, EquinoxDesign.spacingSM)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if selection == index {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(EquinoxDesign.ColorToken.actionText)
                        .padding(EquinoxDesign.spacingSM)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(PanelButtonStyle(isSelected: selection == index))
        .background(EquinoxDesign.ColorToken.pickerUnselected, in: RoundedRectangle(cornerRadius: EquinoxDesign.radiusSM))
        .accessibilityLabel(styleNames[index])
        .accessibilityAddTraits(selection == index ? .isSelected : [])
    }

    @ViewBuilder
    private func styleThumbnail(for style: MenuBarIconStyle) -> some View {
        if let icon = MenuBarIconRenderer.previewImage(
            text: String(AppearancePreview.sampleDay.day),
            iconStyle: style,
            colorScheme: colorScheme,
            scale: displayScale
        ) {
            Image(nsImage: icon)
                .frame(height: EquinoxDesign.ControlWidth.menuBarPickerPreviewHeight)
        } else {
            Color.clear
                .frame(height: EquinoxDesign.ControlWidth.menuBarPickerPreviewHeight)
        }
    }
}
