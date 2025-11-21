import SwiftUI

// MARK: - Brand Colors
public extension Color {
    static let moleculicBlue = Color(hex: "3b82f6")
    static let moleculicBlueLight = Color(hex: "60a5fa")
    static let moleculicPurple = Color(hex: "8b5cf6")
    static let moleculicPurpleLight = Color(hex: "a78bfa")
    static let moleculicTeal = Color(hex: "06b6d4")
    static let moleculicTealLight = Color(hex: "2dd4bf")
    
    // Backgrounds
    static let moleculicDarkBg = Color(hex: "131316") // Darker, closer to black/matte
    static let moleculicPanelBg = Color(hex: "1c1c21") // Subtle surface
    static let moleculicSurfaceHighlight = Color(hex: "2a2a30") // Lighter surface for borders/hovers
    static let moleculicSidebarBg = Color(hex: "18181b") // Slightly lighter than DarkBg, for sidebar
    
    // Subtle Brand Colors (Neutralised)
    static let moleculicBlueSubtle = Color(hex: "3b82f6").opacity(0.15)
    static let moleculicPurpleSubtle = Color(hex: "8b5cf6").opacity(0.15)
    static let moleculicTealSubtle = Color(hex: "06b6d4").opacity(0.15)
}

// MARK: - Brand Gradients
public extension LinearGradient {
    // Very subtle gradients for borders/glows
    static let moleculicSubtleBorder = LinearGradient(
        colors: [
            Color.moleculicBlue.opacity(0.3),
            Color.moleculicPurple.opacity(0.3)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    
    static let moleculicInputGradient = LinearGradient(
        colors: [
            Color.moleculicPanelBg,
            Color.moleculicPanelBg.opacity(0.8)
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Typography
public struct DesignSystem {
    public static let cornerRadius: CGFloat = 12
    public static let padding: CGFloat = 16
    
    public static func registerFonts() {
        guard let url = Bundle.module.url(forResource: "Outfit-VariableFont_wght", withExtension: "ttf") else {
            print("Failed to find font file")
            return
        }
        var error: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            print("Failed to register font: \(error?.takeUnretainedValue() as Any)")
        }
    }
}

public extension Font {
    static func outfit(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        // Map weights to the specific PostScript names found in the variable font
        let fontName: String
        switch weight {
        case .regular: fontName = "Outfit-Thin_Regular"
        case .bold: fontName = "Outfit-Thin_Bold"
        case .semibold: fontName = "Outfit-Thin_SemiBold"
        case .medium: fontName = "Outfit-Thin_Medium"
        case .light: fontName = "Outfit-Thin_Light"
        case .thin: fontName = "Outfit-Thin"
        case .ultraLight: fontName = "Outfit-Thin_ExtraLight"
        case .heavy, .black: fontName = "Outfit-Thin_Black"
        default: fontName = "Outfit-Thin_Regular"
        }
        
        return Font.custom(fontName, size: size)
    }
    
    // Semantic Typography
    static let moleculicDisplay = outfit(size: 32, weight: .bold)
    static let moleculicTitle = outfit(size: 24, weight: .semibold)
    static let moleculicBody = outfit(size: 16, weight: .regular)
    static let moleculicCaption = outfit(size: 12, weight: .medium)
    static let moleculicCode = Font.system(size: 14, weight: .regular, design: .monospaced)
}

import MarkdownUI

public extension Theme {
    @MainActor static let moleculic = Theme()
        .heading1 { configuration in
            VStack(alignment: .leading, spacing: 0) {
                configuration.label
                    .font(.outfit(size: 28, weight: .bold))
                    .foregroundStyle(Color.moleculicBlueLight)
                    .padding(.bottom, 8)
                Divider().overlay(Color.moleculicBlue)
            }
            .padding(.bottom, 16)
        }
        .heading2 { configuration in
            configuration.label
                .font(.outfit(size: 24, weight: .semibold))
                .foregroundStyle(Color.moleculicPurpleLight)
                .padding(.bottom, 8)
                .padding(.top, 16)
        }
        .heading3 { configuration in
            configuration.label
                .font(.outfit(size: 20, weight: .semibold))
                .foregroundStyle(Color.moleculicTealLight)
                .padding(.bottom, 8)
                .padding(.top, 16)
        }
        .link {
            ForegroundColor(.moleculicBlueLight)
        }
        .list { configuration in
            configuration.label
                .padding(.leading, 8)
        }
        .codeBlock { configuration in
            CodeBlockView(configuration: configuration)
        }
}
