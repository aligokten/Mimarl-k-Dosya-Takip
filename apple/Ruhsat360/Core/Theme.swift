import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Web panelinin (webapp/src/index.css, ui.ts) tasarım token'larının SwiftUI
// karşılığı. Renk değerleri oradakiyle birebir aynıdır; bir değer değişirse
// iki yerde birden güncellenmeli.

extension Color {
    /// 0xRRGGBB biçiminde renk.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }

    /// Açık ve koyu görünümde farklı değer alan renk.
    static func adaptive(light: Color, dark: Color) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #elseif canImport(AppKit)
        return Color(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #endif
    }
}

/// Ruhsat360 marka paleti.
enum Brand {
    /// Marka turuncusu #FF6D29 (web: brand-500)
    static let orange = Color(hex: 0xFF6D29)
    static let orangeLight = Color(hex: 0xFF864F) // brand-400
    static let orangeDeep = Color(hex: 0xED5310)  // brand-600
    /// Sıcak kahve #453027
    static let coffee = Color(hex: 0x453027)
    /// Koyu zemin #161316
    static let night = Color(hex: 0x161316)
    /// Nötr gri #BABABA
    static let neutral = Color(hex: 0xBABABA)

    // Anlamsal renkler (web'de sıcak zemine göre yeniden tanımlanmış rampalar)
    static let blue = Color.adaptive(light: Color(hex: 0x395F9C), dark: Color(hex: 0x8DB2E0))
    static let emerald = Color.adaptive(light: Color(hex: 0x158A58), dark: Color(hex: 0x4CC189))
    static let amber = Color.adaptive(light: Color(hex: 0xD97706), dark: Color(hex: 0xFBBF24))
    static let red = Color.adaptive(light: Color(hex: 0xDC2626), dark: Color(hex: 0xF87171))
    static let violet = Color.adaptive(light: Color(hex: 0x6D28D9), dark: Color(hex: 0xC4B5FD))
    static let slate = Color.adaptive(light: Color(hex: 0x6B605A), dark: Color(hex: 0xBABABA))

    /// Birincil metin (açık: #1D1719, koyu: #F3EDE9)
    static let ink = Color.adaptive(light: Color(hex: 0x1D1719), dark: Color(hex: 0xF3EDE9))
    /// İkincil metin (açık modda okunurluk için koyulaştırılmış gri)
    static let muted = Color.adaptive(light: Color(hex: 0x6B605A), dark: Color(hex: 0xBABABA))
    /// İnce çizgi / ayraç
    static let hairline = Color.adaptive(light: Color(hex: 0x453027, opacity: 0.10), dark: Color(hex: 0xFFBA96, opacity: 0.14))
    /// Cam yüzey zemini
    static let glassFill = Color.adaptive(light: Color.white.opacity(0.62), dark: Color(hex: 0x261C1B, opacity: 0.55))
    /// Cam yüzey kenarı
    static let glassStroke = Color.adaptive(light: Color.white.opacity(0.55), dark: Color(hex: 0xFFBA96, opacity: 0.14))
    /// İlerleme çubuğu rayı
    static let track = Color.adaptive(light: Color(hex: 0xE4DAD4), dark: Color(hex: 0x3A2A24))
}

// MARK: - Tipografi

/// Web paneli PP Neue Montreal kullanır. Yazı tipi uygulama paketine
/// eklenmişse (lisansı uygulama gömmeyi kapsıyorsa) o kullanılır; yoksa
/// sistem yazı tipine düşülür. Her iki durumda da Dinamik Yazı Boyutu korunur.
enum BrandFont {
    static let family = "PP Neue Montreal"

    static let isAvailable: Bool = {
        #if canImport(UIKit)
        return !UIFont.fontNames(forFamilyName: family).isEmpty
        #elseif canImport(AppKit)
        return NSFontManager.shared.availableMembers(ofFontFamily: family) != nil
        #endif
    }()

    static func font(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        if isAvailable {
            return .custom(family, size: size(for: style), relativeTo: style).weight(weight)
        }
        return .system(style).weight(weight)
    }

    private static func size(for style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        @unknown default: return 17
        }
    }
}

extension Font {
    static func brand(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        BrandFont.font(style, weight: weight)
    }
}

// MARK: - Yasal metinler

enum LegalLinks {
    static let privacy = URL(string: "https://ruhsat360.com/gizlilik.html")!
    static let kvkk = URL(string: "https://ruhsat360.com/kvkk.html")!
    static let terms = URL(string: "https://ruhsat360.com/kullanim-sartlari.html")!
    static let support = URL(string: "mailto:info@ruhsat360.com")!
}

