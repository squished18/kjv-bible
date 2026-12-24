import SwiftUI

/// The app's colours, matching the Android themes (burgundy and gold; sepia; dark).
struct Palette {
    var primary: Color
    var onPrimary: Color
    var primaryContainer: Color
    var onPrimaryContainer: Color
    var secondaryContainer: Color
    var background: Color
    var onBackground: Color
    var surfaceVariant: Color
    var onSurfaceVariant: Color
    var isDark: Bool

    static let light = Palette(
        primary: Color(hex: 0x7A2E22), onPrimary: .white,
        primaryContainer: Color(hex: 0xF5DDD5), onPrimaryContainer: Color(hex: 0x3B0D06),
        secondaryContainer: Color(hex: 0xF6E7C8),
        background: Color(hex: 0xFFFBF7), onBackground: Color(hex: 0x201A17),
        surfaceVariant: Color(hex: 0xF3EAE4), onSurfaceVariant: Color(hex: 0x53433F),
        isDark: false)

    static let sepia = Palette(
        primary: Color(hex: 0x6B3A1F), onPrimary: .white,
        primaryContainer: Color(hex: 0xE9D3B4), onPrimaryContainer: Color(hex: 0x2E1605),
        secondaryContainer: Color(hex: 0xEBD9B2),
        background: Color(hex: 0xF4ECD8), onBackground: Color(hex: 0x3B2F22),
        surfaceVariant: Color(hex: 0xE8DCC2), onSurfaceVariant: Color(hex: 0x5A4A36),
        isDark: false)

    static let dark = Palette(
        primary: Color(hex: 0xE8B4A6), onPrimary: Color(hex: 0x4A160C),
        primaryContainer: Color(hex: 0x5E241A), onPrimaryContainer: Color(hex: 0xFFDAD2),
        secondaryContainer: Color(hex: 0x4A3A14),
        background: Color(hex: 0x16120F), onBackground: Color(hex: 0xE8E0D8),
        surfaceVariant: Color(hex: 0x2A231E), onSurfaceVariant: Color(hex: 0xD8C2BC),
        isDark: true)

    static func forMode(_ mode: ThemeMode, system: ColorScheme) -> Palette {
        switch mode {
        case .light: .light
        case .sepia: .sepia
        case .dark: .dark
        case .system: system == .dark ? .dark : .light
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.light
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Serif face for scripture text (New York on iOS).
func scriptureFont(_ size: Double, weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .serif)
}
