import SwiftUI

struct SupportAdminScreen: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore

    private let supportService: OwnerEventReviewing = SupabaseEventService()
    @State private var accessState = SupportAccessState.checking

    var body: some View {
        ZStack {
            PCCScreenBackground()

            switch accessState {
            case .checking:
                ProgressView("Checking Support access")
                    .font(.headline.weight(.bold))
                    .tint(PCCTheme.leafGreen)
                    .padding(20)
                    .pccCardStyle()
            case .allowed:
                SupportDashboard(
                    supportService: supportService
                ) {
                    userSessionStore.signOut()
                }
            case .denied:
                SupportAccessUnavailableScreen(
                    email: userSessionStore.email,
                    isSignedIn: userSessionStore.isSignedIn,
                    isEmailVerified: userSessionStore.isEmailVerified
                )
            }
        }
        .navigationTitle("Support")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: userSessionStore.email ?? "signed-out") {
            await verifySupportAccess()
        }
    }

    @MainActor
    private func verifySupportAccess() async {
        accessState = .checking

        await userSessionStore.refreshIfNeeded()
        guard let activeSession = userSessionStore.session else {
            accessState = .denied
            return
        }

        do {
            let isAllowed = try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken)
            accessState = isAllowed ? .allowed : .denied
        } catch {
            accessState = .denied
        }
    }
}

private enum SupportAccessState {
    case checking
    case allowed
    case denied
}

struct SupportAccessUnavailableScreen: View {
    let email: String?
    let isSignedIn: Bool
    let isEmailVerified: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Review Queue")
                        .font(.system(size: 38, weight: .black, design: .serif))
                        .foregroundStyle(PCCTheme.ink)

                    Text("Support tools are only available to authorised listing reviewers.")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(3)
                }
                .padding(20)
                .pccCardStyle()

                VStack(alignment: .leading, spacing: 12) {
                    Label(statusTitle, systemImage: statusIcon)
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text(statusMessage)
                        .font(.body.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(3)

                    if let email {
                        Text(email)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(PCCTheme.leafGreen)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(PCCTheme.leafGreen.opacity(0.10), in: Capsule())
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PCCTheme.cream.opacity(0.70), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, PCCKeyboardSpacing.standardTopPadding)
            .padding(.bottom, PCCKeyboardSpacing.standardBottomPadding)
        }
    }

    private var statusIcon: String {
        if !isSignedIn { return "person.crop.circle.badge.exclamationmark" }
        if !isEmailVerified { return "envelope.badge.shield.half.filled" }
        return "lock.shield"
    }

    private var statusTitle: String {
        if !isSignedIn { return "Sign in first" }
        if !isEmailVerified { return "Verify this email first" }
        return "Support access has not been added"
    }

    private var statusMessage: String {
        if !isSignedIn {
            return "Sign in from Settings with the account that should review listings."
        }

        if !isEmailVerified {
            return "Support accounts must confirm their email before private review tools can open."
        }

        return "This account is signed in, but it is not active in the Support access list. Add it from Supabase before using review tools."
    }
}

struct SupportDashboard: View {
    struct ReviewAction: Identifiable {
        enum Kind {
            case approve
            case reject
        }

        let id = UUID()
        let request: EventChangeRequest
        let kind: Kind
    }

    struct MemberReviewAction: Identifiable {
        enum Kind {
            case approve
            case reject
            case suspend
        }

        let id = UUID()
        let profile: BusinessProfileRecord
        let kind: Kind
    }

    let supportService: OwnerEventReviewing
    let onLogout: () -> Void

    @EnvironmentObject private var userSessionStore: UserSessionStore
    @State private var events: [LocalEvent] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var supportDataIssues: [String] = []
    @State private var actionMessage: String?
    @State private var updatingEventID: UUID?
    @State private var changeRequests: [EventChangeRequest] = []
    @State private var updatingRequestID: UUID?
    @State private var selectedReviewAction: ReviewAction?
    @State private var supportRequests: [SupportRequestRecord] = []
    @State private var updatingSupportRequestID: UUID?
    @State private var selectedSupportRequest: SupportRequestRecord?
    @State private var pendingAccountDeletion: SupportRequestRecord?
    @State private var eventReports: [EventReportRecord] = []
    @State private var updatingEventReportID: UUID?
    @State private var memberProfiles: [BusinessProfileRecord] = []
    @State private var memberSubscriptions: [BusinessSubscriptionRecord] = []
    @State private var updatingMemberProfileID: UUID?
    @State private var selectedMemberReviewAction: MemberReviewAction?
    // t302: organisation public-detail changes waiting for Support.
    @State private var orgRevisions: [OrgProfileRevision] = []
    @State private var updatingRevisionID: UUID?
    @State private var rejectingRevision: OrgProfileRevision?
    private let revisionService: OrgProfileRevisionManaging = SupabaseEventService()

    private var pendingEvents: [LocalEvent] {
        events
            .filter { $0.listingStatus == .pendingReview }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var publishedEvents: [LocalEvent] {
        events
            .filter { $0.listingStatus == .published && $0.endDate > Date() }
            .sorted { $0.startDate < $1.startDate }
    }

    private var endedPublishedEvents: [LocalEvent] {
        events
            .filter { $0.listingStatus == .published && $0.endDate <= Date() }
            .sorted { $0.endDate > $1.endDate }
    }

    private var rejectedEvents: [LocalEvent] {
        events
            .filter { $0.listingStatus == .rejected }
            .sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
    }

    private var archivedEvents: [LocalEvent] {
        events
            .filter { $0.listingStatus == .archived }
            .sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
    }

    private var sortedChangeRequests: [EventChangeRequest] {
        changeRequests.sorted {
            if $0.status != $1.status {
                return $0.status == .pending
            }

            return $0.createdAt > $1.createdAt
        }
    }

    private var sortedSupportRequests: [SupportRequestRecord] {
        supportRequests.sorted {
            if $0.status != $1.status {
                return $0.status.sortPriority < $1.status.sortPriority
            }

            return $0.createdAt > $1.createdAt
        }
    }

    private var sortedEventReports: [EventReportRecord] {
        eventReports.sorted {
            if $0.status != $1.status {
                return $0.status.sortPriority < $1.status.sortPriority
            }

            return $0.createdAt > $1.createdAt
        }
    }

    private var sortedMemberProfiles: [BusinessProfileRecord] {
        memberProfiles.sorted(by: { lhs, rhs in
            if lhs.memberStatus.supportSortPriority != rhs.memberStatus.supportSortPriority {
                return lhs.memberStatus.supportSortPriority < rhs.memberStatus.supportSortPriority
            }

            return lhs.createdAt > rhs.createdAt
        })
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                SupportHeaderCard(onLogout: onLogout)

                if let actionMessage {
                    Label(actionMessage, systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PCCTheme.leafGreen)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PCCTheme.leafGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                }

                if !supportDataIssues.isEmpty {
                    SupportPanel(title: "Support Checks", icon: "exclamationmark.triangle.fill") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(supportDataIssues, id: \.self) { issue in
                                Text(issue)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(PCCTheme.pohutukawaRed)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Button("Try Again") {
                                Task { await loadOwnerEvents() }
                            }
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.leafGreen)
                        }
                    }
                }

                if isLoading {
                    SupportPanel(title: "Loading Listings", icon: "arrow.clockwise") {
                        ProgressView()
                            .tint(PCCTheme.pohutukawaOrange)
                    }
                } else if let loadError {
                    SupportPanel(title: "Support Data", icon: "wifi.exclamationmark") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(loadError)
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.pohutukawaRed)

