import SwiftUI
import PhotosUI
import UIKit
import UserNotifications

struct SettingsScreen: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @EnvironmentObject private var accountProfileStore: AccountProfileStore
    @EnvironmentObject private var engagementStore: EventEngagementStore
    @EnvironmentObject private var reminderStore: EventReminderStore
    @EnvironmentObject private var pushNotificationStore: PushNotificationStore
    @EnvironmentObject private var purchaseService: StoreKitPurchaseService
    @AppStorage(PCCWallpaperStyle.storageKey) private var selectedWallpaper = PCCWallpaperStyle.ornament.rawValue
    @AppStorage(PCCCardTintStyle.storageKey) private var selectedCardTint = PCCCardTintStyle.clean.rawValue
    let onNavigateCreate: () -> Void
    @State private var canOpenReviewQueue = false
    @State private var selectedDocument: SettingsDocument?
    @State private var showWallpaperPicker = false
    @State private var showCardTintPicker = false
    @State private var showContactSupport = false
    @State private var businessPlansEntry: BusinessPlansEntry?
    @State private var showMyMemberPage = false
    @State private var showMyCalendar = false
    @State private var showOrgCalendar = false
    @State private var orgCalendarProfileID: UUID?
    @State private var orgCalendarName = "Organisation"
    @State private var showSavedReminders = false
    @State private var showListingAnalytics = false
    @State private var showMyListings = false
    @State private var showAccountDetails = false
    @State private var showAccountAccess = false
    @State private var showNotificationSettings = false
    @State private var overviewListings: [LocalEvent] = []
    @State private var overviewBusinessState = BusinessAccountState.empty
    @State private var isLoadingOverview = false

    private let supportService: OwnerEventReviewing = SupabaseEventService()
    private let overviewService = SupabaseEventService()

    init(onNavigateCreate: @escaping () -> Void = {}) {
        self.onNavigateCreate = onNavigateCreate
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("YOUR SPACE", systemImage: "slider.horizontal.3")
                                .font(.caption.weight(.black))
                                .tracking(1.4)
                                .foregroundStyle(PCCTheme.pohutukawaOrange)

                            Text("Settings")
                                .font(.system(size: 40, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("Account, membership, saved activity and reminders.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        accountSection



                        SettingsActionSection(title: "My Calendar") {
                            Button {
                                showMyCalendar = true
                            } label: {
                                SettingsRow(
                                    content: SettingsRowContent(
                                        id: "my-calendar",
                                        icon: "calendar",
                                        title: "My Calendar",
                                        subtitle: "Dates from organisations you belong to, and listings you have liked or added, will appear here in your calendar so you stay up with your communities.",
                                        detail: "Open",
                                        style: .disclosure,
                                        isEnabled: true
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        // t273: the Settings Organisation card is the organisation's dashboard. Only an approved owner
                        // sees the full list; everyone else sees one "Create an Organisation" row (with their
                        // application status). Ownership and permission rules are unchanged.
                        SettingsActionSection(title: "Organisation") {
                            if userSessionStore.isSignedIn && organisationIsApproved {
                                organisationRow(
                                    id: "org-page",
                                    icon: "person.text.rectangle",
                                    title: "Set up Org Homepage",
                                    subtitle: "Add images and details for your organisation's home page.",
                                    detail: "Edit",
                                    entry: .homePage
                                )
                                organisationDivider
                                organisationRow(
                                    id: "org-subscriptions",
                                    icon: "creditcard",
                                    title: "Org's Subscriptions",
                                    subtitle: "Your current plan and details. Choose or change a plan.",
                                    detail: overviewBusinessState.activeSubscription != nil ? "Active" : "Plans",
                                    entry: .plans
                                )
                                organisationDivider
                                Button {
                                    showMyListings = true
                                } label: {
                                    SettingsRow(
                                        content: SettingsRowContent(
                                            id: "previous-listings",
                                            icon: "rectangle.stack",
                                            title: "Org's Listings",
                                            subtitle: "Review, edit, remove, and follow Support feedback.",
                                            detail: "Open",
                                            style: .disclosure,
                                            isEnabled: true
                                        )
                                    )
                                }
                                .buttonStyle(.plain)
                                organisationDivider
                                Button {
                                    orgCalendarProfileID = overviewBusinessState.profile?.id
                                    orgCalendarName = overviewBusinessState.profile?.businessName ?? "Organisation"
                                    showOrgCalendar = true
                                } label: {
                                    SettingsRow(
                                        content: SettingsRowContent(
                                            id: "org-calendar-settings",
                                            icon: "calendar.badge.plus",
                                            title: "Org Calendar",
                                            subtitle: "Add and manage dates for your organisation.",
                                            detail: "Open",
                                            style: .disclosure,
                                            isEnabled: true
                                        )
                                    )
                                }
                                .buttonStyle(.plain)
                            } else {
                                organisationRow(
                                    id: "listed-member-application",
                                    icon: "checkmark.seal",
                                    title: "Create an Organisation",
                                    subtitle: createOrganisationSubtitle,
                                    detail: userSessionStore.isSignedIn ? memberPageDetail : "Apply",
                                    entry: .dashboard
                                )
                            }
                        } footer: {
                            Text("Register your Organisation with a free account. Support approves it; subscription is only needed to release listings publicly.")
                        }

                        SettingsActionSection(title: "My Activity") {
                            Button {
                                showSavedReminders = true
                            } label: {
                                SettingsRow(
                                    content: SettingsRowContent(
                                        id: "saved-reminders",
                                        icon: "bookmark.fill",
                                        title: "My engagements",
                                        subtitle: "See all the things you've interacted with.",
                                        detail: "Open",
                                        style: .disclosure,
                                        isEnabled: true
                                    )
                                )
                            }
                            .buttonStyle(.plain)

                            Divider()
                                .overlay(PCCTheme.ink.opacity(0.08))
                                .padding(.leading, 48)

                            Button {
                                showNotificationSettings = true
                            } label: {
                                SettingsRow(
                                    content: SettingsRowContent(
                                        id: "notification-settings",
                                        icon: "bell.and.waves.left.and.right",
                                        title: "Reminder settings",
                                        subtitle: "Choose how Going reminders behave on this device.",
                                        detail: reminderStore.automaticGoingRemindersEnabled ? reminderStore.reminderLeadTime.title : "Off",
                                        style: .disclosure,
                                        isEnabled: true
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        SettingsActionSection(title: "Appearance") {
                            Button {
                                showWallpaperPicker = true
                            } label: {
                                SettingsRow(
                                    content: SettingsRowContent(
                                        id: "wallpaper",
                                        icon: "photo",
                                        title: "App wallpaper",
                                        subtitle: PCCWallpaperStyle.style(for: selectedWallpaper).title,
                                        detail: "Change",
                                        style: .disclosure,
                                        isEnabled: true
                                    )
                                )
                            }
                            .buttonStyle(.plain)

                            Button {
                                showCardTintPicker = true
                            } label: {
                                SettingsRow(
                                    content: SettingsRowContent(
                                        id: "card-colour",
                                        icon: "square.on.square",
                                        title: "Card colour",
                                        subtitle: PCCCardTintStyle.style(for: selectedCardTint).title,
                                        detail: "Change",
                                        style: .disclosure,
                                        isEnabled: true
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        } footer: {
                            Text("Choose the background and card surface that feels easiest to read.")
                        }

                        // Build 24 (Guideline 1.2): blocked hosts list, reachable signed in or out.
                        SettingsActionSection(title: "Privacy and safety") {
                            NavigationLink {
                                BlockedHostsScreen()
                            } label: {
                                SettingsRow(
                                    content: SettingsRowContent(
                                        id: "blocked-hosts",
                                        icon: "hand.raised",
                                        title: "Blocked hosts",
                                        subtitle: "See or unblock hosts you've blocked.",
                                        detail: "Open",
                                        style: .disclosure,
                                        isEnabled: true
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        SettingsActionSection(title: "Contact Support") {
                            Button {
                                showContactSupport = true
                            } label: {
                                SettingsRow(
                                    content: SettingsRowContent(
                                        id: "contact",
                                        icon: "envelope",
                                        title: "Contact \(CommunityArea.appBrandName)",
                                        subtitle: "Send a private support request from this app.",
                                        detail: "Open",
                                        style: .disclosure,
                                        isEnabled: true
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        // t257: Privacy Policy and Terms of Use were defined but never shown in Settings.
                        SettingsDocumentsSection(selectedDocument: $selectedDocument)

                        if canOpenReviewQueue {
                            NavigationLink {
                                SupportAdminScreen()
                            } label: {
                                ReviewQueueRow()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding + 10)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                .pccBottomKeyboardInset(PCCKeyboardSpacing.standardBottomInset)
                .pccScrollableKeyboardDismiss()
            }
            .navigationBarHidden(true)
            .pccDismissesKeyboardOnTap()
            .task(id: userSessionStore.session?.userID) {
                await checkReviewQueueAccess()
                await loadSettingsOverview()
            }
            .refreshable {
                await loadSettingsOverview()
            }
            .sheet(item: $selectedDocument) { document in
                SettingsDocumentScreen(document: document)
            }
            .sheet(isPresented: $showWallpaperPicker) {
                WallpaperPickerScreen()
            }
            .sheet(isPresented: $showCardTintPicker) {
                CardTintPickerScreen()
            }
            .sheet(isPresented: $showContactSupport) {
                ContactSupportScreen()
                    .environmentObject(userSessionStore)
            }
            .sheet(item: $businessPlansEntry) { entry in
                BusinessPlansScreen(entry: entry, onNavigateCreate: onNavigateCreate)
                    .environmentObject(userSessionStore)
                    .environmentObject(pushNotificationStore)
                    .environmentObject(purchaseService)
            }
            .sheet(isPresented: $showMyMemberPage) {
                if let profile = overviewBusinessState.profile, let userID = userSessionStore.session?.userID {
                    NavigationStack {
                        OrganiserEventsScreen(
                            organiserID: userID,
                            organiserName: profile.businessName,
                            profile: nil,
                            profileID: profile.id
                        )
                    }
                    .environmentObject(userSessionStore)
                    .environmentObject(engagementStore)
                } else {
                    MemberPageUnavailableSheet()
                }
            }
            .sheet(isPresented: $showOrgCalendar) {
                if let profile = overviewBusinessState.profile {
                    OrgCalendarSheet(
                        organiserName: profile.businessName,
                        events: [],
                        canWrite: true,
                        profileID: profile.id
                    )
                    .environmentObject(userSessionStore)
                }
            }
        .sheet(isPresented: $showMyCalendar) {
            MyCalendarSheet()
                .environmentObject(userSessionStore)
        }
        .sheet(isPresented: $showSavedReminders) {
                SavedRemindersScreen()
            }
            .sheet(isPresented: $showListingAnalytics) {
                ListingAnalyticsSettingsScreen()
                    .environmentObject(userSessionStore)
            }
            .sheet(isPresented: $showMyListings) {
                MyListingsSettingsScreen(onNavigateCreate: onNavigateCreate)
                    .environmentObject(userSessionStore)
            }
            .sheet(isPresented: $showAccountDetails) {
                AccountDetailsScreen()
                    .environmentObject(userSessionStore)
                    .environmentObject(accountProfileStore)
            }
            .sheet(isPresented: $showAccountAccess) {
                AccountAccessSheet()
                    .environmentObject(userSessionStore)
            }
            .sheet(isPresented: $showNotificationSettings) {
                NotificationSettingsScreen()
                    .environmentObject(reminderStore)
            }
        }
    }

    @ViewBuilder
    private var accountSection: some View {
        if userSessionStore.isSignedIn {
            SettingsActionSection(title: "Account") {
                Button {
                    showAccountDetails = true
                } label: {
                    SettingsRow(
                        content: SettingsRowContent(
                            id: "account-details",
                            icon: "person.crop.circle.fill",
                            title: accountProfileStore.profile.hasPublicIdentity ? accountProfileStore.profile.publicDisplayName : "Account details",
                            subtitle: accountProfileSubtitle,
                            detail: "Edit",
                            style: .disclosure,
                            isEnabled: true
                        )
                    )
                }
                .buttonStyle(.plain)

                Divider()
                    .overlay(PCCTheme.ink.opacity(0.08))
                    .padding(.leading, 48)

                Button {
                    Task {
                        await pushNotificationStore.removeCurrentTokenBeforeSignOut()
                        userSessionStore.signOut()
                    }
                } label: {
                    SettingsRow(
                        content: SettingsRowContent(
                            id: "sign-out",
                            icon: "rectangle.portrait.and.arrow.right",
                            title: "Sign out",
                            subtitle: userSessionStore.email,
                            detail: nil,
                            style: .plain,
                            isEnabled: true
                        )
                    )
                }
                .buttonStyle(.plain)
            }
        } else {
            SettingsActionSection(title: "Account") {
                Button {
                    showAccountAccess = true
                } label: {
                    SettingsRow(
                        content: SettingsRowContent(
                            id: "join-community",
                            icon: "person.crop.circle.badge.plus",
                            title: "Create account or sign in",
                            subtitle: "Create a free account to save listings, set reminders, and Belong to organisations.",
                            detail: "Open",
                            style: .disclosure,
                            isEnabled: true
                        )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var accountProfileSubtitle: String {
        if accountProfileStore.profile.contactVisibility == .anonymous {
            return "Public contact details off for new listings"
        }

        if accountProfileStore.profile.hasPublicIdentity {
            return accountProfileStore.profile.publicByline
        }

        return userSessionStore.email ?? "Signed-in account"
    }

    private var organisationIsApproved: Bool {
        overviewBusinessState.profile?.memberStatus == .approved
    }

    private var organisationDivider: some View {
        Divider()
            .overlay(PCCTheme.ink.opacity(0.08))
            .padding(.leading, 48)
    }

    private func organisationRow(id: String, icon: String, title: String, subtitle: String, detail: String, entry: BusinessPlansEntry) -> some View {
        Button {
            businessPlansEntry = entry
        } label: {
            SettingsRow(
                content: SettingsRowContent(
                    id: id,
                    icon: icon,
                    title: title,
                    subtitle: subtitle,
                    detail: detail,
                    style: .disclosure,
                    isEnabled: true
                )
            )
        }
        .buttonStyle(.plain)
    }

    private var createOrganisationSubtitle: String {
        guard userSessionStore.isSignedIn, let profile = overviewBusinessState.profile else {
            return "Register, get Support approval, then subscribe to release listings to the public board."
        }
        switch profile.memberStatus {
        case .approved:
            return "Register, get Support approval, then subscribe to release listings to the public board."
        default:
            return "Application status: \(profile.memberStatus.displayTitle)."
        }
    }

    private var memberPageDetail: String {
        guard let profile = overviewBusinessState.profile else { return "Set up" }
        if overviewBusinessState.activeSubscription != nil { return "Preview" }
        return profile.memberStatus.displayTitle
    }

    @MainActor
    private func checkReviewQueueAccess() async {
        guard let currentSession = userSessionStore.session else {
            canOpenReviewQueue = false
            return
        }

        await userSessionStore.refreshIfNeeded()
        let activeSession = userSessionStore.session ?? currentSession
        do {
            canOpenReviewQueue = try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken)
        } catch {
            canOpenReviewQueue = false
        }
    }

    @MainActor
    private func loadSettingsOverview() async {
        guard let session = userSessionStore.session else {
            overviewListings = []
            overviewBusinessState = .empty
            isLoadingOverview = false
            return
        }

        let requestedUserID = session.userID
        isLoadingOverview = true
        defer { isLoadingOverview = false }

        do {
            await userSessionStore.refreshIfNeeded()
            let activeSession = userSessionStore.session ?? session
            guard activeSession.userID == requestedUserID,
                  userSessionStore.session?.userID == requestedUserID else {
                overviewListings = []
                overviewBusinessState = .empty
                return
            }
            async let listings = overviewService.fetchUserListings(userID: activeSession.userID, accessToken: activeSession.accessToken)
            async let business = overviewService.fetchBusinessAccount(userID: activeSession.userID, accessToken: activeSession.accessToken)
            let loadedListings = try await listings
            let loadedBusiness = try await business
            guard userSessionStore.session?.userID == requestedUserID else {
                overviewListings = []
                overviewBusinessState = .empty
                return
            }
            overviewListings = loadedListings
            overviewBusinessState = loadedBusiness
        } catch {
            overviewListings = []
            overviewBusinessState = .empty
        }
    }
}

struct SettingsCommandCenterCard: View {
    let isSignedIn: Bool
    let isLoading: Bool
    let listings: [LocalEvent]
    let businessState: BusinessAccountState
    let savedCount: Int
    let reminderCount: Int
    let onSignIn: () -> Void
    let onCreate: () -> Void
    let onListings: () -> Void
    let onBusiness: () -> Void
    let onMemberPage: () -> Void
    let onSaved: () -> Void

    private var reviewCount: Int {
        listings.filter { $0.listingStatus == .pendingReview }.count
    }

    private var rejectedCount: Int {
        listings.filter { $0.listingStatus == .rejected }.count
    }

    private var publishedCount: Int {
        listings.filter { $0.listingStatus == .published }.count
    }

    private var primaryTitle: String {
        if !isSignedIn { return "Sign in to keep everything together" }
        if rejectedCount > 0 { return "\(rejectedCount) listing\(rejectedCount == 1 ? "" : "s") need attention" }
        if reviewCount > 0 { return "\(reviewCount) listing\(reviewCount == 1 ? "" : "s") waiting for review" }
        return "Everything important is in one place"
    }

    private var primaryMessage: String {
        if !isSignedIn {
            return "Sign in once, then listings, review updates, subscriptions and saves stay attached to you."
        }
        if rejectedCount > 0 {
            return "Support has feedback. Tap Org's Listings, open the card, and follow the next step."
        }
        if reviewCount > 0 {
            return "Your listing is with Support. The bell will bring you back when action is needed."
        }
        return "Apply for member publishing, check review status, manage subscriptions and keep personal saves in one place."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 25, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(PCCTheme.leafGreen, in: Circle())

                VStack(alignment: .leading, spacing: 5) {
                    Text("Action Hub")
                        .font(.caption.weight(.black))
                        .tracking(1.2)
                        .foregroundStyle(PCCTheme.pohutukawaOrange)

                    Text(primaryTitle)
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text(primaryMessage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(2)
                }

                Spacer(minLength: 0)
            }

            if isLoading {
                Label("Refreshing your account...", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                if isSignedIn {
                    SettingsHubButton(
                        title: "Org's Listings",
                        detail: reviewStatusText,
                        icon: "rectangle.stack.fill",
                        tint: rejectedCount > 0 ? PCCTheme.pohutukawaOrange : PCCTheme.leafGreen,
                        action: onListings
                    )
                    SettingsHubButton(
                        title: "Member Page",
                        detail: businessStatusText,
                        icon: "checkmark.seal.fill",
                        tint: PCCTheme.leafGreen,
                        action: businessState.profile == nil ? onBusiness : onMemberPage
                    )
                    SettingsHubButton(
                        title: "Saved",
                        detail: "\(savedCount) saved, \(reminderCount) alarm\(reminderCount == 1 ? "" : "s")",
                        icon: "bell.badge.fill",
                        tint: PCCTheme.pohutukawaOrange,
                        action: onSaved
                    )
                } else {
                    SettingsHubButton(title: "Sign in", detail: "Track things", icon: "person.crop.circle.badge.plus", tint: PCCTheme.leafGreen, action: onSignIn)
                    SettingsHubButton(title: "Create", detail: "Add listing", icon: "plus.circle.fill", tint: PCCTheme.pohutukawaOrange, action: onCreate)
                }
            }
        }
        .padding(18)
        .pccCardStyle()
    }

    private var reviewStatusText: String {
        if rejectedCount > 0 { return "\(rejectedCount) needs edit" }
        if reviewCount > 0 { return "\(reviewCount) in review" }
        if publishedCount > 0 { return "\(publishedCount) live" }
        return "Status"
    }

    private var businessStatusText: String {
        if let active = businessState.activeSubscription, let plan = active.plan {
            return plan.title
        }
        if let profile = businessState.profile {
            return profile.memberStatus.displayTitle
        }
        return "Apply"
    }
}

struct SettingsHubButton: View {
    let title: String
    let detail: String
    let icon: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .black))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.10), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    Text(detail)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .padding(13)
            .background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .stroke(tint.opacity(0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct SettingsActionSection<Content: View, Footer: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    init(
        title: String,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.title = title
        self.content = content
        self.footer = footer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .pccSettingsSectionTitleStyle()

            VStack(spacing: 0) {
                content()
            }
            .background(.white.opacity(0.90), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .stroke(.white.opacity(0.82), lineWidth: 1)
            )

            footer()
                .pccSettingsFooterStyle()
                .padding(.horizontal, 4)
                .padding(.top, 2)
        }
    }
}

extension SettingsActionSection where Footer == EmptyView {
    init(
        title: String,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.content = content
        self.footer = { EmptyView() }
    }
}

struct SettingsListSection: View {
    let title: String
    let rows: [SettingsRowContent]
    var footer: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .pccSettingsSectionTitleStyle()

            VStack(spacing: 0) {
                ForEach(rows) { row in
                    SettingsRow(content: row)

                    if row.id != rows.last?.id {
                        Divider()
                            .overlay(PCCTheme.ink.opacity(0.08))
                            .padding(.leading, 48)
                    }
                }
            }
            .background(.white.opacity(0.90), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .stroke(.white.opacity(0.82), lineWidth: 1)
            )

            if let footer {
                Text(footer)
                    .pccSettingsFooterStyle()
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
        }
    }
}

struct SettingsRowContent: Identifiable, Equatable {
    let id: String
    let icon: String
    let title: String
    let subtitle: String?
    let detail: String?
    let style: SettingsRowStyle
    let isEnabled: Bool
}

enum SettingsRowStyle: Equatable {
    case plain
    case disclosure
    case status
    case toggle(isOn: Bool)
}

struct SettingsRow: View {
    let content: SettingsRowContent

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: content.icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(content.isEnabled ? PCCTheme.pohutukawaOrange : PCCTheme.text)
                .frame(width: 34, height: 34)
                .background(PCCTheme.cream.opacity(0.70), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(content.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.ink)

                if let subtitle = content.subtitle {
                    Text(subtitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 10)

            accessory
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .opacity(content.isEnabled ? 1 : 0.72)
    }

    @ViewBuilder
    private var accessory: some View {
        switch content.style {
        case .plain:
            EmptyView()
        case .disclosure:
            HStack(spacing: 7) {
                if let detail = content.detail {
                    Text(detail)
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
            }
        case .status:
            if let detail = content.detail {
                Text(detail)
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(PCCTheme.cream.opacity(0.86), in: Capsule())
            }
        case .toggle(let isOn):
            Toggle("", isOn: .constant(isOn))
                .labelsHidden()
                .disabled(true)
        }
    }
}

struct SettingsSignOutRow: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "rectangle.portrait.and.arrow.right")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(PCCTheme.pohutukawaRed)
                .frame(width: 30, height: 30)
                .background(PCCTheme.pohutukawaRed.opacity(0.08), in: Circle())

            Text("Sign out")
                .font(.subheadline.weight(.black))
                .foregroundStyle(PCCTheme.pohutukawaRed)

            Spacer()
        }
        .padding(14)
        .background(.white.opacity(0.84), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                .stroke(.white.opacity(0.70), lineWidth: 1)
        )
    }
}

struct MemberPageUnavailableSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "person.crop.rectangle.stack")
                        .font(.system(size: 42, weight: .black))
                        .foregroundStyle(PCCTheme.pohutukawaOrange)

                    Text("No member page yet")
                        .font(.system(size: 32, weight: .black, design: .serif))
                        .pccOnWallpaper(.title)

                    Text("Submit a member profile first. Once it exists, this opens the public page locals will see, including your profile, contact actions, listings and polls.")
                        .font(.body.weight(.medium))
                        .lineSpacing(4)
                        .pccOnWallpaper(.body)

                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                .padding(.bottom, 22)
            }
            .navigationTitle("Member Page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }
}

struct AccountAccessSheet: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var authMode: CreateListingScreen.AuthMode = .signIn
    @State private var email = ""
    @State private var accountFullName = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?
    @State private var isAuthenticating = false

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 9) {
                            Label("ACCOUNT", systemImage: "person.crop.circle.badge.checkmark")
                                .font(.caption.weight(.black))
                                .tracking(1.4)
                                .foregroundStyle(PCCTheme.pohutukawaOrange)

                            Text(authMode == .signIn ? "Sign in" : "Create account")
                                .font(.system(size: 34, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("A normal account is free. Create one to save events, reminders and Belonging.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        ListingAccountGate(
                            mode: $authMode,
                            fullName: $accountFullName,
                            email: $email,
                            password: $password,
                            confirmPassword: $confirmPassword,
                            isAuthenticating: isAuthenticating,
                            errorMessage: errorMessage,
                            onForgotPassword: {
                                Task { await sendPasswordResetEmail() }
                            }
                        ) {
                            Task { await authenticate() }
                        }

                        if userSessionStore.isSignedIn, !userSessionStore.isEmailVerified {
                            EmailVerificationRequiredCard(
                                email: userSessionStore.email,
                                title: "Verify email to unlock member tools",
                                message: "Confirm your email before applying for publishing access, subscriptions or member profile changes. This helps protect your account and Support follow-up.",
                                resendAction: resendVerificationEmail,
                                refreshAction: refreshVerificationStatus
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
                .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
                .pccScrollableKeyboardDismiss()
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .pccDismissesKeyboardOnTap()
            .pccKeyboardDoneToolbar {
                UIApplication.pccDismissKeyboard()
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }

    @MainActor
    private func resendVerificationEmail() async {
        do {
            try await userSessionStore.resendVerificationEmail()
            errorMessage = "Open the link in your email, then tap Check again."
        } catch {
            errorMessage = error.pccUserFacingMessage
        }
    }

    @MainActor
    private func refreshVerificationStatus() async {
        do {
            try await userSessionStore.refreshNow()
            errorMessage = userSessionStore.isEmailVerified
                ? "Email verified. You can continue."
                : "Still waiting for email confirmation."
        } catch {
            errorMessage = "Could not refresh account status. Please sign in again."
        }
    }

    @MainActor
    private func authenticate() async {
        guard !isAuthenticating else { return }

        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.localizedCaseInsensitiveContains("@") else {
            errorMessage = "Enter a valid email address."
            return
        }

        guard !password.isEmpty else {
            errorMessage = authMode == .signIn
                ? "Enter your password to sign in."
                : "Create a password with at least 6 characters."
            return
        }

        guard password.count >= 6 else {
            errorMessage = "Password must be at least 6 characters."
            return
        }

        if authMode == .signUp {
            let trimmedName = accountFullName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmedName.count >= 2 else {
                errorMessage = "Enter the name we should greet you with."
                return
            }
            guard password == confirmPassword else {
                errorMessage = "Passwords do not match yet."
                return
            }
        }

        isAuthenticating = true
        errorMessage = nil

        do {
            switch authMode {
            case .signUp:
                try await userSessionStore.signUp(email: trimmedEmail, password: password, fullName: accountFullName)
            case .signIn:
                try await userSessionStore.signIn(email: trimmedEmail, password: password)
            }

            password = ""
            confirmPassword = ""
            isAuthenticating = false
            dismiss()
        } catch UserAuthError.signUpNeedsConfirmation {
            isAuthenticating = false
            errorMessage = "Check your email to confirm your account, then sign in."
            authMode = .signIn
            password = ""
            confirmPassword = ""
        } catch {
            isAuthenticating = false
            errorMessage = authMode == .signUp
                ? "Account could not be created. Try signing in if you already made one."
                : "Sign in failed. Check your email and password, then try again."
        }
    }

    @MainActor
    private func sendPasswordResetEmail() async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.localizedCaseInsensitiveContains("@") else {
            errorMessage = "Enter your email first, then tap Forgot password."
            return
        }

        errorMessage = nil
        do {
            try await userSessionStore.sendPasswordResetEmail(email: trimmedEmail)
            errorMessage = "Password reset email sent. Check your inbox, then come back and sign in."
        } catch {
            errorMessage = "Password reset email could not be sent. Check the address and try again."
        }
    }
}

struct AccountDetailsScreen: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @EnvironmentObject private var accountProfileStore: AccountProfileStore
    @Environment(\.dismiss) private var dismiss

    @State private var profile = AccountProfile.empty
    @State private var accountFullName = ""
    @State private var savedMessage: String?
    @State private var showAccountDeletionRequest = false
    @State private var accountWasDeleted = false

    private let supportService: SupportRequestSubmitting = SupabaseEventService()
    private let accountDeletionService = SupabaseEventService()

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 9) {
                            Label("ACCOUNT", systemImage: "person.crop.circle")
                                .font(.caption.weight(.black))
                                .tracking(1.4)
                                .foregroundStyle(PCCTheme.pohutukawaOrange)

                            Text("Public organiser details")
                                .font(.system(size: 34, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("Add just enough detail so locals know who is behind a listing — perfect for schools, churches, sports clubs, venues and community groups.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        if userSessionStore.isSignedIn {
                            AccountVerificationStatusCard(
                                email: userSessionStore.email,
                                isVerified: userSessionStore.isEmailVerified,
                                resendAction: resendVerificationEmail,
                                refreshAction: refreshVerificationStatus
                            )
                        }

                        VStack(alignment: .leading, spacing: 14) {
                            PCCFormField(title: "User name", text: $accountFullName, prompt: "Isaac")
                            Text("Used to greet you in the app. Not shown on public listings.")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                            PCCFormField(title: "Public contact name", text: $profile.displayName, prompt: "Sharon")
                            PCCFormField(title: "Role or title", text: $profile.publicRole, prompt: "Principal, coach, organiser")
                            PCCFormField(title: "Organisation", text: $profile.organisationName, prompt: "Maraetai School, local club")
                            PCCFormField(title: "Contact email", text: $profile.preferredContactEmail, prompt: userSessionStore.email ?? "hello@example.co.nz")
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            PCCFormField(title: "Phone", text: $profile.phone, prompt: "Optional")
                                .keyboardType(.phonePad)
                            PCCFormField(title: "Website or social link", text: $profile.website, prompt: "Optional")
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(18)
                        .pccCardStyle()

                        AccountContactVisibilityPicker(profile: $profile)

                        VStack(alignment: .leading, spacing: 10) {
                            Text("How this appears")
                                .font(.headline.weight(.black))
                                .foregroundStyle(PCCTheme.ink)

                            OrganiserIdentityPreview(profile: profile, fallbackEmail: userSessionStore.email)
                        }
                        .padding(18)
                        .pccCardStyle()

                        if let savedMessage {
                            Label(savedMessage, systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 4)
                                .pccOnWallpaper(.title)
                        }

                        Button {
                            accountProfileStore.save(profile)
                            Task { await saveAccountFullName() }
                            savedMessage = "Account details saved."
                        } label: {
                            Label("Save account details", systemImage: "checkmark.circle.fill")
                                .font(.headline.weight(.black))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                        Text("Payment card details are not stored here. Apple handles subscriptions; Coast Calendar only records receipts and publishing access status.")
                            .font(.footnote.weight(.medium))
                            .lineSpacing(2)
                            .pccOnWallpaper(.body)

                        VStack(alignment: .leading, spacing: 12) {
                            Text("Account control")
                                .font(.headline.weight(.black))
                                .foregroundStyle(PCCTheme.ink)

                            Text("You can delete your account here at any time. Your login, personal details and photos are removed straight away. If you own an organisation, it is closed and its listings are taken down; only its business name is kept for tax records. Apple subscriptions are managed by Apple, so cancel yours in your Apple ID settings to stop future charges.")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(2)

                            Button {
                                showAccountDeletionRequest = true
                            } label: {
                                Label("Delete account", systemImage: "person.crop.circle.badge.xmark")
                                    .font(.headline.weight(.black))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                            .background(PCCTheme.pohutukawaRed, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        }
                        .padding(18)
                        .pccCardStyle()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
                .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
                .pccScrollableKeyboardDismiss()
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .pccDismissesKeyboardOnTap()
            .pccKeyboardDoneToolbar {
                UIApplication.pccDismissKeyboard()
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
            .onAppear {
                profile = accountProfileStore.profile
                accountFullName = userSessionStore.session?.fullName ?? ""
                if profile.preferredContactEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    profile.preferredContactEmail = userSessionStore.email ?? ""
                }
            }
            .sheet(isPresented: $showAccountDeletionRequest, onDismiss: {
                // t295: after a self-service deletion the login no longer exists, so sign out and close Account.
                if accountWasDeleted {
                    accountWasDeleted = false
                    userSessionStore.signOut()
                    dismiss()
                }
            }) {
                AccountDeletionRequestScreen(
                    email: userSessionStore.email,
                    submitAction: deleteAccount
                )
            }
        }
    }

    @MainActor
    private func saveAccountFullName() async {
        let trimmed = accountFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        do {
            try await userSessionStore.updateFullName(trimmed)
        } catch {
            savedMessage = "User name could not be saved."
        }
    }

    @MainActor
    private func resendVerificationEmail() async {
        do {
            try await userSessionStore.resendVerificationEmail()
            savedMessage = "Verification email sent."
        } catch {
            savedMessage = error.pccUserFacingMessage
        }
    }

    @MainActor
    private func refreshVerificationStatus() async {
        do {
            try await userSessionStore.refreshNow()
            savedMessage = userSessionStore.isEmailVerified
                ? "Email verified."
                : "Still waiting for email confirmation."
        } catch {
            savedMessage = "Could not refresh account status."
        }
    }

    /// t295 (audit M5): delete the account straight away; if the server step is unavailable, send the request to
    /// Support exactly as before so nobody is ever stuck.
    @MainActor
    private func deleteAccount(message: String) async throws -> AccountDeletionOutcome {
        guard let accessToken = userSessionStore.session?.accessToken else {
            throw SupabaseServiceError.authFailed
        }
        switch try await accountDeletionService.deleteOwnAccount(accessToken: accessToken) {
        case .deleted:
            accountWasDeleted = true
            return .deleted
        case .refused(let reason):
            throw AccountDeletionRefused(reason: reason)
        case .unavailable:
            try await submitAccountDeletionRequest(message: message)
            return .sentToSupport
        }
    }

    @MainActor
    private func submitAccountDeletionRequest(message: String) async throws {
        guard let accessToken = userSessionStore.session?.accessToken else {
            throw SupabaseServiceError.authFailed
        }

        let email = userSessionStore.email ?? "No email available"
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestMessage = [
            "Account deletion requested from iOS Account settings.",
            "Signed-in email: \(email)",
            "User note: \(trimmedMessage.isEmpty ? "No extra note supplied." : trimmedMessage)",
            "Please delete the account record and personal account data that Coast Calendar is not legally required to retain. Apple subscriptions are managed by Apple."
        ].joined(separator: "\n\n")

        _ = try await supportService.submitSupportRequest(
            topic: "Account deletion",
            message: requestMessage,
            listingReference: nil,
            accessToken: accessToken
        )

        savedMessage = "Account deletion request sent to Support."
    }
}

enum AccountDeletionOutcome: Equatable {
    case deleted
    case sentToSupport
}

struct AccountDeletionRefused: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

struct AccountDeletionRequestScreen: View {
    let email: String?
    let submitAction: (String) async throws -> AccountDeletionOutcome

    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""
    @State private var isSubmitting = false
    @State private var message: String?
    @State private var didSubmit = false
    @State private var outcome: AccountDeletionOutcome?

    private var confirmationMatches: Bool {
        confirmation.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "DELETE"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 9) {
                            Label("ACCOUNT CONTROL", systemImage: "person.crop.circle.badge.xmark")
                                .font(.caption.weight(.black))
                                .tracking(1.4)
                                .foregroundStyle(PCCTheme.pohutukawaRed)

                            Text("Delete your account")
                                .font(.system(size: 34, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("This deletes your Coast Calendar account now. Your login, personal details, photos, saved listings and reminders are removed and can't be recovered. If you own an organisation, it is closed too; only its business name is kept for tax records.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        SettingsInfoMessage(
                            icon: "creditcard.trianglebadge.exclamationmark",
                            title: "Apple subscriptions",
                            message: "Deleting your Coast Calendar account does not automatically cancel Apple billing. Manage subscriptions through your Apple ID before or after deleting your account."
                        )

                        if let subscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions") {
                            Link(destination: subscriptionsURL) {
                                Label("Manage Apple subscriptions", systemImage: "arrow.up.forward.app.fill")
                                    .font(.headline.weight(.black))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(PCCTheme.leafGreen)
                            .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                                    .stroke(PCCTheme.leafGreen.opacity(0.18), lineWidth: 1)
                            )
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("Confirm")
                                .font(.headline.weight(.black))
                                .foregroundStyle(PCCTheme.ink)

                            Text("Signed-in account: \(email ?? "Unknown email")")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PCCTheme.text)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Type DELETE to confirm")
                                    .font(.subheadline.weight(.black))
                                    .foregroundStyle(PCCTheme.ink)

                                TextField("DELETE", text: $confirmation)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(PCCTheme.ink)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .disabled(isSubmitting || didSubmit)
                                    .padding(12)
                                    .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                                            .stroke(PCCTheme.ink.opacity(0.08), lineWidth: 1)
                                    )
                            }
                        }
                        .padding(18)
                        .pccCardStyle()

                        if let message {
                            SettingsInfoMessage(
                                icon: didSubmit ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                title: didSubmit ? (outcome == .deleted ? "Account deleted" : "Request sent to Support") : "Could not delete account",
                                message: message
                            )
                        }

                        Button {
                            if didSubmit { dismiss() } else { Task { await submit() } }
                        } label: {
                            Label(isSubmitting ? "Deleting account" : (didSubmit ? "Done" : "Delete account"), systemImage: didSubmit ? "checkmark.circle.fill" : "trash.fill")
                                .font(.headline.weight(.black))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(didSubmit ? PCCTheme.leafGreen : PCCTheme.pohutukawaRed, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        .disabled(isSubmitting || (!didSubmit && !confirmationMatches))
                        .opacity(confirmationMatches || didSubmit ? 1 : 0.55)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
                .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
                .pccScrollableKeyboardDismiss()
            }
            .navigationTitle("Delete account")
            .navigationBarTitleDisplayMode(.inline)
            .pccDismissesKeyboardOnTap()
            .pccKeyboardDoneToolbar {
                UIApplication.pccDismissKeyboard()
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button(didSubmit ? "Done" : "Cancel") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }

    @MainActor
    private func submit() async {
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let result = try await submitAction("")
            outcome = result
            didSubmit = true
            switch result {
            case .deleted:
                message = "Your account has been deleted. Tap Done to finish; you'll be signed out."
                PCCFeedback.success("Account deleted")
            case .sentToSupport:
                message = "We couldn't finish this automatically, so your deletion request has gone to Support. They will complete it within 30 days and confirm by email."
            }
        } catch {
            message = error.pccUserFacingMessage
        }
    }
}

struct AccountVerificationStatusCard: View {
    let email: String?
    let isVerified: Bool
    let resendAction: () async -> Void
    let refreshAction: () async -> Void

    var body: some View {
        if isVerified {
            SettingsInfoMessage(
                icon: "checkmark.shield.fill",
                title: "Email verified",
                message: "\(email ?? "This account") can apply for member publishing, save preferences and manage account details."
            )
        } else {
            EmailVerificationRequiredCard(
                email: email,
                title: "Email not verified",
                message: "Verify this email before member publishing applications or subscriptions. Apple handles card payments; this app uses the verified email for account safety and Support follow-up.",
                resendAction: resendAction,
                refreshAction: refreshAction
            )
        }
    }
}

struct OrganiserIdentityPreview: View {
    let profile: AccountProfile
    let fallbackEmail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(PCCTheme.leafGreen, in: Circle())

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.title3.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text(subtitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)

                if let email = contactEmail, profile.contactVisibility != .anonymous {
                    Label(email, systemImage: "envelope")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.leafGreen)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var title: String {
        switch profile.contactVisibility {
        case .anonymous:
            return "Anonymous listing contact"
        case .nameAndEmail, .publicProfile:
            return profile.hasPublicIdentity ? profile.publicDisplayName : "Local organiser"
        }
    }

    private var subtitle: String {
        switch profile.contactVisibility {
        case .anonymous:
            return "New listings will not prefill public contact name or email."
        case .nameAndEmail:
            return "New listings can show a simple public name and email."
        case .publicProfile:
            return profile.hasPublicIdentity ? profile.publicByline : "Add organiser details for the public listing profile."
        }
    }

    private var contactEmail: String? {
        let email = profile.preferredContactEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty { return email }
        return fallbackEmail
    }
}

struct AccountContactVisibilityPicker: View {
    @Binding var profile: AccountProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Public contact")
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text("Choose what the app pre-fills on new listings. Support can still review everything before it goes public.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)
            }

            VStack(spacing: 9) {
                ForEach(AccountProfile.ContactVisibility.allCases) { visibility in
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) {
                            profile.contactVisibility = visibility
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 11) {
                            Image(systemName: profile.contactVisibility == visibility ? "checkmark.circle.fill" : "circle")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(profile.contactVisibility == visibility ? PCCTheme.leafGreen : PCCTheme.text)
                                .frame(width: 26)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(visibility.title)
                                    .font(.subheadline.weight(.black))
                                    .foregroundStyle(PCCTheme.ink)

                                Text(visibility.detail)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PCCTheme.text)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(
                            profile.contactVisibility == visibility ? PCCTheme.leafGreen.opacity(0.10) : PCCTheme.cream.opacity(0.58),
                            in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(18)
        .pccCardStyle()
    }
}

struct NotificationSettingsScreen: View {
    @EnvironmentObject private var reminderStore: EventReminderStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 9) {
                            Label("REMINDERS", systemImage: "bell.badge")
                                .font(.caption.weight(.black))
                                .tracking(1.4)
                                .foregroundStyle(PCCTheme.pohutukawaOrange)

                            Text("Notification settings")
                                .font(.system(size: 34, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("When you tap Going, the app can remind you before the event starts. Simple, local, and controlled on this device.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        VStack(spacing: 0) {
                            Toggle(isOn: $reminderStore.automaticGoingRemindersEnabled) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Going reminders")
                                        .font(.headline.weight(.black))
                                        .foregroundStyle(PCCTheme.ink)

                                    Text("Automatically schedule a reminder when you mark an event as Going.")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(PCCTheme.text)
                                }
                            }
                            .tint(PCCTheme.leafGreen)
                            .padding(16)

                            Divider()
                                .overlay(PCCTheme.ink.opacity(0.08))
                                .padding(.leading, 16)

                            Picker("Reminder time", selection: $reminderStore.reminderLeadTime) {
                                ForEach(EventReminderLeadTime.allCases) { leadTime in
                                    Text(leadTime.title).tag(leadTime)
                                }
                            }
                            .pickerStyle(.inline)
                            .disabled(!reminderStore.automaticGoingRemindersEnabled)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        .background(.white.opacity(0.90), in: RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous)
                                .stroke(.white.opacity(0.82), lineWidth: 1)
                        )

                        NotificationPermissionCard(status: reminderStore.authorizationStatus) {
                            Task {
                                _ = await reminderStore.requestNotificationAccess()
                            }
                        }

                        Text("\(reminderStore.activeReminderCount) reminder\(reminderStore.activeReminderCount == 1 ? "" : "s") currently scheduled on this device.")
                            .font(.footnote.weight(.semibold))
                            .pccOnWallpaper(.body)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
            .task {
                await reminderStore.refreshAuthorizationStatus()
            }
        }
    }
}

struct NotificationPermissionCard: View {
    let status: UNAuthorizationStatus
    let requestAccess: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            Text(message)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)

            // Build 24 (5.1.1(iv)): neutral "Continue" (always leads to the iOS prompt); when notifications are off,
            // the same button style opens iPhone Settings.
            if status == .notDetermined {
                Button(action: requestAccess) {
                    Label("Continue", systemImage: "bell.badge")
                        .font(.subheadline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .accessibilityHint("Shows the iPhone notification permission prompt")
            } else if status == .denied {
                Button {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                } label: {
                    Label("Open iPhone Settings", systemImage: "gearshape.fill")
                        .font(.subheadline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }
        }
        .padding(18)
        .pccCardStyle()
    }

    private var title: String {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return "Notifications are ready"
        case .denied:
            return "Notifications are off"
        case .notDetermined:
            return "Allow reminders"
        @unknown default:
            return "Notification status unknown"
        }
    }

    private var message: String {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return "Going reminders can appear before events start."
        case .denied:
            return "Turn notifications on in iPhone Settings if you want Going reminders."
        case .notDetermined:
            return "Going reminders need notifications. Tap Continue and iPhone will ask for permission. Either answer is fine."
        @unknown default:
            return "Open iPhone Settings if reminders do not appear."
        }
    }

    private var icon: String {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return "bell.fill"
        case .denied:
            return "bell.slash.fill"
        case .notDetermined:
            return "bell.badge"
        @unknown default:
            return "bell"
        }
    }
}

struct SettingsDocumentsSection: View {
    @Binding var selectedDocument: SettingsDocument?

    var body: some View {
        SettingsActionSection(title: "Privacy, terms and policies") {
            VStack(spacing: 0) {
                ForEach(SettingsDocument.allCases) { document in
                    Button {
                        selectedDocument = document
                    } label: {
                        SettingsRow(
                            content: SettingsRowContent(
                                id: document.id,
                                icon: document.icon,
                                title: document.title,
                                subtitle: document.subtitle,
                                detail: "Read",
                                style: .disclosure,
                                isEnabled: true
                            )
                        )
                    }
                    .buttonStyle(.plain)

                    if document.id != SettingsDocument.allCases.last?.id {
                        Divider()
                            .overlay(PCCTheme.ink.opacity(0.08))
                            .padding(.leading, 48)
                    }
                }
            }
        }
    }
}

enum SettingsDocument: String, CaseIterable, Identifiable {
    case terms
    case privacy
    case postingRules
    case paymentRefunds
    case communityStandards

    var id: String { rawValue }

    var title: String {
        switch self {
        case .terms: return "Terms of Use"
        case .privacy: return "Privacy Policy"
        case .postingRules: return "Community posting rules"
        case .paymentRefunds: return "Payment / refund notes"
        case .communityStandards: return "Community standards"
        }
    }

    var subtitle: String {
        switch self {
        case .terms:
            return "Rules for using the Coast Calendar app and website."
        case .privacy:
            return "How Coast Calendar handles personal information."
        case .postingRules:
            return "What belongs on Coast Calendar."
        case .paymentRefunds:
            return "Subscription and refund notes."
        case .communityStandards:
            return "Keep local listings useful, lawful and respectful."
        }
    }

    var icon: String {
        switch self {
        case .terms: return "doc.text"
        case .privacy: return "lock.shield"
        case .postingRules: return "checklist"
        case .paymentRefunds: return "creditcard.and.123"
        case .communityStandards: return "heart.text.square"
        }
    }

    var paragraphs: [String] {
        switch self {
        case .terms:
            return [
                "Last updated 3 December 2026.",
                "Coast Calendar is a local community calendar and organisation directory for New Zealand, run by Atlas Digital. By using the Coast Calendar app or the website at coastcalendar.nz (“the Service”) you agree to these terms.",
                "1. What the Service is",
                "Anyone can browse listings and follow organisations. Organisations approved by Support and holding an active subscription can publish listings, polls and notices. Listings come from the community. We don’t create them or check every detail, so please confirm with the organiser before you go.",
                "2. Your account",
                "Give accurate details, keep your login safe, and let us know if you think someone else is using your account. You are responsible for what happens under your account.",
                "3. What you post",
                "You are responsible for what you post, and it must be accurate and lawful. Don’t post:",
                "• spam, scams or misleading information",
                "• anything harmful, hateful, unsafe, adult or illegal",
                "• anything that uses someone else’s work, name or photos without permission",
                "You keep ownership of your content. You let us show it on the Service, and in links to and previews of it, for as long as it stays on the Service.",
                "Don’t try to break, overload or get unauthorised access to the Service, or use it to harm other people.",
                "4. Moderation",
                "Support may decline, edit the status of or remove content, and may suspend or close accounts, that break these terms or put the community at risk. A suspended organisation can’t publish until the suspension is lifted. We don’t review everything that is posted.",
                "We don’t tolerate objectionable content or abusive users. Report a listing from its page, or block a host you don’t want to see (Settings > Privacy and safety > Blocked hosts). Support aims to act on reports within 48 hours and may remove the content and suspend the account responsible.",
                "5. Subscriptions",
                "• Organisation plans are monthly subscriptions that renew automatically until you cancel.",
                "• Payment is charged to your Apple ID. Cancel at least 24 hours before the period ends in your iPhone Settings > your name > Subscriptions.",
                "• Apple handles refunds for App Store purchases at reportaproblem.apple.com.",
                "• When you cancel, your plan keeps working until the end of the period you’ve paid for.",
                "• When a subscription ends or a payment fails, you can’t create new listings, polls or notices until it is renewed. There is no grace period.",
                "• Deleting your account does not cancel an Apple subscription. Cancel it in your iPhone Settings first.",
                "• A plan does not guarantee any number of views, bookings or sales.",
                "6. Our responsibility",
                "We work hard to keep the Service accurate and running, but we can’t promise it will always be available or error-free, or that every listing is correct.",
                "Nothing in these terms removes your rights under the Consumer Guarantees Act 1993, the Fair Trading Act 1986 or other New Zealand law that can’t be excluded. If you use the Service for business purposes, such as running an organisation page, you agree the Consumer Guarantees Act does not apply, as the law allows. Otherwise, to the extent the law allows, we are not liable for indirect loss, and our total liability to you is limited to what you paid us in the 12 months before the claim.",
                "7. Deleting your account",
                "You can delete your account yourself in Settings > Account > Delete account, or email support@coastcalendar.nz. What we delete and what we have to keep (such as tax records and an organisation’s business name) is explained in the Privacy Policy.",
                "8. Changes",
                "If we change these terms, we will update the date at the top. If a change is significant, we will let you know in the app before it applies.",
                "9. New Zealand law",
                "These terms are governed by New Zealand law, and New Zealand courts deal with any dispute. If you have a problem, please email us first at support@coastcalendar.nz and we’ll try to sort it out.",
                "10. About these terms",
                "This is our plain-language launch version. We have reviewed it carefully ourselves. It is not formal legal advice, and we intend to have it reviewed by a lawyer as Coast Calendar grows.",
                "Coast Calendar by Atlas Digital"
            ]
        case .privacy:
            return [
                "Last updated 6 December 2026.",
                "Coast Calendar is run by Atlas Digital in New Zealand. This policy explains what information the Coast Calendar app and the website at coastcalendar.nz (“the Service”) collect, why, and what you can do about it. It is written to meet the New Zealand Privacy Act 2020.",
                "1. Who to contact",
                "Atlas Digital is responsible for your information. Our privacy officer can be reached at support@coastcalendar.nz.",
                "2. What we collect",
                "• your email address, display name and sign-in records",
                "• organisation details you give us, such as business name, contact name, email, phone, website and description",
                "• photos you upload (we remove location and camera details before they are stored)",
                "• listings, polls, notices and poll answers",
                "• organisations you follow and items you save",
                "• notifications we send you and whether you have read them",
                "• a push notification token for your device, if you turn notifications on",
                "• messages you send to Support and reports you make about listings",
                "• your subscription status and purchase reference numbers",
                "• simple usage counts, such as listing views and saves, used to run app features and show organisations how their listings are doing",
                "If you let the app use your location, your approximate location (to about 1 km) is sent to our server once to find your nearest area. It is not stored with your account and is not used to track you. You can choose an area yourself instead.",
                "3. How we use it",
                "Only to run the Service: to sign you in, show and manage listings, send the notifications you ask for, provide your organisation’s plan, answer Support messages and keep the Service safe. We do not show ads, sell your information or track you across other apps or websites.",
                "4. What is public",
                "Published listings, polls and approved organisation pages (including their photos and contact details you choose to show) are public. Private organisation calendar dates are visible to that organisation’s account, people who Belong with it, and Support. Unpublished content is visible only to that organisation’s account and to Support.",
                "5. Who we share it with",
                "We use these providers to run the Service. They process information for us and for no other purpose:",
                "• Supabase: database, sign-in and photo storage, hosted in Sydney, Australia",
                "• Cloudflare: website hosting",
                "• Apple: purchases in the app and push notifications",
                "The full list of providers is in the policy at coastcalendar.nz/privacy. Australia’s privacy law gives protection comparable to New Zealand’s. We only share information with others if the law requires it.",
                "6. How we protect it",
                "Information is encrypted in transit. Each account can only see and change its own information, and only an organisation’s own account can change what that organisation publishes. Support can access information only to run and moderate the Service. If a privacy breach is likely to cause serious harm, we will tell you and the Privacy Commissioner.",
                "7. How long we keep it",
                "We keep your information while your account is open. When your account is deleted:",
                "• your login, profile, photos, notification tokens, follows, saved items, notifications and poll answers are deleted",
                "• your organisation’s public page, contact details, photos, listings and notices are removed; its business name is kept for invoice and tax records",
                "• subscription and payment records are kept for 7 years for New Zealand tax law, with your name, email and account removed",
                "• a short record that we completed your request is kept, with no account linked to it",
                "Our hosting provider may keep encrypted backups for a limited time before they are overwritten.",
                "8. Deleting your account",
                "Delete your account yourself in Settings > Account > Delete account. It happens straight away and you are signed out. If the automatic step can’t finish (for example, no connection to our server), your request goes to Support, who complete it within 30 days and confirm by email. You can also email support@coastcalendar.nz. Deleting your account does not cancel an Apple subscription. Cancel that yourself in your iPhone Settings > your name > Subscriptions.",
                "9. Your rights",
                "You can ask for a copy of your information or ask us to correct it. Email support@coastcalendar.nz from your account email address. We will reply within 20 working days and can give you your information as a file. If you are unhappy with how we handle your information, you can complain to the Privacy Commissioner at privacy.org.nz.",
                "10. Children",
                "Coast Calendar is not intended for children under 13, and we do not knowingly collect their information. If we learn we hold information from a child under 13, we will delete it.",
                "11. Changes",
                "If we change this policy, we will update the date at the top. If a change is significant, we will also let you know in the app.",
                "12. About this policy",
                "This is our plain-language launch version. We have reviewed it carefully ourselves. It is not formal legal advice, and we intend to have it reviewed by a lawyer as Coast Calendar grows.",
                "The latest version is always at coastcalendar.nz/privacy.",
                "Coast Calendar by Atlas Digital"
            ]
        case .postingRules:
            return [
                "Listings should be local, useful, accurate, and written for the community area selected in the app.",
                "Do not submit misleading, illegal, hateful, unsafe, adult, scam, spam, or abusive content.",
                "Publishing access is limited to approved member accounts with an active subscription. Do not use public community features to submit listings on behalf of an unapproved account.",
                "Images must be relevant to the listing and suitable for a general community audience."
            ]
        case .paymentRefunds:
            return [
                "Approved member accounts must keep an active subscription to publish or run polls.",
                "Plans are monthly subscriptions that renew automatically at the price shown when you subscribe, unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID when you confirm, and each renewal is charged within the 24 hours before the period ends.",
                "To cancel, open your iPhone Settings > your name > Subscriptions. Cancelling stops future renewals; your plan stays active until the end of the period you have paid for.",
                "When a subscription ends or a renewal is not paid, creating new listings, polls and notices stops until the subscription is renewed.",
                "Payments in the app are handled securely by Apple. Coast Calendar does not store card details.",
                "Refund requests for App Store purchases are handled by Apple at reportaproblem.apple.com, unless New Zealand law requires otherwise.",
                "Deleting your Coast Calendar account does not cancel Apple billing. Cancel the subscription in your iPhone Settings first.",
                "Subscription access does not guarantee attendance, sales, bookings or enquiries.",
                "Questions? Email support@coastcalendar.nz."
            ]
        case .communityStandards:
            return [
                "Coast Calendar should feel useful, calm and trustworthy for local people.",
                "Be respectful. Do not use listings to harass, shame, mislead, impersonate, spam, or pressure other people.",
                "Keep details current. If your event changes, send an edit request so Support can review it before public details change.",
                "Support may restrict accounts, decline listings, or archive content that puts the community or platform at risk."
            ]
        }
    }
}

struct SettingsDocumentScreen: View {
    let document: SettingsDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                VStack(spacing: 0) {
                    // t302: keep the document title visible in a fixed header; only the body scrolls.
                    VStack(alignment: .leading, spacing: 6) {
                        Text(document.title)
                            .font(.system(size: 32, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .pccCardStyle()
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(document.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .font(Self.isSectionHeading(paragraph) ? .headline.weight(.bold) : .body.weight(.medium))
                                    .foregroundStyle(Self.isSectionHeading(paragraph) ? PCCTheme.ink : PCCTheme.text)
                                    .lineSpacing(4)
                            }
                        }
                        .padding(18)
                        .pccCardStyle()
                        .padding(.horizontal, 16)
                        .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                    }
                }
            }
            // Title lives in the fixed header so long names are not truncated or clipped by the bar.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .accessibilityLabel("Done")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(document.title)
    }

    private static func isSectionHeading(_ paragraph: String) -> Bool {
        paragraph.range(of: #"^\d+\. "#, options: .regularExpression) != nil
    }
}

struct WallpaperPickerScreen: View {
    @AppStorage(PCCWallpaperStyle.storageKey) private var selectedWallpaper = PCCWallpaperStyle.ornament.rawValue
    @Environment(\.dismiss) private var dismiss
    @State private var previewStyle: PCCWallpaperStyle

    init() {
        let stored = UserDefaults.standard.string(forKey: PCCWallpaperStyle.storageKey) ?? PCCWallpaperStyle.ornament.rawValue
        _previewStyle = State(initialValue: PCCWallpaperStyle.style(for: stored))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCWallpaperPreviewBackground(style: previewStyle)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Wallpaper")
                                .font(.system(size: 38, weight: .black, design: .serif))
                                .pccOnWallpaper(.title, style: previewStyle)

                            Text("Preview a background before saving it. The original illustrated wallpaper stays available as the default.")
                                .font(.body.weight(.medium))
                                .lineSpacing(3)
                                .pccOnWallpaper(.body, style: previewStyle)
                        }

                        WallpaperPreviewCard(style: previewStyle)

                        VStack(spacing: 10) {
                            ForEach(PCCWallpaperStyle.allCases) { style in
                                Button {
                                    previewStyle = style
                                } label: {
                                    HStack(spacing: 12) {
                                        PCCWallpaperThumb(style: style)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(style.title)
                                                .font(.headline.weight(.black))
                                                .foregroundStyle(PCCTheme.ink)

                                            Text(style == .ornament ? "Swift-drawn pōhutukawa background" : "Photo wallpaper")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(PCCTheme.text)
                                        }

                                        Spacer()

                                        if previewStyle == style {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.title3.weight(.black))
                                                .foregroundStyle(PCCTheme.leafGreen)
                                        }
                                    }
                                    .padding(12)
                                    .background(.white.opacity(previewStyle == style ? 0.88 : 0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            selectedWallpaper = previewStyle.rawValue
                            dismiss()
                        } label: {
                            Text("Save Wallpaper")
                                .font(.headline.weight(.black))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle("Wallpaper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }
}

struct PCCWallpaperPreviewBackground: View {
    let style: PCCWallpaperStyle

    var body: some View {
        ZStack {
            if let assetName = style.assetName {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()

                LinearGradient(
                    colors: [.white.opacity(0.34), PCCTheme.cream.opacity(0.40)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            } else {
                PCCTheme.cream.ignoresSafeArea()
                LinearGradient(
                    colors: [.white.opacity(0.95), PCCTheme.cream.opacity(0.95), Color(red: 0.95, green: 0.91, blue: 0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                PCCWallpaperOrnament()
                    .opacity(0.88)
                    .ignoresSafeArea()
            }
        }
    }
}

struct WallpaperPreviewCard: View {
    let style: PCCWallpaperStyle
    @AppStorage("communityCalendar.home.locationScope") private var selectedLocationScopeID = LocationScope.defaultID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(CommunityArea.appBrandName)
                    .font(.system(size: 28, weight: .black, design: .serif))
                    .foregroundStyle(PCCTheme.ink)

                Spacer()

                Text("Preview")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())
            }

            Text("Showing: \(LocationScope.defaultScope(for: selectedLocationScopeID).name)")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.leafGreen)

            VStack(alignment: .leading, spacing: 8) {
                Text("Local market day")
                    .font(.title2.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text("Saturday, 10:00 AM · Town hall")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
            }
            .padding(14)
            .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
        .padding(18)
        .pccCardStyle()
    }
}

struct PCCWallpaperThumb: View {
    let style: PCCWallpaperStyle

    var body: some View {
        ZStack {
            if let assetName = style.assetName {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
            } else {
                PCCTheme.cream
                PCCWallpaperOrnament()
                    .opacity(0.88)
                    .scaleEffect(0.36)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.88), lineWidth: 1)
        )
    }
}

struct CardTintPickerScreen: View {
    @AppStorage(PCCCardTintStyle.storageKey) private var selectedCardTint = PCCCardTintStyle.clean.rawValue
    @Environment(\.dismiss) private var dismiss
    @State private var previewStyle: PCCCardTintStyle

    init() {
        let stored = UserDefaults.standard.string(forKey: PCCCardTintStyle.storageKey) ?? PCCCardTintStyle.clean.rawValue
        _previewStyle = State(initialValue: PCCCardTintStyle.style(for: stored))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Card Colour")
                                .font(.system(size: 38, weight: .black, design: .serif))
                                .pccOnWallpaper(.title)

                            Text("Pick a readable card surface for your wallpaper.")
                                .font(.body.weight(.medium))
                                .pccOnWallpaper(.body)
                        }

                        CardTintPreviewCard(style: previewStyle)

                        VStack(spacing: 10) {
                            ForEach(PCCCardTintStyle.allCases) { style in
                                Button {
                                    previewStyle = style
                                } label: {
                                    HStack(spacing: 12) {
                                        Circle()
                                            .fill(style.previewColor)
                                            .frame(width: 42, height: 42)
                                            .overlay(
                                                Circle()
                                                    .stroke(.white.opacity(0.92), lineWidth: 2)
                                            )

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(style.title)
                                                .font(.headline.weight(.black))
                                                .foregroundStyle(PCCTheme.ink)

                                            Text(style == .clean ? "Highest contrast default" : "Soft tint, text stays dark")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(PCCTheme.text)
                                        }

                                        Spacer()

                                        if previewStyle == style {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.title3.weight(.black))
                                                .foregroundStyle(PCCTheme.leafGreen)
                                        }
                                    }
                                    .padding(12)
                                    .background(style.fill, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                                            .stroke(.white.opacity(0.82), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            selectedCardTint = previewStyle.rawValue
                            dismiss()
                        } label: {
                            Text("Save Card Colour")
                                .font(.headline.weight(.black))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle("Card Colour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }
}

struct CardTintPreviewCard: View {
    let style: PCCCardTintStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Preview")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)

                Spacer()

                Text(style.title)
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())
            }

            Text("Beach clean-up morning")
                .font(.system(size: 28, weight: .black, design: .serif))
                .foregroundStyle(PCCTheme.ink)

            Text("Saturday, 9:00 AM · Community park")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(PCCTheme.text)

            HStack(spacing: 8) {
                Label("Community", systemImage: "person.3.fill")
                Label("Save", systemImage: "bookmark")
            }
            .font(.caption.weight(.black))
            .foregroundStyle(PCCTheme.leafGreen)
        }
        .padding(20)
        .background(style.fill, in: RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PCCTheme.cardRadius, style: .continuous)
                .stroke(.white.opacity(0.92), lineWidth: 1)
        )
        .shadow(color: PCCTheme.deepGreen.opacity(0.08), radius: 18, x: 0, y: 10)
    }
}

struct ContactSupportScreen: View {
    enum Topic: String, CaseIterable, Identifiable {
        case listing = "Listing help"
        case account = "Account"
        case payment = "Payment"
        case safety = "Safety or content"
        case other = "Other"

        var id: String { rawValue }
    }

    @EnvironmentObject private var userSessionStore: UserSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var topic: Topic = .listing
    @State private var listingReference = ""
    @State private var message = ""
    @State private var isSending = false
    @State private var supportRequestID: UUID?
    @State private var mySupportRequests: [SupportRequestRecord] = []
    @State private var isLoadingRequests = false
    @State private var errorMessage: String?
    @State private var showAccountAccess = false
    private let service: SupportRequestSubmitting = SupabaseEventService()

    private var canSend: Bool {
        userSessionStore.isSignedIn
            && !isSending
            && message.trimmingCharacters(in: .whitespacesAndNewlines).count >= 5
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Contact Support")
                            .font(.system(size: 34, weight: .black, design: .serif))
                            .pccOnWallpaper(.title)

                        Text("Send a private request to Support. Your message is attached to your app account so we can follow up without showing a personal email in the app.")
                            .font(.body.weight(.medium))
                            .lineSpacing(3)
                            .pccOnWallpaper(.body)

                        VStack(alignment: .leading, spacing: 14) {
                            if !userSessionStore.isSignedIn {
                                Button {
                                    showAccountAccess = true
                                } label: {
                                    Label("Sign in so Support can reply through your app account.", systemImage: "person.crop.circle.badge.exclamationmark")
                                        .font(.subheadline.weight(.black))
                                        .foregroundStyle(PCCTheme.pohutukawaOrange)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .buttonStyle(.plain)
                            }

                            Picker("Topic", selection: $topic) {
                                ForEach(Topic.allCases) { topic in
                                    Text(topic.rawValue).tag(topic)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(PCCTheme.leafGreen)

                            PCCSupportField(title: "Listing reference", text: $listingReference, prompt: "Optional")

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Message")
                                    .font(.caption.weight(.black))
                                    .foregroundStyle(PCCTheme.text)

                                TextEditor(text: $message)
                                    .font(.body.weight(.medium))
                                    .scrollContentBackground(.hidden)
                                    .frame(minHeight: 130)
                                    .padding(10)
                                    .background(PCCTheme.cream.opacity(0.70), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                            }

                            if let supportRequestID {
                                Label("Support request sent. Reference \(supportRequestID.uuidString.prefix(8).uppercased()).", systemImage: "checkmark.seal.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(PCCTheme.leafGreen)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            if let errorMessage {
                                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(PCCTheme.pohutukawaRed)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Button {
                                submitSupportRequest()
                            } label: {
                                Label(isSending ? "Sending" : "Send Support Request", systemImage: isSending ? "hourglass" : "paperplane.fill")
                                    .font(.headline.weight(.black))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 15)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                            .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                            .disabled(!canSend)
                            .opacity(canSend ? 1 : 0.52)
                        }
                        .padding(18)
                        .pccCardStyle()

                        if userSessionStore.isSignedIn {
                            SupportPanel(title: "Your Requests", icon: "bubble.left.and.text.bubble.right.fill", defaultExpanded: true) {
                                if isLoadingRequests {
                                    ProgressView()
                                        .tint(PCCTheme.leafGreen)
                                } else if mySupportRequests.isEmpty {
                                    Text("No support requests yet. Messages you send will appear here with Support replies.")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(PCCTheme.text)
                                } else {
                                    VStack(spacing: 12) {
                                        ForEach(mySupportRequests.prefix(8)) { request in
                                            UserSupportRequestCard(request: request)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
                .pccBottomKeyboardInset(PCCKeyboardSpacing.standardBottomInset)
                .pccScrollableKeyboardDismiss()
                .pccDismissesKeyboardOnTap()
            }
            .navigationTitle("Support")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showAccountAccess) {
                AccountAccessSheet()
                    .environmentObject(userSessionStore)
            }
            .task(id: userSessionStore.session?.userID) {
                await loadMySupportRequests()
            }
            .refreshable {
                await loadMySupportRequests()
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }

    private func submitSupportRequest() {
        guard canSend else { return }

        Task {
            await MainActor.run {
                isSending = true
                errorMessage = nil
                supportRequestID = nil
            }

            do {
                await userSessionStore.refreshIfNeeded()
                guard let session = userSessionStore.session else {
                    throw UserAuthError.signInFailed
                }

                let trimmedReference = listingReference.trimmingCharacters(in: .whitespacesAndNewlines)
                let requestID = try await service.submitSupportRequest(
                    topic: topic.rawValue,
                    message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                    listingReference: trimmedReference.isEmpty ? nil : trimmedReference,
                    accessToken: session.accessToken
                )

                await MainActor.run {
                    supportRequestID = requestID
                    message = ""
                    listingReference = ""
                    isSending = false
                }
                await loadMySupportRequests()
            } catch {
                await MainActor.run {
                    errorMessage = error.pccUserFacingMessage
                    isSending = false
                }
            }
        }
    }

    @MainActor
    private func loadMySupportRequests() async {
        guard let session = userSessionStore.session else {
            mySupportRequests = []
            isLoadingRequests = false
            return
        }

        let requestedUserID = session.userID
        isLoadingRequests = mySupportRequests.isEmpty
        do {
            await userSessionStore.refreshIfNeeded()
            let activeSession = userSessionStore.session ?? session
            guard activeSession.userID == requestedUserID,
                  userSessionStore.session?.userID == requestedUserID else {
                mySupportRequests = []
                return
            }
            let loaded = try await service.fetchMySupportRequests(
                userID: activeSession.userID,
                accessToken: activeSession.accessToken
            )
            guard userSessionStore.session?.userID == requestedUserID else {
                mySupportRequests = []
                return
            }
            mySupportRequests = loaded
            isLoadingRequests = false
        } catch {
            guard userSessionStore.session?.userID == requestedUserID else { return }
            isLoadingRequests = false
        }
    }
}

struct UserSupportRequestCard: View {
    let request: SupportRequestRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.topic)
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("Reference \(request.id.uuidString.prefix(8).uppercased())")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text(request.status.settingsLabel)
                    .font(.caption.weight(.black))
                    .foregroundStyle(request.status.settingsTint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(request.status.settingsTint.opacity(0.10), in: Capsule())
            }

            if let listingReference = request.listingReference, !listingReference.isEmpty {
                Text("Listing \(listingReference)")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }

            Text(request.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .fixedSize(horizontal: false, vertical: true)

            if let supportNote = request.supportNote, !supportNote.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Support replied", systemImage: "arrowshape.turn.up.left.fill")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)

                    Text(supportNote)
                        .font(.body.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(PCCTheme.leafGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            Text(request.updatedAt.formatted(.dateTime.day().month().hour().minute()))
                .font(.caption.weight(.bold))
                .foregroundStyle(PCCTheme.text)
        }
        .padding(12)
        .background(PCCTheme.cream.opacity(0.66), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

private extension SupportRequestStatus {
    var settingsLabel: String {
        switch self {
        case .open: return "Open"
        case .inReview: return "In Review"
        case .closed: return "Closed"
        }
    }

    var settingsTint: Color {
        switch self {
        case .open: return PCCTheme.pohutukawaOrange
        case .inReview: return PCCTheme.leafGreen
        case .closed: return PCCTheme.text
        }
    }
}

/// t270: which part of the organisation screen a Settings row opens straight into.
enum BusinessPlansEntry: String, Identifiable {
    case dashboard
    case homePage
    case plans

    var id: String { rawValue }

    var navigationTitle: String {
        switch self {
        case .dashboard: return "Organisation"
        case .homePage: return "Set up Org Homepage"
        case .plans: return "Org's Subscriptions"
        }
    }
}

struct BusinessPlansScreen: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @EnvironmentObject private var pushNotificationStore: PushNotificationStore
    @EnvironmentObject private var purchaseService: StoreKitPurchaseService
    @Environment(\.dismiss) private var dismiss
    @State private var draft = BusinessProfileDraft()
    @State private var publicDraft = PublicMemberProfileDraft()
    @State private var serverConfirmedPublicDraft = PublicMemberProfileDraft()
    @State private var publicProfile: PublicBusinessProfileRecord?
    @State private var accountState = BusinessAccountState.empty
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var isPurchasing = false
    @State private var isCreatingAccountAndApplying = false
    @State private var message: String?
    @State private var showPublicMemberPage = false
    @State private var showHomePageEditor = false
    @State private var showSubscriptionPaymentSheet = false
    @State private var showValidation = false
    @State private var heroPickerItem: PhotosPickerItem?
    @State private var avatarPickerItem: PhotosPickerItem?
    @State private var heroPreviewImage: UIImage?
    @State private var avatarPreviewImage: UIImage?
    @State private var pendingHeroImageData: Data?
    @State private var pendingAvatarImageData: Data?
    @State private var isLoadingHeroImage = false
    @State private var isLoadingAvatarImage = false
    @State private var applicationEmail = ""
    @State private var applicationFullName = ""
    @State private var applicationPassword = ""
    @State private var applicationConfirmPassword = ""
    @State private var invalidMembershipFields: Set<String> = []
    @State private var accountValidationMessage: String?
    @State private var showMembershipSubmittedAlert = false
    @State private var membershipSubmittedMessage = ""
    @State private var automaticSubscriptionActivationKey: String?
    @State private var isAutomaticallyActivatingSubscription = false
    @State private var pendingPlanPayment: BusinessSubscriptionPlan?
    @State private var showPlanChangeConfirmation = false
    @State private var pendingPlanSelection: BusinessSubscriptionPlan?
    @State private var showPlanSelectionConfirmation = false
    @State private var didApplyEntry = false
    @State private var scrollTarget: String?
    // t302: an approved organisation's public changes wait for Support (live page keeps the old details).
    @State private var pendingOrgRevision: OrgProfileRevision?
    @State private var latestOrgRevision: OrgProfileRevision?
    let entry: BusinessPlansEntry
    let onNavigateCreate: () -> Void
    private let service: BusinessAccountManaging & MemberPublicProfileManaging = SupabaseEventService()
    private let subscriptionProcessor = SupabaseAppleBusinessSubscriptionService()
    private let revisionService: OrgProfileRevisionManaging = SupabaseEventService()

    init(entry: BusinessPlansEntry = .dashboard, onNavigateCreate: @escaping () -> Void = {}) {
        self.entry = entry
        self.onNavigateCreate = onNavigateCreate
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if entry == .homePage {
                    // t274: "Set up Org Homepage" opens the editor as the one and only screen (no sheet on a sheet).
                    homePageEditor
                } else {
                PCCScreenBackground()

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        membershipScreenContent
                        .padding(.horizontal, 16)
                        .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                        .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                    }
                        .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
                    .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
                    .pccScrollableKeyboardDismiss()
                    .pccOnChange(of: scrollTarget) { _, target in
                        guard let target else { return }
                        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .top) }
                    }
                }
                }
            }
            .navigationTitle(entry.navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .pccDismissesKeyboardOnTap()
            .pccKeyboardDoneToolbar {
                UIApplication.pccDismissKeyboard()
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    if entry != .homePage {
                        Button("Done") { dismiss() }
                            .font(.headline.weight(.bold))
                            .foregroundStyle(PCCTheme.leafGreen)
                    }
                }
            }
            .sheet(isPresented: $showPublicMemberPage) {
                if let profile = publicProfile, let userID = userSessionStore.session?.userID {
                    NavigationStack {
                        OrganiserEventsScreen(
                            organiserID: userID,
                            organiserName: profile.displayName,
                            profile: profile,
                            profileID: profile.id
                        )
                    }
                    .environmentObject(userSessionStore)
                } else {
                    MemberPageUnavailableSheet()
                }
            }
            .sheet(isPresented: $showHomePageEditor) {
                NavigationStack {
                    homePageEditor
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showSubscriptionPaymentSheet) {
                NavigationStack {
                    SubscriptionPaymentSheet(
                        summaryText: subscriptionSummaryText,
                        selectedPlan: accountState.profile?.selectedPlan ?? draft.selectedPlan,
                        activeSubscription: accountState.activeSubscription,
                        content: {
                            monthlyPlansContent
                        }
                    )
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .alert("Membership submitted", isPresented: $showMembershipSubmittedAlert) {
                Button("Done") {
                    dismiss()
                }
            }
            .alert("Change subscription plan?", isPresented: $showPlanChangeConfirmation, presenting: pendingPlanPayment) { plan in
                Button("Cancel", role: .cancel) {
                    pendingPlanPayment = nil
                }
                Button("Continue") {
                    Task { await performPlanPayment(plan) }
                }
            } message: { plan in
                Text("Paying for \(plan.title) makes it the active plan immediately. Existing published listings keep their previous plan coverage until that paid-through period ends; new listings and future limits use the new plan.")
            }
            .alert("Save this plan?", isPresented: $showPlanSelectionConfirmation, presenting: pendingPlanSelection) { plan in
                Button("No", role: .cancel) {
                    pendingPlanSelection = nil
                }
                Button("Yes") {
                    Task { await saveSelectedPlan(plan) }
                }
            } message: { plan in
                Text("Save \(plan.title) as the plan for this membership. You can then tap Pay to confirm it with Apple.")
            }
            .task {
                await loadBusinessAccount()
                await applyEntryIfNeeded()
                await purchaseService.loadProducts()
                await activatePurchasedSubscriptionIfReady()
            }
            .task(id: userSessionStore.session?.userID) {
                automaticSubscriptionActivationKey = nil
                await loadBusinessAccount()
                await activatePurchasedSubscriptionIfReady()
            }
            .pccOnChange(of: userSessionStore.session?.userID) { _, _ in
                clearAccountOwnedPresentationState()
            }
            .pccOnChange(of: purchaseService.state) { _, newState in
                guard case .awaitingBackendRetry(let productID) = newState else { return }
                Task { await retryBackendActivationIfReady(productID: productID) }
            }
            .pccOnChange(of: purchaseService.purchasedProductIDs) { _, _ in
                Task { await activatePurchasedSubscriptionIfReady() }
            }
            .pccOnChange(of: heroPickerItem) { _, item in
                Task { await loadMemberImage(from: item, kind: .hero) }
            }
            .pccOnChange(of: avatarPickerItem) { _, item in
                Task { await loadMemberImage(from: item, kind: .avatar) }
            }
        }
    }

    private var homePageEditor: some View {
        MemberHomePageEditorSheet(
            draft: $publicDraft,
            heroPickerItem: $heroPickerItem,
            avatarPickerItem: $avatarPickerItem,
            heroPreviewImage: heroPreviewImage,
            avatarPreviewImage: avatarPreviewImage,
            isLoadingHeroImage: isLoadingHeroImage,
            isLoadingAvatarImage: isLoadingAvatarImage,
            showValidation: showValidation,
            invalidMembershipFields: invalidMembershipFields,
            isSaving: isSaving,
            primaryButtonTitle: homePageActionTitle,
            heroImageRequest: memberImageRequest(path: publicDraft.heroImagePath),
            avatarImageRequest: memberImageRequest(path: publicDraft.avatarImagePath),
            hasUnsavedChanges: homePageHasUnsavedChanges,
            onDone: {
                Task { await finishHomePageSetup() }
            },
            onDiscard: {
                discardHomePageDraftChanges()
            },
            onRemoveHeroImage: {
                removeMemberImage(.hero)
            },
            onRemoveAvatarImage: {
                removeMemberImage(.avatar)
            },
            reviewNotice: orgReviewNotice
        )
    }

    private var membershipScreenContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if entry == .plans && userSessionStore.isSignedIn {
                // t274: Org's Subscriptions shows only the current status, when it renews, and the three
                // monthly plans (with Apple's auto-renew wording, Terms/Privacy links and Restore purchases).
                subscriptionPlanSummaryCard
                monthlyPlansCard
            } else {
            headerCard
            if shouldShowMemberProcessCard {
                memberProcessCard
            }

            membershipStageContent
            }

            if shouldShowStoreKitStatusCard {
                StoreKitStatusCard(state: purchaseService.state) {
                    Task { await purchaseService.loadProducts() }
                }
            }

            if let orgReviewNotice {
                OrgReviewStatusCard(text: orgReviewNotice, isPending: pendingOrgRevision != nil)
            }

            if let message {
                SettingsInfoMessage(icon: "info.circle", title: "Member page status", message: message)
            }
        }
    }

    private var orgReviewNotice: String? {
        if let pendingOrgRevision {
            return "Waiting for Support review: \(pendingOrgRevision.changedFieldSummary). Your public page keeps showing the current details until Support approves. The editor shows your changes."
        }
        if let latestOrgRevision, latestOrgRevision.status == "rejected",
           let reviewedAt = latestOrgRevision.reviewedAt, reviewedAt > Date().addingTimeInterval(-14 * 24 * 3600) {
            let why = latestOrgRevision.supportNote.map { " Support said: \($0)" } ?? ""
            return "Support didn't approve your last changes, so your page still shows the previous details.\(why)"
        }
        return nil
    }

    /// t302: loads the organisation's latest change and, while one is pending, shows the owner their submitted
    /// values in the editors (the live rows still hold the approved values).
    @MainActor
    private func loadOrgRevision(profileID: UUID, accessToken: String, context: UserAccountContext) async {
        let pending = try? await revisionService.fetchPendingOrgRevision(profileID: profileID, accessToken: accessToken)
        let latest = try? await revisionService.fetchLatestOrgRevision(profileID: profileID, accessToken: accessToken)
        guard userSessionStore.isCurrent(context) else { return }
        pendingOrgRevision = pending ?? nil
        latestOrgRevision = latest ?? nil
        guard let revision = pending ?? nil else { return }
        applyPendingBusinessChanges(revision.businessChanges)
        var overlaid = serverConfirmedPublicDraft
        OrgReviewCopy.apply(revision.publicChanges, to: &overlaid)
        publicDraft = overlaid
        serverConfirmedPublicDraft = overlaid
    }

    @MainActor
    private func applyPendingBusinessChanges(_ changes: [String: EventChangeValue]) {
        for (key, value) in changes {
            switch key {
            case "business_name": draft.name = value.stringValue ?? draft.name
            case "organisation_type": draft.organisationType = value.stringValue.flatMap(BusinessOrganisationType.init(rawValue:)) ?? draft.organisationType
            case "about": draft.about = value.stringValue ?? ""
            case "website": draft.website = value.stringValue ?? ""
            case "hero_image_url": draft.heroImageURL = value.stringValue ?? ""
            case "avatar_image_url": draft.avatarImageURL = value.stringValue ?? ""
            case "hero_image_position_x": draft.heroImagePositionX = value.doubleValue ?? draft.heroImagePositionX
            case "hero_image_position_y": draft.heroImagePositionY = value.doubleValue ?? draft.heroImagePositionY
            case "avatar_image_position_x": draft.avatarImagePositionX = value.doubleValue ?? draft.avatarImagePositionX
            case "avatar_image_position_y": draft.avatarImagePositionY = value.doubleValue ?? draft.avatarImagePositionY
            default: break
            }
        }
    }

    @ViewBuilder
    private var membershipStageContent: some View {
        if !userSessionStore.isSignedIn {
            unsignedMembershipAccountCard
            if canRevealUnsignedMembershipSteps {
                monthlyPlansCard
                unsignedMembershipDetailsCard
            } else {
                SettingsInfoMessage(
                    icon: "lock.open.fill",
                    title: "Start with your account",
                    message: "Enter a real email, a password of at least 6 characters, and a matching confirmation. Then choose your member plan and fill in the application."
                )
            }
        } else {
            memberDashboardCard
            if !userSessionStore.isEmailVerified {
                EmailVerificationRequiredCard(
                    email: userSessionStore.email,
                    title: "Email confirmation",
                    message: "You can submit the membership application now. Email confirmation may still be needed later for account recovery, payment receipts or publishing tools.",
                    resendAction: resendVerificationEmail,
                    refreshAction: refreshVerificationStatus
                )
            }
            if shouldShowFullPlanPicker {
                monthlyPlansCard
            }
            if accountState.profile?.memberStatus != .approved {
                profileCard
            }
            statusCard
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(PCCTheme.pohutukawaOrange)

            Text(headerTitle)
                .font(.system(size: 34, weight: .black, design: .serif))
                .foregroundStyle(PCCTheme.ink)

            Text(headerSubtitle)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)
        }
        .padding(20)
        .pccCardStyle()
    }

    private var headerTitle: String {
        if accountState.profile == nil { return "Create an Organisation" }
        switch entry {
        case .homePage: return "Set up Org Homepage"
        case .plans: return "Org's Subscriptions"
        case .dashboard: return "Your Organisation"
        }
    }

    private var headerSubtitle: String {
        if accountState.profile == nil {
            return "Register your Organisation. Support approves it, then you subscribe to list."
        }
        if !accountState.hasActiveOrganisationSubscription {
            return "Support approves your organisation first. You choose a monthly plan after that."
        }
        return "Manage your public page, subscription, listings and polls."
    }

    private var shouldShowMemberProcessCard: Bool {
        guard let profile = accountState.profile else { return true }
        return profile.memberStatus != .approved
    }

    private var shouldShowFullPlanPicker: Bool {
        accountState.profile?.memberStatus == .approved
    }

    private var homepageIsReady: Bool {
        !publicDraft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !publicDraft.areaScopeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var homePageActionTitle: String {
        guard accountState.profile != nil else { return "Set up your home page" }
        return homepageIsReady ? "Manage your home page" : "Set up your home page"
    }

    private var memberProcessCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How it works")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            VStack(alignment: .leading, spacing: 9) {
                MembershipStepRow(number: "1", title: "Sign in normally", message: "Use a regular app account first. Browsing, saving and reminders stay separate from membership.")
                MembershipStepRow(number: "2", title: "Register your Organisation", message: "Tell us who you represent and who is authorised to manage the membership. Public homepage details are set up separately.")
                MembershipStepRow(number: "3", title: "Wait for admin approval", message: "Your application shows as pending until Support approves it.")
                MembershipStepRow(number: "4", title: "Use Settings > Organisation", message: "After approval, finish your page, activate the subscription, publish listings and post Notices for followers.")
            }
        }
        .padding(18)
        .pccCardStyle()
    }

    private var unsignedMembershipAccountCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Create account to apply")
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text("Create the account that will manage this membership. These details help Coast Calendar assess and support the application.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)
            }

            BusinessTextField(
                title: "User name",
                text: $applicationFullName,
                required: true,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("accountFullName") ? "Enter the name we should greet you with." : nil
            )
            .textInputAutocapitalization(.words)

            BusinessTextField(
                title: "Email",
                text: $applicationEmail,
                required: true,
                keyboardType: .emailAddress,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("accountEmail") ? accountValidationMessage ?? "Enter a real email address." : nil
            )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            membershipSecureField(title: "Password", prompt: "At least 6 characters", text: $applicationPassword)
            membershipSecureField(title: "Confirm password", prompt: "Confirm password", text: $applicationConfirmPassword)

            if !applicationConfirmPassword.isEmpty, applicationPassword != applicationConfirmPassword {
                Label("Passwords do not match yet.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            } else if canRevealUnsignedMembershipSteps {
                Label("Account details ready. Choose a member plan next.", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
            }
        }
        .padding(18)
        .pccCardStyle()
    }

    private var memberDashboardCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(memberDashboardTitle)
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)
                    Text(memberDashboardSubtitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text(memberDashboardStage)
                    .font(.caption.weight(.black))
                    .foregroundStyle(memberDashboardTint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(memberDashboardTint.opacity(0.10), in: Capsule())
            }

            VStack(spacing: 10) {
                MemberDashboardActionRow(
                    icon: "person.text.rectangle.fill",
                    title: homePageActionTitle,
                    value: homepageIsReady ? "Public page ready" : "Add a public name and location",
                    tint: PCCTheme.leafGreen,
                    action: { showHomePageEditor = true }
                )

                if accountState.canSubmitAsOrganisation {
                    MemberDashboardActionRow(
                        icon: "plus.circle.fill",
                        title: "Create",
                        value: "Listings and polls live in the Create tab",
                        tint: PCCTheme.text,
                        action: {
                            dismiss()
                            onNavigateCreate()
                        }
                    )
                }
            }

            Text(memberDashboardMessage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(2)
        }
        .padding(18)
        .pccCardStyle()
    }

    private var subscriptionPlanSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Subscription plan")
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)
                    Text(subscriptionSummaryText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                if let active = accountState.activeSubscription, let plan = active.plan {
                    Text(plan.title)
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())
                }
            }

            if let active = accountState.activeSubscription {
                SubscriptionFactRow(title: "Status", value: active.status.capitalized)
                SubscriptionFactRow(title: active.status == "cancelled" ? "Active until" : "Renews or paid through", value: active.currentPeriodEnd?.formatted(date: .abbreviated, time: .omitted) ?? "Not available")
                SubscriptionFactRow(title: "Auto-renew", value: active.status == "cancelled" ? "Off" : "Managed by Apple")
            } else {
                SettingsInfoMessage(
                    icon: "creditcard.fill",
                    title: "No active subscription",
                    message: "After approval, choose a monthly plan below. Apple manages subscription changes and cancellation."
                )
            }
        }
        .padding(18)
        .pccCardStyle()
    }

    private var unsignedMembershipDetailsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Application details")
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text("Tell us who you represent and who is authorised to manage this member account. Your public homepage is set up separately after approval.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)
            }

            Text("Selected plan: \(draft.selectedPlan.title)")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.leafGreen)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())

            Text("Optional photos")
                .font(.subheadline.weight(.black))
                .foregroundStyle(PCCTheme.ink)
            Text("Add a banner and profile image now if you have them. They seed the public homepage after Support approves. You can skip this.")
                .font(.caption.weight(.medium))
                .foregroundStyle(PCCTheme.text)

            MemberImageEditorPanel(
                title: "Banner image",
                emptyTitle: "Add banner image (optional)",
                imageRequest: memberImageRequest(path: publicDraft.heroImagePath),
                previewImage: heroPreviewImage,
                pickerItem: $heroPickerItem,
                isLoading: isLoadingHeroImage,
                positionX: $publicDraft.heroImagePositionX,
                positionY: $publicDraft.heroImagePositionY,
                aspectRatio: 1.55,
                isCircular: false,
                showValidation: false,
                onRemove: { removeMemberImage(.hero) }
            )
            .frame(maxWidth: .infinity)
            .frame(height: 180)

            HStack {
                MemberImageEditorPanel(
                    title: "Profile image",
                    emptyTitle: "Add profile image (optional)",
                    imageRequest: memberImageRequest(path: publicDraft.avatarImagePath),
                    previewImage: avatarPreviewImage,
                    pickerItem: $avatarPickerItem,
                    isLoading: isLoadingAvatarImage,
                    positionX: $publicDraft.avatarImagePositionX,
                    positionY: $publicDraft.avatarImagePositionY,
                    aspectRatio: 1,
                    isCircular: true,
                    showValidation: false,
                    onRemove: { removeMemberImage(.avatar) }
                )
                .frame(width: 120, height: 120)
                Spacer()
            }

            BusinessTextField(
                title: "Organisation name",
                text: $draft.name,
                required: true,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("memberName") ? "Add the school, club, business, group or person represented." : nil
            )
            BusinessOrganisationTypePicker(
                selection: $draft.organisationType,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("organisationType") ? "Choose the type that best fits this membership." : nil
            )
            BusinessTextField(
                title: "Application contact email",
                text: $draft.email,
                required: true,
                keyboardType: .emailAddress,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("contactEmail") ? "Enter a valid email address, like name@example.co.nz." : nil
            )
            BusinessTextField(title: "Public contact person", text: $draft.contactName, required: true, showValidation: showValidation)
            BusinessTextField(title: "Application phone", text: $draft.phone, required: false, keyboardType: .phonePad, showValidation: showValidation)
            BusinessTextField(title: "Business, school or group address", text: $draft.address, required: false, showValidation: showValidation)
            BusinessWebsiteField(
                urlText: websiteInputBinding,
                showValidation: invalidMembershipFields.contains("website"),
                validationMessage: invalidMembershipFields.contains("website") ? "Add the website after https://www., like test.co.nz, or leave only the prefix." : nil
            )
            BusinessMultilineField(title: "Application note", text: $draft.about, prompt: "Tell Support enough to assess the application, including your connection to the organisation or member.")

            Button {
                Task { await createAccountAndSubmitMembership() }
            } label: {
                Label(isCreatingAccountAndApplying ? "Submitting" : "Submit to create account and apply for membership", systemImage: isCreatingAccountAndApplying ? "hourglass" : "checkmark.seal.fill")
                    .font(.headline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(PCCTheme.leafGreen)
            .disabled(isCreatingAccountAndApplying)
        }
        .padding(18)
        .pccCardStyle()
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
            Text("Member page editor")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)
                Spacer()
                if let profile = accountState.profile {
                    Text(profile.memberStatus.displayTitle)
                        .font(.caption.weight(.black))
                        .foregroundStyle(profile.memberStatus == .approved ? PCCTheme.leafGreen : PCCTheme.pohutukawaOrange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background((profile.memberStatus == .approved ? PCCTheme.leafGreen : PCCTheme.pohutukawaOrange).opacity(0.10), in: Capsule())
                }
            }

            Text("This becomes the live page locals see when they tap your host profile. Use the web member page editor for profile photo, hero photo and positioning so the page matches what locals will see.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(2)

            BusinessTextField(
                title: "Organisation name",
                text: $draft.name,
                required: true,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("memberName") ? "Add the school, club, business or group name." : nil
            )
            BusinessOrganisationTypePicker(
                selection: $draft.organisationType,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("organisationType") ? "Choose the type that best fits this membership." : nil
            )
            BusinessTextField(
                title: "Contact email",
                text: $draft.email,
                required: true,
                keyboardType: .emailAddress,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("contactEmail") ? "Enter a valid email address, like name@example.co.nz." : nil
            )
            BusinessTextField(title: "Public contact person", text: $draft.contactName, required: true, showValidation: showValidation)
            BusinessTextField(title: "Phone", text: $draft.phone, required: false, keyboardType: .phonePad, showValidation: showValidation)
            BusinessTextField(title: "Address", text: $draft.address, required: false, showValidation: showValidation)
            BusinessWebsiteField(
                urlText: websiteInputBinding,
                showValidation: invalidMembershipFields.contains("website"),
                validationMessage: invalidMembershipFields.contains("website") ? "Add the website after https://www., like test.co.nz, or leave only the prefix." : nil
            )
            BusinessMultilineField(title: "Bio", text: $draft.about, prompt: "What should locals know about this member?")

            Picker("Monthly plan", selection: $draft.selectedPlan) {
                ForEach(BusinessSubscriptionPlan.allCases) { plan in
                    Text("\(plan.title) \(plan.priceText)").tag(plan)
                }
            }
            .pickerStyle(.menu)
            .tint(PCCTheme.leafGreen)
            .padding(12)
            .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

            Button {
                Task { await saveProfile() }
            } label: {
                Label(isSaving ? "Saving" : accountState.profile == nil ? "Submit membership application" : "Save membership page", systemImage: "checkmark.seal.fill")
                    .font(.headline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(PCCTheme.leafGreen)
            .disabled(isSaving)

            if accountState.profile != nil {
                Button {
                    showPublicMemberPage = true
                } label: {
                    Label("Preview public member page", systemImage: "person.crop.rectangle.stack")
                        .font(.headline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(PCCTheme.pohutukawaOrange)
            }
        }
        .padding(18)
        .pccCardStyle()
    }

    private var noticesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "newspaper.fill")
                    .font(.title2.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Notices And Weekly Letters")
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)
                    Text("A lighter, safer tool than a blank document editor: choose a template, add words and photos, then publish to people who Belong to or follow your page.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(2)
                }
            }

            VStack(spacing: 9) {
                NoticeTemplateRow(
                    icon: "doc.text.image.fill",
                    title: "Weekly Letter",
                    message: "Best for schools, centres and clubs sending a regular update."
                )
                NoticeTemplateRow(
                    icon: "photo.on.rectangle.angled",
                    title: "Photo Update",
                    message: "Hero image, short story, caption and optional action."
                )
                NoticeTemplateRow(
                    icon: "pin.square.fill",
                    title: "Notice Board",
                    message: "Short community notices with date, location and contact."
                )
            }

            SettingsInfoMessage(
                icon: "checkmark.seal.fill",
                title: "Use the website for Notices",
                message: "Create weekly letters and member updates on coastcalendar.nz with fixed templates and image slots so they stay clean for people who Belong to your page."
            )
        }
        .padding(18)
        .pccCardStyle()
    }

    private var monthlyPlansCard: some View {
        monthlyPlansContent
            .padding(18)
            .pccCardStyle()
            .id("pcc-plans")
    }

    /// t270: a Settings row lands directly on its part of this screen (page editor or plan cards).
    @MainActor
    private func applyEntryIfNeeded() async {
        guard !didApplyEntry else { return }
        didApplyEntry = true
        switch entry {
        case .dashboard:
            break
        case .homePage, .plans:
            // t274: Set up Org Homepage is the editor itself; Org's Subscriptions shows the plans directly.
            break
        }
    }

    private var monthlyPlansContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Monthly member plans")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            Text(accountState.activeSubscription == nil
                 ? "Support approves your organisation first. You choose a monthly plan after that."
                 : "Changing plan replaces your current subscription and may start a new Apple charge. Confirm on the Apple sheet before you continue.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(2)

            ForEach(BusinessSubscriptionPlan.allCases) { plan in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(plan.title)
                                .font(.title3.weight(.black))
                                .foregroundStyle(PCCTheme.ink)
                            Text(plan.audience)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PCCTheme.text)
                        }
                        Spacer()
                        Text(purchaseService.businessProductSummary(for: plan)?.displayPrice ?? plan.priceText)
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.pohutukawaOrange)
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(plan.inclusions, id: \.self) { inclusion in
                            Label(inclusion, systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PCCTheme.text)
                        }
                    }

                    HStack(spacing: 8) {
                        Text(plan.tagText)
                            .font(.caption.weight(.black))
                            .foregroundStyle(draft.selectedPlan == plan ? .white : PCCTheme.leafGreen)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(draft.selectedPlan == plan ? PCCTheme.leafGreen : PCCTheme.leafGreen.opacity(0.10), in: Capsule())
                        Text("\(plan.activeListingLimit) active listing\(plan.activeListingLimit == 1 ? "" : "s") or poll\(plan.activeListingLimit == 1 ? "" : "s")")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PCCTheme.text)
                    }

                    planActionButtons(for: plan)
                }
                .padding(14)
                .background(draft.selectedPlan == plan ? PCCTheme.leafGreen.opacity(0.08) : .white.opacity(0.74), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                        .stroke(draft.selectedPlan == plan ? PCCTheme.leafGreen.opacity(0.45) : .clear, lineWidth: 1.5)
                }
            }

            subscriptionDisclosure
        }
    }

    /// t262: auto-renew disclosure, Terms/Privacy links and Restore purchases next to the plans (App Store Review 3.1.2).
    private var subscriptionDisclosure: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Plans are monthly subscriptions that renew automatically at the price shown unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID when you confirm the purchase, and each renewal is charged within the 24 hours before the period ends. Cancel any time in your iPhone Settings > your name > Subscriptions. Refunds are handled by Apple at reportaproblem.apple.com.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 18) {
                if let termsURL = URL(string: "https://coastcalendar.nz/terms") {
                    Link("Terms of Use", destination: termsURL)
                }
                if let privacyURL = URL(string: "https://coastcalendar.nz/privacy") {
                    Link("Privacy Policy", destination: privacyURL)
                }
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(PCCTheme.leafGreen)

            Button {
                Task { await purchaseService.restorePurchases() }
            } label: {
                Label("Restore purchases", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Checks your Apple ID for an existing Coast Calendar subscription")
        }
        .padding(.top, 4)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Current status")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            if let active = accountState.activeSubscription, let plan = active.plan {
                SettingsInfoMessage(icon: "checkmark.seal.fill", title: "\(plan.title) active", message: "Subscription status is \(active.status). Limit: \(active.activeListingLimit) active listing\(active.activeListingLimit == 1 ? "" : "s") or poll\(active.activeListingLimit == 1 ? "" : "s").")
            } else if let attention = accountState.subscriptionNeedingBackendAttention, attention.plan != nil {
                SettingsInfoMessage(icon: "exclamationmark.triangle.fill", title: "Publishing is not unlocked yet", message: "Apple has taken the payment, but publishing is not unlocked yet. Open Membership and try again, or contact Support.")
            } else if let profile = accountState.profile, profile.memberStatus == .pendingReview {
                SettingsInfoMessage(icon: "clock.badge.checkmark", title: "Application submitted", message: "Your membership application is pending review by Coast Calendar Support. We'll let you know when it has been reviewed.")
            } else if let profile = accountState.profile, profile.memberStatus == .approved {
                SettingsInfoMessage(icon: "checkmark.seal.fill", title: "Approved - finish your page", message: profile.supportNote ?? "Add or check your profile image, hero image, bio and contact details, then complete the selected monthly subscription to activate publishing access.")
            } else if let profile = accountState.profile, profile.memberStatus == .rejected {
                SettingsInfoMessage(icon: "exclamationmark.triangle.fill", title: "Needs changes", message: profile.rejectionReason ?? profile.supportNote ?? "Support requested changes before this member profile can be approved.")
            } else if let profile = accountState.profile, profile.memberStatus == .suspended {
                SettingsInfoMessage(icon: "pause.circle.fill", title: "Your organisation is suspended", message: [profile.suspensionReason ?? profile.supportNote, "Nothing can be changed or published until Support reinstates it. Contact Support from Settings."].compactMap { $0 }.joined(separator: " "))
            } else if let localPlan = BusinessSubscriptionPlan.allCases.first(where: { purchaseService.purchasedProductIDs.contains($0.productID) }) {
                SettingsInfoMessage(icon: "checkmark.circle.fill", title: "\(localPlan.title) purchased", message: "Apple reports this subscription active on this device. The app will verify it with the server and refresh publishing access.")
            } else {
                SettingsInfoMessage(icon: "checkmark.seal", title: "No member application", message: "Submit a member profile and selected plan for Support approval.")
            }

            if !accountState.sponsorRequests.isEmpty {
                ForEach(accountState.sponsorRequests.prefix(3)) { request in
                    HStack {
                        Text(FoundingSponsorPackage(rawValue: request.packageID)?.title ?? request.packageID)
                            .font(.caption.weight(.bold))
                        Spacer()
                        Text(request.status.capitalized)
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.pohutukawaOrange)
                    }
                }
            }
        }
        .padding(18)
        .pccCardStyle()
    }

    private var trimmedApplicationEmail: String {
        applicationEmail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canRevealUnsignedMembershipSteps: Bool {
        membershipValidationTrace(includeAccountEmail: true).accountEmailAccepted == true
        && applicationPassword.count >= 6
        && applicationPassword == applicationConfirmPassword
    }

    private var shouldShowStoreKitStatusCard: Bool {
        switch purchaseService.state {
        case .failed, .productsUnavailable:
            return true
        default:
            return false
        }
    }

    private var websiteInputBinding: Binding<String> {
        Binding(
            get: {
                draft.website.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "https://www."
                    : draft.website
            },
            set: { draft.website = $0 }
        )
    }

    private func membershipSecureField(title: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)

            SecureField(prompt, text: text)
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(PCCTheme.ink)
                .tint(PCCTheme.leafGreen)
                .padding(13)
                .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
    }

    @MainActor
    private func loadBusinessAccount() async {
        guard userSessionStore.session != nil else {
            clearAccountOwnedPresentationState()
            isLoading = false
            return
        }

        let requestContext = userSessionStore.captureAccountContext()
        isLoading = true
        defer { isLoading = false }

        await userSessionStore.refreshIfNeeded()
        guard let activeSession = userSessionStore.session,
              activeSession.userID == requestContext.userID else {
            clearAccountOwnedPresentationState()
            return
        }
        let activeContext = userSessionStore.captureAccountContext()

        do {
            let loaded = try await service.fetchBusinessAccount(userID: activeSession.userID, accessToken: activeSession.accessToken)
            guard userSessionStore.isCurrent(activeContext) else {
                return
            }
            accountState = loaded
#if DEBUG
            print("[Membership] loaded profileStatus=\(loaded.profile?.status ?? "none") selectedPlan=\(loaded.profile?.selectedPlanID ?? "none") subscriptions=\(loaded.subscriptions.map { "\($0.planID):\($0.status):start=\($0.currentPeriodStart?.description ?? "nil"):end=\($0.currentPeriodEnd?.description ?? "nil")" }.joined(separator: " | ")) active=\(loaded.activeSubscription?.planID ?? "none") attention=\(loaded.subscriptionNeedingBackendAttention?.planID ?? "none")")
#endif
            if let profile = loaded.profile {
                draft = BusinessProfileDraft(
                    name: profile.businessName,
                    organisationType: profile.organisationType,
                    contactName: profile.contactName ?? "",
                    email: profile.contactEmail,
                    phone: profile.phone ?? "",
                    address: profile.address ?? "",
                    website: profile.website ?? "",
                    about: profile.about ?? "",
                    areaScopeID: profile.areaScopeID,
                    selectedPlan: profile.selectedPlan,
                    heroImageURL: profile.heroImageURL ?? "",
                    avatarImageURL: profile.avatarImageURL ?? "",
                    heroImagePositionX: profile.heroImagePositionX,
                    heroImagePositionY: profile.heroImagePositionY,
                    avatarImagePositionX: profile.avatarImagePositionX,
                    avatarImagePositionY: profile.avatarImagePositionY,
                    notes: ""
                )
                await loadPublicMemberProfileDraft(
                    profileID: profile.id,
                    accessToken: activeSession.accessToken,
                    context: activeContext
                )
                await loadOrgRevision(profileID: profile.id, accessToken: activeSession.accessToken, context: activeContext)
            } else if draft.email.isEmpty {
                draft.email = activeSession.email ?? ""
                publicProfile = nil
                publicDraft = PublicMemberProfileDraft()
                serverConfirmedPublicDraft = PublicMemberProfileDraft()
                clearPendingMemberImages()
            }
        } catch {
            guard userSessionStore.isCurrent(activeContext) else { return }
            message = "Business account details could not be loaded: \(error.pccUserFacingMessage)"
        }
    }

    @MainActor
    private func clearAccountOwnedPresentationState() {
        accountState = .empty
        draft = BusinessProfileDraft()
        publicDraft = PublicMemberProfileDraft()
        serverConfirmedPublicDraft = PublicMemberProfileDraft()
        publicProfile = nil
        clearPendingMemberImages()
        showHomePageEditor = false
        showPublicMemberPage = false
        showSubscriptionPaymentSheet = false
        pendingPlanPayment = nil
        pendingPlanSelection = nil
        isSaving = false
        isPurchasing = false
        message = nil
    }

    @MainActor
    private func createAccountAndSubmitMembership() async {
        guard !isCreatingAccountAndApplying else { return }

        showValidation = true
        invalidMembershipFields = []
        accountValidationMessage = nil

        let accountTrace = membershipValidationTrace(includeAccountEmail: true)
        logMembershipValidationTrace(accountTrace, context: "createAccountAndSubmitMembership.account")

        guard accountTrace.accountEmailAccepted == true else {
            invalidMembershipFields.insert("accountEmail")
            accountValidationMessage = "Enter a valid email address, like name@example.co.nz."
            message = accountValidationMessage
            return
        }

        let trimmedAccountName = applicationFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedAccountName.count >= 2 else {
            invalidMembershipFields.insert("accountFullName")
            message = "Enter the name we should greet you with."
            return
        }

        guard applicationPassword.count >= 6 else {
            message = "Create a password with at least 6 characters."
            return
        }

        guard applicationPassword == applicationConfirmPassword else {
            message = "Passwords do not match yet."
            return
        }

        if draft.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.email = trimmedApplicationEmail
        }

        guard validateMembershipDetails() else {
            return
        }
        normalizeMembershipContactEmail()
        normalizeWebsiteDraft()

        isCreatingAccountAndApplying = true
        defer { isCreatingAccountAndApplying = false }

        do {
            try await userSessionStore.signUp(email: trimmedApplicationEmail, password: applicationPassword, fullName: applicationFullName)
        } catch UserAuthError.signUpNeedsConfirmation {
            applicationPassword = ""
            applicationConfirmPassword = ""
            invalidMembershipFields.insert("accountEmail")
            accountValidationMessage = "Check this email inbox to confirm your account, then sign in and submit the membership application."
            message = accountValidationMessage
            return
        } catch {
            handleAccountCreationError(error)
            return
        }

        applicationPassword = ""
        applicationConfirmPassword = ""

        await userSessionStore.refreshIfNeeded()

        guard let session = userSessionStore.session else {
            message = "Account created. Sign in, then submit the membership application."
            return
        }
        let requestContext = userSessionStore.captureAccountContext()

        do {
            let profile = try await service.upsertBusinessProfile(draft, ownerUserID: session.userID, accessToken: session.accessToken)
            guard userSessionStore.isCurrent(requestContext) else { return }
            accountState.profile = profile
            seedPublicDraftFromApplicationIfNeeded()
            if pendingHeroImageData != nil || pendingAvatarImageData != nil {
                await finishHomePageSetup()
            }
            await refreshMembershipApplicationAfterSave(profile: profile, session: session)
            let notificationsReady = await pushNotificationStore.prepareForMembershipDecisionNotifications(
                session: session,
                context: requestContext
            )
            guard userSessionStore.isCurrent(requestContext) else { return }
            finishMembershipSubmission(
                notificationsReady: notificationsReady,
                messagePrefix: "Account created and membership submitted.",
                emailVerificationNeeded: !session.isEmailVerified
            )
        } catch {
            handleMembershipSaveError(error)
        }
    }

    @MainActor
    private func saveProfile() async {
        if !userSessionStore.isEmailVerified,
           let profile = accountState.profile,
           profile.memberStatus == .approved {
            message = "Verify your email before editing an approved member page."
            return
        }
        showValidation = true
        guard validateMembershipDetails() else {
            return
        }
        normalizeMembershipContactEmail()
        normalizeWebsiteDraft()
        guard let session = userSessionStore.session else { return }
        isSaving = true
        defer { isSaving = false }
        let requestContext = userSessionStore.captureAccountContext()

        await userSessionStore.refreshIfNeeded()
        let activeSession = userSessionStore.session ?? session
        guard userSessionStore.isCurrent(requestContext),
              Optional(activeSession.userID) == requestContext.userID else { return }

        do {
            let profile = try await service.upsertBusinessProfile(draft, ownerUserID: activeSession.userID, accessToken: activeSession.accessToken)
            guard userSessionStore.isCurrent(requestContext) else { return }
            let wasFirstSubmission = accountState.profile == nil
            accountState.profile = profile
            await refreshMembershipApplicationAfterSave(profile: profile, session: activeSession)
            let notificationsReady = await pushNotificationStore.prepareForMembershipDecisionNotifications(
                session: activeSession,
                context: requestContext
            )
            guard userSessionStore.isCurrent(requestContext) else { return }
            if wasFirstSubmission {
                finishMembershipSubmission(
                    notificationsReady: notificationsReady,
                    messagePrefix: "Membership submitted.",
                    emailVerificationNeeded: !activeSession.isEmailVerified
                )
            } else {
                await loadOrgRevision(profileID: profile.id, accessToken: activeSession.accessToken, context: requestContext)
                message = pendingOrgRevision?.businessChanges.isEmpty == false
                    ? OrgReviewCopy.savedForReview
                    : "Member page saved."
            }
        } catch {
            handleMembershipSaveError(error)
        }
    }

    @MainActor
    private func finishMembershipSubmission(notificationsReady: Bool, messagePrefix: String, emailVerificationNeeded: Bool) {
        applicationEmail = ""
        applicationPassword = ""
        applicationConfirmPassword = ""
        invalidMembershipFields = []
        accountValidationMessage = nil
        showValidation = false

        let notificationLine = notificationsReady
            ? "You will get a notification when Support makes a decision."
            : "You will get an in-app notification when Support makes a decision. Turn on iPhone notifications if you also want an alert."
        let verificationLine = emailVerificationNeeded
            ? " You can confirm your email later if the app asks before payment or publishing."
            : ""
        let successMessage = "\(messagePrefix) \(notificationLine)\(verificationLine)"
        message = successMessage
        membershipSubmittedMessage = successMessage
        showMembershipSubmittedAlert = true
    }

    @MainActor
    private func refreshMembershipApplicationAfterSave(profile: BusinessProfileRecord, session: UserSession) async {
        do {
            let loaded = try await service.fetchBusinessAccount(userID: session.userID, accessToken: session.accessToken)
            guard loaded.profile != nil else {
                accountState.profile = profile
#if DEBUG
                print("[Membership] saved profile id=\(profile.id) but follow-up owner RPC returned no profile")
#endif
                return
            }
            accountState = loaded
        } catch {
            accountState.profile = profile
#if DEBUG
            print("[Membership] saved profile id=\(profile.id) but follow-up account refresh failed: \(error)")
#endif
        }
    }

    @MainActor
    private func loadPublicMemberProfileDraft(profileID: UUID, accessToken: String, context: UserAccountContext) async {
        do {
            let loadedPublicProfile = try await service.fetchOwnPublicProfileDraft(
                profileID: profileID,
                accessToken: accessToken
            )
            guard userSessionStore.isCurrent(context) else { return }
            publicProfile = loadedPublicProfile
            let loadedDraft = loadedPublicProfile.map(PublicMemberProfileDraft.init(profile:)) ?? PublicMemberProfileDraft()
            publicDraft = loadedDraft
            serverConfirmedPublicDraft = loadedDraft
            clearPendingMemberImages()
        } catch {
            guard userSessionStore.isCurrent(context) else { return }
            publicProfile = nil
            publicDraft = PublicMemberProfileDraft()
            serverConfirmedPublicDraft = PublicMemberProfileDraft()
            clearPendingMemberImages()
#if DEBUG
            print("[Membership] public profile draft refresh failed for profileID=\(profileID): \(error)")
#endif
            if accountState.profile != nil {
                message = "Member page details could not be refreshed. Your membership application status is still shown here."
            }
        }
    }

    @MainActor
    private func handleMembershipSaveError(_ error: Error) {
        let friendlyMessage = error.pccUserFacingMessage
        let lowercased = friendlyMessage.lowercased()
        let trace = membershipValidationTrace(includeAccountEmail: !userSessionStore.isSignedIn)
        logMembershipValidationTrace(trace, context: "handleMembershipSaveError")
        invalidMembershipFields = []
        accountValidationMessage = nil

        if trace.formIsValid,
           (lowercased.contains("permission")
            || lowercased.contains("access")
            || lowercased.contains("verify your email")
            || lowercased.contains("membership approval")
            || lowercased.contains("subscription state")
            || lowercased.contains("row-level security")) {
            message = "The application details look valid, but the application could not be saved. Support should check the membership application rule."
            return
        }

        if lowercased.contains("already has an account")
            || lowercased.contains("confirm your account")
            || lowercased.contains("session has expired")
            || (lowercased.contains("sign in") && !trace.formIsValid) {
            handleAccountCreationError(error)
            return
        }

        if lowercased.contains("organisation")
            || lowercased.contains("required field is missing")
            || lowercased.contains("required")
            || lowercased.contains("missing") {
            invalidMembershipFields = trace.blockingFields
            if invalidMembershipFields.contains("organisationType") {
                message = "Choose the organisation type before submitting."
                return
            }
        }

        if (lowercased.contains("email") || lowercased.contains("contact")),
           !trace.contactEmailAccepted {
            invalidMembershipFields.insert("contactEmail")
        }

        if lowercased.contains("website") || lowercased.contains("url") {
            invalidMembershipFields.insert("website")
        }

        if invalidMembershipFields.isEmpty,
           lowercased.contains("one field has a value the app cannot accept") || lowercased.contains("something in the form needs fixing") {
            invalidMembershipFields = trace.blockingFields
            message = trace.formIsValid
                ? "The application details look valid, but the application could not be saved. Support should check the membership application rule."
                : "The form needs one more required field before it can be saved."
            return
        }

        message = membershipUserFacingMessage(for: error, fallback: friendlyMessage)
    }

    private func membershipUserFacingMessage(for error: Error, fallback: String) -> String {
        let lowercased = fallback.lowercased()
        if lowercased.contains("out of step") || lowercased.contains("database") {
#if DEBUG
            print("[Membership] technical membership error hidden from applicant: \(error)")
#endif
            return "The membership service could not finish that request. Please try again now. If it keeps happening, Support can check your membership setup."
        }
        return fallback
    }

    @MainActor
    private func handleAccountCreationError(_ error: Error) {
        let friendlyMessage = error.pccUserFacingMessage
        invalidMembershipFields = ["accountEmail"]
        accountValidationMessage = friendlyMessage
        message = friendlyMessage
    }

    @MainActor
    private func validateMembershipDetails() -> Bool {
        let trace = membershipValidationTrace(includeAccountEmail: false)
        logMembershipValidationTrace(trace, context: "validateMembershipDetails")
        invalidMembershipFields = trace.blockingFields

        if invalidMembershipFields.contains("memberName") {
            message = "Add the member name before submitting."
            return false
        }

        if invalidMembershipFields.contains("organisationType") {
            message = "Choose the organisation type before submitting."
            return false
        }

        if invalidMembershipFields.contains("contactEmail") {
            message = "Enter a valid contact email for Support before submitting."
            return false
        }

        if invalidMembershipFields.contains("website") {
            message = "Fix the website field or leave it blank before submitting."
            return false
        }

        message = nil
        return true
    }

    private func membershipValidationTrace(includeAccountEmail: Bool) -> MembershipApplicationValidationTrace {
        MembershipApplicationValidationTrace.evaluate(
            accountEmail: includeAccountEmail ? applicationEmail : nil,
            draft: draft,
            websiteAccepted: isUsableWebsite(draft.website.trimmingCharacters(in: .whitespacesAndNewlines))
        )
    }

    private func logMembershipValidationTrace(_ trace: MembershipApplicationValidationTrace, context: String) {
#if DEBUG
        print("[MembershipValidation] context=\(context) rawAccountEmail=\(trace.rawAccountEmail ?? "nil") trimmedAccountEmail=\(trace.trimmedAccountEmail ?? "nil") accountEmailAccepted=\(trace.accountEmailAccepted.map(String.init(describing:)) ?? "nil") rawContactEmail=\(trace.rawContactEmail) trimmedContactEmail=\(trace.trimmedContactEmail) contactEmailAccepted=\(trace.contactEmailAccepted) organisationType=\(trace.payloadOrganisationType ?? "nil") formIsValid=\(trace.formIsValid) blockingFields=\(trace.blockingFields.sorted().joined(separator: ","))")
#endif
    }

    private func isUsableWebsite(_ website: String) -> Bool {
        let suffix = websiteSuffix(from: website)
        guard !suffix.isEmpty else { return true }
        guard !suffix.contains(" "),
              let host = suffix.split(separator: "/", maxSplits: 1).first,
              host.contains("."),
              !host.hasPrefix("."),
              !host.hasSuffix(".") else {
            return false
        }

        return true
    }

    private func normalizeWebsiteDraft() {
        draft.website = normalizedWebsiteURL(from: draft.website)
    }

    private func normalizeMembershipContactEmail() {
        draft.email = MembershipContactEmailValidator.normalized(draft.email)
    }

    private func normalizedWebsiteURL(from website: String) -> String {
        let suffix = websiteSuffix(from: website)
        guard !suffix.isEmpty else { return "" }
        return "https://www.\(suffix)"
    }

    private func websiteSuffix(from website: String) -> String {
        var value = website.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        for prefix in ["https://", "http://"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
            break
        }

        if value.hasPrefix("www.") {
            value.removeFirst(4)
        }

        while value.hasPrefix("/") {
            value.removeFirst()
        }

        return value
    }

    @MainActor
    private func purchaseSubscription(_ plan: BusinessSubscriptionPlan) async {
        guard userSessionStore.isEmailVerified else {
            message = "Verify your email before starting a subscription."
            return
        }
        guard draft.hasMinimumRequiredFields else {
            showValidation = true
            message = "Finish the required member page details before paying."
            return
        }
        if accountState.profile == nil {
            await saveProfile()
        }
        guard accountState.profile != nil else { return }
        guard accountState.canCompleteSubscription else {
            message = "Support must approve this member profile before you can complete the subscription."
            return
        }
        guard let session = userSessionStore.session else {
            message = "Your session expired. Please sign in again."
            return
        }

        isPurchasing = true
        defer { isPurchasing = false }
        await userSessionStore.refreshIfNeeded()
        let activeSession = userSessionStore.session ?? session

        do {
            guard let profile = accountState.profile else { return }
            let intent = AppleBusinessSubscriptionIntent(
                businessProfileID: profile.id,
                plan: plan,
                userID: activeSession.userID
            )
            let result: AppleBusinessSubscriptionBackendResult?
            if purchaseService.purchasedProductIDs.contains(plan.productID) {
                result = try await purchaseService.activateExistingBusinessSubscription(
                    plan,
                    intent: intent,
                    accessToken: activeSession.accessToken,
                    processor: subscriptionProcessor
                )
            } else {
                result = try await purchaseService.purchaseBusinessSubscription(
                    plan,
                    intent: intent,
                    accessToken: activeSession.accessToken,
                    processor: subscriptionProcessor
                )
            }
            if let result {
                message = subscriptionActivationMessage(for: result, plan: plan)
                await loadBusinessAccount()
                finishSubscriptionFlowIfActive(result)
            } else if purchaseService.state == .cancelled {
                message = "\(membershipApprovedPaymentPrefix(for: plan)) The subscription was cancelled and nothing was charged. Try payment again to activate publishing."
            } else if purchaseService.state == .pending {
                message = "\(membershipApprovedPaymentPrefix(for: plan)) Apple marked this subscription as pending. Publishing activates after the payment is confirmed."
            }
        } catch {
            message = "\(membershipApprovedPaymentPrefix(for: plan)) Payment was unsuccessful. Try again to activate publishing. \(error.pccUserFacingMessage)"
        }
    }

    @MainActor
    private func retryBackendActivationIfReady(productID: String) async {
        guard !isPurchasing,
              let plan = BusinessSubscriptionPlan.plan(forProductID: productID),
              userSessionStore.isEmailVerified,
              accountState.canCompleteSubscription,
              let profile = accountState.profile,
              let session = userSessionStore.session else {
            return
        }

        isPurchasing = true
        defer { isPurchasing = false }

        await userSessionStore.refreshIfNeeded()
        let activeSession = userSessionStore.session ?? session
        let intent = AppleBusinessSubscriptionIntent(
            businessProfileID: profile.id,
            plan: plan,
            userID: activeSession.userID
        )

        do {
            let result = try await purchaseService.activateExistingBusinessSubscription(
                plan,
                intent: intent,
                accessToken: activeSession.accessToken,
                processor: subscriptionProcessor
            )
            message = result.map { subscriptionActivationMessage(for: $0, plan: plan) } ?? "\(plan.title) is active."
            await loadBusinessAccount()
            if let result {
                finishSubscriptionFlowIfActive(result)
            }
        } catch {
            message = "Subscription activation needs a retry: \(error.pccUserFacingMessage)"
        }
    }

    @MainActor
    private func activatePurchasedSubscriptionIfReady() async {
        guard !isPurchasing,
              !isAutomaticallyActivatingSubscription,
              accountState.activeSubscription == nil,
              userSessionStore.isEmailVerified,
              accountState.canCompleteSubscription,
              let profile = accountState.profile,
              let session = userSessionStore.session else {
            return
        }

        let plan = profile.selectedPlan
        guard purchaseService.purchasedProductIDs.contains(plan.productID) else { return }

        let activationKey = "\(session.userID.uuidString)-\(profile.id.uuidString)-\(plan.productID)"
        guard automaticSubscriptionActivationKey != activationKey else { return }
        automaticSubscriptionActivationKey = activationKey

        isAutomaticallyActivatingSubscription = true
        defer { isAutomaticallyActivatingSubscription = false }

        message = "Apple purchase found. Activating your membership now."
        await userSessionStore.refreshIfNeeded()
        let activeSession = userSessionStore.session ?? session
        guard activeSession.userID == session.userID else { return }

        let intent = AppleBusinessSubscriptionIntent(
            businessProfileID: profile.id,
            plan: plan,
            userID: activeSession.userID
        )

        do {
            let result = try await purchaseService.activateExistingBusinessSubscription(
                plan,
                intent: intent,
                accessToken: activeSession.accessToken,
                processor: subscriptionProcessor
            )
            message = result.map { subscriptionActivationMessage(for: $0, plan: plan) } ?? "\(plan.title) is active."
            await loadBusinessAccount()
            if let result {
                finishSubscriptionFlowIfActive(result)
            }
        } catch {
            message = "Apple purchase was found, but membership activation needs a retry: \(error.pccUserFacingMessage)"
        }
    }

    private func canBuy(_ plan: BusinessSubscriptionPlan) -> Bool {
        accountState.profile != nil
        && accountState.canCompleteSubscription
        && accountState.profile?.selectedPlan == plan
        && (purchaseService.businessProductSummary(for: plan) != nil || purchaseService.purchasedProductIDs.contains(plan.productID))
        && userSessionStore.isEmailVerified
        && !isPurchasing
    }


    private func subscriptionActivationMessage(
        for result: AppleBusinessSubscriptionBackendResult,
        plan: BusinessSubscriptionPlan
    ) -> String {
        switch result.status {
        case .activated, .alreadyProcessed:
            return result.message ?? "\(plan.title) is active."
        case .rejected:
            let raw = (result.message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.localizedCaseInsensitiveContains("already linked") {
                return "This Apple subscription is already linked to another organisation on Coast Calendar. Publishing unlocks for the organisation that holds the plan. If you are testing, use a different Sandbox Apple ID, or ask Support to review the link."
            }
            if raw.localizedCaseInsensitiveContains("approved for this subscription plan") {
                return "Your organisation is approved, but its selected plan does not match this Apple product. Choose the matching plan before paying."
            }
            if raw.isEmpty {
                return "\(membershipApprovedPaymentPrefix(for: plan)) Subscription could not be activated."
            }
            return "\(membershipApprovedPaymentPrefix(for: plan)) \(raw)"
        }
    }

    private func membershipApprovedPaymentPrefix(for plan: BusinessSubscriptionPlan) -> String {
        guard accountState.profile?.memberStatus == .approved else {
            return "\(plan.title) payment could not be completed."
        }
        return "Your membership is approved, but \(plan.title) is not active yet."
    }

    @MainActor
    private func finishSubscriptionFlowIfActive(_ result: AppleBusinessSubscriptionBackendResult) {
        guard result.grantsCurrentAccess,
              accountState.activeSubscription != nil else { return }

        showSubscriptionPaymentSheet = false
        dismiss()
    }

    private func handlePlanTap(_ plan: BusinessSubscriptionPlan) {
        draft.selectedPlan = plan

        guard userSessionStore.isSignedIn else {
            message = "\(plan.title) selected. Fill in the member details below, then submit to create the account and apply."
            return
        }

        guard userSessionStore.isEmailVerified else {
            message = "\(plan.title) selected. Verify your email before submitting the membership application."
            return
        }

        guard accountState.profile != nil else {
            message = "\(plan.title) selected. Fill in the member details below, then submit for Support approval."
            return
        }

        guard accountState.profile?.selectedPlan == plan else {
            message = "\(plan.title) selected. Save your member page to update the requested plan."
            return
        }

        guard accountState.canCompleteSubscription else {
            message = "\(plan.title) selected. Payment unlocks after Support approves the membership."
            return
        }

        Task { await purchaseSubscription(plan) }
    }

    @MainActor
    private func payForSelectedPlan(_ plan: BusinessSubscriptionPlan) async {
        draft.selectedPlan = plan

        guard accountState.canCompleteSubscription, accountState.profile != nil else {
            handlePlanTap(plan)
            return
        }

        if let activePlan = accountState.activeSubscription?.plan,
           activePlan != plan {
            pendingPlanPayment = plan
            showPlanChangeConfirmation = true
            return
        }

        await performPlanPayment(plan)
    }

    @MainActor
    private func performPlanPayment(_ plan: BusinessSubscriptionPlan) async {
        pendingPlanPayment = nil
        draft.selectedPlan = plan
        // Do not block Apple Pay on a profile save. Charge first; server verify updates the plan.
        await purchaseSubscription(plan)
    }

    @MainActor
    private func promptSaveSelectedPlan(_ plan: BusinessSubscriptionPlan) {
        guard accountState.profile != nil else {
            draft.selectedPlan = plan
            message = "\(plan.title) selected. Fill in the member details below, then submit for Support approval."
            return
        }

        pendingPlanSelection = plan
        showPlanSelectionConfirmation = true
    }

    @MainActor
    private func saveSelectedPlan(_ plan: BusinessSubscriptionPlan) async {
        pendingPlanSelection = nil
        draft.selectedPlan = plan
        message = "Saving \(plan.title) as your membership plan."
        await saveProfile()

        if accountState.profile?.selectedPlan == plan {
            message = "\(plan.title) saved. Tap Pay to confirm with Apple."
        } else {
            message = "Apple has taken the payment, but publishing is not unlocked yet. Open Membership and try again, or contact Support."
        }
    }

    @ViewBuilder
    private func planActionButtons(for plan: BusinessSubscriptionPlan) -> some View {
        if accountState.canCompleteSubscription, accountState.profile != nil {
            if accountState.activeSubscription?.plan == plan {
                Label("Current plan", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            } else {
                Button {
                    Task { await payForSelectedPlan(plan) }
                } label: {
                    Label(paymentButtonTitle(for: plan), systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(PCCTheme.leafGreen)
                .disabled(isPurchasing || isSaving || !canPayForSelectedPlan(plan))
            }
        } else {
            Button {
                handlePlanTap(plan)
            } label: {
                Label(subscriptionButtonTitle(for: plan), systemImage: subscriptionButtonIcon(for: plan))
                    .font(.subheadline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(draft.selectedPlan == plan ? PCCTheme.leafGreen : PCCTheme.pohutukawaOrange)
            .disabled(isPurchasing || (accountState.canCompleteSubscription && !canBuy(plan) && accountState.profile?.selectedPlan == plan))
        }
    }

    private func canPayForSelectedPlan(_ plan: BusinessSubscriptionPlan) -> Bool {
        userSessionStore.isEmailVerified
        && accountState.canCompleteSubscription
        && (purchaseService.businessProductSummary(for: plan) != nil || purchaseService.purchasedProductIDs.contains(plan.productID))
    }

    private func paymentButtonTitle(for plan: BusinessSubscriptionPlan) -> String {
        if purchaseService.purchasedProductIDs.contains(plan.productID) {
            return accountState.activeSubscription?.productID == plan.productID ? "Active" : "Activate subscription"
        }
        let price = purchaseService.businessProductSummary(for: plan)?.displayPrice ?? plan.priceText
        return "Pay \(price)"
    }

    private func subscriptionButtonTitle(for plan: BusinessSubscriptionPlan) -> String {
        if purchaseService.purchasedProductIDs.contains(plan.productID) {
            return accountState.activeSubscription?.productID == plan.productID ? "Active" : "Activate subscription"
        }
        if !userSessionStore.isSignedIn {
            return draft.selectedPlan == plan ? "Selected - create account" : "Choose this plan"
        }
        if !userSessionStore.isEmailVerified {
            return draft.selectedPlan == plan ? "Selected - verify email" : "Choose this plan"
        }
        if accountState.profile == nil {
            return draft.selectedPlan == plan ? "Selected - fill details" : "Choose this plan"
        }
        if accountState.profile?.selectedPlan != plan {
            return draft.selectedPlan == plan ? "Save to change plan" : "Choose this plan"
        }
        if !accountState.canCompleteSubscription {
            return "Selected - waiting for approval"
        }
        guard let product = purchaseService.businessProductSummary(for: plan) else {
            return "App Store product unavailable"
        }
        return "Subscribe \(product.displayPrice)"
    }

    private func subscriptionButtonIcon(for plan: BusinessSubscriptionPlan) -> String {
        if accountState.canCompleteSubscription, accountState.profile?.selectedPlan == plan {
            return "arrow.triangle.2.circlepath.circle.fill"
        }
        return draft.selectedPlan == plan ? "checkmark.circle.fill" : "circle"
    }

    private var subscriptionSummaryText: String {
        if let active = accountState.activeSubscription, let plan = active.plan {
            if active.status == "cancelled", let end = active.currentPeriodEnd {
                return "Cancelled. Access remains active until \(end.formatted(date: .abbreviated, time: .omitted))."
            }
            if let end = active.currentPeriodEnd {
                return "\(plan.title) active until \(end.formatted(date: .abbreviated, time: .omitted))."
            }
            return "\(plan.title) \(active.status)."
        }

        if let attention = accountState.subscriptionNeedingBackendAttention, attention.plan != nil {
            return "Apple has taken the payment, but publishing is not unlocked yet. Open Membership and try again, or contact Support."
        }

        if accountState.profile?.memberStatus == .approved {
            return "Approved with no active subscription."
        }

        return "Choose a plan for Support to review with your application."
    }

    private var memberDashboardTitle: String {
        if accountState.profile?.memberStatus == .approved {
            return "Your Organisation"
        }
        return "Complete your membership"
    }

    private var memberDashboardSubtitle: String {
        if accountState.canReleaseToBoard {
            return "Your Organisation can list on the public board."
        }
        if accountState.canSubmitAsOrganisation {
            return "Your Organisation can create listings and polls."
        }
        return "Finish these steps to unlock Organisation listing tools."
    }

    private var memberDashboardMessage: String {
        guard let profile = accountState.profile else {
            return "Register your Organisation to list on Coast Calendar."
        }

        switch profile.memberStatus {
        case .pendingReview:
            return "Application submitted. Pending review by Coast Calendar Support."
        case .approved:
            if accountState.subscriptionNeedingBackendAttention != nil {
                return "Apple has taken the payment, but publishing is not unlocked yet. Open Membership and try again, or contact Support."
            }
            if accountState.activeSubscription == nil {
                return homepageIsReady
                ? "Public page is ready. Choose a plan below to unlock Create."
                : "Membership is approved. Add a public name and location, then choose a plan to unlock Create."
            }
            return homepageIsReady ? "Your member tools are ready." : "Set up your home page so locals can see who you are."
        case .rejected:
            return profile.rejectionReason ?? profile.supportNote ?? "Support needs changes before this membership can be approved."
        case .suspended:
            return [profile.suspensionReason ?? profile.supportNote, "Your organisation is suspended. Contact Support to have it reinstated."].compactMap { $0 }.joined(separator: " ")
        case .archived:
            return "This membership record is archived."
        }
    }


    private func seedPublicDraftFromApplicationIfNeeded() {
        if publicDraft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.displayName = draft.name
        }
        if publicDraft.areaScopeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.areaScopeID = draft.areaScopeID
        }
        if publicDraft.publicContactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.publicContactName = draft.contactName
        }
        if publicDraft.publicContactEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.publicContactEmail = draft.email
        }
        if publicDraft.publicPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.publicPhone = draft.phone
        }
        if publicDraft.publicAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.publicAddress = draft.address
        }
        if publicDraft.publicWebsite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.publicWebsite = draft.website
        }
        if publicDraft.bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            publicDraft.bio = draft.about
        }
    }

    @MainActor
    private func finishHomePageSetup() async {
        guard let session = userSessionStore.session,
              let profile = accountState.profile else {
            message = "Sign in again before saving your member page."
            return
        }
        let profileID = profile.id
        let userID = profile.ownerUserID
        let requestContext = userSessionStore.captureAccountContext()

        showValidation = true
        guard validateHomepageDetails() else { return }

        isSaving = true
        defer { isSaving = false }
        let previousHeroPath = serverConfirmedPublicDraft.heroImagePath
        let previousAvatarPath = serverConfirmedPublicDraft.avatarImagePath
        var uploadedImagePaths: [String] = []
        var savedProfileBeforeConfirmation: PublicBusinessProfileRecord?
        do {
            var draftToSave = publicDraft
            if let pendingHeroImageData {
                let path = try await service.uploadMemberProfileImage(
                    data: pendingHeroImageData,
                    mimeType: "image/jpeg",
                    kind: "hero",
                    userID: userID,
                    accessToken: session.accessToken
                )
                uploadedImagePaths.append(path)
                draftToSave.heroImagePath = path
            }
            if let pendingAvatarImageData {
                let path = try await service.uploadMemberProfileImage(
                    data: pendingAvatarImageData,
                    mimeType: "image/jpeg",
                    kind: "avatar",
                    userID: userID,
                    accessToken: session.accessToken
                )
                uploadedImagePaths.append(path)
                draftToSave.avatarImagePath = path
            }

            let saved = try await service.saveOwnPublicProfileDraft(
                profileID: profileID,
                draft: draftToSave,
                accessToken: session.accessToken
            )
            savedProfileBeforeConfirmation = saved
            guard userSessionStore.isCurrent(requestContext) else { return }
            let confirmed = try await service.confirmOwnPublicContact(
                profileID: profileID,
                revision: saved.publicContactRevision,
                accessToken: session.accessToken
            )
            guard userSessionStore.isCurrent(requestContext) else { return }
            applySavedPublicProfile(confirmed)
            await loadOrgRevision(profileID: profileID, accessToken: session.accessToken, context: requestContext)
            if pendingOrgRevision?.publicChanges.isEmpty == false {
                // t302: held for Support. The live page still uses the old photos, so nothing is deleted.
                message = OrgReviewCopy.savedForReview
            } else {
                await retireReplacedMemberImages(
                    previousHeroPath: previousHeroPath,
                    previousAvatarPath: previousAvatarPath,
                    savedDraft: PublicMemberProfileDraft(profile: confirmed),
                    accessToken: session.accessToken
                )
                message = confirmed.publishedAt == nil
                    ? "Your public home page details are saved and confirmed. Publication remains server-controlled."
                    : "Your public home page details are saved."
            }
            showHomePageEditor = false
            if entry == .homePage { dismiss() }
        } catch {
            guard userSessionStore.isCurrent(requestContext) else { return }
            if let savedProfileBeforeConfirmation {
                applySavedPublicProfile(savedProfileBeforeConfirmation)
                message = "Your home page was saved, but contact confirmation needs another try before publication can be requested."
            } else {
                await cleanupUploadedMemberImages(uploadedImagePaths, accessToken: session.accessToken)
                message = "Your public home page could not be saved. Your edits are still here so you can try again."
            }
        }
    }

    @MainActor
    private func applySavedPublicProfile(_ profile: PublicBusinessProfileRecord) {
        publicProfile = profile
        let savedDraft = PublicMemberProfileDraft(profile: profile)
        publicDraft = savedDraft
        serverConfirmedPublicDraft = savedDraft
        clearPendingMemberImages()
    }

    @MainActor
    private func discardHomePageDraftChanges() {
        publicDraft = serverConfirmedPublicDraft
        clearPendingMemberImages()
        message = nil
    }

    @MainActor
    private func removeMemberImage(_ kind: MemberProfileImageKind) {
        switch kind {
        case .hero:
            publicDraft.heroImagePath = nil
            heroPreviewImage = nil
            pendingHeroImageData = nil
            heroPickerItem = nil
        case .avatar:
            publicDraft.avatarImagePath = nil
            avatarPreviewImage = nil
            pendingAvatarImageData = nil
            avatarPickerItem = nil
        }
    }

    @MainActor
    private func clearPendingMemberImages() {
        heroPickerItem = nil
        avatarPickerItem = nil
        heroPreviewImage = nil
        avatarPreviewImage = nil
        pendingHeroImageData = nil
        pendingAvatarImageData = nil
    }

    @MainActor
    private func cleanupUploadedMemberImages(_ paths: [String], accessToken: String) async {
        for path in paths {
            do {
                try await service.deleteMemberProfileImage(path: path, accessToken: accessToken)
            } catch {
#if DEBUG
                print("[Membership] uploaded member image cleanup failed for path=\(path): \(error)")
#endif
            }
        }
    }

    @MainActor
    private func retireReplacedMemberImages(
        previousHeroPath: String?,
        previousAvatarPath: String?,
        savedDraft: PublicMemberProfileDraft,
        accessToken: String
    ) async {
        let retiredPaths = Set([previousHeroPath, previousAvatarPath].compactMap { path -> String? in
            guard let path,
                  path != savedDraft.heroImagePath,
                  path != savedDraft.avatarImagePath else {
                return nil
            }
            return path
        })

        for path in retiredPaths {
            do {
                try await service.deleteMemberProfileImage(path: path, accessToken: accessToken)
            } catch {
#if DEBUG
                print("[Membership] retired member image cleanup failed for path=\(path): \(error)")
#endif
            }
        }
    }

    private var homePageHasUnsavedChanges: Bool {
        publicDraft != serverConfirmedPublicDraft
        || pendingHeroImageData != nil
        || pendingAvatarImageData != nil
    }

    private func memberImageRequest(path: String?) -> URLRequest? {
        service.memberProfileImageRequest(path: path, accessToken: userSessionStore.session?.accessToken)
    }

    @MainActor
    private func validateHomepageDetails() -> Bool {
        invalidMembershipFields = []

        let displayName = publicDraft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let contactEmail = publicDraft.publicContactEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let areaScopeID = publicDraft.areaScopeID.trimmingCharacters(in: .whitespacesAndNewlines)
        if displayName.isEmpty { invalidMembershipFields.insert("memberName") }
        if !contactEmail.isEmpty,
           !MembershipContactEmailValidator.isUsable(contactEmail) {
            invalidMembershipFields.insert("contactEmail")
        }
        if areaScopeID.isEmpty { invalidMembershipFields.insert("areaScope") }
        if invalidMembershipFields.isEmpty { return true }
        message = "Add a public name and location, then check any optional contact details before tapping Done."
        return false
    }

    @MainActor
    private func loadMemberImage(from item: PhotosPickerItem?, kind: MemberProfileImageKind) async {
        guard let item else { return }
        switch kind {
        case .hero: isLoadingHeroImage = true
        case .avatar: isLoadingAvatarImage = true
        }
        defer {
            switch kind {
            case .hero:
                heroPickerItem = nil
                isLoadingHeroImage = false
            case .avatar:
                avatarPickerItem = nil
                isLoadingAvatarImage = false
            }
        }

        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let photo = compressedMemberPhoto(from: data),
                  let image = UIImage(data: photo.data) else {
                message = "That image could not be prepared. Please choose another photo."
                return
            }

            switch kind {
            case .hero:
                pendingHeroImageData = photo.data
                heroPreviewImage = image
            case .avatar:
                pendingAvatarImageData = photo.data
                avatarPreviewImage = image
            }
        } catch {
            message = "That image could not be loaded. Please choose another photo."
        }
    }

    private func compressedMemberPhoto(from data: Data) -> ListingPhotoUpload? {
        guard let image = UIImage(data: data) else { return nil }

        let maxDimension: CGFloat = 1800
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let resized = renderer.image { _ in
            UIColor.white.setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: targetSize)).fill()
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        guard let compressed = resized.jpegData(compressionQuality: 0.82) else { return nil }
        return ListingPhotoUpload(id: UUID(), data: compressed, width: Int(targetSize.width.rounded()), height: Int(targetSize.height.rounded()), mimeType: "image/jpeg")
    }

    private var memberDashboardStage: String {
        guard let profile = accountState.profile else { return "Apply" }
            if let active = accountState.activeSubscription, active.plan != nil {
            return "Live"
        }
        if accountState.subscriptionNeedingBackendAttention != nil {
            return "Check payment"
        }
        switch profile.memberStatus {
        case .pendingReview:
            return "Pending"
        case .approved:
            return "Approved"
        case .rejected:
            return "Needs changes"
        case .suspended:
            return "Suspended"
        case .archived:
            return "Archived"
        }
    }

    private var memberDashboardTint: Color {
        guard let profile = accountState.profile else { return PCCTheme.pohutukawaOrange }
        if accountState.activeSubscription?.plan != nil { return PCCTheme.leafGreen }
        if accountState.subscriptionNeedingBackendAttention != nil { return PCCTheme.pohutukawaOrange }
        switch profile.memberStatus {
        case .approved:
            return PCCTheme.leafGreen
        case .pendingReview:
            return PCCTheme.pohutukawaOrange
        case .rejected, .suspended, .archived:
            return PCCTheme.text
        }
    }

    @MainActor
    private func resendVerificationEmail() async {
        do {
            try await userSessionStore.resendVerificationEmail()
            message = "Open the link in your email, then tap Check again."
        } catch {
            message = error.pccUserFacingMessage
        }
    }

    @MainActor
    private func refreshVerificationStatus() async {
        do {
            try await userSessionStore.refreshNow()
            message = userSessionStore.isEmailVerified
                ? "Email verified. Member page tools are available."
                : "Still waiting for email confirmation."
        } catch {
            message = "Could not refresh account status. Please sign in again."
        }
    }
}

enum MemberProfileImageKind {
    case hero
    case avatar
}

struct MemberHomePageEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var draft: PublicMemberProfileDraft
    @Binding var heroPickerItem: PhotosPickerItem?
    @Binding var avatarPickerItem: PhotosPickerItem?
    let heroPreviewImage: UIImage?
    let avatarPreviewImage: UIImage?
    let isLoadingHeroImage: Bool
    let isLoadingAvatarImage: Bool
    let showValidation: Bool
    let invalidMembershipFields: Set<String>
    let isSaving: Bool
    let primaryButtonTitle: String
    let heroImageRequest: URLRequest?
    let avatarImageRequest: URLRequest?
    let hasUnsavedChanges: Bool
    let onDone: () -> Void
    let onDiscard: () -> Void
    let onRemoveHeroImage: () -> Void
    let onRemoveAvatarImage: () -> Void
    var reviewNotice: String? = nil
    @State private var showDiscardConfirmation = false

    private let locationCatalog = LocationCatalog.local

    var body: some View {
        ZStack {
            PCCScreenBackground()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if let reviewNotice {
                        OrgReviewStatusCard(text: reviewNotice, isPending: true)
                    } else {
                        Label("Changes to an approved organisation's page are checked by Support before they go live.", systemImage: "checkmark.shield")
                            .font(.caption.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                            .pccOnWallpaper(.body)
                    }

                    previewHeader

                    Button(action: onDone) {
                        Label(isSaving ? "Saving" : "Save changes", systemImage: isSaving ? "hourglass" : "checkmark.seal.fill")
                            .font(.headline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PCCTheme.leafGreen)
                    .disabled(isSaving || isLoadingHeroImage || isLoadingAvatarImage)
                }
                .padding(.horizontal, 16)
                .padding(.top, 74)
                .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
            }
                .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            .pccScrollableKeyboardDismiss()
            .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
        }
        .navigationTitle(primaryButtonTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .pccTopBarLeading) {
                Button("Close") {
                    if hasUnsavedChanges {
                        showDiscardConfirmation = true
                    } else {
                        dismiss()
                    }
                }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
            }
        }
        .confirmationDialog(
            "Discard unsaved home page changes?",
            isPresented: $showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button("Discard changes", role: .destructive) {
                onDiscard()
                dismiss()
            }
            Button("Keep editing", role: .cancel) {}
        }
        .pccDismissesKeyboardOnTap()
        .pccKeyboardDoneToolbar {
            UIApplication.pccDismissKeyboard()
        }
    }

    private var previewHeader: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                MemberImageEditorPanel(
                    title: "Banner image",
                    emptyTitle: "Add banner image",
                    imageRequest: heroImageRequest,
                    previewImage: heroPreviewImage,
                    pickerItem: $heroPickerItem,
                    isLoading: isLoadingHeroImage,
                    positionX: $draft.heroImagePositionX,
                    positionY: $draft.heroImagePositionY,
                    aspectRatio: 1.55,
                    isCircular: false,
                    showValidation: showValidation && invalidMembershipFields.contains("heroImage"),
                    onRemove: onRemoveHeroImage
                )
                .frame(maxWidth: .infinity)
                .frame(height: 248)

                HStack(alignment: .bottom) {
                    MemberImageEditorPanel(
                        title: "Profile image",
                        emptyTitle: "Add profile image",
                        imageRequest: avatarImageRequest,
                        previewImage: avatarPreviewImage,
                        pickerItem: $avatarPickerItem,
                        isLoading: isLoadingAvatarImage,
                        positionX: $draft.avatarImagePositionX,
                        positionY: $draft.avatarImagePositionY,
                        aspectRatio: 1,
                        isCircular: true,
                        showValidation: showValidation && invalidMembershipFields.contains("avatarImage"),
                        onRemove: onRemoveAvatarImage
                    )
                    .frame(width: 152, height: 152)
                    .offset(y: 76)

                    Spacer()
                }
                .padding(.leading, 24)
            }
            .zIndex(1)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Color.clear
                        .frame(width: 166, height: 1)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Member or organisation name" : draft.displayName)
                            .font(.title2.weight(.black))
                            .foregroundStyle(PCCTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(selectedLocationName)
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.pohutukawaOrange)
                    }
                    .padding(.bottom, 8)

                    Spacer(minLength: 0)
                }
                .padding(.top, 18)

            Text(draft.bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Your bio will appear here." : draft.bio)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

                Label("These are the public homepage details locals will see. They can be different from the private application details Coast Calendar uses for assessment and support.", systemImage: "eye.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .lineSpacing(2)
                    .padding(12)
                    .background(PCCTheme.leafGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                editableDetailsSection
            }
            .padding(.horizontal, 18)
            .padding(.top, 70)
            .padding(.bottom, 18)
            .background(.white.opacity(0.84))
        }
        .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                .stroke(PCCTheme.ink.opacity(0.08), lineWidth: 1)
        }
    }

    private var editableDetailsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            BusinessTextField(
                title: "Member or organisation name",
                text: $draft.displayName,
                required: true,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("memberName") ? "Add the name locals should see." : nil
            )

            BusinessTextField(
                title: "Public contact name",
                text: $draft.publicContactName,
                required: false,
                showValidation: showValidation
            )

            BusinessTextField(
                title: "Phone",
                text: $draft.publicPhone,
                required: false,
                keyboardType: .phonePad,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("phone") ? "Add a phone number for this page." : nil
            )

            BusinessTextField(
                title: "Email",
                text: $draft.publicContactEmail,
                required: false,
                keyboardType: .emailAddress,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("contactEmail") ? "Add a public contact email." : nil
            )

            BusinessTextField(
                title: "Address",
                text: $draft.publicAddress,
                required: false,
                showValidation: showValidation,
                validationMessage: invalidMembershipFields.contains("address") ? "Add the member address or service address." : nil
            )

            BusinessTextField(
                title: "Location description",
                text: $draft.publicLocationText,
                required: false,
                showValidation: showValidation
            )

            BusinessTextField(
                title: "Website",
                text: $draft.publicWebsite,
                required: false,
                keyboardType: .URL,
                showValidation: showValidation
            )

            Picker("Location", selection: $draft.areaScopeID) {
                ForEach(memberHomeLocationScopes) { scope in
                    Text(scope.displayTitle).tag(scope.id)
                }
            }
            .pickerStyle(.menu)
            .tint(PCCTheme.leafGreen)
            .padding(12)
            .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

            if showValidation && invalidMembershipFields.contains("areaScope") {
                Label("Choose the area shown on this page.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            }

            BusinessMultilineField(
                title: "Bio",
                text: $draft.bio,
                prompt: "Describe your organisation, club, school, marae, community group, service or business."
            )
            if showValidation && invalidMembershipFields.contains("about") {
                Label("Add a bio for the public page.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            }
        }
        .padding(.top, 6)
    }

    private var selectedLocationName: String {
        locationCatalog.scope(id: draft.areaScopeID)?.displayTitle ?? "New Zealand"
    }

    private var memberHomeLocationScopes: [LocationScope] {
        let scopes = locationCatalog.listingInputScopes
        guard !scopes.contains(where: { $0.id == draft.areaScopeID }),
              let current = locationCatalog.scope(id: draft.areaScopeID) else {
            return scopes
        }
        return [current] + scopes
    }
}

struct MemberImageEditorPanel: View {
    let title: String
    let emptyTitle: String
    let imageRequest: URLRequest?
    let previewImage: UIImage?
    @Binding var pickerItem: PhotosPickerItem?
    let isLoading: Bool
    @Binding var positionX: Double
    @Binding var positionY: Double
    let aspectRatio: CGFloat
    let isCircular: Bool
    let showValidation: Bool
    let onRemove: () -> Void
    @GestureState private var dragOffset: CGSize = .zero
    @State private var remoteImage: UIImage?
    @State private var isLoadingRemoteImage = false

    var body: some View {
        ZStack {
            PhotosPicker(selection: $pickerItem, matching: .images) {
                framedImage
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            .accessibilityHint(Text(hasImage ? "Choose a replacement image." : "Choose an image."))

            if hasImage && !isLoading {
                Label(dragPrompt, systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                    .font((isCircular ? Font.caption2 : Font.caption).weight(.black))
                    .foregroundStyle(.white)
                    .lineLimit(isCircular ? 1 : 2)
                    .minimumScaleFactor(0.72)
                    .padding(.horizontal, isCircular ? 9 : 13)
                    .padding(.vertical, isCircular ? 6 : 8)
                    .background(.black.opacity(0.50), in: Capsule())
            }

            VStack {
                Spacer()

                HStack(spacing: 10) {
                    Spacer()

                    if hasImage {
                        Button(role: .destructive) {
                            onRemove()
                        } label: {
                            Image(systemName: "trash")
                                .font(.headline.weight(.black))
                                .frame(width: controlSize, height: controlSize)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(PCCTheme.pohutukawaRed)
                        .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .accessibilityLabel(Text("Remove \(title.lowercased())"))

                        Button {
                            positionX = 50
                            positionY = 50
                        } label: {
                            Image(systemName: "scope")
                                .font(.headline.weight(.black))
                                .frame(width: controlSize, height: controlSize)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(PCCTheme.text)
                        .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .accessibilityLabel(Text("Centre \(title.lowercased())"))
                    }
                }
                .padding(isCircular ? 6 : 12)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: imageRequest?.url) {
            await loadRemoteImage()
        }
    }

    @ViewBuilder
    private var framedImage: some View {
        let content = ZStack {
            imageContent

            if isLoading || isLoadingRemoteImage {
                ProgressView()
                    .tint(PCCTheme.leafGreen)
            } else if previewImage == nil && imageRequest == nil {
                emptyImagePrompt
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(aspectRatio, contentMode: .fit)
        .contentShape(Rectangle())

        if isCircular {
            content
                .background(PCCTheme.cream.opacity(0.72), in: Circle())
                .clipShape(Circle())
                .overlay {
                    Circle()
                        .stroke(showValidation ? PCCTheme.pohutukawaRed.opacity(0.78) : PCCTheme.leafGreen.opacity(0.24), style: StrokeStyle(lineWidth: 2, dash: showValidation ? [] : [8, 7]))
                }
        } else {
            content
                .background(PCCTheme.cream.opacity(0.72), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                        .stroke(showValidation ? PCCTheme.pohutukawaRed.opacity(0.78) : PCCTheme.leafGreen.opacity(0.24), style: StrokeStyle(lineWidth: 2, dash: showValidation ? [] : [8, 7]))
                }
        }
    }

    private var emptyImagePrompt: some View {
        VStack(spacing: isCircular ? 5 : 10) {
            Image(systemName: "photo.badge.plus")
                .font((isCircular ? Font.title2 : Font.largeTitle).weight(.black))

            Text(isCircular ? "Upload profile image" : "Upload banner image here")
                .font((isCircular ? Font.caption2 : Font.headline).weight(.black))
                .multilineTextAlignment(.center)
                .lineLimit(isCircular ? 2 : 1)
                .minimumScaleFactor(0.62)
                .padding(.horizontal, isCircular ? 18 : 24)
        }
        .foregroundStyle(PCCTheme.leafGreen)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PCCTheme.leafGreen.opacity(isCircular ? 0.06 : 0.08))
    }

    @ViewBuilder
    private var imageContent: some View {
        if let previewImage {
            pannableImage(Image(uiImage: previewImage))
        } else if let remoteImage {
            pannableImage(Image(uiImage: remoteImage))
        } else if imageRequest != nil {
            Image(systemName: "photo")
                .font(.title.weight(.bold))
                .foregroundStyle(PCCTheme.text)
        }
    }

    private var hasImage: Bool {
        previewImage != nil || imageRequest != nil
    }

    private var dragPrompt: String {
        isCircular ? "Drag to move" : "Drag to move cover photo"
    }

    private var controlSize: CGFloat {
        isCircular ? 44 : 50
    }

    private func cropDragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragOffset) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                guard hasImage else { return }
                applyCropDrag(value.translation, in: size)
            }
    }

    private func pannableImage(_ image: Image) -> some View {
        GeometryReader { proxy in
            let offset = displayedCropOffset(in: proxy.size)
            image
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .scaleEffect(isCircular ? 1.18 : 1.24)
                .offset(x: offset.width, y: offset.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(cropDragGesture(in: proxy.size))
        }
    }

    private func cropOffset(in size: CGSize) -> CGSize {
        MemberProfileImageCrop.offset(in: size, isCircular: isCircular, positionX: positionX, positionY: positionY)
    }

    private func displayedCropOffset(in size: CGSize) -> CGSize {
        clampedOffset(
            CGSize(
                width: cropOffset(in: size).width + dragOffset.width,
                height: cropOffset(in: size).height + dragOffset.height
            ),
            in: size
        )
    }

    private func applyCropDrag(_ translation: CGSize, in size: CGSize) {
        let nextOffset = clampedOffset(
            CGSize(
                width: cropOffset(in: size).width + translation.width,
                height: cropOffset(in: size).height + translation.height
            ),
            in: size
        )
        let bounds = cropBounds(in: size)
        positionX = 50 - Double(nextOffset.width / bounds.width) * 50
        positionY = 50 - Double(nextOffset.height / bounds.height) * 50
    }

    private func clampedOffset(_ offset: CGSize, in size: CGSize) -> CGSize {
        let bounds = cropBounds(in: size)
        return CGSize(
            width: min(bounds.width, max(-bounds.width, offset.width)),
            height: min(bounds.height, max(-bounds.height, offset.height))
        )
    }

    private func cropBounds(in size: CGSize) -> CGSize {
        CGSize(
            width: max(1, size.width * (isCircular ? 0.09 : 0.12)),
            height: max(1, size.height * (isCircular ? 0.09 : 0.12))
        )
    }

    @MainActor
    private func loadRemoteImage() async {
        guard previewImage == nil, let imageRequest else {
            remoteImage = nil
            return
        }
        isLoadingRemoteImage = true
        defer { isLoadingRemoteImage = false }
        do {
            let (data, response) = try await URLSession.shared.data(for: imageRequest)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode),
                  let image = UIImage(data: data) else {
                remoteImage = nil
                return
            }
            remoteImage = image
        } catch {
            remoteImage = nil
        }
    }
}

struct MemberDashboardActionRow: View {
    let icon: String
    let title: String
    let value: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.headline.weight(.black))
                    .foregroundStyle(tint)
                    .frame(width: 30)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)
                    Text(value)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                        .lineLimit(2)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
            }
            .padding(12)
            .background(.white.opacity(0.74), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct SubscriptionPaymentSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let summaryText: String
    let selectedPlan: BusinessSubscriptionPlan
    let activeSubscription: BusinessSubscriptionRecord?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            PCCScreenBackground()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: activeSubscription == nil ? "creditcard.fill" : "checkmark.seal.fill")
                            .font(.system(size: 34, weight: .black))
                            .foregroundStyle(activeSubscription == nil ? PCCTheme.pohutukawaOrange : PCCTheme.leafGreen)

                        Text(activeSubscription == nil ? "Subscription payment" : "Subscription active")
                            .font(.system(size: 32, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)

                        Text(summaryText)
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.text)
                            .lineSpacing(3)

                        if let active = activeSubscription {
                            Text("Current plan: \(active.plan?.title ?? active.planID)")
                                .font(.caption.weight(.black))
                                .foregroundStyle(PCCTheme.leafGreen)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())
                        } else {
                            Text("No active plan yet")
                                .font(.caption.weight(.black))
                                .foregroundStyle(PCCTheme.pohutukawaOrange)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Capsule())
                        }
                    }
                    .padding(20)
                    .pccCardStyle()

                    content()
                }
                .padding(.horizontal, 16)
                .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
            }
                .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
        }
        .navigationTitle("Subscription")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .pccTopBarTrailing) {
                Button("Done") { dismiss() }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
            }
        }
    }
}

