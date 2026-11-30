import CoreGraphics

/// Converts calendar colors to the sRGB components used by the grid and agenda.
struct CalendarColorComponents {
    private static let genericGraySpace = CGColor(gray: 0.5, alpha: 1).colorSpace

    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat

    init?(_ color: CGColor) {
        let space = color.colorSpace
        let name = space?.name
        // Preserve the historical appearance of generic/device grays. A profiled
        // gray (for example linear gray) needs its transfer function applied.
        if space?.model == .monochrome,
           space == Self.genericGraySpace || space == CGColorSpaceCreateDeviceGray(),
           let values = color.components, values.count == 2 {
            let white = Self.clamped(values[0])
            red = white
            green = white
            blue = white
            alpha = Self.clamped(values[1])
            return
        }

        let rgb: CGColor
        if name == CGColorSpace.sRGB || name == CGColorSpace.extendedSRGB {
            rgb = color
        } else {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let converted = color.converted(to: space, intent: .defaultIntent, options: nil) else {
                return nil
            }
            rgb = converted
        }
        guard let values = rgb.components, values.count >= 3 else { return nil }
        red = Self.clamped(values[0])
        green = Self.clamped(values[1])
        blue = Self.clamped(values[2])
        alpha = Self.clamped(rgb.alpha)
    }

    private static func clamped(_ component: CGFloat) -> CGFloat {
        component.isNaN ? 0 : min(max(component, 0), 1)
    }
}
