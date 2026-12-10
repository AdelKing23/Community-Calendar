import SwiftUI
import UIKit

enum PCCTheme {
    static let pohutukawaRed = Color(red: 0.78, green: 0.10, blue: 0.07)
    static let pohutukawaOrange = Color(red: 0.94, green: 0.36, blue: 0.10)
    static let leafGreen = Color(red: 0.12, green: 0.30, blue: 0.20)
    static let deepGreen = Color(red: 0.04, green: 0.12, blue: 0.10)
    static let cream = Color(red: 0.98, green: 0.95, blue: 0.88)
    static let sand = Color(red: 0.86, green: 0.76, blue: 0.60)
    static let ink = Color(red: 0.10, green: 0.13, blue: 0.12)

    /// Width kept free on the right of a pushed page's own heading text for the floating bell (48 pt button + 44 pt inset + gap).
    static let bellClearance: CGFloat = 104

    static let cardRadius: CGFloat = 24
    static let smallRadius: CGFloat = 14

    /// t226: the ONE colour for all secondary, body, label, meta and section-header text,
    /// on cards and on the wallpaper. #3A403E: 9.5:1 on cream #FAF2E0, 10.6:1 on white,
    /// 8.7:1 on the darker cream #F2E8D1 (WCAG AA and AAA). Headings stay `ink`; buttons keep brand fills.
    /// The app's surfaces are light in both appearances (UIUserInterfaceStyle = Light), so no dark variant is needed.
    static let text = Color(red: 58 / 255, green: 64 / 255, blue: 62 / 255)

    static let screenTitle = ink
    static let screenSubtitle = text
    static let screenSectionTitle = ink
    static let screenSectionFooter = text
    static let cardTitle = ink
    static let cardBody = text
    static let cardMeta = text
    /// Soft cream halo behind text that sits straight on the wallpaper, so it stays readable on photo wallpapers.
    static let wallpaperTextHalo = cream.opacity(0.9)

    /// t258/t259: location pills, same as web. Solid opaque fills with white text, readable on any wallpaper.
    /// Child / nearer areas: #C2410C (white text 5.18:1). Parent / wider areas: dark grey #3A403E (white text 10.59:1).
    static let locationChildPill = Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255)
    static let locationParentPill = text
}

enum PCCWallpaperStyle: String, CaseIterable, Identifiable {
    case ornament
    case beachPohutukawa
    case bushWalk
    case clearBlueSea
    case clifftopCoast
    case coastalSunrise
    case estuarySunset
    case jettyHarbour
    case sandyBeach
    case sunsetRocks

    var id: String { rawValue }

    static let storageKey = "communityCalendar.wallpaperStyle"

    static func style(for rawValue: String) -> PCCWallpaperStyle {
        PCCWallpaperStyle(rawValue: rawValue) ?? .ornament
    }

    var title: String {
        switch self {
        case .ornament: return "Original"
        case .beachPohutukawa: return "Pohutukawa Beach"
        case .bushWalk: return "Bush Walk"
        case .clearBlueSea: return "Clear Blue Sea"
        case .clifftopCoast: return "Clifftop Coast"
        case .coastalSunrise: return "Coastal Sunrise"
        case .estuarySunset: return "Estuary Sunset"
        case .jettyHarbour: return "Jetty Harbour"
        case .sandyBeach: return "Sandy Beach"
        case .sunsetRocks: return "Sunset Rocks"
        }
    }

    var assetName: String? {
        switch self {
        case .ornament: return nil
        case .beachPohutukawa: return "PCCWallpaperBeachPohutukawa"
        case .bushWalk: return "PCCWallpaperBushWalk"
        case .clearBlueSea: return "PCCWallpaperClearBlueSea"
        case .clifftopCoast: return "PCCWallpaperClifftopCoast"
        case .coastalSunrise: return "PCCWallpaperCoastalSunrise"
        case .estuarySunset: return "PCCWallpaperEstuarySunset"
        case .jettyHarbour: return "PCCWallpaperJettyHarbour"
        case .sandyBeach: return "PCCWallpaperSandyBeach"
        case .sunsetRocks: return "PCCWallpaperSunsetRocks"
        }
    }
}

enum PCCCardTintStyle: String, CaseIterable, Identifiable {
    case clean
    case warm
    case sage
    case sky
    case blush

    var id: String { rawValue }

    static let storageKey = "communityCalendar.cardTintStyle"

    static func style(for rawValue: String) -> PCCCardTintStyle {
        PCCCardTintStyle(rawValue: rawValue) ?? .clean
    }