struct SubscriptionFactRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)
            Spacer()
            Text(value)
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.ink)
        }
        .padding(11)
        .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct BusinessPlanDisplayCard<Action: View>: View {
    let title: String
    let priceText: String
    let subtitle: String
    let inclusions: [String]
    let footer: String
    @ViewBuilder let action: () -> Action

    init(
        title: String,
        priceText: String,
        subtitle: String,
        inclusions: [String],
        footer: String,
        @ViewBuilder action: @escaping () -> Action
    ) {
        self.title = title
        self.priceText = priceText
        self.subtitle = subtitle
        self.inclusions = inclusions
        self.footer = footer
        self.action = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)
                    Text(subtitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                }
                Spacer()
                Text(priceText)
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }

            ForEach(inclusions, id: \.self) { inclusion in
                Label(inclusion, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
            }

            Text(footer)
                .font(.caption.weight(.semibold))
                .foregroundStyle(PCCTheme.text)

            action()
        }
        .padding(18)
        .pccCardStyle()
    }
}

extension BusinessPlanDisplayCard where Action == EmptyView {
    init(
        title: String,
        priceText: String,
        subtitle: String,
        inclusions: [String],
        footer: String
    ) {
        self.title = title
        self.priceText = priceText
        self.subtitle = subtitle
        self.inclusions = inclusions
        self.footer = footer
        self.action = { EmptyView() }
    }
}

