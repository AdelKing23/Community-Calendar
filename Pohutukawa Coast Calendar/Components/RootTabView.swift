import SwiftUI
import Combine

enum MainTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case whatsOn = "What's On"
    case create = "Create"
    case calendar = "Hosts"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .whatsOn: return "calendar"
        case .create: return "plus.circle.fill"
        case .calendar: return "person.3.fill"
        case .settings: return "gearshape"
        }
    }
}

struct RootTabView: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @EnvironmentObject private var purchaseService: StoreKitPurchaseService
    @EnvironmentObject private var pushNotificationStore: PushNotificationStore
    @EnvironmentObject private var locationPreferenceStore: UserLocationPreferenceStore
    @AppStorage("communityCalendar.belonging.onboardingSeen") private var hasSeenBelongingOnboarding = false
    @AppStorage("communityCalendar.belonging.lastPromptTime") private var lastBelongingPromptTime = 0.0
    @AppStorage("communityCalendar.belonging.promptCount") private var belongingPromptCount = 0
    @AppStorage("communityCalendar.welcome.v1.dismissed") private var localWelcomeDismissed = false
    @AppStorage("communityCalendar.welcome.v1.dismissedAccounts") private var welcomeDismissedAccounts = ""
    @State private var selectedTab: MainTab = .home
    @State private var isKeyboardVisible = false
    @State private var tabBarHeight: CGFloat = PCCBottomTabBar.estimatedHeight
    @State private var showBelongingOnboarding = false
    @State private var showWelcome = false
    @State private var welcomePending = false
    @State private var showAccountAccess = false
    @State private var showMembershipApplication = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// iPhone landscape (compact height): the tab bar becomes a vertical rail on the left edge.
    /// Portrait (and iPad / regular height) is unchanged. No portrait lock.
    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack(alignment: isLandscape ? .leading : .bottom) {
            if isLandscape {
                // Fills the strip left of the page (the page's own background is shifted right by the rail).
                PCCScreenBackground()
            }
            Group {
                switch selectedTab {
                case .home:
                    HomeScreen()
                case .whatsOn:
                    WhatsOnScreen()
                case .create:
                    CreateListingScreen(
                        onNavigateHome: { selectedTab = .home },
                        onNavigateWhatsOn: { selectedTab = .whatsOn },
                        onNavigateSettings: { selectedTab = .settings },
                        onApplyForMembership: { showMembershipApplication = true }
                    )
                case .calendar:
                    HostsScreen()
                case .settings:
                    SettingsScreen {
                        selectedTab = .create
                    }
                }
            }
            .environment(\.pccTabBarHeight, tabBarHeight)
            // Build 24: in landscape, the page sits to the right of the rail and uses the full height.
            .padding(.leading, isLandscape ? PCCSideTabRail.pageInset : 0)
            .transition(.opacity.combined(with: .scale(scale: 0.995)))
            .animation(.easeOut(duration: 0.18), value: selectedTab)

            if isLandscape {
                PCCSideTabRail(selectedTab: $selectedTab)
            } else if !isKeyboardVisible {
                PCCBottomTabBar(selectedTab: $selectedTab)
                    .pccReportsTabBarHeight() // t318: measured so tab content clears the real bar height
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if !isKeyboardVisible {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .overlay(alignment: .topTrailing) {
                        AppNotificationOverlay(selectedTab: $selectedTab)
                            .padding(.top, 78)
                            .padding(.trailing, 44)
                            .modifier(PCCBellScrollHider())
                    }
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.9), value: isKeyboardVisible)
        .pccProvidesTabBarHeight($tabBarHeight)
        .pccTracksKeyboardVisibility($isKeyboardVisible)
        .onReceive(NotificationCenter.default.publisher(for: CreateListingPrefill.openNotification)) { _ in
            // t275: Org Calendar "Create on this day" lands on the normal Create tab.
            selectedTab = .create
        }
        .task {
            purchaseService.startTransactionListener()
            await purchaseService.loadProducts()
        }
        .task(id: userSessionStore.session?.userID) {
            await decideWelcome()
        }
        .task(id: userSessionStore.session?.userID) {
            // Build 24: keep the block list in the account when signed in (device-only if signed out, offline,
            // or the server table isn't there yet).
            if userSessionStore.session != nil {
                await userSessionStore.refreshIfNeeded()
            }
            await BlockedContentStore.shared.syncWithAccount(session: userSessionStore.session)
        }
        .pccOnChange(of: otherRootSheetIsUp) { _, isUp in
            // t224: a sheet can't open while another root sheet is up; show the queued welcome once they close.
            guard !isUp else { return }
            Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                presentPendingWelcome()
            }
        }
        .pccOnChange(of: purchaseService.state) { _, newState in
            guard case .activated = newState else { return }
            showMembershipApplication = false
        }
        .sheet(isPresented: $showWelcome, onDismiss: welcomeDismissed) {
            WelcomeOnceSheet { showWelcome = false }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showBelongingOnboarding) {
            BelongingOnboardingSheet(
                isSignedIn: userSessionStore.isSignedIn,
                locationMessage: locationPreferenceStore.locationMessage,
                isLocating: locationPreferenceStore.isLocating,
                needsSystemPrompt: locationPreferenceStore.needsSystemLocationPrompt,
                isLocationDenied: locationPreferenceStore.isLocationDenied,
                continueToSystemPrompt: {
                    // Build 24 (5.1.1(iv)): the explainer's only button always goes straight to the iOS prompt.
                    markBelongingPromptSeen()
                    locationPreferenceStore.requestCurrentLocation()
                },
                openSettings: {
                    locationPreferenceStore.openLocationSettings()
                },
                chooseArea: {
                    markBelongingPromptSeen()
                    selectedTab = .whatsOn
                    showBelongingOnboarding = false
                },
                createAccount: {
                    markBelongingPromptSeen()
                    showBelongingOnboarding = false
                    showAccountAccess = true
                },
                applyForMembership: {
                    markBelongingPromptSeen()
                    showMembershipApplication = true
                    showBelongingOnboarding = false
                },
                done: {
                    markBelongingPromptSeen()
                    showBelongingOnboarding = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
            // Build 24: the explainer can't be swiped away before the iOS prompt; after it, Done closes the sheet.
            .interactiveDismissDisabled(locationPreferenceStore.needsSystemLocationPrompt || locationPreferenceStore.isLocating)
        }
        .sheet(isPresented: $showAccountAccess) {
            AccountAccessSheet()
                .environmentObject(userSessionStore)
        }
        .sheet(isPresented: $showMembershipApplication) {
            BusinessPlansScreen()
                .environmentObject(userSessionStore)
                .environmentObject(pushNotificationStore)
                .environmentObject(purchaseService)
        }
    }

    private func showBelongingOnboardingIfNeeded() {
        guard !showBelongingOnboarding else { return }

        let now = Date().timeIntervalSince1970
        let secondsSinceLastPrompt = now - lastBelongingPromptTime
        // Build 24: shown once only (Isaac, 3 Dec 2026). No repeat for signed-out people.
        _ = secondsSinceLastPrompt
        if !hasSeenBelongingOnboarding {
            showBelongingOnboarding = true
            belongingPromptCount += 1
            lastBelongingPromptTime = now
        }
    }

    private var otherRootSheetIsUp: Bool {
        showBelongingOnboarding || showAccountAccess || showMembershipApplication
    }

    /// t221/t224: welcome once per account (server row when signed in), or once per device when signed out.
    /// The server check uses a fresh token (a restored session can be expired at launch) and fails open.
    private func decideWelcome() async {
        guard !showWelcome, !welcomePending else { return }
        if userSessionStore.session != nil {
            await userSessionStore.refreshIfNeeded()
        }
        guard !Task.isCancelled else { return }

        let show: Bool
        if let session = userSessionStore.session {
            let dismissedHere = WelcomeGate.accounts(from: welcomeDismissedAccounts).contains(session.userID.uuidString.lowercased())
            let server: WelcomeGate.ServerCheck
            do {
                server = try await WelcomeDismissalService.hasDismissed(session: session) ? .dismissed : .notDismissed
            } catch {
                server = .failed
            }
            guard !Task.isCancelled else { return }
            if server == .notDismissed && dismissedHere {
                // Dismissed on this device but the server write never landed: record it now.
                Task { try? await WelcomeDismissalService.recordDismissed(session: session) }
            }
            show = WelcomeGate.shouldShow(signedIn: true, server: server, dismissedOnThisDevice: dismissedHere, signedOutDismissed: localWelcomeDismissed)
        } else {
            show = WelcomeGate.shouldShow(signedIn: false, server: .failed, dismissedOnThisDevice: false, signedOutDismissed: localWelcomeDismissed)
        }

        if show {
            welcomePending = true
            presentPendingWelcome()
        } else {
            showBelongingOnboardingIfNeeded()
        }
    }

    private func presentPendingWelcome() {
        guard welcomePending, !showWelcome, !otherRootSheetIsUp else { return }
        welcomePending = false
        showWelcome = true
    }

    /// Runs only when the welcome sheet closes (Get started or swipe down), never when it appears.
    private func welcomeDismissed() {
        welcomePending = false
        localWelcomeDismissed = true
        if let session = userSessionStore.session {
            welcomeDismissedAccounts = WelcomeGate.adding(session.userID, to: welcomeDismissedAccounts)
            Task {
                await userSessionStore.refreshIfNeeded()
                if let fresh = userSessionStore.session, fresh.userID == session.userID {
                    try? await WelcomeDismissalService.recordDismissed(session: fresh)
                }
            }
        }
        showBelongingOnboardingIfNeeded()
    }

    private func markBelongingPromptSeen() {
        hasSeenBelongingOnboarding = true
        lastBelongingPromptTime = Date().timeIntervalSince1970
    }
}