    var title: String {
        switch self {
        case .clean: return "Clean white"
        case .warm: return "Warm cream"
        case .sage: return "Soft sage"
        case .sky: return "Coastal blue"
        case .blush: return "Pohutukawa blush"
        }
    }

    var fill: Color {
        switch self {
        case .clean:
            return .white.opacity(0.94)
        case .warm:
            return PCCTheme.cream.opacity(0.94)
        case .sage:
            return Color(red: 0.88, green: 0.93, blue: 0.86).opacity(0.94)
        case .sky:
            return Color(red: 0.86, green: 0.94, blue: 0.97).opacity(0.94)
        case .blush:
            return Color(red: 1.00, green: 0.90, blue: 0.86).opacity(0.94)
        }
    }

    var previewColor: Color {
        switch self {
        case .clean: return .white
        case .warm: return PCCTheme.cream
        case .sage: return Color(red: 0.78, green: 0.88, blue: 0.75)
        case .sky: return Color(red: 0.74, green: 0.88, blue: 0.94)
        case .blush: return Color(red: 0.98, green: 0.74, blue: 0.66)
        }
    }
}

struct PCCScreenBackground: View {
    @AppStorage(PCCWallpaperStyle.storageKey) private var selectedWallpaper = PCCWallpaperStyle.ornament.rawValue

    var body: some View {
        let style = PCCWallpaperStyle.style(for: selectedWallpaper)

        ZStack {
            if let assetName = style.assetName {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()

                LinearGradient(
                    colors: [
                        .white.opacity(0.22),
                        PCCTheme.cream.opacity(0.14),
                        PCCTheme.deepGreen.opacity(0.12)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

            } else {
                PCCTheme.cream.ignoresSafeArea()

                LinearGradient(
                    colors: [
                        .white.opacity(0.95),
                        PCCTheme.cream.opacity(0.95),
                        Color(red: 0.95, green: 0.91, blue: 0.82)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                PCCWallpaperOrnament()
                    .opacity(0.92)
                    .ignoresSafeArea()
            }
        }
    }
}

struct PCCWallpaperOrnament: View {
    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = max(geo.size.height, 1)

            ZStack {
                FlowerCluster(scale: 1.05)
                    .position(x: 26, y: 64)

                FlowerCluster(scale: 0.82)
                    .rotationEffect(.degrees(12))
                    .position(x: max(width - 22, 0), y: 88)

                FlowerCluster(scale: 0.92)
                    .rotationEffect(.degrees(180))
                    .position(x: 34, y: max(height - 34, 0))

                FlowerCluster(scale: 1.15)
                    .rotationEffect(.degrees(190))
                    .position(x: max(width - 36, 0), y: max(height - 54, 0))

                CoastalMist()
                    .frame(height: 160)
                    .position(x: width / 2, y: max(height - 116, 0))
            }
        }
        .allowsHitTesting(false)
    }
}

struct CoastalMist: View {
    var body: some View {
        ZStack {
            Capsule()
                .fill(Color.blue.opacity(0.05))
                .blur(radius: 18)
                .offset(y: 36)

            Path { path in
                path.move(to: CGPoint(x: 0, y: 120))
                path.addCurve(
                    to: CGPoint(x: 420, y: 96),
                    control1: CGPoint(x: 120, y: 64),
                    control2: CGPoint(x: 260, y: 132)
                )
                path.addLine(to: CGPoint(x: 420, y: 180))
                path.addLine(to: CGPoint(x: 0, y: 180))
                path.closeSubpath()
            }
            .fill(PCCTheme.leafGreen.opacity(0.07))
            .blur(radius: 2)
        }
    }
}

struct FlowerCluster: View {
    let scale: CGFloat

    var body: some View {
        ZStack {
            ForEach(0..<9, id: \.self) { index in
                LeafShape()
                    .fill(PCCTheme.leafGreen.opacity(0.78))
                    .frame(width: 16 * scale, height: 44 * scale)
                    .rotationEffect(.degrees(Double(index) * 26 - 95))
                    .offset(x: CGFloat(index % 3 - 1) * 18 * scale, y: CGFloat(index) * 2 * scale)
            }

            ForEach(0..<3, id: \.self) { index in
                PohutukawaBloom()
                    .frame(width: 72 * scale, height: 72 * scale)
                    .offset(x: CGFloat(index - 1) * 34 * scale, y: CGFloat(index % 2) * 18 * scale)
            }
        }
    }
}

struct PohutukawaBloom: View {
    var body: some View {
        ZStack {
            ForEach(0..<28, id: \.self) { index in
                Capsule()
                    .fill(PCCTheme.pohutukawaRed.opacity(0.82))
                    .frame(width: 2.2, height: 34)
                    .offset(y: -16)
                    .rotationEffect(.degrees(Double(index) * 360.0 / 28.0))
            }

            Circle()
                .fill(PCCTheme.pohutukawaOrange)
                .frame(width: 10, height: 10)
        }
    }
}

struct LeafShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.midX, y: rect.maxY),
            control1: CGPoint(x: rect.maxX, y: rect.height * 0.25),
            control2: CGPoint(x: rect.maxX, y: rect.height * 0.78)
        )
        path.addCurve(
            to: CGPoint(x: rect.midX, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.height * 0.78),
            control2: CGPoint(x: rect.minX, y: rect.height * 0.25)
        )
        return path
    }
}