struct MembershipStepRow: View {
    let number: String
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.weight(.black))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(PCCTheme.leafGreen, in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text(message)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)
            }
        }
    }
}

struct MemberDashboardTile: View {
    let icon: String
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.headline.weight(.black))
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
                Text(value)
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
        .padding(12)
        .background(.white.opacity(0.74), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct NoticeTemplateRow: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.black))
                .foregroundStyle(PCCTheme.pohutukawaOrange)
                .frame(width: 24, height: 24)
                .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)
                Text(message)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.white.opacity(0.68), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct BusinessTextField: View {
    let title: String
    @Binding var text: String
    let required: Bool
    var keyboardType: UIKeyboardType = .default
    let showValidation: Bool
    var validationMessage: String? = nil

    private var isMissing: Bool {
        required && showValidation && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isInvalid: Bool {
        isMissing || validationMessage != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.black))
                    .foregroundStyle(isInvalid ? PCCTheme.pohutukawaOrange : PCCTheme.text)
                if required {
                    Text("Required")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(isInvalid ? PCCTheme.pohutukawaOrange : PCCTheme.text)
                }
            }

            TextField(title, text: $text)
                .keyboardType(keyboardType)
                .textInputAutocapitalization(keyboardType == .emailAddress || keyboardType == .URL ? .never : .words)
                .autocorrectionDisabled(keyboardType == .emailAddress || keyboardType == .URL)
                .font(.body.weight(.semibold))
                .padding(12)
                .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                        .stroke(isInvalid ? PCCTheme.pohutukawaOrange : .white.opacity(0.8), lineWidth: isInvalid ? 2 : 1)
                )

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }
        }
    }
}