/// Build 24 (Guideline 5.1.1(iv)).
/// Step 1, only while iOS has not asked yet: one explainer with a single neutral "Continue" button that always
/// opens the iOS location prompt. There is no "Not now" and no other way out of this step, so the person
/// always reaches Apple's prompt, where they can Allow or Don't Allow.
/// Step 2, after the prompt (or when iOS already has an answer): the result, a Settings link if location is off,
/// and the same options as before (choose an area, create an account, register an organisation, Done).
struct BelongingOnboardingSheet: View {
    let isSignedIn: Bool
    let locationMessage: String?
    let isLocating: Bool
    let needsSystemPrompt: Bool
    let isLocationDenied: Bool
    let continueToSystemPrompt: () -> Void
    let openSettings: () -> Void
    let chooseArea: () -> Void
    let createAccount: () -> Void
    let applyForMembership: () -> Void
    let done: () -> Void

    private var showsExplainer: Bool { needsSystemPrompt || isLocating }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCTheme.cream.opacity(0.5).ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        if showsExplainer {
                            explainer
                        } else {
                            afterPrompt
                        }
                    }
                    .padding(16)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle(showsExplainer ? "Location" : "Belonging")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var explainer: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "location.circle.fill")
                    .font(.system(size: 42, weight: .black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
                    .accessibilityHidden(true)

                Text("Find your area")
                    .font(.system(size: 34, weight: .black, design: .serif))
                    .foregroundStyle(PCCTheme.ink)
                    .accessibilityAddTraits(.isHeader)

                Text("Coast Calendar can use your approximate location, only while the app is open, to start you in the nearest area so local listings, notices and hosts show first.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(3)

                Text("Next, iPhone will ask for permission. Either answer is fine: if you choose Don't Allow, you can pick any area yourself.")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)
            }
            .padding(18)
            .pccCardStyle()

            // Same BelongingPromptButton, tint and copy as build 23's first button; only the title is now "Continue".
            BelongingPromptButton(
                title: isLocating ? "Finding your community" : "Continue",
                message: "Only while the app is open.",
                icon: isLocating ? "location.circle" : "location.fill",
                tint: PCCTheme.leafGreen,
                action: continueToSystemPrompt
            )
            .disabled(isLocating)
            .accessibilityHint("Shows the iPhone location permission prompt")
        }
    }

    private var afterPrompt: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: isLocationDenied ? "map.fill" : "checkmark.circle.fill")
                    .font(.system(size: 42, weight: .black))
                    .foregroundStyle(isLocationDenied ? PCCTheme.pohutukawaOrange : PCCTheme.leafGreen)
                    .accessibilityHidden(true)

                Text(isLocationDenied ? "Choose your area" : "You're all set")
                    .font(.system(size: 34, weight: .black, design: .serif))
                    .foregroundStyle(PCCTheme.ink)
                    .accessibilityAddTraits(.isHeader)

                Text(locationMessage ?? (isLocationDenied
                    ? "Location is off for Coast Calendar. Pick a community, district or wider area instead. You can keep browsing without signing in."
                    : "Belonging helps Coast Calendar show nearby listings, notices and hosts first. You can keep browsing without signing in."))
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(3)

            }
            .padding(18)
            .pccCardStyle()

            VStack(spacing: 10) {
                if isLocationDenied {
                    BelongingPromptButton(
                        title: "Open iPhone Settings",
                        message: "Turn on location for Coast Calendar.",
                        icon: "gearshape.fill",
                        tint: PCCTheme.leafGreen,
                        action: openSettings
                    )
                    .accessibilityHint("Opens Settings for Coast Calendar")
                }

                BelongingPromptButton(
                    title: "Choose an area",
                    message: "Pick a community, district or wider area.",
                    icon: "map.fill",
                    tint: PCCTheme.pohutukawaOrange,
                    action: chooseArea
                )

                if !isSignedIn {
                    BelongingPromptButton(
                        title: "Create a free account",
                        message: "Save events, follow hosts and tune your feed.",
                        icon: "person.crop.circle.badge.plus",
                        tint: PCCTheme.leafGreen,
                        action: createAccount
                    )
                }

                BelongingPromptButton(
                    title: "Register your Organisation",
                    message: "For schools, clubs, groups and businesses who want a public Organisation page.",
                    icon: "checkmark.seal.fill",
                    tint: PCCTheme.ink,
                    action: applyForMembership
                )
            }

            // Same style and position as build 23's text button under the options.
            Button("Done", action: done)
                .font(.subheadline.weight(.black))
                .foregroundStyle(PCCTheme.text)
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
        }
    }
}