                            Button("Try Again") {
                                Task { await loadOwnerEvents() }
                            }
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.leafGreen)
                        }
                    }
                }

                SupportRequestsInboxPanel(
                    requests: sortedSupportRequests.filter { $0.status == .open || $0.status == .inReview },
                    updatingRequestID: updatingSupportRequestID,
                    onReply: { request in
                        selectedSupportRequest = request
                    },
                    onClose: { request in
                        Task {
                            await updateSupportRequest(
                                request,
                                status: .closed,
                                supportNote: request.supportNote
                            )
                        }
                    },
                    onDeleteAccount: { request in
                        pendingAccountDeletion = request
                    }
                )

                EventReportsInboxPanel(
                    reports: sortedEventReports.filter { $0.status == .open || $0.status == .inReview },
                    updatingReportID: updatingEventReportID,
                    onClose: { report in
                        Task { await updateEventReport(report, status: .closed) }
                    },
                    onDismiss: { report in
                        Task { await updateEventReport(report, status: .dismissed) }
                    }
                )

                MemberApplicationsPanel(
                    profiles: sortedMemberProfiles.filter { $0.memberStatus == .pendingReview },
                    subscriptionsByProfileID: subscriptionsByProfileID,
                    updatingProfileID: updatingMemberProfileID,
                    onApprove: { profile in
                        selectedMemberReviewAction = MemberReviewAction(profile: profile, kind: .approve)
                    },
                    onReject: { profile in
                        selectedMemberReviewAction = MemberReviewAction(profile: profile, kind: .reject)
                    },
                    onSuspend: { profile in
                        selectedMemberReviewAction = MemberReviewAction(profile: profile, kind: .suspend)
                    }
                )

                OrgChangesReviewPanel(
                    revisions: orgRevisions,
                    updatingRevisionID: updatingRevisionID,
                    imageRequest: { path in
                        revisionService.memberProfileImageRequest(path: path, accessToken: userSessionStore.session?.accessToken)
                    },
                    onApprove: { revision in
                        Task { await reviewOrgRevision(revision, approve: true, note: nil) }
                    },
                    onReject: { revision in
                        rejectingRevision = revision
                    }
                )

                PendingListingsReviewPanel(
                    events: pendingEvents,
                    updatingEventID: updatingEventID,
                    onSetStatus: { event, status in
                        Task { await update(event, to: status) }
                    }
                )

                ChangeRequestsReviewPanel(
                    requests: sortedChangeRequests.filter { $0.status == .pending },
                    updatingRequestID: updatingRequestID,
                    onApprove: { request in
                        print("[SupportHQ] Apply tapped \(request.id)")
                        Task { await approve(request, reason: .approvedApplied, note: nil) }
                    },
                    onReject: { request in
                        selectedReviewAction = ReviewAction(request: request, kind: .reject)
                    }
                )

                SupportEventListPanel(title: "Published Events", icon: "calendar.badge.checkmark", events: publishedEvents, defaultExpanded: false)
                SupportEventListPanel(title: "Ended", icon: "clock.badge.checkmark", events: endedPublishedEvents, defaultExpanded: false)
                SupportEventListPanel(title: "Rejected", icon: "xmark.seal", events: rejectedEvents, defaultExpanded: false)
                SupportEventListPanel(title: "Archived", icon: "archivebox", events: archivedEvents, defaultExpanded: false)

                Text("Pending listings and edit requests wait here. Owner remove archives immediately. Published listings stay on the board until dates end or an owner archives them.")
                    .pccSettingsFooterStyle()
                    .padding(.horizontal, 6)
            }
            .padding(.horizontal, 16)
            .padding(.top, PCCKeyboardSpacing.standardTopPadding)
            .padding(.bottom, PCCKeyboardSpacing.formBottomPadding + 88)
        }
        .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
        .pccScrollableKeyboardDismiss()
        .pccDismissesKeyboardOnTap()
        .task {
            await loadOwnerEvents()
        }
        .refreshable {
            await loadOwnerEvents()
        }
        .fullScreenCover(item: $selectedReviewAction) { action in
            SupportReviewDecisionSheet(
                request: action.request,
                kind: action.kind
            ) { reason, note in
                switch action.kind {
                case .approve:
                    await approve(action.request, reason: reason, note: note)
                case .reject:
                    await reject(action.request, reason: reason, note: note)
                }
            }
        }
        .alert(
            "Complete account deletion?",
            isPresented: Binding(
                get: { pendingAccountDeletion != nil },
                set: { if !$0 { pendingAccountDeletion = nil } }
            ),
            presenting: pendingAccountDeletion
        ) { request in
            Button("Delete account", role: .destructive) {
                pendingAccountDeletion = nil
                Task { await completeAccountDeletion(request) }
            }
            Button("Cancel", role: .cancel) {
                pendingAccountDeletion = nil
            }
        } message: { _ in
            Text("This permanently deletes their login, personal details and photos. Financial records are kept de-identified for tax. This can't be undone.")
        }
        .sheet(item: $selectedSupportRequest) { request in
            SupportRequestReplySheet(request: request) { status, note in
                await updateSupportRequest(request, status: status, supportNote: note)
            }
        }
        .sheet(item: $rejectingRevision) { revision in
            OrgRevisionRejectSheet(revision: revision) { note in
                await reviewOrgRevision(revision, approve: false, note: note)
            }
        }
        .sheet(item: $selectedMemberReviewAction) { action in
            MemberProfileDecisionSheet(profile: action.profile, kind: action.kind) { reason, note in
                switch action.kind {
                case .approve:
                    await updateMemberProfile(action.profile, status: .approved, reason: nil, supportNote: note)
                case .reject:
                    await updateMemberProfile(action.profile, status: .rejected, reason: reason, supportNote: note)
                case .suspend:
                    await updateMemberProfile(action.profile, status: .suspended, reason: reason, supportNote: note)
                }
            }
        }
    }

    @MainActor
    private func loadOwnerEvents() async {
        guard let session = userSessionStore.session else {
            events = []
            changeRequests = []
            supportRequests = []
            memberProfiles = []
            memberSubscriptions = []
            isLoading = false
            return
        }

        isLoading = events.isEmpty
        loadError = nil
        supportDataIssues = []

        do {
            await userSessionStore.refreshIfNeeded()
            guard let activeSession = userSessionStore.session,
                  activeSession.userID == session.userID,
                  try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken) else {
                throw SupabaseServiceError.authFailed
            }
            let requestContext = userSessionStore.captureAccountContext()

            var issues: [String] = []
            var loadedEvents: [LocalEvent] = []
            var loadedChangeRequests: [EventChangeRequest] = []
            var loadedSupportRequests: [SupportRequestRecord] = []
            var loadedEventReports: [EventReportRecord] = []
            var loadedMemberProfiles: [BusinessProfileRecord] = []
            var loadedMemberSubscriptions: [BusinessSubscriptionRecord] = []
            var loadedOrgRevisions: [OrgProfileRevision] = []

            do {
                loadedOrgRevisions = try await revisionService.fetchSupportOrgRevisions(accessToken: activeSession.accessToken)
            } catch {
                issues.append("Organisation changes could not be loaded: \(error.pccUserFacingMessage)")
            }

            do {
                loadedEvents = try await supportService.fetchOwnerEvents(accessToken: activeSession.accessToken)
            } catch {
                issues.append("Listings could not be loaded: \(error.pccUserFacingMessage)")
            }

            do {
                loadedChangeRequests = try await supportService.fetchSupportChangeRequests(accessToken: activeSession.accessToken)
            } catch {
                issues.append("Change requests could not be loaded: \(error.pccUserFacingMessage)")
            }

            do {
                loadedSupportRequests = try await supportService.fetchSupportRequests(accessToken: activeSession.accessToken)
            } catch {
                issues.append("Support messages could not be loaded: \(error.pccUserFacingMessage)")
            }

            do {
                loadedEventReports = try await supportService.fetchEventReportsForSupport(accessToken: activeSession.accessToken)
            } catch {
                issues.append("Listing reports could not be loaded: \(error.pccUserFacingMessage)")
            }

            do {
                loadedMemberProfiles = try await supportService.fetchMemberProfilesForSupport(accessToken: activeSession.accessToken)
            } catch {
                issues.append("Member applications could not be loaded: \(error.pccUserFacingMessage)")
            }

            do {
                loadedMemberSubscriptions = try await supportService.fetchMemberSubscriptionsForSupport(accessToken: activeSession.accessToken)
            } catch {
                issues.append("Member subscription records could not be loaded: \(error.pccUserFacingMessage)")
            }

            guard userSessionStore.isCurrent(requestContext) else { return }
            events = loadedEvents
            changeRequests = loadedChangeRequests
            supportRequests = loadedSupportRequests
            eventReports = loadedEventReports
            memberProfiles = loadedMemberProfiles
            memberSubscriptions = loadedMemberSubscriptions
            orgRevisions = loadedOrgRevisions
            supportDataIssues = issues
            isLoading = false
        } catch {
            guard userSessionStore.session?.userID == session.userID else { return }
            isLoading = false
            loadError = "Support access could not be confirmed. If your session expired, log out and sign in again."
        }
    }

    @MainActor
    private func update(_ event: LocalEvent, to status: ListingStatus) async {
        updatingEventID = event.id
        actionMessage = nil

        do {
            await userSessionStore.refreshIfNeeded()
            guard let activeSession = userSessionStore.session,
                  try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken) else {
                throw SupabaseServiceError.authFailed
            }
            let requestContext = userSessionStore.captureAccountContext()

            try await supportService.updateEventStatus(id: event.id, status: status, accessToken: activeSession.accessToken)
            guard userSessionStore.isCurrent(requestContext) else { return }
            actionMessage = "\(event.title) moved to \(status.supportLabel)."
            updatingEventID = nil
            await loadOwnerEvents()
        } catch {
            updatingEventID = nil
            loadError = "Could not update this listing. If your session expired, log out and sign in again."
        }
    }

    @MainActor
    private func approve(_ request: EventChangeRequest, reason: EventReviewReason, note: String?) async {
        updatingRequestID = request.id
        actionMessage = nil
        selectedReviewAction = nil

        do {
            await userSessionStore.refreshIfNeeded()
            guard let activeSession = userSessionStore.session,
                  try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken) else {
                throw SupabaseServiceError.authFailed
            }

            try await supportService.supportApproveChangeRequest(
                request,
                reviewReason: reason,
                supportNote: note,
                accessToken: activeSession.accessToken
            )
            actionMessage = "\(request.supportTitle) applied."
            updatingRequestID = nil
            await loadOwnerEvents()
        } catch {
            updatingRequestID = nil
            print("[SupportHQ] apply failed: \(error)")
            loadError = "Could not apply this request. Check the request details and try again."
        }
    }

    @MainActor
    private func reject(_ request: EventChangeRequest, reason: EventReviewReason, note: String?) async {
        updatingRequestID = request.id
        actionMessage = nil
        selectedReviewAction = nil

        do {
            await userSessionStore.refreshIfNeeded()
            guard let activeSession = userSessionStore.session,
                  try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken) else {
                throw SupabaseServiceError.authFailed
            }

            try await supportService.supportRejectChangeRequest(
                id: request.id,
                reviewReason: reason,
                supportNote: note,
                accessToken: activeSession.accessToken
            )
            actionMessage = "\(request.supportTitle) rejected."
            updatingRequestID = nil
            await loadOwnerEvents()
        } catch {
            updatingRequestID = nil
            loadError = "Could not reject this request. If your session expired, log out and sign in again."
        }
    }

    @MainActor
    private func reviewOrgRevision(_ revision: OrgProfileRevision, approve: Bool, note: String?) async {
        updatingRevisionID = revision.id
        actionMessage = nil
        defer { updatingRevisionID = nil }
        do {
            await userSessionStore.refreshIfNeeded()
            guard let token = userSessionStore.session?.accessToken else { throw SupabaseServiceError.notConfigured }
            try await revisionService.supportReviewOrgRevision(id: revision.id, approve: approve, note: note, accessToken: token)
            let name = revision.profile?.businessName ?? "The organisation"
            actionMessage = approve
                ? "\(name)'s changes are live. The owner has been told."
                : "\(name)'s changes were rejected. Their page keeps the previous details and the owner has been told why."
            await loadOwnerEvents()
        } catch {
            loadError = "Could not save this decision: \(error.pccUserFacingMessage)"
        }
    }

    @MainActor
    private func completeAccountDeletion(_ request: SupportRequestRecord) async {
        updatingSupportRequestID = request.id
        actionMessage = nil
        do {
            await userSessionStore.refreshIfNeeded()
            guard let token = userSessionStore.session?.accessToken else {
                throw SupabaseServiceError.notConfigured
            }
            try await supportService.supportCompleteAccountDeletion(
                requestID: request.id,
                supportNote: "Account deletion completed. Personal details, photos and login removed; financial records kept de-identified.",
                accessToken: token
            )
            actionMessage = "Account deletion completed. Their login, personal details and photos have been removed."
            await loadOwnerEvents()
        } catch {
            #if DEBUG
            print("[SupportHQ] complete deletion failed: \(error)")
            #endif
            if case SupabaseServiceError.requestFailed(let status, _) = error {
                switch status {
                case 401: actionMessage = "Support needs to sign in again."
                case 403: actionMessage = "Support only."
                case 409: actionMessage = "This request's account has already been deleted."
                default: actionMessage = "Could not complete account deletion. It is safe to try again."
                }
            } else {
                actionMessage = "Could not complete account deletion. It is safe to try again."
            }
            await loadOwnerEvents()
        }
        updatingSupportRequestID = nil
    }

    private func updateSupportRequest(_ request: SupportRequestRecord, status: SupportRequestStatus, supportNote: String?) async {
        updatingSupportRequestID = request.id
        actionMessage = nil
        selectedSupportRequest = nil

        do {
            await userSessionStore.refreshIfNeeded()
            guard let activeSession = userSessionStore.session,
                  try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken) else {
                throw SupabaseServiceError.authFailed
            }

            try await supportService.updateSupportRequest(
                id: request.id,
                status: status,
                supportNote: supportNote,
                accessToken: activeSession.accessToken
            )
            actionMessage = "Support request \(request.id.uuidString.prefix(8).uppercased()) updated."
            updatingSupportRequestID = nil
            await loadOwnerEvents()
        } catch {
            updatingSupportRequestID = nil
            loadError = "Could not update this support request. If your session expired, log out and sign in again."
        }
    }

    @MainActor
    private func updateEventReport(_ report: EventReportRecord, status: EventReportStatus) async {
        updatingEventReportID = report.id
        actionMessage = nil

        do {
            await userSessionStore.refreshIfNeeded()
            guard let activeSession = userSessionStore.session,
                  try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken) else {
                throw SupabaseServiceError.authFailed
            }

            try await supportService.updateEventReport(
                id: report.id,
                status: status,
                supportNote: nil,
                accessToken: activeSession.accessToken
            )
            actionMessage = "Listing report \(report.id.uuidString.prefix(8).uppercased()) moved to \(status.label)."
            updatingEventReportID = nil
            await loadOwnerEvents()
        } catch {
            updatingEventReportID = nil
            loadError = "Could not update this listing report. If your session expired, log out and sign in again."
        }
    }

    @MainActor
    private func updateMemberProfile(_ profile: BusinessProfileRecord, status: BusinessProfileStatus, reason: String?, supportNote: String?) async {
        updatingMemberProfileID = profile.id
        actionMessage = nil
        selectedMemberReviewAction = nil

        do {
            await userSessionStore.refreshIfNeeded()
            guard let activeSession = userSessionStore.session,
                  try await supportService.currentUserHasSupportAccess(accessToken: activeSession.accessToken) else {
                throw SupabaseServiceError.authFailed
            }
            let requestContext = userSessionStore.captureAccountContext()

            try await supportService.updateMemberProfileStatus(
                id: profile.id,
                status: status,
                reason: reason ?? "",
                supportNote: supportNote ?? "",
                accessToken: activeSession.accessToken
            )
            guard userSessionStore.isCurrent(requestContext) else { return }
            if status != .approved {
                let moderationReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                    ?? supportNote?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                    ?? "Membership moved to \(status.rawValue)"
                _ = try await supportService.supportUnpublishMemberPublicProfile(
                    id: profile.id,
                    reason: moderationReason,
                    accessToken: activeSession.accessToken
                )
                guard userSessionStore.isCurrent(requestContext) else { return }
            }
            actionMessage = "\(profile.businessName) moved to \(status.displayTitle)."
            updatingMemberProfileID = nil
            await loadOwnerEvents()
        } catch {
            updatingMemberProfileID = nil
            #if DEBUG
            print("[SupportApproval] updateMemberProfile failed: \(error)")
            print("[SupportApproval] detail: \(error.pccUserFacingMessage)")
            #endif
            loadError = "Could not update this member profile. If your session expired, log out and sign in again."
        }
    }

    private var subscriptionsByProfileID: [UUID: [BusinessSubscriptionRecord]] {
        Dictionary(grouping: memberSubscriptions, by: \.businessProfileID)
            .mapValues { records in
                records.sorted {
                    if $0.isCurrentlyActive != $1.isCurrentlyActive {
                        return $0.isCurrentlyActive
                    }

                    return $0.updatedAt > $1.updatedAt
                }
            }
    }
}