struct BusinessOrganisationTypePicker: View {
    @Binding var selection: BusinessOrganisationType?
    let showValidation: Bool
    var validationMessage: String? = nil

    private var isInvalid: Bool {
        showValidation && selection == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Organisation type")
                    .font(.caption.weight(.black))
                    .foregroundStyle(isInvalid ? PCCTheme.pohutukawaOrange : PCCTheme.text)
                Text("Required")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(isInvalid ? PCCTheme.pohutukawaOrange : PCCTheme.text)
            }

            Picker("Organisation type", selection: $selection) {
                Text("Choose organisation type").tag(nil as BusinessOrganisationType?)
                ForEach(BusinessOrganisationType.allCases) { type in
                    Text(type.title).tag(Optional(type))
                }
            }
            .pickerStyle(.menu)
            .tint(PCCTheme.leafGreen)
            .font(.body.weight(.semibold))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .stroke(isInvalid ? PCCTheme.pohutukawaOrange : .white.opacity(0.8), lineWidth: isInvalid ? 2 : 1)
            )

            if isInvalid, let validationMessage {
                Text(validationMessage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }
        }
    }
}

struct BusinessWebsiteField: View {
    @Binding var urlText: String
    let showValidation: Bool
    let validationMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Website")
                .font(.caption.weight(.black))
                .foregroundStyle(showValidation ? PCCTheme.pohutukawaOrange : PCCTheme.text)