struct BelongingPromptButton: View {
    let title: String
    let message: String
    let icon: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.headline.weight(.black))
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline.weight(.black))
                    Text(message)
                        .font(.caption.weight(.semibold))
                        .opacity(0.78)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.black))
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(tint, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// t318: the floating tab bar's real on-screen height (bar + its bottom gap), measured in RootTabView
/// and handed to every tab so scroll content can clear it on any iPhone size, text size or safe area.
private struct PCCTabBarHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = PCCBottomTabBar.estimatedHeight
}

private struct PCCTabBarHeightPreference: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension EnvironmentValues {
    var pccTabBarHeight: CGFloat {
        get { self[PCCTabBarHeightKey.self] }
        set { self[PCCTabBarHeightKey.self] = newValue }
    }
}

extension View {
    /// t270/t318: bottom room for the floating tab bar on every scrollable tab screen (and screens pushed inside a tab),
    /// so the last card and its buttons scroll fully above the bar with comfortable space for tapping.
    /// Applied on the scroll view itself so the scroll content inset grows (a parent inset doesn't reach UIKit lists).
    /// The inset sits on top of the system safe area, so the Home indicator is already accounted for.
    func pccTabBarClearance() -> some View {
        modifier(PCCTabBarClearance())
    }

    /// t318: reports this view's height as the tab bar height (used by RootTabView on PCCBottomTabBar).
    func pccReportsTabBarHeight() -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: PCCTabBarHeightPreference.self, value: proxy.size.height)
            }
        )
    }

    /// t318: stores the reported tab bar height and passes it to the tab content via the environment.
    func pccProvidesTabBarHeight(_ height: Binding<CGFloat>) -> some View {
        onPreferenceChange(PCCTabBarHeightPreference.self) { value in
            if value > 0, abs(value - height.wrappedValue) > 0.5 { height.wrappedValue = value }
        }
    }
}