struct SupportHeaderCard: View {
    let onLogout: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Support Dashboard")
                        .font(.system(size: 34, weight: .black, design: .serif))
                        .foregroundStyle(PCCTheme.ink)

                    Text("Review member applications, support messages, listings and edit requests.")
                        .pccCardBodyStyle()
                }

                Spacer()

                Button(action: onLogout) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.pohutukawaRed)
                        .padding(10)
                        .background(PCCTheme.pohutukawaRed.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            Text("Private review details are visible only after owner login.")
                .pccCardMetaStyle()
        }
        .padding(20)
        .pccCardStyle()
    }
}

private extension BusinessProfileStatus {
    var supportSortPriority: Int {
        switch self {
        case .pendingReview: return 0
        case .rejected: return 1
        case .suspended: return 2
        case .approved: return 3
        case .archived: return 4
        }
    }

    var supportTint: Color {
        switch self {
        case .pendingReview: return PCCTheme.pohutukawaOrange
        case .approved: return PCCTheme.leafGreen
        case .rejected: return PCCTheme.pohutukawaOrange
        case .suspended: return PCCTheme.pohutukawaRed
        case .archived: return PCCTheme.text
        }
    }
}

struct SupportRequestsInboxPanel: View {
    let requests: [SupportRequestRecord]
    let updatingRequestID: UUID?
    let onReply: (SupportRequestRecord) -> Void
    let onClose: (SupportRequestRecord) -> Void
    let onDeleteAccount: (SupportRequestRecord) -> Void