            TextField("https://www.example.co.nz", text: $urlText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.weight(.semibold))
                .foregroundStyle(PCCTheme.ink)
                .tint(PCCTheme.leafGreen)
                .padding(12)
            .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .stroke(showValidation ? PCCTheme.pohutukawaOrange : .white.opacity(0.8), lineWidth: showValidation ? 2 : 1)
            )

            Text("Start after https://www. Leave only the prefix if you do not have a website.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PCCTheme.text)

            if let validationMessage {
                Text(validationMessage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }
        }
    }
}

struct BusinessMultilineField: View {
    let title: String
    @Binding var text: String
    let prompt: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)

            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(3...6)
                .font(.body.weight(.semibold))
                .padding(12)
                .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                        .stroke(.white.opacity(0.8), lineWidth: 1)
                )
        }
    }
}

struct StoreKitStatusCard: View {
    let state: StoreKitPaymentState
    let onReload: () -> Void

    private var title: String {
        switch state {
        case .idle:
            return "Checking subscription options"
        case .loadingProducts:
            return "Loading products"
        case .ready(let productCount):
            return "\(productCount) subscription option\(productCount == 1 ? "" : "s") ready"
        case .productsUnavailable:
            return "Purchases unavailable"
        case .purchasing:
            return "Purchase in progress"
        case .purchased:
            return "Purchase confirmed by Apple"
        case .activating:
            return "Activating purchase"
        case .activated:
            return "Purchase activated"
        case .awaitingBackendRetry:
            return "Purchase waiting to retry"
        case .pending:
            return "Purchase pending"
        case .cancelled:
            return "Purchase cancelled"
        case .failed:
            return "Purchase check failed"
        }
    }