extension View {
    func pccCardStyle() -> some View {
        modifier(PCCCardSurfaceModifier())
    }

    func pccScreenTitleStyle() -> some View {
        font(.title2.weight(.black))
            .pccOnWallpaper(.title)
    }

    func pccScreenSubtitleStyle() -> some View {
        font(.subheadline.weight(.bold))
            .pccOnWallpaper(.body)
    }

    func pccScreenBodyStyle() -> some View {
        font(.body.weight(.medium))
            .lineSpacing(3)
            .pccOnWallpaper(.body)
    }

    func pccSettingsSectionTitleStyle() -> some View {
        font(.subheadline.weight(.black))
            .textCase(.uppercase)
            .pccOnWallpaper(.title)
    }

    func pccSettingsFooterStyle() -> some View {
        font(.footnote.weight(.medium))
            .pccOnWallpaper(.body)
    }

    /// Build 24 (10 Dec): the ONE style for any text drawn straight on the wallpaper (not inside a card).
    /// On the photo wallpapers it is white with a soft dark shadow so it stays readable over bright or busy areas.
    /// On the light "Original" illustrated wallpaper white would disappear, so it keeps the dark ink colours there.
    /// Pass `style` only where a screen previews a wallpaper other than the saved one (the wallpaper picker).
    /// Text inside cards keeps `pccCardTitleStyle` / `pccCardBodyStyle` / `pccCardMetaStyle`.
    func pccOnWallpaper(_ role: PCCOnWallpaperRole = .body, style: PCCWallpaperStyle? = nil) -> some View {
        modifier(PCCOnWallpaperTextModifier(role: role, styleOverride: style))
    }

    /// Build 24 (10 Dec, Isaac 3:28pm): NO bar, strip or blur behind the navigation title. The title sits straight on the
    /// chosen wallpaper: white on the photo wallpapers, dark ink on the light "Original" wallpaper.
    func pccClearNavigationBar() -> some View {
        toolbarBackground(.hidden, for: .navigationBar)
    }

    /// Build 24 (10 Dec): keeps a pushed page's own title and intro clear of the floating notification bell
    /// (top right, about 100 pt in from the edge). Cards below can still run full width.
    func pccBellClearance() -> some View {
        padding(.trailing, PCCTheme.bellClearance)
    }

    func pccCardTitleStyle() -> some View {
        font(.headline.weight(.black))
            .foregroundStyle(PCCTheme.cardTitle)
    }

    func pccCardBodyStyle() -> some View {
        font(.body.weight(.medium))
            .foregroundStyle(PCCTheme.cardBody)
            .lineSpacing(3)
    }

    func pccCardMetaStyle() -> some View {
        font(.caption.weight(.bold))
            .foregroundStyle(PCCTheme.cardMeta)
    }
}

/// Build 24 (10 Dec, Isaac 3:28pm): every navigation bar is transparent, so sheets and pushed pages show the user's own
/// wallpaper behind the title, back button and Done, exactly as the app looked before the cream bar.
/// The title is white on photo wallpapers and dark ink on "Original". Re-applied whenever the wallpaper changes.
enum PCCNavigationBarAppearance {
    static func install(wallpaper: PCCWallpaperStyle) {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.backgroundEffect = nil
        appearance.shadowColor = .clear
        let title: UIColor = wallpaper.isPhoto ? .white : UIColor(red: 0.10, green: 0.13, blue: 0.12, alpha: 1)
        var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: title]
        if wallpaper.isPhoto {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.45)
            shadow.shadowOffset = CGSize(width: 0, height: 1)
            shadow.shadowBlurRadius = 3
            attributes[.shadow] = shadow
        }
        appearance.titleTextAttributes = attributes
        appearance.largeTitleTextAttributes = attributes
        let navigationBar = UINavigationBar.appearance()
        navigationBar.standardAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactScrollEdgeAppearance = appearance
    }
}