    var body: some View {
        SupportPanel(title: "Support Inbox", icon: "envelope.open.fill", count: requests.count, itemIDs: requests.map { "\($0.id)" }, seenSection: "inbox", defaultExpanded: false) {
            if requests.isEmpty {
                Text("No support messages yet.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 12) {
                    ForEach(requests.prefix(12)) { request in
                        SupportRequestAdminCard(
                            request: request,
                            isUpdating: updatingRequestID == request.id,
                            onReply: {
                                onReply(request)
                            },
                            onClose: {
                                onClose(request)
                            },
                            onDeleteAccount: {
                                onDeleteAccount(request)
                            }
                        )
                    }
                }
            }
        }
    }
}

struct SupportRequestAdminCard: View {
    let request: SupportRequestRecord
    let isUpdating: Bool
    let onReply: () -> Void
    let onClose: () -> Void
    var onDeleteAccount: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(request.topic)
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("Reference \(request.id.uuidString.prefix(8).uppercased()) · \(request.createdAt.formatted(.dateTime.day().month().hour().minute()))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text(request.status.label)
                    .font(.caption.weight(.black))
                    .foregroundStyle(request.status.tint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(request.status.tint.opacity(0.10), in: Capsule())
            }

            if let listingReference = request.listingReference, !listingReference.isEmpty {
                Label("Listing \(listingReference)", systemImage: "number")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Capsule())
            }

            Text(request.message)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .fixedSize(horizontal: false, vertical: true)

            if let supportNote = request.supportNote, !supportNote.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Support Reply")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)