    private var message: String {
        switch state {
        case .idle, .loadingProducts:
            return "The app is refreshing the available subscription options."
        case .ready:
            return "Subscription options are available. Choose the member plan you want to continue with."
        case .productsUnavailable:
            return "Apple has not returned the subscription options yet. Refresh shortly, or try again after relaunching the app."
        case .purchasing:
            return "Keep this screen open while Apple completes the purchase."
        case .purchased(let productID):
            return "Apple verified the transaction. Recording activation for \(productID)."
        case .activating:
            return "Recording the subscription against your member account."
        case .activated(let productID):
            return "\(productID) was activated successfully."
        case .awaitingBackendRetry(let productID):
            return "\(productID) is waiting for activation. The app will retry automatically."
        case .pending:
            return "Apple marked the purchase as pending. The app should wait for a transaction update."
        case .cancelled:
            return "The purchase was cancelled before payment completed."
        case .failed(let detail):
            return detail
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checklist.checked")
                    .font(.title3.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text(message)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(2)
                }
            }

            Button(action: onReload) {
                Label("Refresh Options", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.plain)
            .foregroundStyle(PCCTheme.leafGreen)
            .background(.white.opacity(0.70), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
        .padding(18)
        .pccCardStyle()
    }
}

struct PaymentTierReadinessRow: View {
    let priceText: String
    let title: String
    let description: String
    let productID: String?
    let isPaid: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(priceText)
                .font(.headline.weight(.black))
                .foregroundStyle(isPaid ? PCCTheme.pohutukawaOrange : PCCTheme.leafGreen)
                .frame(width: 58, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text(description)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)

                if let productID {
                    Text(productID)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }
            }
        }
        .padding(13)
        .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct ListingAnalyticsSettingsScreen: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var listings: [LocalEvent] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showAccountAccess = false
    private let service: UserListingFetching = SupabaseEventService()

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Listing Insights")
                                .font(.system(size: 36, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("Track reach, opens and engagement across listings you can manage. Boost + Insights unlocks the richest reporting view.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        if !userSessionStore.isSignedIn {
                            SignInActionCard(
                                icon: "person.crop.circle.badge.plus",
                                title: "Sign in to see your listings",
                                message: "Analytics are attached to listings you submit from your account.",
                                buttonTitle: "Sign in"
                            ) {
                                showAccountAccess = true
                            }
                        } else if isLoading {
                            SettingsInfoMessage(
                                icon: "arrow.clockwise",
                                title: "Loading insights",
                                message: "Fetching listings you can manage."
                            )
                        } else if let errorMessage {
                            SettingsInfoMessage(
                                icon: "wifi.exclamationmark",
                                title: "Insights unavailable",
                                message: errorMessage
                            )
                        } else if listings.isEmpty {
                            SettingsInfoMessage(
                                icon: "rectangle.stack.badge.plus",
                                title: "No listings yet",
                                message: "Submit a listing from the Create tab and its activity will appear here."
                            )
                        } else {
                            VStack(spacing: 12) {
                                ForEach(listings) { listing in
                                    SettingsListingAnalyticsDisclosure(event: listing)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle("Insights")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showAccountAccess) {
                AccountAccessSheet()
                    .environmentObject(userSessionStore)
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
            .task {
                await loadListings()
            }
            .task(id: userSessionStore.session?.userID) {
                await loadListings()
            }
            .refreshable {
                await loadListings()
            }
        }
    }

    @MainActor
    private func loadListings() async {
        guard let session = userSessionStore.session else {
            listings = []
            isLoading = false
            return
        }

        let requestedUserID = session.userID
        isLoading = listings.isEmpty
        errorMessage = nil

        do {
            await userSessionStore.refreshIfNeeded()
            let activeSession = userSessionStore.session ?? session
            guard activeSession.userID == requestedUserID,
                  userSessionStore.session?.userID == requestedUserID else {
                listings = []
                return
            }
            let loadedListings = try await service.fetchUserListings(userID: activeSession.userID, accessToken: activeSession.accessToken)
            guard userSessionStore.session?.userID == requestedUserID else {
                listings = []
                return
            }
            listings = loadedListings
            isLoading = false
        } catch {
            guard userSessionStore.session?.userID == requestedUserID else { return }
            isLoading = false
            errorMessage = "Your listing insights could not be loaded. Please try again soon."
        }
    }
}

struct MyListingsSettingsScreen: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @Environment(\.dismiss) private var dismiss
    let onNavigateCreate: (() -> Void)?
    @State private var listings: [LocalEvent] = []
    @State private var changeRequests: [EventChangeRequest] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var actionMessage: String?
    @State private var selectedUserListing: LocalEvent?
    @State private var selectedEditListing: LocalEvent?
    @State private var selectedRemovalListing: LocalEvent?
    @State private var showAccountAccess = false
    private let service: UserListingFetching & EventChangeRequesting = SupabaseEventService()

    init(onNavigateCreate: (() -> Void)? = nil) {
        self.onNavigateCreate = onNavigateCreate
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Org's Listings")
                                .font(.system(size: 36, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("Listings you can manage stay here with Support feedback attached.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        if !userSessionStore.isSignedIn {
                            SignInActionCard(
                                icon: "person.crop.circle.badge.plus",
                                title: "Sign in to manage listings",
                                message: "Sign in here to see submitted, pending, approved and archived listings.",
                                buttonTitle: "Sign in"
                            ) {
                                showAccountAccess = true
                            }
                        } else {
                            MyListingsPanel(
                                listings: listings,
                                changeRequests: changeRequests,
                                isLoading: isLoading,
                                errorMessage: errorMessage,
                                actionMessage: actionMessage,
                                onSelectListing: { listing in
                                    selectedUserListing = listing
                                },
                                onEditListing: { listing in
                                    selectedEditListing = listing
                                },
                                onRemoveListing: { listing in
                                    selectedRemovalListing = listing
                                }
                            ) {
                                Task { await loadListings() }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle("Org's Listings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
            .task {
                await loadListings()
            }
            .task(id: userSessionStore.session?.userID) {
                await loadListings()
            }
            .refreshable {
                await loadListings()
            }
            .sheet(isPresented: $showAccountAccess) {
                AccountAccessSheet()
                    .environmentObject(userSessionStore)
            }
            .sheet(item: $selectedUserListing) { listing in
                UserListingDetailSheet(
                    listing: listing,
                    pendingRequest: pendingRequest(for: listing),
                    latestRequest: latestRequest(for: listing),
                    requests: requests(for: listing),
                    onEdit: {
                        selectedUserListing = nil
                        selectedEditListing = listing
                    },
                    onRemove: {
                        selectedUserListing = nil
                        selectedRemovalListing = listing
                    }
                )
            }
            .sheet(item: $selectedEditListing) { listing in
                ListingEditRequestSheet(listing: listing) { draft, note, newPhoto in
                    await submitEditRequest(for: listing, draft: draft, note: note, newPhoto: newPhoto)
                }
            }
            .sheet(item: $selectedRemovalListing) { listing in
                ListingRemovalRequestSheet(listing: listing) { note in
                    await submitRemovalRequest(for: listing, note: note)
                }
            }
        }
    }

    @MainActor
    private func loadListings() async {
        guard let session = userSessionStore.session else {
            listings = []
            changeRequests = []
            selectedUserListing = nil
            selectedEditListing = nil
            selectedRemovalListing = nil
            isLoading = false
            return
        }

        let requestedUserID = session.userID
        isLoading = listings.isEmpty
        errorMessage = nil

        do {
            await userSessionStore.refreshIfNeeded()
            let activeSession = userSessionStore.session ?? session
            guard activeSession.userID == requestedUserID,
                  userSessionStore.session?.userID == requestedUserID else {
                listings = []
                changeRequests = []
                return
            }
            async let loadedListings = service.fetchUserListings(userID: activeSession.userID, accessToken: activeSession.accessToken)
            async let loadedChangeRequests = service.fetchMyChangeRequests(userID: activeSession.userID, accessToken: activeSession.accessToken)
            let resolvedListings = try await loadedListings
            let resolvedChangeRequests = try await loadedChangeRequests
            guard userSessionStore.session?.userID == requestedUserID else {
                listings = []
                changeRequests = []
                return
            }
            listings = resolvedListings
            changeRequests = resolvedChangeRequests
            isLoading = false
        } catch {
            guard userSessionStore.session?.userID == requestedUserID else { return }
            isLoading = false
            errorMessage = "Your listings could not be loaded. Please try again soon."
        }
    }

    private func pendingRequest(for listing: LocalEvent) -> EventChangeRequest? {
        changeRequests.first { $0.eventID == listing.id && $0.status == .pending }
    }

    private func latestRequest(for listing: LocalEvent) -> EventChangeRequest? {
        changeRequests
            .filter { $0.eventID == listing.id }
            .sorted { $0.createdAt > $1.createdAt }
            .first
    }

    private func requests(for listing: LocalEvent) -> [EventChangeRequest] {
        changeRequests
            .filter { $0.eventID == listing.id }
            .sorted { $0.createdAt > $1.createdAt }
    }

    @MainActor
    private func submitEditRequest(for listing: LocalEvent, draft: ListingEditDraft, note: String?, newPhoto: ListingPhotoUpload? = nil) async {
        guard let session = userSessionStore.session else { return }

        do {
            await userSessionStore.refreshIfNeeded()
            let activeSession = userSessionStore.session ?? session
            try await service.createEditRequest(
                event: listing,
                draft: draft,
                newPhoto: newPhoto,
                requesterID: activeSession.userID,
                requesterNote: note,
                accessToken: activeSession.accessToken
            )
            actionMessage = "Edit sent for \(listing.title). It's waiting for Support review; the public listing stays as it is until then."
            selectedEditListing = nil
            await loadListings()
        } catch {
            print("[EditRequest] send failed: \(error)")
            actionMessage = "Edit request could not be sent. Please try again."
        }
    }

    @MainActor
    private func submitRemovalRequest(for listing: LocalEvent, note: String?) async {
        guard let session = userSessionStore.session else { return }

        do {
            await userSessionStore.refreshIfNeeded()
            let activeSession = userSessionStore.session ?? session
            try await service.archiveOwnListing(
                eventID: listing.id,
                accessToken: activeSession.accessToken
            )
            actionMessage = "\(listing.title) is off the public board."
            selectedRemovalListing = nil
            await loadListings()
        } catch {
            print("[OwnerArchive] failed: \(error)")
            actionMessage = "Could not remove this listing. Please try again."
        }
    }
}

struct SettingsListingAnalyticsDisclosure: View {
    let event: LocalEvent
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title)
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.ink)

                        Text(event.listingStatus.rawValue.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                    }

                    Spacer()

                    Text("Insights")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                ListingAnalyticsDetailCard(event: event)
            } else {
                ListingAnalyticsCompactView(event: event)
            }
        }
        .padding(16)
        .pccCardStyle()
    }
}

struct SettingsInfoMessage: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            Text(message)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pccCardStyle()
    }
}