private struct PCCTabBarClearance: ViewModifier {
    @Environment(\.pccTabBarHeight) private var tabBarHeight
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    func body(content: Content) -> some View {
        // In landscape, RootTabView already insets the page; don't add the same gap twice.
        if verticalSizeClass == .compact {
            content
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear
                    .frame(height: tabBarHeight + PCCBottomTabBar.contentMargin)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct PCCBottomTabBar: View {
    /// t318: fallback before the bar is measured: 7pt padding + 66pt tallest item (Create: 48 + 2x9) + 7pt padding
    /// + 14pt bottom gap = 94pt. (The old fixed 96pt clearance left only ~2pt above the bar.)
    static let estimatedHeight: CGFloat = 94
    /// t318: comfortable space between the last card and the top of the bar.
    static let contentMargin: CGFloat = 28

    @Binding var selectedTab: MainTab

    var body: some View {
        HStack(spacing: 5) {
            ForEach(MainTab.allCases) { tab in
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: tab == .create ? 23 : 17, weight: .bold))

                        Text(tab.rawValue)
                            .font(.system(size: 9, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .foregroundStyle(selectedTab == tab ? .white : PCCTheme.text)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 48)
                    .padding(.vertical, tab == .create ? 9 : 8)
                    .background(
                        selectedTab == tab ? PCCTheme.leafGreen : .clear,
                        in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(7)
        // t316 (audit N16): fully opaque so list text never shows through the bar while scrolling.
        .background(.white, in: RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous)
                .stroke(.white.opacity(0.95), lineWidth: 1)
        )
        .shadow(color: PCCTheme.deepGreen.opacity(0.14), radius: 18, x: 0, y: 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }
}

/// Build 24: landscape (compact height) version of the floating tab bar: same five tabs, icons, labels, colours and
/// selected style, laid out as a vertical rail on the leading edge. It sits inside the safe area, so it clears the
/// notch / Dynamic Island, and the page is padded to its right.
struct PCCSideTabRail: View {
    static let itemWidth: CGFloat = 60
    static let railPadding: CGFloat = 7
    static let leadingMargin: CGFloat = 10
    static let gapToPage: CGFloat = 8
    /// Space the page leaves on the left: margin + rail (item + padding on both sides) + gap.
    static var pageInset: CGFloat { leadingMargin + itemWidth + railPadding * 2 + gapToPage }

    @Binding var selectedTab: MainTab

    var body: some View {
        VStack(spacing: 4) {
            ForEach(MainTab.allCases) { tab in
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: tab == .create ? 22 : 17, weight: .bold))

                        Text(tab.rawValue)
                            .font(.system(size: 9, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .foregroundStyle(selectedTab == tab ? .white : PCCTheme.text)
                    .frame(width: Self.itemWidth)
                    .frame(minHeight: 40)
                    .padding(.vertical, tab == .create ? 7 : 6)
                    .background(
                        selectedTab == tab ? PCCTheme.leafGreen : .clear,
                        in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.rawValue)
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(Self.railPadding)
        .background(.white, in: RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous)
                .stroke(.white.opacity(0.95), lineWidth: 1)
        )
        .shadow(color: PCCTheme.deepGreen.opacity(0.14), radius: 18, x: 0, y: 10)
        .padding(.leading, Self.leadingMargin)
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}