                    Text(supportNote)
                        .font(.body.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(PCCTheme.leafGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            HStack(spacing: 9) {
                SupportStatusButton(
                    title: request.supportNote?.nilIfEmpty == nil ? "Reply" : "Edit Reply",
                    icon: "arrowshape.turn.up.left.fill",
                    color: PCCTheme.leafGreen,
                    isUpdating: isUpdating,
                    action: onReply
                )

                if request.topic.localizedCaseInsensitiveContains("deletion"), let onDeleteAccount {
                    SupportStatusButton(
                        title: "Complete deletion",
                        icon: "person.crop.circle.badge.minus",
                        color: PCCTheme.pohutukawaRed,
                        isUpdating: isUpdating,
                        action: onDeleteAccount
                    )
                }

                if request.status != .closed {
                    SupportStatusButton(
                        title: "Close",
                        icon: "checkmark.circle.fill",
                        color: PCCTheme.text,
                        isUpdating: isUpdating,
                        action: onClose
                    )
                }
            }
        }
        .padding(14)
        .background(PCCTheme.cream.opacity(0.58), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct EventReportsInboxPanel: View {
    let reports: [EventReportRecord]
    let updatingReportID: UUID?
    let onClose: (EventReportRecord) -> Void
    let onDismiss: (EventReportRecord) -> Void

    var body: some View {
        SupportPanel(title: "Listing Reports", icon: "flag.fill", count: reports.count, itemIDs: reports.map { "\($0.id)" }, seenSection: "reports", defaultExpanded: false) {
            if reports.isEmpty {
                Text("No listing reports yet.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 12) {
                    ForEach(reports.prefix(12)) { report in
                        EventReportAdminCard(
                            report: report,
                            isUpdating: updatingReportID == report.id,
                            onClose: {
                                onClose(report)
                            },
                            onDismiss: {
                                onDismiss(report)
                            }
                        )
                    }
                }
            }
        }
    }
}

struct EventReportAdminCard: View {
    let report: EventReportRecord
    let isUpdating: Bool
    let onClose: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(report.event?.title ?? "Reported listing")
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("\(report.category.title) · \(report.createdAt.formatted(.dateTime.day().month().hour().minute()))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text(report.status.label)
                    .font(.caption.weight(.black))
                    .foregroundStyle(report.status.tint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(report.status.tint.opacity(0.10), in: Capsule())
            }

            Label("Report \(report.id.uuidString.prefix(8).uppercased()) · Listing \(report.eventID.uuidString.prefix(8).uppercased())", systemImage: "number")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.pohutukawaOrange)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Capsule())

            if let event = report.event {
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(event.dateText) · \(event.venue), \(event.displayLocationName)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)

                    Text(event.shortDescription)
                        .font(.body.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineLimit(3)
                }
            }

            if let details = report.details?.nilIfEmpty {
                Text(details)
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No extra details supplied.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            }

            if report.status == .open || report.status == .inReview {
                HStack(spacing: 9) {
                    SupportStatusButton(
                        title: "Close",
                        icon: "checkmark.circle.fill",
                        color: PCCTheme.leafGreen,
                        isUpdating: isUpdating,
                        action: onClose
                    )

                    SupportStatusButton(
                        title: "Dismiss",
                        icon: "xmark.circle.fill",
                        color: PCCTheme.text,
                        isUpdating: isUpdating,
                        action: onDismiss
                    )
                }
            }
        }
        .padding(14)
        .background(PCCTheme.cream.opacity(0.58), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct SupportRequestReplySheet: View {
    let request: SupportRequestRecord
    let onSubmit: (SupportRequestStatus, String?) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedStatus: SupportRequestStatus
    @State private var supportNote: String
    @State private var isSubmitting = false

    init(request: SupportRequestRecord, onSubmit: @escaping (SupportRequestStatus, String?) async -> Void) {
        self.request = request
        self.onSubmit = onSubmit
        _selectedStatus = State(initialValue: request.status == .open ? .inReview : request.status)
        _supportNote = State(initialValue: request.supportNote ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Reply to Support Request")
                            .font(.system(size: 32, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)

                        Text(request.topic)
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.leafGreen)

                        Text(request.message)
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(12)
                            .background(PCCTheme.cream.opacity(0.72), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Status")
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.text)

                        Picker("Status", selection: $selectedStatus) {
                            ForEach(SupportRequestStatus.allCases) { status in
                                Text(status.label).tag(status)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Reply shown to user")
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.text)

                        TextEditor(text: $supportNote)
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.ink)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 140)
                            .padding(10)
                            .background(PCCTheme.cream.opacity(0.72), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    }

                    Button {
                        Task {
                            isSubmitting = true
                            await onSubmit(selectedStatus, supportNote.nilIfEmpty)
                            isSubmitting = false
                            dismiss()
                        }
                    } label: {
                        Label(isSubmitting ? "Saving" : "Save Reply", systemImage: isSubmitting ? "hourglass" : "paperplane.fill")
                            .font(.headline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .disabled(isSubmitting)
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, PCCKeyboardSpacing.formBottomPadding)
            }
            .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
            .pccScrollableKeyboardDismiss()
            .pccDismissesKeyboardOnTap()
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }
}

struct MemberApplicationsPanel: View {
    let profiles: [BusinessProfileRecord]
    let subscriptionsByProfileID: [UUID: [BusinessSubscriptionRecord]]
    let updatingProfileID: UUID?
    let onApprove: (BusinessProfileRecord) -> Void
    let onReject: (BusinessProfileRecord) -> Void
    let onSuspend: (BusinessProfileRecord) -> Void

    var body: some View {
        SupportPanel(title: "Member Applications", icon: "checkmark.seal.fill", count: profiles.count, itemIDs: profiles.map { "\($0.id)" }, seenSection: "applications", defaultExpanded: false) {
            if profiles.isEmpty {
                Text("No member applications have been submitted yet.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 12) {
                    ForEach(profiles.prefix(16)) { profile in
                        MemberApplicationReviewCard(
                            profile: profile,
                            subscriptions: subscriptionsByProfileID[profile.id, default: []],
                            isUpdating: updatingProfileID == profile.id,
                            onApprove: {
                                onApprove(profile)
                            },
                            onReject: {
                                onReject(profile)
                            },
                            onSuspend: {
                                onSuspend(profile)
                            }
                        )
                    }
                }
            }
        }
    }
}

struct MemberApplicationReviewCard: View {
    let profile: BusinessProfileRecord
    let subscriptions: [BusinessSubscriptionRecord]
    let isUpdating: Bool
    let onApprove: () -> Void
    let onReject: () -> Void
    let onSuspend: () -> Void

    private var status: BusinessProfileStatus {
        profile.memberStatus
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(profile.businessName)
                            .font(.title3.weight(.black))
                            .foregroundStyle(PCCTheme.ink)

                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption.weight(.black))
                            .foregroundStyle(status == .approved ? PCCTheme.leafGreen : PCCTheme.ink.opacity(0.28))
                    }

                    Text("\(profile.selectedPlan.title) · \(profile.areaScopeID)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PCCTheme.leafGreen)
                }

                Spacer()

                Text(status.displayTitle)
                    .font(.caption.weight(.black))
                    .foregroundStyle(status.supportTint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(status.supportTint.opacity(0.10), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 7) {
                SupportDetailRow(icon: "envelope", title: "Email", value: profile.contactEmail)
                SupportDetailRow(icon: "person", title: "Contact", value: profile.contactName ?? "Not supplied")
                SupportDetailRow(icon: "phone", title: "Phone", value: profile.phone ?? "Not supplied")
                SupportDetailRow(icon: "link", title: "Website", value: profile.website ?? "Not supplied")
                SupportDetailRow(icon: "calendar", title: "Submitted", value: profile.createdAt.formatted(.dateTime.day().month().hour().minute()))
            }

            if let about = profile.about?.nilIfEmpty {
                Text(about)
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            MemberSubscriptionSupportSummary(subscriptions: subscriptions)

            if let rejectionReason = profile.rejectionReason?.nilIfEmpty, status == .rejected {
                MemberProfileReasonNote(title: "Requested changes", note: rejectionReason, color: PCCTheme.pohutukawaOrange)
            }

            if let suspensionReason = profile.suspensionReason?.nilIfEmpty, status == .suspended {
                MemberProfileReasonNote(title: "Suspension reason", note: suspensionReason, color: PCCTheme.pohutukawaRed)
            }

            if let supportNote = profile.supportNote?.nilIfEmpty,
               supportNote != profile.rejectionReason?.nilIfEmpty,
               supportNote != profile.suspensionReason?.nilIfEmpty {
                MemberProfileReasonNote(title: "Support note", note: supportNote, color: PCCTheme.leafGreen)
            }

            HStack(spacing: 9) {
                if status != .approved {
                    SupportStatusButton(title: "Approve", icon: "checkmark.seal.fill", color: PCCTheme.leafGreen, isUpdating: isUpdating, action: onApprove)
                }

                if status != .rejected && status != .archived {
                    SupportStatusButton(title: "Request Changes", icon: "pencil.circle.fill", color: PCCTheme.pohutukawaOrange, isUpdating: isUpdating, action: onReject)
                }

                if status != .suspended && status != .archived {
                    SupportStatusButton(title: "Suspend", icon: "pause.circle.fill", color: PCCTheme.pohutukawaRed, isUpdating: isUpdating, action: onSuspend)
                }
            }
        }
        .padding(14)
        .background(PCCTheme.cream.opacity(0.58), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct MemberProfileReasonNote: View {
    let title: String
    let note: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(color)

            Text(note)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct MemberSubscriptionSupportSummary: View {
    let subscriptions: [BusinessSubscriptionRecord]

    private var activeSubscription: BusinessSubscriptionRecord? {
        subscriptions.first(where: \.isCurrentlyActive)
    }

    private var latestSubscription: BusinessSubscriptionRecord? {
        activeSubscription ?? subscriptions.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Payment and entitlement", systemImage: "creditcard.fill")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.leafGreen)

            if let subscription = latestSubscription {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(subscription.plan?.title ?? subscription.planID)
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.ink)

                        Spacer()

                        Text(subscription.status.capitalized)
                            .font(.caption.weight(.black))
                            .foregroundStyle(subscription.isCurrentlyActive ? PCCTheme.leafGreen : PCCTheme.pohutukawaOrange)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background((subscription.isCurrentlyActive ? PCCTheme.leafGreen : PCCTheme.pohutukawaOrange).opacity(0.10), in: Capsule())
                    }

                    SupportDetailRow(icon: "list.bullet.rectangle", title: "Active limit", value: "\(subscription.activeListingLimit) listings or polls")
                    SupportDetailRow(icon: "arrow.up.forward.circle", title: "Placement rank", value: "\(subscription.placementRank)")
                    SupportDetailRow(icon: "calendar.badge.clock", title: "Period end", value: subscription.currentPeriodEnd?.formatted(.dateTime.day().month().year().hour().minute()) ?? "No expiry from Apple yet")
                    SupportDetailRow(icon: "number", title: "Apple original", value: subscription.appleOriginalTransactionID?.nilIfEmpty ?? "Not recorded")

                    if subscriptions.count > 1 {
                        Text("\(subscriptions.count) subscription records on file. Latest shown first.")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                    }
                }
            } else {
                Text("No verified Apple subscription is attached yet.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PCCTheme.leafGreen.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct MemberProfileDecisionSheet: View {
    let profile: BusinessProfileRecord
    let kind: SupportDashboard.MemberReviewAction.Kind
    let onSubmit: (String?, String?) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var supportNote = ""
    @State private var isSubmitting = false

    private var title: String {
        switch kind {
        case .approve:
            return "Approve Member"
        case .reject:
            return "Request Member Changes"
        case .suspend:
            return "Suspend Member"
        }
    }

    private var fieldTitle: String {
        switch kind {
        case .approve:
            return "Support note"
        case .reject:
            return "Changes needed"
        case .suspend:
            return "Suspension reason"
        }
    }

    private var buttonTitle: String {
        switch kind {
        case .approve:
            return "Approve Member"
        case .reject:
            return "Send Request"
        case .suspend:
            return "Suspend Member"
        }
    }

    private var helperText: String {
        switch kind {
        case .approve:
            return "Optional. Add a short welcome or next step if it helps. Leave blank for a normal approval."
        case .reject:
            return "Optional, but recommended. Tell them what to change so they can apply again without losing the thread."
        case .suspend:
            return "Optional, but recommended. Explain why publishing is paused and what Support needs next."
        }
    }

    private var actionColor: Color {
        switch kind {
        case .approve:
            return PCCTheme.leafGreen
        case .reject:
            return PCCTheme.pohutukawaOrange
        case .suspend:
            return PCCTheme.pohutukawaRed
        }
    }

    private var decisionReason: String? {
        switch kind {
        case .approve:
            return nil
        case .reject, .suspend:
            return reason.nilIfEmpty
        }
    }

    private var visibleSupportNote: String? {
        switch kind {
        case .approve:
            return supportNote.nilIfEmpty
        case .reject, .suspend:
            return supportNote.nilIfEmpty ?? reason.nilIfEmpty
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(title)
                            .font(.system(size: 32, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)

                        Text(profile.businessName)
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.leafGreen)

                        Text("\(profile.selectedPlan.title) · \(profile.areaScopeID)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text(fieldTitle)
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.text)

                        TextEditor(text: kind == .approve ? $supportNote : $reason)
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.ink)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 150)
                            .padding(10)
                            .background(PCCTheme.cream.opacity(0.72), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                        Text(helperText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                    }

                    if kind != .approve {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Extra Support note")
                                .font(.caption.weight(.black))
                                .foregroundStyle(PCCTheme.text)

                            TextEditor(text: $supportNote)
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.ink)
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: 100)
                                .padding(10)
                                .background(PCCTheme.cream.opacity(0.54), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                            Text("Optional. This can be shown to the member, so keep it clear and professional.")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PCCTheme.text)
                        }
                    }

                    Button {
                        Task {
                            isSubmitting = true
                            await onSubmit(decisionReason, visibleSupportNote)
                            isSubmitting = false
                            dismiss()
                        }
                    } label: {
                        Label(isSubmitting ? "Saving" : buttonTitle, systemImage: isSubmitting ? "hourglass" : "paperplane.fill")
                            .font(.headline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(actionColor, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .disabled(isSubmitting)
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, PCCKeyboardSpacing.formBottomPadding)
            }
            .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
            .pccScrollableKeyboardDismiss()
            .pccDismissesKeyboardOnTap()
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }
}

struct PendingListingsReviewPanel: View {
    let events: [LocalEvent]
    let updatingEventID: UUID?
    let onSetStatus: (LocalEvent, ListingStatus) -> Void

    var body: some View {
        SupportPanel(title: "Pending Listings", icon: "tray.full", count: events.count, itemIDs: events.map { "\($0.id)" }, seenSection: "pending-listings", defaultExpanded: false) {
            if events.isEmpty {
                Text("No pending listings are waiting for review.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 12) {
                    ForEach(events) { event in
                        PendingListingReviewCard(
                            event: event,
                            isUpdating: updatingEventID == event.id,
                            onSetStatus: onSetStatus
                        )
                    }
                }
            }
        }
    }
}

struct PendingListingReviewCard: View {
    let event: LocalEvent
    let isUpdating: Bool
    let onSetStatus: (LocalEvent, ListingStatus) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(event.title)
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("\(event.category.rawValue) · \(event.displayLocationName)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PCCTheme.leafGreen)
                }

                Spacer()

                Text(event.createdAt.formatted(.dateTime.day().month().hour().minute()))
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
            }

            if event.unverifiedUserListing {
                Label("Unverified user listing", systemImage: "exclamationmark.shield.fill")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Capsule())
            }

            MemberPublishingSupportSummary(event: event)

            VStack(alignment: .leading, spacing: 7) {
                SupportDetailRow(icon: "mappin.and.ellipse", title: "Venue", value: event.venue)
                SupportDetailRow(icon: "clock", title: "Time", value: event.timeText)
                SupportDetailRow(icon: "tag", title: "Price", value: event.priceLabel)
                SupportDetailRow(icon: "person.2", title: "Audience", value: event.audience)
            }

            Text(event.longDescription)
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)