/// Giriş ekranı altındaki yasal bağlantılar.
struct LegalFooter: View {
    var body: some View {
        HStack(spacing: 14) {
            Link("Gizlilik", destination: LegalLinks.privacy)
            Link("KVKK", destination: LegalLinks.kvkk)
            Link("Kullanım Şartları", destination: LegalLinks.terms)
        }
        .font(.brand(.caption, weight: .medium))
        .foregroundStyle(Brand.muted)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Görünüm tercihi

/// Web paneliyle aynı: kullanıcı seçmediyse koyu modla açılır.
enum AppearancePreference: String, CaseIterable, Identifiable {
    case dark, light, system
    var id: String { rawValue }
    static let storageKey = "ruhsat360.appearance"

    var label: String {
        switch self {
        case .dark: return "Koyu"
        case .light: return "Açık"
        case .system: return "Sistem"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

// MARK: - Zemin

/// Sıcak degrade zemin + sol altta turuncu ışık sızıntısı (web: body arka planı).
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color(hex: 0x161316), Color(hex: 0x1C1618), Color(hex: 0x100E10)]
                        : [Color(hex: 0xFDF7F3), Color(hex: 0xF6ECE5), Color(hex: 0xEEE1D8)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [
                        Brand.orange.opacity(scheme == .dark ? 0.30 : 0.22),
                        Brand.orange.opacity(scheme == .dark ? 0.10 : 0.07),
                        .clear,
                    ],
                    center: UnitPoint(x: 0.07, y: 0.76),
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.75
                )
                RadialGradient(
                    colors: [Brand.coffee.opacity(scheme == .dark ? 0.55 : 0.12), .clear],
                    center: UnitPoint(x: 0.91, y: 0.08),
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.6
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Liste/form zeminini gizleyip marka zeminini arkaya koyar.
    func brandBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(AppBackground())
    }

    /// Liste satırını cam yüzey gibi gösterir.
    func glassRow() -> some View {
        listRowBackground(Brand.glassFill)
            .listRowSeparatorTint(Brand.hairline)
    }

    /// Cam kart (web: .glass rounded-3xl).
    func glassCard(cornerRadius: CGFloat = 24, highlighted: Bool = false, padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .background(Brand.glassFill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(highlighted ? Brand.orange.opacity(0.3) : Brand.glassStroke, lineWidth: 1)
            )
            .shadow(color: highlighted ? Brand.orangeDeep.opacity(0.16) : Color.black.opacity(0.12), radius: 14, y: 8)
    }
}

// MARK: - Düğmeler

/// Birincil eylem: turuncu hap + yumuşak ışıma (web: primaryBtnCls).
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.brand(.subheadline, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(configuration.isPressed ? Brand.orangeLight : Brand.orange, in: Capsule())
            .shadow(color: Brand.orange.opacity(isEnabled ? 0.55 : 0), radius: 10, y: 5)
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Capsule())
    }
}

/// İkincil eylem: cam hap (web: secondaryBtnCls).
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.brand(.subheadline, weight: .medium))
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(Brand.glassFill, in: Capsule())
            .overlay(Capsule().strokeBorder(configuration.isPressed ? Brand.orange.opacity(0.5) : Brand.hairline))
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var brandPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var brandSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

// MARK: - Küçük bileşenler

/// Renkli hap etiket (durum, rol vb.).
struct Pill: View {
    let text: String
    let color: Color
    var systemImage: String?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.brand(.caption, weight: .semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.28)))
    }
}

/// Nötr cam çip (web: chipCls).
struct Chip: View {
    let text: String
    var systemImage: String?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.brand(.caption, weight: .medium))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(Brand.muted)
        .background(Brand.glassFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Brand.hairline))
    }
}

/// İnce, yuvarlak ilerleme çubuğu (web: h-1.5 rounded-full).
struct BrandProgressBar: View {
    /// 0...100
    let percent: Int
    var color: Color = Brand.orange

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.track)
                Capsule()
                    .fill(color)
                    .frame(width: percent > 0 ? max(proxy.size.width * CGFloat(percent) / 100, 6) : 0)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("İlerleme")
        .accessibilityValue("Yüzde \(percent)")
    }
}

/// Resmî Ruhsat360 logosu (simge + yazı). Açık temada koyu, koyu temada
/// açık yazılı sürüm otomatik seçilir (Assets: BrandLogo).
struct BrandLogo: View {
    var height: CGFloat = 40

    var body: some View {
        Image("BrandLogo")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(height: height)
            .accessibilityLabel("Ruhsat360")
    }
}

/// Giriş ve karşılama ekranlarının başlığı: logo ve kısa tanım.
struct BrandHeader: View {
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            BrandLogo(height: compact ? 30 : 44)
            Text("mimarlık ofisi dosya takip")
                .font(.brand(.caption, weight: .medium))
                .foregroundStyle(Brand.muted)
                .padding(.leading, 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Ruhsat360, mimarlık ofisi dosya takip")
    }
}

/// Hesap ekranının altındaki Hakkında bölümü: logo, sürüm, telif.
struct AboutFooter: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "Sürüm \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 6) {
            BrandLogo(height: 28)
                .opacity(0.9)
            Text(version)
                .font(.caption)
                .foregroundStyle(Brand.muted)
                .textSelection(.enabled)
            Text("© 2026 Ruhsat360 · ruhsat360.com")
                .font(.caption2)
                .foregroundStyle(Brand.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Cam yüzeyli metin alanı (web: inputCls).
struct BrandFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(.brand(.body))
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Brand.glassFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Brand.hairline))
    }
}

extension TextFieldStyle where Self == BrandFieldStyle {
    static var brand: BrandFieldStyle { BrandFieldStyle() }
}