struct SignInActionCard: View {
    let icon: String
    let title: String
    let message: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            Text(message)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)

            Button(action: action) {
                Label(buttonTitle, systemImage: "person.crop.circle.badge.plus")
                    .font(.subheadline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pccCardStyle()
    }
}

struct EmailVerificationRequiredCard: View {
    let email: String?
    let title: String
    let message: String
    let resendAction: () async -> Void
    let refreshAction: () async -> Void

    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: "envelope.badge.shield.half.filled")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            Text(message)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)

            if let email, !email.isEmpty {
                Text(email)
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())
            }

            HStack(spacing: 10) {
                Button {
                    Task { await run(resendAction) }
                } label: {
                    Label("Resend email", systemImage: "paperplane.fill")
                        .font(.caption.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                Button {
                    Task { await run(refreshAction) }
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
                .foregroundStyle(PCCTheme.leafGreen)
                .background(.white.opacity(0.78), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }
            .disabled(isWorking)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pccCardStyle()
    }

    @MainActor
    private func run(_ action: @escaping () async -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        await action()
        isWorking = false
    }
}

struct SavedRemindersScreen: View {
    @EnvironmentObject private var engagementStore: EventEngagementStore
    @EnvironmentObject private var reminderStore: EventReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var events: [LocalEvent] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    private let service: PublishedEventFetching = SupabaseEventService()

    private var engagedEvents: [LocalEvent] {
        events
            .filter { !engagementStore.engagementKind(for: $0).isEmpty }
            .sorted { $0.startDate < $1.startDate }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("My Activity")
                                .font(.system(size: 36, weight: .black, design: .serif))
                                .foregroundStyle(PCCTheme.ink)

                            Text("Events you save, mark interested, or mark going appear here on this device. Going can also remind you before the event starts.")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(20)
                        .pccCardStyle()

                        if isLoading {
                            SettingsInfoMessage(icon: "arrow.clockwise", title: "Loading events", message: "Checking your saved local events.")
                        } else if let errorMessage {
                            SettingsInfoMessage(icon: "wifi.exclamationmark", title: "Saved events unavailable", message: errorMessage)
                        } else if engagedEvents.isEmpty {
                            SettingsInfoMessage(icon: "bookmark", title: "Nothing saved yet", message: "Tap Save, Interested, or Going on a listing to keep it here.")
                        } else {
                            VStack(spacing: 12) {
                                ForEach(engagedEvents) { event in
                                    SavedEventSettingsCard(event: event)
                                }
                            }
                        }

                        Text("\(reminderStore.activeReminderCount) event reminder\(reminderStore.activeReminderCount == 1 ? "" : "s") set on this device.")
                            .font(.footnote.weight(.semibold))
                            .pccOnWallpaper(.body)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle("My Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
            .task {
                await loadEvents()
            }
            .refreshable {
                await loadEvents()
            }
        }
    }

    @MainActor
    private func loadEvents() async {
        isLoading = events.isEmpty
        errorMessage = nil

        do {
            events = try await service.fetchPublishedEvents()
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = "Saved events could not be loaded. Please try again soon."
        }
    }
}

struct SavedEventSettingsCard: View {
    @EnvironmentObject private var engagementStore: EventEngagementStore
    @EnvironmentObject private var reminderStore: EventReminderStore
    @EnvironmentObject private var deviceCalendarStore: DeviceCalendarStore
    let event: LocalEvent
    @State private var showPlanSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 12) {
                ListingRemoteImageView(
                    image: event.primaryImage,
                    context: "saved settings event=\(String(event.id.uuidString.prefix(8)))",
                    contentMode: .fill
                ) {
                    EventImagePlaceholderView()
                }
                .frame(width: 82, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(event.title)
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("\(event.dateText) · \(event.timeText)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                        .lineLimit(2)

                    Text("\(event.venue), \(event.displayLocationName)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                        .lineLimit(2)
                }

                Spacer()
            }

            HStack(spacing: 7) {
                ForEach(engagementStore.engagementKind(for: event)) { kind in
                    Label(kind.rawValue, systemImage: kind.icon)
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(PCCTheme.leafGreen.opacity(0.09), in: Capsule())
                }

                if reminderStore.hasReminder(for: event) {
                    Label(reminderStore.reminderTitle(for: event), systemImage: "alarm.waves.left.and.right.fill")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.pohutukawaOrange)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(PCCTheme.pohutukawaOrange.opacity(0.11), in: Capsule())
                }

                if deviceCalendarStore.hasAddedCalendarEvent(for: event) {
                    Label("Calendar", systemImage: "calendar.badge.checkmark")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(PCCTheme.leafGreen.opacity(0.09), in: Capsule())
                }
            }

            HStack(spacing: 8) {
                Button {
                    engagementStore.toggleSaved(event)
                } label: {
                    Label(engagementStore.isSaved(event) ? "Unsave" : "Save", systemImage: "bookmark")
                }

                Button {
                    engagementStore.toggleInterested(event)
                } label: {
                    Label(engagementStore.isInterested(event) ? "Not Interested" : "Interested", systemImage: "star")
                }

                Button {
                    toggleGoing()
                } label: {
                    Label(engagementStore.isGoing(event) ? "Not Going" : "Going", systemImage: "checkmark.circle")
                }

                Button {
                    showPlanSheet = true
                } label: {
                    Label("Plan", systemImage: "alarm")
                }
            }
            .font(.caption.weight(.black))
            .buttonStyle(.plain)
            .foregroundStyle(PCCTheme.text)
        }
        .padding(14)
        .pccCardStyle()
        .sheet(isPresented: $showPlanSheet) {
            EventPlanSheet(event: event)
                .environmentObject(reminderStore)
                .environmentObject(deviceCalendarStore)
        }
    }

    private func toggleGoing() {
        let isGoing = engagementStore.toggleGoing(event)
        reminderStore.syncReminder(for: event, isGoing: isGoing)
    }
}