            if !event.images.isEmpty {
                SupportImageStrip(images: event.images)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Review Contact")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                SupportDetailRow(icon: "person", title: "Name", value: event.contactName ?? "Not supplied")
                SupportDetailRow(icon: "envelope", title: "Email", value: event.contactEmail ?? "Not supplied")
                SupportDetailRow(icon: "phone", title: "Phone", value: event.contactPhone ?? "Not supplied")
            }
            .padding(12)
            .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

            HStack(spacing: 9) {
                SupportStatusButton(title: "Publish", icon: "checkmark.seal.fill", color: PCCTheme.leafGreen, isUpdating: isUpdating) {
                    onSetStatus(event, .published)
                }

                SupportStatusButton(title: "Reject", icon: "xmark.seal.fill", color: PCCTheme.pohutukawaRed, isUpdating: isUpdating) {
                    onSetStatus(event, .rejected)
                }

                SupportStatusButton(title: "Archive", icon: "archivebox.fill", color: PCCTheme.ink.opacity(0.74), isUpdating: isUpdating) {
                    onSetStatus(event, .archived)
                }
            }
        }
        .padding(14)
        .background(PCCTheme.cream.opacity(0.58), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct MemberPublishingSupportSummary: View {
    let event: LocalEvent

    private var signals: [ListingCommercialSignal] {
        ListingCommercialSignalDetector.signals(for: event)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Member publishing review", systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.leafGreen)

            if !signals.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Check listing source and claims", systemImage: "flag.fill")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.pohutukawaRed)

                    ForEach(signals.prefix(3)) { signal in
                        Text("\(signal.label): \(signal.detail)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PCCTheme.text)
                    }
                }
                .padding(10)
                .background(PCCTheme.pohutukawaRed.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct SupportImageStrip: View {
    let images: [EventImage]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Submitted Photos")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(images) { image in
                        SupportImageThumbnail(image: image)
                    }
                }
            }
        }
        .padding(12)
        .background(PCCTheme.leafGreen.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct SupportImageThumbnail: View {
    let image: EventImage

    var body: some View {
        ListingRemoteImageView(
            image: image,
            context: "support image=\(String(image.id.uuidString.prefix(8)))",
            contentMode: .fill
        ) {
            RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                .fill(PCCTheme.cream.opacity(0.68))
                .overlay {
                    Image(systemName: "photo")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }
        }
        .frame(width: 112, height: 84)
        .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct ChangeRequestsReviewPanel: View {
    let requests: [EventChangeRequest]
    let updatingRequestID: UUID?
    let onApprove: (EventChangeRequest) -> Void
    let onReject: (EventChangeRequest) -> Void

    var body: some View {
        SupportPanel(title: "Change Requests", icon: "square.and.pencil", count: requests.count, itemIDs: requests.map { "\($0.id)" }, seenSection: "change-requests", defaultExpanded: false) {
            if requests.isEmpty {
                Text("No edit or removal requests are waiting for review.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 12) {
                    ForEach(requests.prefix(10)) { request in
                        ChangeRequestReviewCard(
                            request: request,
                            isUpdating: updatingRequestID == request.id,
                            onApprove: {
                                onApprove(request)
                            },
                            onReject: {
                                onReject(request)
                            }
                        )
                    }
                }
            }
        }
    }
}

struct ChangeRequestReviewCard: View {
    let request: EventChangeRequest
    let isUpdating: Bool
    let onApprove: () -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(request.supportTitle)
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text(request.event?.title ?? "Linked listing")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PCCTheme.leafGreen)
                }

                Spacer()

                Text(request.status.supportLabel)
                    .font(.caption.weight(.black))
                    .foregroundStyle(request.status.supportTint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(request.status.supportTint.opacity(0.10), in: Capsule())
            }

            if let event = request.event {
                VStack(alignment: .leading, spacing: 7) {
                    SupportDetailRow(icon: "calendar", title: "Current Date", value: event.dateText)
                    SupportDetailRow(icon: "mappin.and.ellipse", title: "Current Venue", value: "\(event.venue), \(event.displayLocationName)")
                    SupportDetailRow(icon: "tag", title: "Current Price", value: event.priceLabel)
                }
            }

            if let requesterNote = request.requesterNote, !requesterNote.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Requester Note")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)

                    Text(requesterNote)
                        .font(.body.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                }
                .padding(12)
                .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            if request.changeType == .editRequest {
                ProposedChangesSummary(changes: request.proposedChanges, current: request.event)
                if request.newImagePath != nil {
                    PendingPhotoComparison(current: request.event?.primaryImage, proposed: request.pendingPhoto)
                }
            } else {
                Label("Approving this request archives the listing. It is not permanently deleted.", systemImage: "archivebox.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PCCTheme.pohutukawaRed.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            if let reviewReason = request.reviewReason {
                SupportReviewOutcome(reason: reviewReason, note: request.supportNote)
            } else if let supportNote = request.supportNote, !supportNote.isEmpty {
                SupportReviewOutcome(reason: nil, note: supportNote)
            }

            if request.isPending {
                HStack(spacing: 9) {
                    SupportStatusButton(title: request.changeType == .removalRequest ? "Archive" : "Apply", icon: "checkmark.seal.fill", color: PCCTheme.leafGreen, isUpdating: isUpdating, action: onApprove)
                    SupportStatusButton(title: "Reject", icon: "xmark.seal.fill", color: PCCTheme.pohutukawaRed, isUpdating: isUpdating, action: onReject)
                }
            }
        }
        .padding(14)
        .background(PCCTheme.cream.opacity(0.58), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct SupportReviewDecisionSheet: View {
    let request: EventChangeRequest
    let kind: SupportDashboard.ReviewAction.Kind
    let onSubmit: (EventReviewReason, String?) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedReason: EventReviewReason
    @State private var supportNote = ""
    @State private var isSubmitting = false

    init(
        request: EventChangeRequest,
        kind: SupportDashboard.ReviewAction.Kind,
        onSubmit: @escaping (EventReviewReason, String?) async -> Void
    ) {
        self.request = request
        self.kind = kind
        self.onSubmit = onSubmit
        _selectedReason = State(initialValue: kind.defaultReason(for: request))
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title)
                            .font(.system(size: 32, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)

                        Text(subtitle)
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.text)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Main reason")
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.text)

                        Picker("Main reason", selection: $selectedReason) {
                            ForEach(kind.reasons(for: request)) { reason in
                                Text(reason.label).tag(reason)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(PCCTheme.leafGreen)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PCCTheme.cream.opacity(0.72), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Short note")
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.text)

                        TextEditor(text: $supportNote)
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.ink)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 112)
                            .padding(10)
                            .background(PCCTheme.cream.opacity(0.72), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                        Text("This is shown to the listing owner with the request result.")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                    }

                    Button {
                        Task {
                            isSubmitting = true
                            await onSubmit(selectedReason, supportNote.nilIfEmpty)
                            isSubmitting = false
                            dismiss()
                        }
                    } label: {
                        Label(buttonTitle, systemImage: isSubmitting ? "hourglass" : buttonIcon)
                            .font(.headline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(buttonColor, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .disabled(isSubmitting)
                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, PCCKeyboardSpacing.formBottomPadding)
            }
            .pccScrollableKeyboardDismiss()
            .pccDismissesKeyboardOnTap()
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                }
            }
        }
    }

    private var title: String {
        switch kind {
        case .approve:
            return request.changeType == .removalRequest ? "Archive Listing" : "Apply Edit"
        case .reject:
            return "Reject Request"
        }
    }

    private var subtitle: String {
        switch kind {
        case .approve:
            return request.changeType == .removalRequest
                ? "Choose why this listing should be removed from public view."
                : "Choose why this request is being approved and applied."
        case .reject:
            return "Choose one clear reason so the listing owner knows what to fix."
        }
    }

    private var buttonTitle: String {
        switch kind {
        case .approve:
            return request.changeType == .removalRequest ? "Archive Listing" : "Apply Edit"
        case .reject:
            return "Reject Request"
        }
    }

    private var buttonIcon: String {
        switch kind {
        case .approve:
            return request.changeType == .removalRequest ? "archivebox.fill" : "checkmark.seal.fill"
        case .reject:
            return "xmark.seal.fill"
        }
    }

    private var buttonColor: Color {
        switch kind {
        case .approve:
            return request.changeType == .removalRequest ? PCCTheme.text : PCCTheme.leafGreen
        case .reject:
            return PCCTheme.pohutukawaRed
        }
    }
}