/// Applies the transparent navigation bar and updates it when the wallpaper changes (also refreshes bars already on screen).
struct PCCNavigationBarInstaller: ViewModifier {
    @AppStorage(PCCWallpaperStyle.storageKey) private var selectedWallpaper = PCCWallpaperStyle.ornament.rawValue

    func body(content: Content) -> some View {
        content
            // Sheets get their own colour scheme for the bar, so set it here too: dark scheme = light (white) bar text.
            .toolbarColorScheme(PCCWallpaperStyle.style(for: selectedWallpaper).isPhoto ? .dark : .light, for: .navigationBar)
            .onAppear { apply() }
            .pccOnChange(of: selectedWallpaper) { _, _ in apply() }
    }

    private func apply() {
        let style = PCCWallpaperStyle.style(for: selectedWallpaper)
        PCCNavigationBarAppearance.install(wallpaper: style)
        let title: UIColor = style.isPhoto ? .white : UIColor(red: 0.10, green: 0.13, blue: 0.12, alpha: 1)
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows { refresh(window, title: title) }
        }
    }

    private func refresh(_ view: UIView, title: UIColor) {
        if let bar = view as? UINavigationBar {
            let appearance = UINavigationBar.appearance().standardAppearance
            bar.standardAppearance = appearance
            bar.compactAppearance = appearance
            bar.scrollEdgeAppearance = appearance
            bar.compactScrollEdgeAppearance = appearance
            bar.titleTextAttributes = [.foregroundColor: title]
        }
        view.subviews.forEach { refresh($0, title: title) }
    }
}

enum PCCOnWallpaperRole {
    case title
    case body
}

extension PCCWallpaperStyle {
    /// True for the photo wallpapers. "Original" (the cream illustrated one) is light, so white text can't be used on it.
    var isPhoto: Bool { assetName != nil }
}

struct PCCOnWallpaperTextModifier: ViewModifier {
    let role: PCCOnWallpaperRole
    let styleOverride: PCCWallpaperStyle?
    @AppStorage(PCCWallpaperStyle.storageKey) private var selectedWallpaper = PCCWallpaperStyle.ornament.rawValue

    func body(content: Content) -> some View {
        let style = styleOverride ?? PCCWallpaperStyle.style(for: selectedWallpaper)
        if style.isPhoto {
            content
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 1)
                .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 2)
        } else {
            content
                .foregroundStyle(role == .title ? PCCTheme.screenSectionTitle : PCCTheme.screenSubtitle)
                .shadow(color: PCCTheme.wallpaperTextHalo, radius: 3)
        }
    }
}

private struct PCCCardSurfaceModifier: ViewModifier {
    @AppStorage(PCCCardTintStyle.storageKey) private var selectedCardTint = PCCCardTintStyle.clean.rawValue

    func body(content: Content) -> some View {
        let style = PCCCardTintStyle.style(for: selectedCardTint)

        content
            .background(style.fill, in: RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous)
                    .stroke(.white.opacity(0.92), lineWidth: 1)
            )
            .shadow(color: PCCTheme.deepGreen.opacity(0.08), radius: 18, x: 0, y: 10)
    }
}

// Home calendar topic palette. One colour per EventCategory, shared with web
// (web/app/HomeCalendar.tsx TOPIC_COLOURS). Keep the hex values identical on both.
enum PCCTopicPalette {
    static func hex(for category: EventCategory) -> UInt32 {
        switch category {
        case .liveMusic: return 0x7E57C2
        case .foodDrink: return 0xE8A317
        case .markets: return 0xD1495B
        case .kidsFamily: return 0xF28C28
        case .sport: return 0x2E86DE
        case .community: return 0x2F855A
        case .fundraisers: return 0xE05297
        case .classesWorkshops: return 0x1A9E9E
        case .seniors: return 0x8D6E63
        case .churchMaraeCultural: return 0x5C6BC0
        case .nightlife: return 0x2C3E70
        case .publicNotices: return 0x6B7280
        }
    }

    static func color(for category: EventCategory) -> Color {
        let value = hex(for: category)
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Build 24 (10 Dec, Isaac 3:28pm): no bar behind the title, so stop the page's scrolling content at the bottom of the
/// navigation bar instead. Content scrolls up to the title and disappears there (clipped), it never shows through or
/// behind the title. The wallpaper behind is untouched. Apply to the ScrollView / List of a page that has a navigation bar.
struct PCCClipBelowNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        content
            .mask(alignment: .bottom) {
                GeometryReader { geo in
                    Rectangle()
                        .padding(.top, geo.safeAreaInsets.top)
                }
            }
    }
}

extension View {
    func pccClipBelowNavigationBar() -> some View {
        modifier(PCCClipBelowNavigationBar())
    }
}