struct SettingsInfoSheet: View {
    let title: String
    let icon: String
    let paragraphs: [String]
    let dismiss: DismissAction

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        Label(title, systemImage: icon)
                            .font(.system(size: 32, weight: .black, design: .serif))
                            .pccOnWallpaper(.title)

                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(PCCTheme.text)
                                    .lineSpacing(4)
                            }
                        }
                        .padding(18)
                        .pccCardStyle()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                    .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
                }
                    .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }
}

struct ReviewQueueRow: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checklist.checked")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(PCCTheme.leafGreen)
                .frame(width: 30, height: 30)
                .background(PCCTheme.leafGreen.opacity(0.10), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text("Review Queue")
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                Text("For authorised listing reviewers.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.ink.opacity(0.30))
        }
        .padding(14)
        .background(.white.opacity(0.58), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                .stroke(.white.opacity(0.70), lineWidth: 1)
        )
    }
}

struct OwnerSupportRow: View {
    let isSignedIn: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(PCCTheme.text)
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.64), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text("Owner Support")
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                Text("For authorised listing reviewers only.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            }

            Spacer()

            if isSignedIn {
                Text("Signed in")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.ink.opacity(0.30))
            }
        }
        .padding(14)
        .background(.white.opacity(0.50), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                .stroke(.white.opacity(0.70), lineWidth: 1)
        )
    }
}


/// t302 copy and helpers for organisation changes that wait for Support.
enum OrgReviewCopy {
    static let savedForReview = "Saved and sent to Support for review. Your public page keeps showing the current details until Support approves the changes. You'll get a notification either way."

    static func apply(_ changes: [String: EventChangeValue], to draft: inout PublicMemberProfileDraft) {
        for (key, value) in changes {
            switch key {
            case "display_name": draft.displayName = value.stringValue ?? draft.displayName
            case "area_scope_id": draft.areaScopeID = value.stringValue ?? draft.areaScopeID
            case "bio": draft.bio = value.stringValue ?? ""
            case "public_contact_name": draft.publicContactName = value.stringValue ?? ""
            case "public_contact_email": draft.publicContactEmail = value.stringValue ?? ""
            case "public_phone": draft.publicPhone = value.stringValue ?? ""
            case "public_location_text": draft.publicLocationText = value.stringValue ?? ""
            case "public_address": draft.publicAddress = value.stringValue ?? ""
            case "public_website": draft.publicWebsite = value.stringValue ?? ""
            case "avatar_image_path": draft.avatarImagePath = value.stringValue
            case "hero_image_path": draft.heroImagePath = value.stringValue
            case "avatar_image_position_x": draft.avatarImagePositionX = value.doubleValue ?? draft.avatarImagePositionX
            case "avatar_image_position_y": draft.avatarImagePositionY = value.doubleValue ?? draft.avatarImagePositionY
            case "hero_image_position_x": draft.heroImagePositionX = value.doubleValue ?? draft.heroImagePositionX
            case "hero_image_position_y": draft.heroImagePositionY = value.doubleValue ?? draft.heroImagePositionY
            default: break
            }
        }
    }
}

struct OrgReviewStatusCard: View {
    let text: String
    let isPending: Bool

    var body: some View {
        Label {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: isPending ? "clock.badge.exclamationmark" : "exclamationmark.circle.fill")
                .foregroundStyle(isPending ? PCCTheme.pohutukawaOrange : PCCTheme.pohutukawaRed)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((isPending ? PCCTheme.pohutukawaOrange : PCCTheme.pohutukawaRed).opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .accessibilityIdentifier("orgReviewStatusCard")
    }
}