struct SupportReviewOutcome: View {
    let reason: EventReviewReason?
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let reason {
                Label(reason.label, systemImage: "tag.fill")
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
            }

            if let note, !note.isEmpty {
                Text(note)
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PCCTheme.leafGreen.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct ProposedChangesSummary: View {
    let changes: [String: EventChangeValue]
    var current: LocalEvent? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(summaryRows.isEmpty ? "No field changes detected" : "What changed")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)

            if summaryRows.isEmpty {
                Text("The requester submitted this form with the same values as the live listing. Check the note, or reject if nothing should change.")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(summaryRows, id: \.key) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.label)
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.text)
                        if let from = row.from, !from.isEmpty {
                            Text(from)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PCCTheme.text)
                                .strikethrough()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(row.to)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PCCTheme.leafGreen)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(12)
        .background(PCCTheme.leafGreen.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }

    private var summaryRows: [(key: String, label: String, from: String?, to: String)] {
        let orderedKeys = [
            "title",
            "category",
            "town",
            "venue",
            "start_at",
            "price_label",
            "audience",
            "short_description",
            "long_description",
            "contact_name",
            "contact_email",
            "contact_phone"
        ]

        return orderedKeys.compactMap { key in
            guard let value = changes[key] else { return nil }
            let proposed = displayText(for: key, value: value)
            let existing = currentText(for: key)
            if let existing, existing.caseInsensitiveCompare(proposed) == .orderedSame {
                return nil
            }
            return (key, key.changeRequestLabel, existing, proposed)
        }
    }

    private func currentText(for key: String) -> String? {
        guard let event = current else { return nil }
        switch key {
        case "title": return event.title
        case "category": return event.category.rawValue
        case "town": return event.town.rawValue
        case "venue": return event.venue
        case "start_at": return event.dateText
        case "price_label": return event.priceLabel
        case "audience": return event.audience
        case "short_description": return event.shortDescription
        case "long_description": return event.longDescription
        case "contact_name": return event.contactName
        case "contact_email": return event.contactEmail
        case "contact_phone": return event.contactPhone
        default: return nil
        }
    }

    private func displayText(for key: String, value: EventChangeValue) -> String {
        if key == "start_at", case .string(let raw) = value, let date = ISO8601DateFormatter().date(from: raw) {
            return date.formatted(date: .abbreviated, time: .shortened)
        }
        return value.displayText
    }
}

struct SupportEventListPanel: View {
    let title: String
    let icon: String
    let events: [LocalEvent]
    var defaultExpanded = true

    var body: some View {
        SupportPanel(title: title, icon: icon, count: events.count, itemIDs: events.map { "\($0.id)" }, seenSection: "events-" + title.lowercased().replacingOccurrences(of: " ", with: "-"), defaultExpanded: defaultExpanded) {
            if events.isEmpty {
                Text("No listings in this section.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 10) {
                    ForEach(events.prefix(8)) { event in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(event.title)
                                    .font(.headline.weight(.black))
                                    .foregroundStyle(PCCTheme.ink)

                                Text("\(event.displayLocationName) · \(event.venue)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(PCCTheme.text)

                                Text(event.dateText)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PCCTheme.pohutukawaOrange)

                                if !event.images.isEmpty {
                                    SupportImageStrip(images: event.images)
                                }
                            }

                            Spacer()

                            Text(event.listingStatus.supportLabel)
                                .font(.caption.weight(.black))
                                .foregroundStyle(PCCTheme.leafGreen)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PCCTheme.cream.opacity(0.66), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    }
                }
            }
        }
    }
}

struct SupportPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SupportStatusButton: View {
    let title: String
    let icon: String
    let color: Color
    let isUpdating: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isUpdating {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: icon)
                }
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .font(.caption.weight(.black))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(SupportPressButtonStyle())
        .foregroundStyle(.white)
        .background(isUpdating ? PCCTheme.ink.opacity(0.28) : color, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .disabled(isUpdating)
        .accessibilityLabel(title)
    }
}

/// Support section badges (t262). Two different numbers used to share one orange "unread" badge:
/// inventory totals (Published Events, Ended, Rejected, Archived) and queue sizes. A total never goes
/// down when you look at it, so the badge could never clear. Now:
///  - the orange badge counts only items in this section you have not seen yet, and opening the
///    section marks every item in it as seen (persisted per section, survives relaunch);
///  - the plain total is shown as a neutral grey number that is information, not an alert.
enum SupportSeenLogic {
    static let seenCap = 2000

    static func unseenCount(ids: [String], seen: Set<String>) -> Int {
        Set(ids).subtracting(seen).count
    }

    static func merging(_ ids: [String], into existing: [String], cap: Int = seenCap) -> [String] {
        NotificationBadgeLogic.merging(ids, into: existing, cap: cap)
    }
}

enum SupportSeenStore {
    private static let keyPrefix = "pcc.support.section.seen."

    static func seenIDs(section: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: keyPrefix + section) ?? [])
    }

    @discardableResult
    static func markSeen(_ ids: [String], section: String, defaults: UserDefaults = .standard) -> Set<String> {
        let existing = defaults.stringArray(forKey: keyPrefix + section) ?? []
        let next = SupportSeenLogic.merging(ids, into: existing)
        defaults.set(next, forKey: keyPrefix + section)
        return Set(next)
    }
}

struct SupportPanel<Content: View>: View {
    let title: String
    let icon: String
    let count: Int
    let itemIDs: [String]?
    let seenSection: String?
    let content: Content
    @State private var isExpanded: Bool
    @State private var seenIDs: Set<String> = []

    init(title: String, icon: String, count: Int = 0, itemIDs: [String]? = nil, seenSection: String? = nil, defaultExpanded: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.count = count
        self.itemIDs = itemIDs
        self.seenSection = seenSection
        self.content = content()
        _isExpanded = State(initialValue: defaultExpanded)
        if let seenSection {
            _seenIDs = State(initialValue: SupportSeenStore.seenIDs(section: seenSection))
        }
    }

    private var unseenCount: Int {
        guard let itemIDs, seenSection != nil else { return 0 }
        return SupportSeenLogic.unseenCount(ids: itemIDs, seen: seenIDs)
    }

    private func markSectionSeen() {
        guard isExpanded, let itemIDs, let seenSection, !itemIDs.isEmpty else { return }
        seenIDs = SupportSeenStore.markSeen(itemIDs, section: seenSection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    isExpanded.toggle()
                }
                markSectionSeen()
            } label: {
                HStack(spacing: 10) {
                    Label(title, systemImage: icon)
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Spacer()

                    // t270: no plain total number; a number shows only as the orange "N new" unseen badge.

                    if unseenCount > 0 {
                        Text("\(unseenCount) new")
                            .font(.caption.weight(.black))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(PCCTheme.pohutukawaOrange, in: Capsule())
                            .accessibilityLabel("\(unseenCount) new since you last opened this section")
                    }

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .pccCardStyle()
        .onAppear { markSectionSeen() }
        .pccOnChange(of: itemIDs ?? []) { _, _ in markSectionSeen() }
    }
}

struct PCCSupportField: View {
    let title: String
    @Binding var text: String
    let prompt: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)

            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .padding(13)
                .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
    }
}

struct SupportDetailRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(PCCTheme.pohutukawaOrange)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                Text(value)
                    .font(.body.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
            }
        }
    }
}

private extension ListingStatus {
    var supportLabel: String {
        switch self {
        case .pendingReview: return "Pending"
        case .approvedAwaitingPayment: return "Member Access"
        case .published: return "Published"
        case .rejected: return "Rejected"
        case .archived: return "Archived"
        case .orgCalendar: return "Calendar"
        }
    }
}

private extension EventChangeRequestStatus {
    var supportLabel: String {
        switch self {
        case .pending: return "Pending"
        case .approved: return "Approved"
        case .rejected: return "Rejected"
        case .cancelled: return "Cancelled"
        case .applied: return "Applied"
        }
    }

    var supportTint: Color {
        switch self {
        case .pending:
            return PCCTheme.pohutukawaOrange
        case .approved, .applied:
            return PCCTheme.leafGreen
        case .rejected, .cancelled:
            return PCCTheme.pohutukawaRed
        }
    }
}

private extension SupportRequestStatus {
    var label: String {
        switch self {
        case .open: return "Open"
        case .inReview: return "In Review"
        case .closed: return "Closed"
        }
    }

    var tint: Color {
        switch self {
        case .open: return PCCTheme.pohutukawaOrange
        case .inReview: return PCCTheme.leafGreen
        case .closed: return PCCTheme.text
        }
    }

    var sortPriority: Int {
        switch self {
        case .open: return 0
        case .inReview: return 1
        case .closed: return 2
        }
    }
}

private extension EventReportStatus {
    var label: String {
        switch self {
        case .open: return "Open"
        case .inReview: return "In Review"
        case .closed: return "Closed"
        case .dismissed: return "Dismissed"
        }
    }

    var tint: Color {
        switch self {
        case .open: return PCCTheme.pohutukawaOrange
        case .inReview: return PCCTheme.leafGreen
        case .closed: return PCCTheme.text
        case .dismissed: return PCCTheme.pohutukawaRed
        }
    }

    var sortPriority: Int {
        switch self {
        case .open: return 0
        case .inReview: return 1
        case .closed: return 2
        case .dismissed: return 3
        }
    }
}

private extension SupportDashboard.ReviewAction.Kind {
    func defaultReason(for request: EventChangeRequest) -> EventReviewReason {
        switch self {
        case .approve:
            return .approvedApplied
        case .reject:
            return request.changeType == .removalRequest ? .other : .notEnoughInformation
        }
    }

    func reasons(for request: EventChangeRequest) -> [EventReviewReason] {
        switch self {
        case .approve:
            return [.approvedApplied, .other]
        case .reject:
            return [
                .needsPayment,
                .commercialSubmittedAsFree,
                .promotionUpgradeRequired,
                .notEnoughInformation,
                .unclearLocation,
                .wrongDateTime,
                .wrongCategory,
                .inappropriateWording,
                .inappropriateImage,
                .duplicateListing,
                .other
            ]
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var changeRequestLabel: String {
        switch self {
        case "title": return "Title"
        case "category": return "Category"
        case "town": return "Town"
        case "venue": return "Venue"
        case "start_at": return "Starts"
        case "end_at": return "Ends"
        case "price_label": return "Price"
        case "is_free": return "Free"
        case "audience": return "Audience"
        case "short_description": return "Summary"
        case "long_description": return "Details"
        case "contact_name": return "Contact"
        case "contact_email": return "Email"
        case "contact_phone": return "Phone"
        default: return replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}


// MARK: - t302 Support review of listing photos and organisation changes

/// Current photo next to the replacement waiting in an edit request.
struct PendingPhotoComparison: View {
    let current: EventImage?
    let proposed: EventImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Photo")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)
            HStack(alignment: .top, spacing: 10) {
                photo(title: "Now (live)", image: current)
                Image(systemName: "arrow.right")
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.text)
                    .padding(.top, 40)
                photo(title: "New (waiting)", image: proposed)
            }
        }
        .padding(12)
        .background(PCCTheme.leafGreen.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .accessibilityIdentifier("pendingPhotoComparison")
    }

    private func photo(title: String, image: EventImage?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption2.weight(.black))
                .foregroundStyle(PCCTheme.text)
            ListingRemoteImageView(image: image, context: "support photo compare", contentMode: .fill) {
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .fill(PCCTheme.cream.opacity(0.68))
                    .overlay {
                        Text(image == nil ? "No photo" : "Loading")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PCCTheme.text)
                    }
            }
            .frame(width: 120, height: 90)
            .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
    }
}

struct OrgChangesReviewPanel: View {
    let revisions: [OrgProfileRevision]
    let updatingRevisionID: UUID?
    let imageRequest: (String?) -> URLRequest?
    let onApprove: (OrgProfileRevision) -> Void
    let onReject: (OrgProfileRevision) -> Void

    var body: some View {
        SupportPanel(title: "Organisation Changes", icon: "building.2.crop.circle", count: revisions.count, itemIDs: revisions.map { "\($0.id)-\($0.updatedAt.timeIntervalSince1970)" }, seenSection: "org-changes", defaultExpanded: !revisions.isEmpty) {
            if revisions.isEmpty {
                Text("No organisation changes are waiting. Approved organisations' new names, descriptions and photos wait here before going live.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 12) {
                    ForEach(revisions) { revision in
                        OrgRevisionReviewCard(
                            revision: revision,
                            isUpdating: updatingRevisionID == revision.id,
                            imageRequest: imageRequest,
                            onApprove: { onApprove(revision) },
                            onReject: { onReject(revision) }
                        )
                    }
                }
            }
        }
    }
}

struct OrgRevisionReviewCard: View {
    let revision: OrgProfileRevision
    let isUpdating: Bool
    let imageRequest: (String?) -> URLRequest?
    let onApprove: () -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(revision.profile?.businessName ?? "Organisation")
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)
                    Text("Sent \(revision.updatedAt.formatted(date: .abbreviated, time: .shortened)). The live page still shows the \"Now\" details.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("Waiting")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Capsule())
            }

            ForEach(revision.rows, id: \.key) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.label)
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)
                    if row.isImage {
                        HStack(alignment: .top, spacing: 10) {
                            OrgRevisionImage(title: "Now", request: imageRequest(row.beforeImagePath), hasImage: row.beforeImagePath != nil)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(PCCTheme.text)
                                .padding(.top, 34)
                            OrgRevisionImage(title: "New", request: imageRequest(row.afterImagePath), hasImage: row.afterImagePath != nil)
                        }
                    } else {
                        Text("Now: \(row.before)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("New: \(row.after)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PCCTheme.leafGreen)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 9) {
                SupportStatusButton(title: "Approve", icon: "checkmark.seal.fill", color: PCCTheme.leafGreen, isUpdating: isUpdating, action: onApprove)
                SupportStatusButton(title: "Reject", icon: "xmark.seal.fill", color: PCCTheme.pohutukawaRed, isUpdating: isUpdating, action: onReject)
            }
        }
        .padding(14)
        .background(PCCTheme.cream.opacity(0.58), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .accessibilityIdentifier("orgRevisionReviewCard")
    }
}

struct OrgRevisionImage: View {
    let title: String
    let request: URLRequest?
    let hasImage: Bool
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.black))
                .foregroundStyle(PCCTheme.text)
            ZStack {
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .fill(PCCTheme.cream.opacity(0.68))
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Text(hasImage ? "Loading" : "No photo")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }
            }
            .frame(width: 120, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
        .task(id: request?.url) {
            guard let request else { image = nil; return }
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                image = UIImage(data: data)
            }
        }
    }
}

struct OrgRevisionRejectSheet: View {
    let revision: OrgProfileRevision
    let onSubmit: (String) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Reject organisation changes")
                    .font(.title2.weight(.black))
                    .foregroundStyle(PCCTheme.ink)
                Text("\(revision.profile?.businessName ?? "This organisation") keeps its current public details. The owner is told your reason.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Reason for the owner")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
                TextEditor(text: $note)
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                Button {
                    isSubmitting = true
                    Task {
                        await onSubmit(note.trimmingCharacters(in: .whitespacesAndNewlines))
                        isSubmitting = false
                        dismiss()
                    }
                } label: {
                    Label(isSubmitting ? "Saving" : "Reject changes", systemImage: "xmark.seal.fill")
                        .font(.headline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.borderedProminent)
                .tint(PCCTheme.pohutukawaRed)
                .disabled(isSubmitting || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
            }
            .padding(20)
            .background(PCCScreenBackground())
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSubmitting)
                }
            }
        }
    }
}
