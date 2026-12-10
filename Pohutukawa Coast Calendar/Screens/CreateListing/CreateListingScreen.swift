import SwiftUI
import PhotosUI
import UIKit
import MapKit
import Combine

struct CreateListingScreen: View {
    enum Field: Hashable {
        case title
        case venue
        case cost
        case contactName
        case contactEmail
        case description
        case pollQuestion
        case pollOption(Int)
    }

    enum AuthMode {
        case signUp
        case signIn
    }

    @EnvironmentObject private var userSessionStore: UserSessionStore
    @EnvironmentObject private var accountProfileStore: AccountProfileStore
    @EnvironmentObject private var purchaseService: StoreKitPurchaseService
    @AppStorage("communityCalendar.whatsOn.locationScope") private var selectedLocationScopeID = LocationScope.defaultID
    @State private var draft = PendingListingDraft()
    @State private var authMode: AuthMode = .signUp
    @State private var accountEmail = ""
    @State private var accountPassword = ""
    @State private var accountFullName = ""
    @State private var accountError: String?
    @State private var isAuthenticating = false
    @State private var isShowingAccountForm = false
    @State private var didSubmit = false
    @State private var isSubmitting = false
    @State private var isLoadingPhotos = false
    @State private var submissionError: String?
    @State private var submissionStatus: String?
    @State private var submissionNotice: String?
    @State private var verificationMessage: String?
    @State private var submittedListingID: UUID?
    @State private var submittedListingTitle: String?
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var selectedPhotos: [ListingPhotoUpload] = []
    @State private var locationCatalog = LocationCatalog.local
    @State private var businessAccountState = BusinessAccountState.empty
    @State private var isLoadingBusinessAccount = false
    @State private var hasLoadedLocationCatalog = false
    @State private var highlightedRequiredFields: Set<Field> = []
    @State private var validationMessage: String?
    @FocusState private var focusedField: Field?
    private let listingService: EventListingSubmitting & UserListingFetching & EventChangeRequesting = SupabaseEventService()
    private let locationService: LocationScopeFetching = SupabaseEventService()
    private let businessAccountService: BusinessAccountManaging = SupabaseEventService()
    let onNavigateHome: () -> Void
    let onNavigateWhatsOn: () -> Void
    let onNavigateSettings: () -> Void
    let onApplyForMembership: () -> Void

    /// t275: Org Calendar "Create on this day" fills in the tapped date; everything else is the normal Create flow.
    private func applyPendingDate() {
        guard let day = CreateListingPrefill.takePendingDate() else { return }
        draft.date = day
    }

    init(
        onNavigateHome: @escaping () -> Void = {},
        onNavigateWhatsOn: @escaping () -> Void = {},
        onNavigateSettings: @escaping () -> Void = {},
        onApplyForMembership: @escaping () -> Void = {}
    ) {
        self.onNavigateHome = onNavigateHome
        self.onNavigateWhatsOn = onNavigateWhatsOn
        self.onNavigateSettings = onNavigateSettings
        self.onApplyForMembership = onApplyForMembership
    }

    var body: some View {
        ZStack {
            PCCScreenBackground()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    CreateListingHero()
                        .onAppear(perform: applyPendingDate)

                    if !userSessionStore.isSignedIn {
                        MemberOnlyCreateGate(
                            title: "Organisations only",
                            message: "Only approved Organisations can list here. Create an account to register your Organisation.",
                            buttonTitle: "Create account to register",
                            secondaryTitle: nil,
                            isLoading: false,
                            primaryAction: onApplyForMembership,
                            secondaryAction: nil
                        )
                    } else if !userSessionStore.isEmailVerified {
                        SignedInListingBanner(email: userSessionStore.email) {
                            userSessionStore.signOut()
                            resetForAnotherListing()
                        }

                        EmailVerificationRequiredCard(
                            email: userSessionStore.email,
                            title: "Verify email before member tools",
                            message: "Confirm your email before applying for membership or publishing. This protects listings, receipts and Support follow-up.",
                            resendAction: resendVerificationEmail,
                            refreshAction: refreshVerificationStatus
                        )

                        if let verificationMessage {
                            SettingsInfoMessage(icon: "info.circle", title: "Account status", message: verificationMessage)
                        }
                    } else if !businessAccountState.canSubmitAsOrganisation {
                        SignedInListingBanner(email: userSessionStore.email) {
                            userSessionStore.signOut()
                            resetForAnotherListing()
                        }

                        MemberOnlyCreateGate(
                            title: createGateTitle,
                            message: createGateMessage,
                            buttonTitle: createGateButtonTitle,
                            secondaryTitle: "Refresh status",
                            isLoading: isLoadingBusinessAccount,
                            primaryAction: onApplyForMembership,
                            secondaryAction: {
                                Task { await loadBusinessAccount() }
                            }
                        )
                    } else if didSubmit {
                        SubmissionReceivedCard(
                            listingID: submittedListingID,
                            listingTitle: submittedListingTitle,
                            notice: submissionNotice,
                            onViewListing: showMyListings,
                            onCreateAnother: resetForAnotherListing,
                            onNavigateHome: onNavigateHome,
                            onNavigateWhatsOn: onNavigateWhatsOn
                        )
                    } else {
                        SignedInListingBanner(email: userSessionStore.email) {
                            userSessionStore.signOut()
                            resetForAnotherListing()
                        }

                        PendingListingForm(
                            draft: $draft,
                            locationCatalog: locationCatalog,
                            focusedField: $focusedField,
                            photoPickerItems: $photoPickerItems,
                            selectedPhotos: selectedPhotos,
                            isLoadingPhotos: isLoadingPhotos,
                            isSubmitting: isSubmitting,
                            submissionStatus: submissionStatus,
                            submissionError: submissionError,
                            highlightedFields: highlightedRequiredFields,
                            validationMessage: validationMessage
                        ) {
                            focusedField = nil
                            submitListing()
                        } onRemovePhoto: { photo in
                            removePhoto(photo)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                .padding(.bottom, PCCKeyboardSpacing.formBottomPadding)
                .pccLocksHorizontalScrollWidth()
            }
            .pccScrollableKeyboardDismiss()
            .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
        }
        .pccDismissesKeyboardOnTap {
            focusedField = nil
        }
        .pccKeyboardDoneToolbar {
            focusedField = nil
        }
        .pccOnChange(of: photoPickerItems) { _, newItems in
            Task { await loadPhotos(from: newItems) }
        }
        .task {
            await loadLocationCatalog()
            await loadBusinessAccount()
            applySelectedLocationIfUseful()
            applyAccountProfileIfUseful()
        }
        .refreshable {
            await loadBusinessAccount()
        }
        .pccOnChange(of: selectedLocationScopeID) { _, _ in
            applySelectedLocationIfUseful()
        }
        .pccOnChange(of: userSessionStore.session?.userID) { _, _ in
            Task { await loadBusinessAccount() }
            applyAccountProfileIfUseful()
        }
        .pccOnChange(of: purchaseService.state) { _, newState in
            guard case .activated = newState else { return }
            Task { await loadBusinessAccount() }
        }
    }

    private func resetForAnotherListing() {
        focusedField = nil
        submissionError = nil
        submissionStatus = nil
        submissionNotice = nil
        verificationMessage = nil
        submissionError = nil
        validationMessage = nil
        highlightedRequiredFields = []
        isSubmitting = false
        draft = PendingListingDraft()
        applySelectedLocationIfUseful()
        applyAccountProfileIfUseful()
        didSubmit = false
        submittedListingID = nil
        submittedListingTitle = nil
        selectedPhotos = []
        photoPickerItems = []
    }

    private func showMyListings() {
        didSubmit = false
        onNavigateSettings()
    }

    private func submitListing() {
        guard !isSubmitting,
              userSessionStore.session != nil else { return }

        guard businessAccountState.canSubmitAsOrganisation else {
            submissionError = "Only an approved Organisation with an active subscription can submit. Finish approval and plan in Settings."
            return
        }

        guard let businessProfileID = businessAccountState.profile?.id else {
            submissionError = "We couldn’t confirm which member profile this listing belongs to. Refresh your member status and try again."
            return
        }

        guard userSessionStore.isEmailVerified else {
            verificationMessage = "Verify your email before submitting a listing."
            return
        }

        let validation = draft.validationResult
        guard validation.isValid else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                highlightedRequiredFields = validation.fields
                validationMessage = validation.message
                submissionError = nil
                focusedField = validation.firstField
            }
            return
        }

        Task {
            await MainActor.run {
                isSubmitting = true
                submissionError = nil
                submissionStatus = "Sending listing"
                submissionNotice = nil
                validationMessage = nil
                highlightedRequiredFields = []
            }

            do {
                let photosToUpload = selectedPhotos
                let submittedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let requestedUserID = userSessionStore.session?.userID
                await userSessionStore.refreshIfNeeded()
                guard let session = userSessionStore.session else {
                    throw UserAuthError.signInFailed
                }
                guard requestedUserID == session.userID else {
                    throw SupabaseServiceError.authFailed
                }

                let listingID = try await listingService.submitPendingListing(
                    draft,
                    businessProfileID: businessProfileID,
                    accessToken: session.accessToken
                )

                do {
                    for (index, photo) in photosToUpload.enumerated() {
                        await MainActor.run {
                            submissionStatus = "Uploading photo \(index + 1) of \(photosToUpload.count)"
                        }

                        try await listingService.uploadListingImage(
                            photo,
                            eventID: listingID,
                            userID: session.userID,
                            position: index + 1,
                            accessToken: session.accessToken
                        )
                    }

                    await MainActor.run {
                        submissionNotice = nil
                    }
                } catch {
                    await MainActor.run {
                        submissionNotice = "Your listing was sent for review, but one or more photos could not be uploaded. The text listing is still pending."
                    }
                }

                await MainActor.run {
                    submittedListingID = listingID
                    submittedListingTitle = submittedTitle
                    didSubmit = true
                    // t279: the "submitted" card is the visual; add the shared success haptic and toast.
                    PCCFeedback.success("Listing submitted")
                    isSubmitting = false
                    submissionStatus = nil
                    draft = PendingListingDraft()
                    applySelectedLocationIfUseful()
                    applyAccountProfileIfUseful()
                    selectedPhotos = []
                    photoPickerItems = []
                    validationMessage = nil
                    highlightedRequiredFields = []
                }
            } catch {
                await MainActor.run {
                    isSubmitting = false
                    submissionStatus = nil
                    submissionError = error.pccUserFacingMessage
                    PCCFeedback.error("Not submitted. See the message on the form.")
                }
            }
        }
    }

    @MainActor
    private func loadPhotos(from items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }

        isLoadingPhotos = true
        defer {
            photoPickerItems = []
            isLoadingPhotos = false
        }
        submissionError = nil

        for item in items {
            guard selectedPhotos.count < 5 else { break }

            do {
                if let data = try await item.loadTransferable(type: Data.self),
                   let photo = compressedListingPhoto(from: data) {
                    selectedPhotos.append(photo)
                }
            } catch {
                submissionError = "One photo could not be loaded. Please choose another image."
            }
        }
    }

    private func compressedListingPhoto(from data: Data) -> ListingPhotoUpload? {
        guard let image = UIImage(data: data) else { return nil }

        let maxDimension: CGFloat = 1600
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

        guard let compressed = resized.jpegData(compressionQuality: 0.78) else { return nil }

        return ListingPhotoUpload(
            id: UUID(),
            data: compressed,
            width: Int(targetSize.width.rounded()),
            height: Int(targetSize.height.rounded()),
            mimeType: "image/jpeg"
        )
    }

    private func removePhoto(_ photo: ListingPhotoUpload) {
        selectedPhotos.removeAll { $0.id == photo.id }
    }

    @MainActor
    private func loadLocationCatalog() async {
        guard !hasLoadedLocationCatalog else { return }

        locationCatalog = (try? await locationService.fetchLocationCatalog()) ?? .local
        hasLoadedLocationCatalog = true
        applySelectedLocationIfUseful()
    }

    @MainActor
    private func applySelectedLocationIfUseful() {
        // Disabled: Browse Location must never silently become Event Location.
        // New drafts keep their own location state; the user chooses explicitly.
        // Temporary diagnostic — remove after verification (see GROKS CLEAN UP.V1 doc 16).
        #if DEBUG
        print("[LocationGuard] applySelectedLocationIfUseful would have fired (now no-op)")
        #endif
    }

    @MainActor
    private func authenticate() async {
        guard !isAuthenticating else { return }

        let trimmedEmail = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.localizedCaseInsensitiveContains("@") else {
            accountError = "Enter a valid email address."
            return
        }

        guard !accountPassword.isEmpty else {
            accountError = authMode == .signIn
                ? "Enter your password to sign in."
                : "Create a password with at least 6 characters."
            return
        }

        if authMode == .signUp {
            let trimmedName = accountFullName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmedName.count >= 2 else {
                accountError = "Enter the name we should greet you with."
                return
            }
        }

        guard accountPassword.count >= 6 else {
            accountError = "Password must be at least 6 characters."
            return
        }

        isAuthenticating = true
        accountError = nil

        do {
            switch authMode {
            case .signUp:
                try await userSessionStore.signUp(email: trimmedEmail, password: accountPassword, fullName: accountFullName)
            case .signIn:
                try await userSessionStore.signIn(email: trimmedEmail, password: accountPassword)
            }

            accountPassword = ""
            isAuthenticating = false
            withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                isShowingAccountForm = false
            }
            applyAccountProfileIfUseful()
        } catch UserAuthError.signUpNeedsConfirmation {
            isAuthenticating = false
            accountError = "Check your email to confirm your account, then sign in."
            authMode = .signIn
            accountPassword = ""
        } catch {
            isAuthenticating = false
            accountError = authMode == .signUp
                ? "Account could not be created. Try signing in if you already have one."
                : "Sign in failed. Check your email and password, then try again."
        }
    }

    @MainActor
    private func loadBusinessAccount() async {
        guard let session = userSessionStore.session else {
            businessAccountState = .empty
            isLoadingBusinessAccount = false
            return
        }

        let requestedUserID = session.userID
        isLoadingBusinessAccount = true
        defer { isLoadingBusinessAccount = false }

        await userSessionStore.refreshIfNeeded()
        let activeSession = userSessionStore.session ?? session
        guard activeSession.userID == requestedUserID,
              userSessionStore.session?.userID == requestedUserID else {
            businessAccountState = .empty
            return
        }

        do {
            let loaded = try await businessAccountService.fetchBusinessAccount(
                userID: activeSession.userID,
                accessToken: activeSession.accessToken
            )
            guard userSessionStore.session?.userID == requestedUserID else {
                return
            }
            businessAccountState = loaded
            print("[Create] loaded profileStatus=\(loaded.profile?.memberStatus.rawValue ?? "nil") active=\(loaded.activeSubscription?.planID ?? "none")")
        } catch is CancellationError {
            print("[Create] loadBusinessAccount cancelled (stale overlapping refresh)")
        } catch {
            guard userSessionStore.session?.userID == requestedUserID else { return }
            submissionError = error.pccUserFacingMessage
            print("[Create] loadBusinessAccount failed: \(error.localizedDescription)")
        }
    }

    private var createGateTitle: String {
        guard let profile = businessAccountState.profile else { return "Register your Organisation" }

        switch profile.memberStatus {
        case .pendingReview: return "Organisation pending review"
        case .approved: return "Subscription required"
        case .rejected: return "Organisation needs changes"
        case .suspended: return "Organisation suspended"
        case .archived: return "Organisation archived"
        }
    }

    private var createGateMessage: String {
        guard let profile = businessAccountState.profile else {
            return "Only Organisations with an active plan can list here. Register your Organisation in Settings, get Support approval, then subscribe."
        }

        switch profile.memberStatus {
        case .pendingReview:
            return "Support is reviewing your Organisation. Listing and polling tools unlock after approval and an active subscription."
        case .approved:
            return "Your Organisation is approved. Choose or renew a subscription in Settings before you can create listings or polls."
        case .rejected:
            return profile.rejectionReason ?? profile.supportNote ?? "Support needs changes before this Organisation can list. Open Settings to review the next step."
        case .suspended:
            return [profile.suspensionReason ?? profile.supportNote, "Your organisation is suspended. Contact Support to have it reinstated."].compactMap { $0 }.joined(separator: " ")
        case .archived:
            return "This Organisation is archived. Open Settings to register again or contact Support."
        }
    }

    private var createGateButtonTitle: String {
        guard let profile = businessAccountState.profile else { return "Register in Settings" }
        return profile.memberStatus == .approved ? "Choose subscription" : "Open Organisation"
    }

    @MainActor
    private func sendPasswordResetEmail() async {
        let trimmedEmail = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.localizedCaseInsensitiveContains("@") else {
            accountError = "Enter your email first, then tap Forgot password."
            return
        }

        accountError = nil
        do {
            try await userSessionStore.sendPasswordResetEmail(email: trimmedEmail)
            accountError = "Password reset email sent. Check your inbox, then come back and sign in."
        } catch {
            accountError = "Password reset email could not be sent. Check the address and try again."
        }
    }

    @MainActor
    private func resendVerificationEmail() async {
        do {
            try await userSessionStore.resendVerificationEmail()
            verificationMessage = "Open the link in your email, then tap Check again."
        } catch {
            verificationMessage = error.pccUserFacingMessage
        }
    }

    @MainActor
    private func refreshVerificationStatus() async {
        do {
            try await userSessionStore.refreshNow()
            verificationMessage = userSessionStore.isEmailVerified
                ? "Email verified. You can submit listings now."
                : "Still waiting for email confirmation."
        } catch {
            verificationMessage = "Could not refresh account status. Please sign in again."
        }
    }

    private func applyAccountProfileIfUseful() {
        guard userSessionStore.isSignedIn else { return }

        let profile = accountProfileStore.profile
        if draft.contactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.contactName = profile.listingContactName
        }

        if draft.contactEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let email = profile.listingContactEmail
            draft.contactEmail = email.isEmpty ? "" : email
        }
    }
}

struct CreateAccountPrompt: View {
    let isExpanded: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.title2.weight(.black))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in or create account")
                        .font(.headline.weight(.black))

                    Text("Free, quick, and keeps local listings accountable.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }

                Spacer(minLength: 8)

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.black))
            }
            .foregroundStyle(.white)
            .padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? "Hide account form" : "Sign in or create account")
    }
}

struct MemberOnlyCreateGate: View {
    let title: String
    let message: String
    let buttonTitle: String
    let secondaryTitle: String?
    let isLoading: Bool
    let primaryAction: () -> Void
    let secondaryAction: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
                    .frame(width: 42, height: 42)
                    .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Circle())

                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text(message)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(2)
                }
            }

            Button(action: primaryAction) {
                Label(buttonTitle, systemImage: "checkmark.seal.fill")
                    .font(.headline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

            if let secondaryTitle, let secondaryAction {
                Button(action: secondaryAction) {
                    Label(isLoading ? "Checking" : secondaryTitle, systemImage: isLoading ? "hourglass" : "arrow.clockwise")
                        .font(.subheadline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
                .foregroundStyle(PCCTheme.leafGreen)
                .background(PCCTheme.cream.opacity(0.70), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .disabled(isLoading)
            }
        }
        .padding(18)
        .pccCardStyle()
    }
}

struct ListingAccountGate: View {
    @Binding var mode: CreateListingScreen.AuthMode
    @Binding var fullName: String
    @Binding var email: String
    @Binding var password: String
    @Binding var confirmPassword: String
    let isAuthenticating: Bool
    let errorMessage: String?
    let onForgotPassword: (() -> Void)?
    let onSubmit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(mode == .signUp ? "Create your account" : "Welcome back")
                    .font(.title2.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text(mode == .signUp ? "Use an email and password so you can manage your listings later." : "Sign in to continue creating your listing.")
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(3)
            }

            HStack(spacing: 8) {
                AccountModeButton(title: "Create account", isSelected: mode == .signUp) {
                    mode = .signUp
                }

                AccountModeButton(title: "Sign in", isSelected: mode == .signIn) {
                    mode = .signIn
                }
            }

            if mode == .signUp {
                PCCFormField(title: "User name", text: $fullName, prompt: "Isaac")
                    .textInputAutocapitalization(.words)
            }

            PCCFormField(title: "Email", text: $email, prompt: "you@example.co.nz")
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            VStack(alignment: .leading, spacing: 8) {
                Text("Password")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                SecureField("At least 6 characters", text: $password)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(PCCTheme.ink)
                    .tint(PCCTheme.leafGreen)
                    .padding(13)
                    .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                if mode == .signUp {
                    SecureField("Confirm password", text: $confirmPassword)
                        .textFieldStyle(.plain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(PCCTheme.ink)
                        .tint(PCCTheme.leafGreen)
                        .padding(13)
                        .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                }

                if mode == .signIn, let onForgotPassword {
                    Button(action: onForgotPassword) {
                        Text("Forgot password?")
                            .font(.footnote.weight(.black))
                            .foregroundStyle(PCCTheme.leafGreen)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            }

            Button(action: onSubmit) {
                Label(buttonTitle, systemImage: isAuthenticating ? "hourglass" : "person.crop.circle.badge.plus")
                    .font(.headline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(isAuthenticating ? PCCTheme.ink.opacity(0.28) : PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            .disabled(isAuthenticating)
        }
        .padding(20)
        .pccCardStyle()
    }

    private var buttonTitle: String {
        if isAuthenticating {
            return mode == .signUp ? "Creating Account" : "Signing In"
        }

        return mode == .signUp ? "Create account" : "Sign in"
    }
}

struct AccountModeButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.black))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .foregroundStyle(isSelected ? .white : PCCTheme.leafGreen)
                .background(isSelected ? PCCTheme.leafGreen : PCCTheme.cream.opacity(0.70), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct SignedInListingBanner: View {
    let email: String?
    let onSignOut: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(PCCTheme.leafGreen)

            VStack(alignment: .leading, spacing: 3) {
                Text("Submitting as")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                Text(email ?? "Signed-in account")
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)
                    .lineLimit(1)
            }

            Spacer()

            Button("Sign out", action: onSignOut)
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.pohutukawaRed)
        }
        .padding(14)
        .background(.white.opacity(0.88), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct MyListingsPanel: View {
    let listings: [LocalEvent]
    let changeRequests: [EventChangeRequest]
    let isLoading: Bool
    let errorMessage: String?
    let actionMessage: String?
    let onSelectListing: (LocalEvent) -> Void
    let onEditListing: (LocalEvent) -> Void
    let onRemoveListing: (LocalEvent) -> Void
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Org's Listings")
                        .font(.title3.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("Track listings you can manage.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)
                        .padding(9)
                        .background(PCCTheme.leafGreen.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            .pccCardStyle()

            if let actionMessage {
                Label(actionMessage, systemImage: "paperplane.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PCCTheme.leafGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(PCCTheme.pohutukawaOrange)
                    Text("Loading your listings")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }
            } else if let errorMessage {
                VStack(alignment: .leading, spacing: 10) {
                    Label(errorMessage, systemImage: "wifi.exclamationmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PCCTheme.pohutukawaRed)

                    Button("Try Again", action: onRefresh)
                        .font(.subheadline.weight(.black))
                        .foregroundStyle(PCCTheme.leafGreen)
                }
            } else if listings.isEmpty {
                Text("Listings you can manage will appear here after they are sent for review.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            } else {
                VStack(spacing: 10) {
                    ForEach(listings, id: \.id) { listing in
                        MyListingCard(
                            listing: listing,
                            pendingRequest: pendingRequest(for: listing),
                            latestRequest: latestRequest(for: listing),
                            onView: {
                                onSelectListing(listing)
                            },
                            onEdit: {
                                onEditListing(listing)
                            },
                            onRemove: {
                                onRemoveListing(listing)
                            }
                        )
                    }
                }
            }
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
}

struct MyListingCard: View {
    let listing: LocalEvent
    let pendingRequest: EventChangeRequest?
    let latestRequest: EventChangeRequest?
    let onView: () -> Void
    let onEdit: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onView) {
            ListingRemoteImageView(
                image: listing.primaryImage,
                context: "my listing card event=\(String(listing.id.uuidString.prefix(8)))",
                contentMode: .fill
            ) {
                if listing.isPoll {
                    PollImagePlaceholderView()
                } else {
                    EventImagePlaceholderView()
                }
            }
            .frame(height: 112)
            .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(listing.title)
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text(listing.isPoll ? "\(listing.displayLocationName) · Poll closes \(listing.endDate.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))" : "\(listing.displayLocationName) · \(listing.venue)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text(listing.listingStatus.userLabel)
                    .font(.caption.weight(.black))
                    .foregroundStyle(listing.listingStatus.userTint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(listing.listingStatus.userTint.opacity(0.10), in: Capsule())
            }

            HStack(spacing: 9) {
                if listing.isPoll {
                    Label("Poll", systemImage: "chart.bar.doc.horizontal")
                    Label(listing.listingStatus == .published ? "Collecting answers" : "Review first", systemImage: "checklist")
                } else {
                    Label(listing.dateText, systemImage: "calendar")
                    Label(listing.timeText, systemImage: "clock")
                }
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(PCCTheme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.74)

            Text(editNote)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(2)

            ListingAnalyticsCompactView(event: listing)

            if let pendingRequest {
                Label("\(pendingRequest.supportTitle) waiting for Support review", systemImage: "clock.badge.exclamationmark")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Capsule())
            } else if listing.listingStatus != .archived, latestRequest?.status == .rejected {
                Label("Action needed: tap View to read Support feedback", systemImage: "exclamationmark.circle.fill")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(PCCTheme.pohutukawaRed.opacity(0.10), in: Capsule())
            } else if listing.listingStatus != .archived, let latestRequest, latestRequest.status != .pending {
                ReviewedRequestSummary(request: latestRequest)
            }

            HStack(spacing: 9) {
                Button(action: onView) {
                    Label("View", systemImage: "eye.fill")
                        .font(.caption.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                Button(action: onEdit) {
                    Label("Edit", systemImage: "pencil")
                        .font(.caption.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .foregroundStyle(pendingRequest == nil ? PCCTheme.text : PCCTheme.text)
                .background(PCCTheme.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .disabled(pendingRequest != nil)

                if listing.listingStatus == .archived {
                    Text("Archived")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(PCCTheme.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        .accessibilityLabel("Archived")
                } else {
                    Button(action: onRemove) {
                        Label("Remove", systemImage: "archivebox")
                            .font(.caption.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(canRemove ? PCCTheme.pohutukawaRed : PCCTheme.text)
                    .background(PCCTheme.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .disabled(!canRemove)
                }
            }
        }
        .padding(13)
        .background(.white.opacity(0.86), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }

    private var canRemove: Bool {
        pendingRequest == nil && listing.listingStatus != .archived
    }

    private var editNote: String {
        switch listing.listingStatus {
        case .pendingReview:
            return "Pending review. You can remove it now; it will leave the public queue."
        case .approvedAwaitingPayment:
            return "Approved. Complete member subscription setup in Settings before it goes public."
        case .published:
            return "Published. Future edits to price, date, venue, photos or promotion will return to review."
        case .rejected:
            return "Support did not approve this listing. Tap View to read notes, then Edit or Remove."
        case .archived:
            return "Archived listing."
        case .orgCalendar:
            return "Saved on the organisation calendar."
        }
    }
}

struct UserListingDetailSheet: View {
    let listing: LocalEvent
    let pendingRequest: EventChangeRequest?
    let latestRequest: EventChangeRequest?
    let requests: [EventChangeRequest]
    let onEdit: () -> Void
    let onRemove: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    ListingRemoteImageView(
                        image: listing.primaryImage,
                        context: "my listing detail event=\(String(listing.id.uuidString.prefix(8)))",
                        contentMode: .fit
                    ) {
                        if listing.isPoll {
                            PollImagePlaceholderView()
                        } else {
                            EventImagePlaceholderView()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 180)
                    .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        Text(listing.listingStatus.userLabel)
                            .font(.caption.weight(.black))
                            .foregroundStyle(listing.listingStatus.userTint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(listing.listingStatus.userTint.opacity(0.12), in: Capsule())

                        Text(listing.title)
                            .font(.system(size: 34, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(listing.shortDescription)
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.text)
                            .lineSpacing(3)
                    }
                    .padding(20)
                    .pccCardStyle()

                    if listing.listingStatus == .rejected {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Needs work", systemImage: "exclamationmark.circle.fill")
                                .font(.headline.weight(.black))
                                .foregroundStyle(PCCTheme.pohutukawaRed)
                            Text("Support did not approve this listing. There is no extra written reason on file. Edit and send it back, or Remove to archive it.")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .lineSpacing(3)
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .pccCardStyle()
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        if listing.isPoll {
                            UserListingInfoRow(icon: "calendar.badge.clock", title: "Closes", value: listing.dateText)
                            UserListingInfoRow(icon: "location", title: "Area", value: listing.displayLocationName)
                            UserListingInfoRow(icon: "person.crop.circle", title: "Asked by", value: listing.organiserDisplayName)
                        } else {
                            UserListingInfoRow(icon: "calendar", title: "Date", value: listing.dateText)
                            UserListingInfoRow(icon: "clock", title: "Time", value: listing.timeText)
                            UserListingInfoRow(icon: "mappin.and.ellipse", title: "Location", value: "\(listing.venue), \(listing.displayLocationName)")
                            UserListingInfoRow(icon: "tag", title: "Price", value: listing.priceLabel)
                            UserListingInfoRow(icon: "person.2", title: "Audience", value: listing.audience)
                        }
                    }
                    .padding(18)
                    .pccCardStyle()

                    if listing.isPoll {
                        PollOwnerResultsPanel(event: listing)
                    }

                    ListingAnalyticsDetailCard(event: listing)

                    if let pendingRequest, pendingRequest.changeType == .editRequest {
                        PendingEditOwnerCard(request: pendingRequest)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label(pendingRequest == nil ? "Changes go back through review." : "Request already waiting for review.", systemImage: "lock.shield")
                            .font(.headline.weight(.black))
                            .foregroundStyle(PCCTheme.ink)

                        Text(reviewCopy)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(PCCTheme.text)
                            .lineSpacing(3)

                        HStack(spacing: 9) {
                            Button {
                                dismiss()
                                onEdit()
                            } label: {
                                Label("Edit", systemImage: "pencil")
                                    .font(.caption.weight(.black))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(pendingRequest == nil ? .white : PCCTheme.text)
                            .background(pendingRequest == nil ? PCCTheme.leafGreen : PCCTheme.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                            .disabled(pendingRequest != nil)

                            Button {
                                dismiss()
                                onRemove()
                            } label: {
                                Label("Remove", systemImage: "archivebox")
                                    .font(.caption.weight(.black))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(pendingRequest == nil ? .white : PCCTheme.text)
                            .background(pendingRequest == nil ? PCCTheme.pohutukawaRed : PCCTheme.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                            .disabled(pendingRequest != nil)
                        }
                    }
                    .padding(18)
                    .pccCardStyle()

                    if !requests.isEmpty {
                        ListingRequestHistory(requests: requests)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                .padding(.bottom, PCCKeyboardSpacing.standardBottomInset)
            }
                .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            .background(PCCScreenBackground())
            .navigationTitle("Your Listing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                }
            }
        }
    }

    private var reviewCopy: String {
        if let pendingRequest {
            return "\(pendingRequest.supportTitle) is pending. Support will review it before anything changes publicly."
        }

        return "For launch safety, edits and removal requests are reviewed before they affect the public listing."
    }
}

struct PollOwnerResultsPanel: View {
    let event: LocalEvent
    private let service: PollResponding

    @EnvironmentObject private var userSessionStore: UserSessionStore
    @State private var results: PollResults = .empty
    @State private var customResponses: [PollCustomResponse] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    init(event: LocalEvent, service: PollResponding = SupabaseEventService()) {
        self.event = event
        self.service = service
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Poll Results")
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("Option totals are anonymous. Custom answers stay private to you and Support.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(2)
                }
            }

            if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(PCCTheme.pohutukawaOrange)
                    Text("Loading poll results")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }
            } else if let errorMessage {
                Label(errorMessage, systemImage: "wifi.exclamationmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            } else {
                VStack(spacing: 8) {
                    if resultRows.isEmpty {
                        Text("No answers yet.")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(PCCTheme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(resultRows, id: \.option) { row in
                            PollOwnerResultRow(
                                title: row.option,
                                count: row.count,
                                total: max(results.totalResponses, 1)
                            )
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 9) {
                    Text("Custom answers")
                        .font(.subheadline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    if customResponses.isEmpty {
                        Text("No custom answers have been submitted.")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                    } else {
                        ForEach(customResponses.prefix(8)) { response in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(response.customAnswer)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(PCCTheme.text)
                                    .fixedSize(horizontal: false, vertical: true)

                                Text(response.createdAt.formatted(.dateTime.day().month().hour().minute()))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PCCTheme.text)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        }
                    }
                }
                .padding(12)
                .background(PCCTheme.leafGreen.opacity(0.06), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }
        }
        .padding(18)
        .pccCardStyle()
        .task(id: event.id) {
            await loadResults()
        }
    }

    private var resultRows: [(option: String, count: Int)] {
        results.counts
            .sorted {
                if $0.responseCount != $1.responseCount {
                    return $0.responseCount > $1.responseCount
                }
                return $0.optionText.localizedCaseInsensitiveCompare($1.optionText) == .orderedAscending
            }
            .map { ($0.optionText, $0.responseCount) }
    }

    @MainActor
    private func loadResults() async {
        let requestContext = userSessionStore.captureAccountContext()
        isLoading = true
        errorMessage = nil

        do {
            await userSessionStore.refreshIfNeeded()
            guard userSessionStore.isCurrent(requestContext) else { return }

            if let session = userSessionStore.session {
                let loadedResults = try await service.fetchOwnerPollResponseCounts(
                    eventID: event.id,
                    accessToken: session.accessToken
                )
                let loadedCustomResponses = try await service.fetchPollCustomResponses(
                    eventID: event.id,
                    accessToken: session.accessToken
                )
                guard userSessionStore.isCurrent(requestContext) else { return }
                results = loadedResults
                customResponses = loadedCustomResponses
            } else {
                let loadedResults = try await service.fetchPollResponseCounts(eventID: event.id)
                guard userSessionStore.isCurrent(requestContext) else { return }
                results = loadedResults
            }

            isLoading = false
        } catch {
            guard userSessionStore.isCurrent(requestContext) else { return }
            errorMessage = "Poll results could not be loaded yet."
            isLoading = false
        }
    }
}

private struct PollOwnerResultRow: View {
    let title: String
    let count: Int
    let total: Int

    private var percentage: Double {
        guard total > 0 else { return 0 }
        return Double(count) / Double(total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)
                    .lineLimit(2)

                Spacer()

                Text("\(count)")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.82), in: Capsule())
            }

            GeometryReader { proxy in
                Capsule()
                    .fill(PCCTheme.pohutukawaOrange.opacity(0.72))
                    .frame(width: progressWidth(in: proxy.size.width), alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PCCTheme.ink.opacity(0.08), in: Capsule())
            }
            .frame(height: 5)
        }
        .padding(11)
        .background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }

    private func progressWidth(in availableWidth: CGFloat) -> CGFloat {
        guard availableWidth.isFinite else { return 0 }
        let resolvedWidth = max(0, availableWidth) * CGFloat(percentage)
        return resolvedWidth.isFinite ? max(0, resolvedWidth) : 0
    }
}

struct ListingAnalyticsCompactView: View {
    let event: LocalEvent
    private let service: ListingAnalyticsFetching

    @EnvironmentObject private var userSessionStore: UserSessionStore
    @State private var analytics: ListingAnalyticsSnapshot = .zero
    @State private var isLoading = false

    init(event: LocalEvent, service: ListingAnalyticsFetching = SupabaseEventService()) {
        self.event = event
        self.service = service
    }

    var body: some View {
        HStack(spacing: 8) {
            AnalyticsPill(value: isLoading ? "..." : "\(analytics.impressions)", label: "shown")
            AnalyticsPill(value: isLoading ? "..." : "\(analytics.detailViews)", label: "opened")
            AnalyticsPill(value: isLoading ? "..." : "\(analytics.engagementTaps)", label: "engaged")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Listing analytics. \(analytics.impressions) shown, \(analytics.detailViews) opened, \(analytics.engagementTaps) engaged.")
        .task(id: event.id) {
            await loadAnalytics()
        }
    }

    @MainActor
    private func loadAnalytics() async {
        guard userSessionStore.isSignedIn else {
            analytics = .zero
            return
        }

        let requestContext = userSessionStore.captureAccountContext()
        isLoading = true
        await userSessionStore.refreshIfNeeded()
        guard userSessionStore.isCurrent(requestContext) else { return }

        do {
            if let session = userSessionStore.session {
                let loadedAnalytics = try await service.fetchListingAnalytics(
                    eventID: event.id,
                    accessToken: session.accessToken
                )
                guard userSessionStore.isCurrent(requestContext) else { return }
                analytics = loadedAnalytics
            }
        } catch {
            guard userSessionStore.isCurrent(requestContext) else { return }
            analytics = .zero
        }

        isLoading = false
    }
}

struct AnalyticsPill: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.leafGreen)
            Text(label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(PCCTheme.text)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(PCCTheme.leafGreen.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct ListingAnalyticsDetailCard: View {
    let event: LocalEvent
    private let service: ListingAnalyticsFetching

    @EnvironmentObject private var userSessionStore: UserSessionStore
    @State private var analytics: ListingAnalyticsSnapshot = .zero
    @State private var isLoading = false
    @State private var errorMessage: String?

    init(event: LocalEvent, service: ListingAnalyticsFetching = SupabaseEventService()) {
        self.event = event
        self.service = service
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Listing Insights")
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text("See how people discover and engage with this listing.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(2)
                }
            }

            HStack(spacing: 8) {
                AnalyticsPill(value: isLoading ? "..." : "\(analytics.impressions)", label: "shown")
                AnalyticsPill(value: isLoading ? "..." : "\(analytics.detailViews)", label: "opened")
                AnalyticsPill(value: isLoading ? "..." : "\(analytics.engagementTaps)", label: "engaged")
            }

            AnalyticsBarGraph(analytics: analytics)

            Text("Compare visibility and engagement throughout the life of your listing.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PCCTheme.text)

            if let errorMessage {
                Label(errorMessage, systemImage: "wifi.exclamationmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            } else if analytics == .zero {
                Text("Activity will appear as people discover this listing.")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
            }
        }
        .padding(18)
        .pccCardStyle()
        .task(id: event.id) {
            await loadAnalytics()
        }
    }

    @MainActor
    private func loadAnalytics() async {
        guard userSessionStore.isSignedIn else {
            analytics = .zero
            return
        }

        let requestContext = userSessionStore.captureAccountContext()
        isLoading = true
        errorMessage = nil
        await userSessionStore.refreshIfNeeded()
        guard userSessionStore.isCurrent(requestContext) else { return }

        do {
            if let session = userSessionStore.session {
                let loadedAnalytics = try await service.fetchListingAnalytics(
                    eventID: event.id,
                    accessToken: session.accessToken
                )
                guard userSessionStore.isCurrent(requestContext) else { return }
                analytics = loadedAnalytics
            }
        } catch {
            guard userSessionStore.isCurrent(requestContext) else { return }
            analytics = .zero
            errorMessage = "Analytics could not be loaded yet."
        }

        isLoading = false
    }
}

struct AnalyticsBarGraph: View {
    let analytics: ListingAnalyticsSnapshot

    private var rows: [(label: String, value: Int)] {
        [
            ("Shown", analytics.impressions),
            ("Opened", analytics.detailViews),
            ("Engaged", analytics.engagementTaps),
            ("Saved", analytics.saves),
            ("Shared", analytics.shares)
        ]
    }

    private var maxValue: Int {
        max(rows.map(\.value).max() ?? 1, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(rows, id: \.label) { row in
                HStack(spacing: 10) {
                    Text(row.label)
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)
                        .frame(width: 64, alignment: .leading)

                    GeometryReader { proxy in
                        let availableWidth = proxy.size.width.isFinite ? max(proxy.size.width, 0) : 0
                        let divisor = max(maxValue, 1)
                        let resolvedWidth = availableWidth * CGFloat(row.value) / CGFloat(divisor)
                        let width = resolvedWidth.isFinite ? max(8, resolvedWidth) : 8
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(row.label == "Shown" ? PCCTheme.pohutukawaOrange : PCCTheme.leafGreen)
                            .frame(width: width)
                    }
                    .frame(height: 12)

                    Text("\(row.value)")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
        .padding(12)
        .background(PCCTheme.cream.opacity(0.62), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct ListingRequestHistory: View {
    let requests: [EventChangeRequest]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Listing Activity")
                    .font(.title3.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                Text("Support decisions and notes stay attached to this listing.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
            }

            VStack(spacing: 10) {
                ForEach(requests) { request in
                    UserRequestTimelineCard(request: request)
                }
            }
        }
        .padding(18)
        .pccCardStyle()
    }
}

struct UserRequestTimelineCard: View {
    let request: EventChangeRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.supportTitle.capitalized)
                        .font(.headline.weight(.black))
                        .foregroundStyle(PCCTheme.ink)

                    Text(request.createdAt.formatted(.dateTime.day().month().year().hour().minute()))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text(request.status.userStatusLabel)
                    .font(.caption.weight(.black))
                    .foregroundStyle(request.status.userStatusTint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(request.status.userStatusTint.opacity(0.10), in: Capsule())
            }

            if let requesterNote = request.requesterNote, !requesterNote.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your note")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)

                    Text(requesterNote)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                }
            }

            if let reviewReason = request.reviewReason {
                VStack(alignment: .leading, spacing: 8) {
                    Label(reviewReason.label, systemImage: request.status == .rejected ? "exclamationmark.circle.fill" : "tag.fill")
                        .font(.subheadline.weight(.black))
                        .foregroundStyle(request.status == .rejected ? PCCTheme.pohutukawaRed : PCCTheme.leafGreen)

                    Text(reviewReason.userNextStep(for: request.changeType, status: request.status))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(3)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(request.status == .rejected ? PCCTheme.pohutukawaRed.opacity(0.07) : PCCTheme.leafGreen.opacity(0.07), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            if let supportNote = request.supportNote, !supportNote.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Support note")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)

                    Text(supportNote)
                        .font(.body.weight(.medium))
                        .foregroundStyle(PCCTheme.text)
                        .lineSpacing(3)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PCCTheme.cream.opacity(0.68), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            if request.status == .pending {
                Label("Support has not reviewed this request yet.", systemImage: "clock.badge.exclamationmark")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }
        }
        .padding(13)
        .background(PCCTheme.cream.opacity(0.54), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct ReviewedRequestSummary: View {
    let request: EventChangeRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(request.userSummary, systemImage: request.userSummaryIcon)
                .font(.caption.weight(.black))
                .foregroundStyle(request.userSummaryTint)

            if let supportNote = request.supportNote, !supportNote.isEmpty {
                Text(supportNote)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct UserListingInfoRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon)
                .font(.headline.weight(.bold))
                .foregroundStyle(PCCTheme.pohutukawaOrange)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                Text(value)
                    .font(.body.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ListingEditRequestSheet: View {
    let listing: LocalEvent
    let onSubmit: (ListingEditDraft, String?, ListingPhotoUpload?) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: ListingEditDraft
    @State private var requesterNote = ""
    @State private var isSubmitting = false
    // t302: an optional replacement photo; it stays private until Support approves the edit.
    @State private var photoPickerItem: PhotosPickerItem?
    @State private var newPhoto: ListingPhotoUpload?
    @State private var newPhotoPreview: UIImage?
    @State private var photoMessage: String?

    init(listing: LocalEvent, onSubmit: @escaping (ListingEditDraft, String?, ListingPhotoUpload?) async -> Void) {
        self.listing = listing
        self.onSubmit = onSubmit
        _draft = State(initialValue: ListingEditDraft(event: listing))
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Request an edit")
                            .font(.system(size: 34, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)

                        Text("Your public listing will not change until Support reviews this request.")
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.text)
                            .lineSpacing(3)
                    }
                    .padding(20)
                    .pccCardStyle()

                    VStack(alignment: .leading, spacing: 14) {
                        PCCFormField(title: "Event Name", text: $draft.title, prompt: "Event name")
                        PCCFormField(title: "Venue", text: $draft.venue, prompt: "Venue")

                        LegacyListingLocationPicker(town: $draft.town)

                        Picker("Category", selection: $draft.category) {
                            ForEach(EventCategory.allCases) { category in
                                Text(category.shortLabel).tag(category)
                            }
                        }

                        if draft.isPoll {
                            DatePicker(
                                "Poll closes",
                                selection: $draft.pollClosesAt,
                                in: draft.pollCloseEditRange,
                                displayedComponents: [.date, .hourAndMinute]
                            )
                        } else {
                            DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                            Toggle("Add a time", isOn: $draft.hasTime)
                            if draft.hasTime {
                                DatePicker("Time", selection: $draft.time, displayedComponents: .hourAndMinute)
                            }
                        }

                        PCCFormField(title: "Cost", text: $draft.priceLabel, prompt: "Free, koha, $20")
                        PCCFormField(title: "Audience", text: $draft.audience, prompt: "Everyone")
                        PCCFormField(title: "Contact Name", text: $draft.contactName, prompt: "Organiser or venue")
                        PCCFormField(title: "Contact Email", text: $draft.contactEmail, prompt: "name@example.co.nz")
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        PCCFormField(title: "Contact Phone", text: $draft.contactPhone, prompt: "Optional phone")
                            .keyboardType(.phonePad)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Short Description")
                                .font(.caption.weight(.black))
                                .foregroundStyle(PCCTheme.text)

                            TextEditor(text: $draft.shortDescription)
                                .frame(minHeight: 96)
                                .scrollContentBackground(.hidden)
                                .padding(10)
                                .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Extra details")
                                .font(.caption.weight(.black))
                                .foregroundStyle(PCCTheme.text)

                            TextEditor(text: $draft.longDescription)
                                .frame(minHeight: 118)
                                .scrollContentBackground(.hidden)
                                .padding(10)
                                .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Note (optional)")
                                .font(.caption.weight(.black))
                                .foregroundStyle(PCCTheme.text)

                            TextEditor(text: $requesterNote)
                                .frame(minHeight: 82)
                                .scrollContentBackground(.hidden)
                                .padding(10)
                                .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        }

                        replacementPhotoSection
                    }
                    .padding(20)
                    .pccCardStyle()

                    Button {
                        submit()
                    } label: {
                        Label(isSubmitting ? "Sending Request" : "Send Edit Request", systemImage: isSubmitting ? "hourglass" : "paperplane.fill")
                            .font(.headline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(draft.canSubmit && !isSubmitting ? PCCTheme.leafGreen : PCCTheme.ink.opacity(0.28), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .disabled(!draft.canSubmit || isSubmitting)
                }
                .padding(.horizontal, 16)
                .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                .padding(.bottom, PCCKeyboardSpacing.formBottomPadding)
            }
                .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
            .pccScrollableKeyboardDismiss()
            .background(PCCScreenBackground())
            .navigationTitle("Edit Request")
            .navigationBarTitleDisplayMode(.inline)
            .pccDismissesKeyboardOnTap()
            .pccKeyboardDoneToolbar {
                UIApplication.pccDismissKeyboard()
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .disabled(isSubmitting)
                }
            }
        }
    }

    private var replacementPhotoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Photo")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)

            HStack(spacing: 12) {
                Group {
                    if let newPhotoPreview {
                        Image(uiImage: newPhotoPreview)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ListingRemoteImageView(
                            image: listing.primaryImage,
                            context: "edit request current photo",
                            contentMode: .fill
                        ) {
                            EventImagePlaceholderView()
                        }
                    }
                }
                .frame(width: 92, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    PhotosPicker(selection: $photoPickerItem, matching: .images) {
                        Label(newPhoto == nil ? "Choose a new photo" : "Choose a different photo", systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.black))
                    }
                    .tint(PCCTheme.leafGreen)
                    .accessibilityIdentifier("editRequestPhotoPicker")

                    if newPhoto != nil {
                        Button("Keep the current photo") {
                            newPhoto = nil
                            newPhotoPreview = nil
                            photoPickerItem = nil
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PCCTheme.text)
                    }
                }
            }

            Text(photoMessage ?? (newPhoto == nil
                ? "Optional. A new photo is checked by Support with the rest of your edit."
                : "New photo added. The current photo stays on the public listing until Support approves."))
                .font(.caption.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .pccOnChange(of: photoPickerItem) { _, item in
            Task { await loadPickedPhoto(item) }
        }
    }

    @MainActor
    private func loadPickedPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data),
              let jpeg = image.jpegData(compressionQuality: 0.72) else {
            photoMessage = "That photo couldn't be opened. Please try another."
            return
        }
        photoMessage = nil
        newPhotoPreview = image
        newPhoto = ListingPhotoUpload(
            id: UUID(),
            data: jpeg,
            width: Int(image.size.width.rounded()),
            height: Int(image.size.height.rounded()),
            mimeType: "image/jpeg"
        )
    }

    private func submit() {
        guard !isSubmitting else { return }
        isSubmitting = true

        Task {
            await onSubmit(draft, requesterNote.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, newPhoto)
            await MainActor.run {
                isSubmitting = false
            }
        }
    }
}

struct ListingRemovalRequestSheet: View {
    let listing: LocalEvent
    let onSubmit: (String?) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var requesterNote = ""
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Remove this listing?")
                            .font(.system(size: 34, weight: .black, design: .serif))
                            .foregroundStyle(PCCTheme.ink)

                        Text(listing.title)
                            .font(.title3.weight(.black))
                            .foregroundStyle(PCCTheme.leafGreen)

                        Text("It will come off the public board. Support can restore it if this was a mistake. Poll answers and listing history stay on file.")
                            .font(.body.weight(.medium))
                            .foregroundStyle(PCCTheme.text)
                            .lineSpacing(3)
                    }
                    .padding(20)
                    .pccCardStyle()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Note for Support")
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.text)

                        TextEditor(text: $requesterNote)
                            .frame(minHeight: 112)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .background(PCCTheme.cream.opacity(0.7), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    }
                    .padding(20)
                    .pccCardStyle()

                    Button {
                        submit()
                    } label: {
                        Label(isSubmitting ? "Removing" : "Remove listing", systemImage: isSubmitting ? "hourglass" : "archivebox.fill")
                            .font(.headline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(isSubmitting ? PCCTheme.ink.opacity(0.28) : PCCTheme.pohutukawaRed, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .disabled(isSubmitting)
                }
                .padding(.horizontal, 16)
                .padding(.top, PCCKeyboardSpacing.standardTopPadding)
                .padding(.bottom, PCCKeyboardSpacing.formBottomPadding)
            }
                .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
            .pccBottomKeyboardInset(PCCKeyboardSpacing.formBottomInset)
            .pccScrollableKeyboardDismiss()
            .background(PCCScreenBackground())
            .navigationTitle("Remove Listing")
            .navigationBarTitleDisplayMode(.inline)
            .pccDismissesKeyboardOnTap()
            .pccKeyboardDoneToolbar {
                UIApplication.pccDismissKeyboard()
            }
            .toolbar {
                ToolbarItem(placement: .pccTopBarTrailing) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.headline.weight(.bold))
                    .disabled(isSubmitting)
                }
            }
        }
    }

    private func submit() {
        guard !isSubmitting else { return }
        isSubmitting = true

        Task {
            await onSubmit(requesterNote.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
            await MainActor.run {
                isSubmitting = false
            }
        }
    }
}

private struct ListingDraftValidationResult {
    let fields: Set<CreateListingScreen.Field>
    let firstField: CreateListingScreen.Field?
    let message: String?

    var isValid: Bool {
        fields.isEmpty
    }
}

private extension PendingListingDraft {
    var validationResult: ListingDraftValidationResult {
        var fields: [CreateListingScreen.Field] = []

        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fields.append(.title)
        }

        switch listingKind {
        case .event:
            if venue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fields.append(.venue)
            }

            if shortDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fields.append(.description)
            }
        case .poll:
            if pollQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fields.append(.pollQuestion)
            }

            let filledOptionCount = pollOptions.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            if filledOptionCount < 2 {
                for index in pollOptions.indices.prefix(2) where pollOptions[index].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fields.append(.pollOption(index))
                }
            }
        }

        let uniqueFields = Set(fields)
        let noun = uniqueFields.count == 1 ? "field" : "fields"
        let message = uniqueFields.isEmpty ? nil : "Please complete the highlighted required \(noun), then submit again."

        return ListingDraftValidationResult(
            fields: uniqueFields,
            firstField: fields.first,
            message: message
        )
    }

    func isRequiredFieldEmpty(_ field: CreateListingScreen.Field) -> Bool {
        switch field {
        case .title:
            return title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .venue:
            return listingKind == .event && venue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .description:
            return listingKind == .event && shortDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .pollQuestion:
            return listingKind == .poll && pollQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .pollOption(let index):
            let filledOptionCount = pollOptions.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            guard listingKind == .poll,
                  filledOptionCount < 2,
                  pollOptions.indices.contains(index) else { return false }
            return pollOptions[index].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .cost, .contactName, .contactEmail:
            return false
        }
    }
}

struct CreateListingHero: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("CREATE", systemImage: "plus.circle.fill")
                .font(.caption.weight(.black))
                .tracking(1.4)
                .foregroundStyle(PCCTheme.pohutukawaOrange)

            Text("Organisation listings")
                .font(.system(size: 38, weight: .black, design: .serif))
                .foregroundStyle(PCCTheme.ink)

            Text("Only approved Organisations with an active plan can publish listings and polls.")
                .font(.title3.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .pccCardStyle()
    }
}

struct PendingListingForm: View {
    @Binding var draft: PendingListingDraft
    let locationCatalog: LocationCatalog
    @FocusState.Binding var focusedField: CreateListingScreen.Field?
    @Binding var photoPickerItems: [PhotosPickerItem]
    let selectedPhotos: [ListingPhotoUpload]
    let isLoadingPhotos: Bool
    let isSubmitting: Bool
    let submissionStatus: String?
    let submissionError: String?
    let highlightedFields: Set<CreateListingScreen.Field>
    let validationMessage: String?
    let onSubmit: () -> Void
    let onRemovePhoto: (ListingPhotoUpload) -> Void

    private var hasValidationWarning: Bool {
        validationMessage != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("What are you creating?")
                .font(.title3.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            ListingKindSelector(kind: $draft.listingKind)

            ListingPhotoPickerSection(
                photoPickerItems: $photoPickerItems,
                selectedPhotos: selectedPhotos,
                isLoadingPhotos: isLoadingPhotos,
                isDisabled: isSubmitting,
                onRemovePhoto: onRemovePhoto
            )

            PCCFormField(
                title: draft.listingKind == .poll ? "Poll title" : "Listing title",
                text: $draft.title,
                prompt: draft.listingKind == .poll ? "Community feedback, club vote, quick survey" : "Coastal concert, market, class",
                isRequired: true,
                isInvalid: isInvalid(.title),
                helperText: "Add a short clear title."
            )
                .focused($focusedField, equals: .title)

            if draft.listingKind == .event {
                ListingVenueAutocompleteField(
                    draft: $draft,
                    locationCatalog: locationCatalog,
                    focusedField: $focusedField,
                    isInvalid: isInvalid(.venue)
                )
            }

            ListingLocationPicker(draft: $draft, locationCatalog: locationCatalog)

            if draft.listingKind == .poll {
                PollBuilderSection(draft: $draft, focusedField: $focusedField, highlightedFields: highlightedFields)
            }

            if draft.listingKind == .poll {
                DatePicker(
                    "Poll closes",
                    selection: $draft.pollClosesAt,
                    in: PollCloseWindow.range(),
                    displayedComponents: [.date, .hourAndMinute]
                )
                Text("The poll opens when it’s published and closes at this time. It then shows as Finished until midnight.")
                    .font(.caption)
                    .foregroundStyle(PCCTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                Toggle("Add a time", isOn: $draft.hasTime)
                if draft.hasTime {
                    DatePicker("Time", selection: $draft.time, displayedComponents: .hourAndMinute)
                }

                Picker("Repeats", selection: $draft.recurrence) {
                    ForEach(ListingRecurrence.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }

                if draft.recurrence != .none {
                    Toggle("Set a last date", isOn: $draft.hasRecurrenceEnd)
                    if draft.hasRecurrenceEnd {
                        DatePicker("Last date", selection: $draft.recurrenceUntil, in: draft.date..., displayedComponents: .date)
                    }
                    Text("A repeating listing counts as one listing.")
                        .font(.caption)
                        .foregroundStyle(PCCTheme.text)
                }
            }

            PCCFormField(title: "Cost", text: $draft.priceLabel, prompt: "Free, koha, $20")
                .focused($focusedField, equals: .cost)

            if !draft.commercialSignals.isEmpty {
                CommercialSignalWarning(signals: draft.commercialSignals)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(draft.listingKind == .poll ? "Extra context" : "Description")
                        .font(.caption.weight(.black))
                        .foregroundStyle(isInvalid(.description) ? PCCTheme.pohutukawaRed : PCCTheme.text)

                    if draft.listingKind == .event {
                        Text("Required")
                            .font(.caption2.weight(.black))
                            .foregroundStyle(isInvalid(.description) ? PCCTheme.pohutukawaRed : PCCTheme.text)
                    }
                }

                TextEditor(text: $draft.shortDescription)
                    .frame(minHeight: 112)
                    .focused($focusedField, equals: .description)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(
                        isInvalid(.description) ? PCCTheme.pohutukawaRed.opacity(0.08) : PCCTheme.cream.opacity(0.7),
                        in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                            .stroke(isInvalid(.description) ? PCCTheme.pohutukawaRed.opacity(0.82) : .white.opacity(0.2), lineWidth: isInvalid(.description) ? 2 : 1)
                    }
                    .overlay(alignment: .topLeading) {
                        if draft.shortDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(draft.listingKind == .poll ? "Tell people why you’re asking." : "What should locals know?")
                                .font(.body.weight(.medium))
                                .foregroundStyle(PCCTheme.text)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 18)
                                .allowsHitTesting(false)
                        }
                }

                if isInvalid(.description) {
                    Label("Add a short description so Support and locals understand it.", systemImage: "arrow.up.circle.fill")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.pohutukawaRed)
                }
            }

            ListingTopicMultiPicker(category: $draft.category, topics: $draft.topics)

            VStack(alignment: .leading, spacing: 12) {
                Text("Contact")
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)

                PCCFormField(title: "Contact name", text: $draft.contactName, prompt: "Organiser or venue")
                    .focused($focusedField, equals: .contactName)
                PCCFormField(title: "Contact email", text: $draft.contactEmail, prompt: "name@example.co.nz")
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .contactEmail)
            }
            .padding(13)
            .background(PCCTheme.leafGreen.opacity(0.06), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

            ListingReviewNote()

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PCCTheme.pohutukawaRed.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            if let submissionError {
                Label(submissionError, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            }

            if let submissionStatus {
                Label(submissionStatus, systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.leafGreen)
            }

            Button(action: onSubmit) {
                Label(isSubmitting ? "Sending \(draft.listingKind.label)" : "Submit \(draft.listingKind.label) for Review", systemImage: isSubmitting ? "hourglass" : "paperplane.fill")
                    .font(.headline.weight(.black))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(isSubmitting ? PCCTheme.ink.opacity(0.28) : (hasValidationWarning ? PCCTheme.pohutukawaOrange : PCCTheme.leafGreen), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            .disabled(isSubmitting)
        }
        .font(.body.weight(.medium))
        .foregroundStyle(PCCTheme.ink)
        .padding(20)
        .pccCardStyle()
    }

    private func isInvalid(_ field: CreateListingScreen.Field) -> Bool {
        highlightedFields.contains(field)
            && draft.isRequiredFieldEmpty(field)
    }
}

struct ListingVenueAutocompleteField: View {
    @Binding var draft: PendingListingDraft
    let locationCatalog: LocationCatalog
    @FocusState.Binding var focusedField: CreateListingScreen.Field?
    let isInvalid: Bool
    @StateObject private var autocomplete = AddressAutocompleteStore()

    private var shouldShowSuggestions: Bool {
        focusedField == .venue
            && !autocomplete.suggestions.isEmpty
            && draft.venue.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PCCFormField(
                title: "Location or address",
                text: $draft.venue,
                prompt: "Hall, street address, beach, club or cafe",
                isRequired: true,
                isInvalid: isInvalid,
                helperText: "Start typing, then tap a suggested place or address."
            )
            .focused($focusedField, equals: .venue)
            .textContentType(.fullStreetAddress)
            .pccOnChange(of: draft.venue) { _, newValue in
                autocomplete.update(query: newValue)
            }

            if autocomplete.isSearching {
                Label("Finding nearby matches", systemImage: "location.magnifyingglass")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
            }

            if shouldShowSuggestions {
                VStack(spacing: 0) {
                    ForEach(autocomplete.suggestions.prefix(5)) { suggestion in
                        Button {
                            apply(suggestion)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: suggestion.iconName)
                                    .font(.body.weight(.black))
                                    .foregroundStyle(PCCTheme.leafGreen)
                                    .frame(width: 24, height: 24)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(suggestion.title)
                                        .font(.subheadline.weight(.black))
                                        .foregroundStyle(PCCTheme.ink)
                                        .lineLimit(1)

                                    if !suggestion.subtitle.isEmpty {
                                        Text(suggestion.subtitle)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(PCCTheme.text)
                                            .lineLimit(2)
                                    }
                                }

                                Spacer(minLength: 8)

                                Image(systemName: "arrow.up.left")
                                    .font(.caption.weight(.black))
                                    .foregroundStyle(PCCTheme.text)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if suggestion.id != autocomplete.suggestions.prefix(5).last?.id {
                            Divider()
                                .overlay(PCCTheme.ink.opacity(0.08))
                                .padding(.leading, 46)
                        }
                    }
                }
                .background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                        .stroke(.white.opacity(0.36), lineWidth: 1)
                }
            }
        }
        .onDisappear {
            autocomplete.clear()
        }
    }

    private func apply(_ suggestion: AddressAutocompleteSuggestion) {
        draft.venue = suggestion.displayValue

        if let scope = locationCatalog.bestScopeMatch(forAddressText: suggestion.displayValue) {
            draft.locationScopeID = scope.id
            draft.locationDisplayName = scope.name
            draft.town = scope.primaryTown ?? .all
        }

        autocomplete.accept(suggestion)
        focusedField = nil
    }
}

struct AddressAutocompleteSuggestion: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String

    var displayValue: String {
        [title, subtitle]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    var iconName: String {
        "mappin.and.ellipse"
    }

    init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
        id = [title, subtitle].joined(separator: "|")
    }
}

@MainActor
final class AddressAutocompleteStore: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var suggestions: [AddressAutocompleteSuggestion] = []
    @Published private(set) var isSearching = false
    private let completer = MKLocalSearchCompleter()
    private var acceptedValue = ""

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        completer.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: -41.2865, longitude: 174.7762),
            span: MKCoordinateSpan(latitudeDelta: 14, longitudeDelta: 18)
        )
    }

    func update(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        guard trimmed.count >= 3, trimmed != acceptedValue else {
            clear()
            return
        }

        isSearching = true
        completer.queryFragment = trimmed
    }

    func accept(_ suggestion: AddressAutocompleteSuggestion) {
        acceptedValue = suggestion.displayValue
        clear()
    }

    func clear() {
        isSearching = false
        suggestions = []
        completer.queryFragment = ""
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let mapped = completer.results.map { completion in
            (title: completion.title, subtitle: completion.subtitle)
        }

        Task { @MainActor in
            self.suggestions = mapped.map {
                AddressAutocompleteSuggestion(title: $0.title, subtitle: $0.subtitle)
            }
            self.isSearching = false
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.suggestions = []
            self.isSearching = false
        }
    }
}

struct ListingLocationPicker: View {
    @Binding var draft: PendingListingDraft
    let locationCatalog: LocationCatalog
    @State private var query = ""

    private var selectedScope: LocationScope {
        locationCatalog.scope(id: draft.locationScopeID)
            ?? LocationScope.primaryScope(for: draft.town)
    }

    private var matchingScopes: [LocationScope] {
        let selected = selectedScope
        let scopes = locationCatalog.scopes.sorted { lhs, rhs in
            if lhs.kind.rawValue != rhs.kind.rawValue {
                return lhs.kind.rawValue < rhs.kind.rawValue
            }
            return lhs.name < rhs.name
        }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            return Array(([selected] + locationCatalog.quickScopes + scopes).uniquedByID().prefix(24))
        }
        return Array(scopes.filter { $0.matchesSearch(trimmedQuery) }.prefix(30))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Location")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)

                Text("Choose the closest named place. Search uses the wider NZ location catalogue while keeping local ladders where we have them.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PCCTheme.text)
                    .lineSpacing(2)
            }

            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(PCCTheme.text)

                TextField("Search place", text: $query)
                    .font(.body.weight(.bold))
                    .textInputAutocapitalization(.words)

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(PCCTheme.text)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(PCCTheme.cream.opacity(0.74), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(matchingScopes) { scope in
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) {
                                draft.locationScopeID = scope.id
                                draft.locationDisplayName = scope.name
                                draft.town = scope.primaryTown ?? .all
                                query = ""
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(scope.name)
                                    .font(.subheadline.weight(.black))
                                    .lineLimit(1)

                                Text(scope.kind.rawValue)
                                    .font(.caption2.weight(.bold))
                                    .opacity(0.78)
                            }
                            .foregroundStyle(scope.id == selectedScope.id ? .white : PCCTheme.leafGreen)
                            .frame(minWidth: 112, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(scope.id == selectedScope.id ? PCCTheme.pohutukawaOrange : .white.opacity(0.76), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.trailing, 18)
            }

            Text(locationCatalog.ladder(for: selectedScope.id).map(\.name).joined(separator: "  →  "))
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.leafGreen.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .padding(13)
        .background(PCCTheme.leafGreen.opacity(0.06), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

private extension LocationCatalog {
    func bestScopeMatch(forAddressText addressText: String) -> LocationScope? {
        let normalizedAddress = addressText.pccAddressSearchNormalized
        guard !normalizedAddress.isEmpty else { return nil }

        let candidates = scopes
            .filter { $0.kind == .place || $0.kind == .community || $0.kind == .widerArea || $0.kind == .region }
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind {
                    return lhs.kind.sortOrder < rhs.kind.sortOrder
                }

                return lhs.name.count > rhs.name.count
            }

        return candidates.first { scope in
            let searchableTerms = [scope.name, scope.subtitle] + scope.searchTerms
            return searchableTerms
                .map(\.pccAddressSearchNormalized)
                .filter { !$0.isEmpty }
                .contains { normalizedAddress.contains($0) }
        }
    }
}

private extension LocationScopeKind {
    var sortOrder: Int {
        switch self {
        case .place: return 0
        case .community: return 1
        case .widerArea: return 2
        case .region: return 3
        case .country: return 4
        }
    }
}

private extension String {
    var pccAddressSearchNormalized: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct LegacyListingLocationPicker: View {
    @Binding var town: CoastTown

    var body: some View {
        Picker("Location", selection: $town) {
            ForEach(CoastTown.allCases.filter { $0 != .all }) { town in
                Text(town.rawValue).tag(town)
            }
        }
    }
}

private extension Array where Element == LocationScope {
    func uniquedByID() -> [LocationScope] {
        var seen: Set<String> = []
        return filter { scope in
            seen.insert(scope.id).inserted
        }
    }
}

struct ListingKindSelector: View {
    @Binding var kind: ListingKind

    var body: some View {
        HStack(spacing: 10) {
            kindButton(.event, icon: "rectangle.and.pencil.and.ellipsis", title: "Listing")
            kindButton(.poll, icon: "chart.bar.doc.horizontal", title: "Polling")
        }
    }

    private func kindButton(_ value: ListingKind, icon: String, title: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) {
                kind = value
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.black))

                Text(title)
                    .font(.subheadline.weight(.black))
            }
            .foregroundStyle(kind == value ? .white : PCCTheme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(kind == value ? PCCTheme.leafGreen : PCCTheme.cream.opacity(0.72), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct PollBuilderSection: View {
    @Binding var draft: PendingListingDraft
    @FocusState.Binding var focusedField: CreateListingScreen.Field?
    let highlightedFields: Set<CreateListingScreen.Field>

    private var optionCountText: String {
        "\(draft.pollOptions.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count)/\(PollDetails.maxOptions)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Poll")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)

                    Text("Add 2 to 10 answer options. The next answer field appears as people fill them in.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text(optionCountText)
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }

            PCCFormField(
                title: "Question",
                text: $draft.pollQuestion,
                prompt: "What should the community choose?",
                isRequired: true,
                isInvalid: isInvalid(.pollQuestion),
                helperText: "Write the question people are voting on."
            )
                .focused($focusedField, equals: .pollQuestion)

            VStack(spacing: 8) {
                ForEach(Array(draft.pollOptions.indices), id: \.self) { index in
                    let field = CreateListingScreen.Field.pollOption(index)
                    let invalid = isInvalid(field)

                    HStack(spacing: 8) {
                        TextField("Answer \(index + 1)", text: optionBinding(index))
                            .font(.body.weight(.bold))
                            .textInputAutocapitalization(.sentences)
                            .foregroundStyle(PCCTheme.ink)
                            .tint(PCCTheme.leafGreen)
                            .focused($focusedField, equals: field)
                            .padding(12)
                            .background(invalid ? PCCTheme.pohutukawaRed.opacity(0.08) : .white.opacity(0.76), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                                    .stroke(invalid ? PCCTheme.pohutukawaRed.opacity(0.82) : .white.opacity(0.2), lineWidth: invalid ? 2 : 1)
                            }

                        if draft.pollOptions.count > 2 {
                            Button {
                                draft.pollOptions.remove(at: index)
                                normalizeOptions()
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(PCCTheme.pohutukawaRed.opacity(0.72))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if invalid {
                        Label("Add at least two answer options.", systemImage: "arrow.up.circle.fill")
                            .font(.caption.weight(.black))
                            .foregroundStyle(PCCTheme.pohutukawaRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            Toggle(isOn: $draft.allowsCustomPollAnswer) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Allow custom answer")
                        .font(.subheadline.weight(.black))
                    Text("People can write their own response, capped at \(PollDetails.customAnswerLimit) characters.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                }
            }
            .tint(PCCTheme.leafGreen)
        }
        .padding(13)
        .background(PCCTheme.pohutukawaOrange.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }

    private func optionBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { draft.pollOptions.indices.contains(index) ? draft.pollOptions[index] : "" },
            set: { value in
                guard draft.pollOptions.indices.contains(index) else { return }
                draft.pollOptions[index] = value
                normalizeOptions()
            }
        )
    }

    private func normalizeOptions() {
        while draft.pollOptions.count < 2 {
            draft.pollOptions.append("")
        }

        let hasRoom = draft.pollOptions.count < PollDetails.maxOptions
        let lastOptionHasText = !(draft.pollOptions.last ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if hasRoom && lastOptionHasText {
            draft.pollOptions.append("")
        }

        while draft.pollOptions.count > 2,
              draft.pollOptions.suffix(2).allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            draft.pollOptions.removeLast()
        }
    }

    private func isInvalid(_ field: CreateListingScreen.Field) -> Bool {
        highlightedFields.contains(field)
            && draft.isRequiredFieldEmpty(field)
    }
}


struct ListingTopicMultiPicker: View {
    @Binding var category: EventCategory
    @Binding var topics: [EventCategory]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Topics")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            Text("Tap every topic that fits. Leave the rest off.")
                .font(.caption.weight(.medium))
                .foregroundStyle(PCCTheme.text)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                ForEach(EventCategory.allCases) { topic in
                    let on = topics.contains(topic)
                    Button {
                        toggle(topic)
                    } label: {
                        Text(topic.shortLabel)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(on ? .white : PCCTheme.ink)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.horizontal, 12)
                            .background(on ? PCCTheme.leafGreen : PCCTheme.ink.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear {
            if topics.isEmpty {
                topics = [category]
            }
        }
    }

    private func toggle(_ topic: EventCategory) {
        if let index = topics.firstIndex(of: topic) {
            if topics.count > 1 {
                topics.remove(at: index)
            }
        } else {
            topics.append(topic)
        }
        category = topics.first ?? .community
    }
}

struct ListingTopicPreview: View {
    let topics: [ListingTopic]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Topics")
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.text)

            Text("These are based on the category and wording, and match the Browse by topic filters in What’s On.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(topics.filter { $0 != .all }) { topic in
                        HStack(spacing: 6) {
                            Image(systemName: topic.icon)
                                .font(.caption.weight(.black))

                            Text(topic.shortLabel)
                                .font(.caption.weight(.black))
                        }
                        .foregroundStyle(PCCTheme.leafGreen)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.72), in: Capsule())
                    }
                }
                .padding(.trailing, 20)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PCCTheme.leafGreen.opacity(0.06), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct CommercialSignalWarning: View {
    let signals: [ListingCommercialSignal]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Support may review this closely", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.black))
                .foregroundStyle(PCCTheme.pohutukawaOrange)

            Text("We spotted wording that can look commercial. Publishing is limited to approved members with an active subscription, so Support may ask for edits before this goes live.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(2)

            ForEach(signals.prefix(3)) { signal in
                Text("\(signal.label): \(signal.detail)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct ListingPhotoPickerSection: View {
    @Binding var photoPickerItems: [PhotosPickerItem]
    let selectedPhotos: [ListingPhotoUpload]
    let isLoadingPhotos: Bool
    let isDisabled: Bool
    let onRemovePhoto: (ListingPhotoUpload) -> Void

    private var remainingSlots: Int {
        max(0, 5 - selectedPhotos.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Listing image")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)

                    Text("Start with a strong photo. You can add up to 5.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PCCTheme.text)
                }

                Spacer()

                Text("\(selectedPhotos.count)/5")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }

            if selectedPhotos.isEmpty {
                PhotosPicker(
                    selection: $photoPickerItems,
                    maxSelectionCount: remainingSlots,
                    matching: .images
                ) {
                    VStack(spacing: 12) {
                        Image(systemName: isLoadingPhotos ? "hourglass" : "photo.badge.plus")
                            .font(.system(size: 34, weight: .bold))

                        Text(isLoadingPhotos ? "Preparing photo" : "Upload image or photo")
                            .font(.headline.weight(.black))

                        Text("Tap to choose from your photo library")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                    }
                    .foregroundStyle(PCCTheme.leafGreen)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                    .background(.white.opacity(0.48), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                            .stroke(PCCTheme.leafGreen.opacity(0.28), style: StrokeStyle(lineWidth: 2, dash: [8, 7]))
                    }
                }
                .buttonStyle(.plain)
                .disabled(isDisabled || isLoadingPhotos)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(selectedPhotos) { photo in
                            ListingPhotoThumbnail(photo: photo) {
                                onRemovePhoto(photo)
                            }
                            .disabled(isDisabled)
                        }
                    }
                    .padding(.vertical, 2)
                }

                PhotosPicker(
                    selection: $photoPickerItems,
                    maxSelectionCount: remainingSlots,
                    matching: .images
                ) {
                    Label(photoButtonTitle, systemImage: isLoadingPhotos ? "hourglass" : "photo.on.rectangle.angled")
                        .font(.subheadline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.plain)
                .foregroundStyle(remainingSlots > 0 && !isDisabled ? PCCTheme.leafGreen : PCCTheme.text)
                .background(PCCTheme.leafGreen.opacity(remainingSlots > 0 && !isDisabled ? 0.10 : 0.04), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                .disabled(remainingSlots == 0 || isDisabled || isLoadingPhotos)
            }
        }
        .padding(13)
        .background(PCCTheme.cream.opacity(0.52), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }

    private var photoButtonTitle: String {
        if isLoadingPhotos {
            return "Preparing Photos"
        }

        if remainingSlots == 0 {
            return "Maximum Photos Added"
        }

        return selectedPhotos.isEmpty ? "Add Photos" : "Add More Photos"
    }
}

struct ListingPhotoThumbnail: View {
    let photo: ListingPhotoUpload
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let image = UIImage(data: photo.data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 92, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                    .fill(PCCTheme.ink.opacity(0.08))
                    .frame(width: 92, height: 92)
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(PCCTheme.text)
                    }
            }

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3.weight(.black))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, PCCTheme.pohutukawaRed)
                    .padding(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove photo")
        }
    }
}

struct ListingReviewNote: View {
    var body: some View {
        Label("Listings are reviewed before they appear publicly.", systemImage: "checkmark.seal")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(PCCTheme.text)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PCCTheme.leafGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}

struct PCCFormField: View {
    let title: String
    @Binding var text: String
    let prompt: String
    var isRequired = false
    var isInvalid = false
    var helperText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption.weight(.black))
                    .foregroundStyle(isInvalid ? PCCTheme.pohutukawaRed : PCCTheme.text)

                if isRequired {
                    Text("Required")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(isInvalid ? PCCTheme.pohutukawaRed : PCCTheme.text)
                }
            }

            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(PCCTheme.ink)
                .tint(PCCTheme.leafGreen)
                .padding(13)
                .background(
                    isInvalid ? PCCTheme.pohutukawaRed.opacity(0.08) : PCCTheme.cream.opacity(0.7),
                    in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous)
                        .stroke(isInvalid ? PCCTheme.pohutukawaRed.opacity(0.82) : .white.opacity(0.2), lineWidth: isInvalid ? 2 : 1)
                }

            if isInvalid, let helperText {
                Label(helperText, systemImage: "arrow.up.circle.fill")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.pohutukawaRed)
            }
        }
    }
}

struct SubmissionReceivedCard: View {
    let listingID: UUID?
    let listingTitle: String?
    let notice: String?
    let onViewListing: () -> Void
    let onCreateAnother: () -> Void
    let onNavigateHome: () -> Void
    let onNavigateWhatsOn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 42, weight: .bold))
                .foregroundStyle(PCCTheme.leafGreen)

            Text("Listing Sent for Review")
                .font(.title2.weight(.black))
                .foregroundStyle(PCCTheme.ink)

            if let listingTitle, !listingTitle.isEmpty {
                Text(listingTitle)
                    .font(.headline.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
            }

            Text("Thanks—your listing is safely in the review queue. We’ll keep it here until Support has checked and published it.")
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)

            if let listingID {
                Text("Listing reference: \(String(listingID.uuidString.prefix(8)))")
                    .font(.caption.weight(.black))
                    .foregroundStyle(PCCTheme.text)
                    .padding(.top, 2)
            }

            if let notice {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
                    .padding(12)
                    .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }

            VStack(spacing: 10) {
                Button(action: onViewListing) {
                    Label("Open Org's Listings", systemImage: "rectangle.stack.fill")
                        .font(.headline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(PCCTheme.pohutukawaOrange, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                Button(action: onCreateAnother) {
                    Label("Create Another Listing", systemImage: "plus.circle.fill")
                        .font(.headline.weight(.black))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(PCCTheme.leafGreen, in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))

                HStack(spacing: 10) {
                    Button(action: onNavigateHome) {
                        Label("Back to Home", systemImage: "house.fill")
                            .font(.subheadline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }

                    Button(action: onNavigateWhatsOn) {
                        Label("What's On", systemImage: "calendar")
                            .font(.subheadline.weight(.black))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(PCCTheme.leafGreen)
                .background(PCCTheme.leafGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .pccCardStyle()
    }
}

private extension ListingStatus {
    var userLabel: String {
        switch self {
        case .pendingReview: return "Pending"
        case .approvedAwaitingPayment: return "Member Access"
        case .published: return "Published"
        case .rejected: return "Needs Work"
        case .archived: return "Archived"
        case .orgCalendar: return "Calendar"
        }
    }

    var userTint: Color {
        switch self {
        case .pendingReview: return PCCTheme.pohutukawaOrange
        case .approvedAwaitingPayment: return PCCTheme.leafGreen
        case .published: return PCCTheme.leafGreen
        case .rejected: return PCCTheme.pohutukawaRed
        case .archived: return PCCTheme.text
        case .orgCalendar: return PCCTheme.leafGreen
        }
    }
}

private extension EventChangeRequest {
    var userSummary: String {
        let reason = reviewReason?.label

        switch status {
        case .pending:
            return "\(supportTitle) pending review"
        case .applied:
            return reason.map { "Applied: \($0)" } ?? "Applied"
        case .approved:
            return reason.map { "Approved: \($0)" } ?? "Approved"
        case .rejected:
            return reason.map { "Rejected: \($0)" } ?? "Rejected"
        case .cancelled:
            return reason.map { "Cancelled: \($0)" } ?? "Cancelled"
        }
    }

    var userSummaryIcon: String {
        switch status {
        case .pending:
            return "clock.badge.exclamationmark"
        case .applied, .approved:
            return "checkmark.seal.fill"
        case .rejected:
            return "exclamationmark.circle.fill"
        case .cancelled:
            return "xmark.circle.fill"
        }
    }

    var userSummaryTint: Color {
        switch status {
        case .pending:
            return PCCTheme.pohutukawaOrange
        case .applied, .approved:
            return PCCTheme.leafGreen
        case .rejected, .cancelled:
            return PCCTheme.pohutukawaRed
        }
    }
}

private extension EventChangeRequestStatus {
    var userStatusLabel: String {
        switch self {
        case .pending: return "Pending"
        case .approved: return "Approved"
        case .rejected: return "Action Needed"
        case .cancelled: return "Cancelled"
        case .applied: return "Applied"
        }
    }

    var userStatusTint: Color {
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

private extension EventReviewReason {
    func userNextStep(for changeType: EventChangeType, status: EventChangeRequestStatus) -> String {
        if status == .applied || status == .approved {
            switch changeType {
            case .editRequest:
                return "Your edit has been reviewed and applied to the listing."
            case .removalRequest:
                return "Your removal request has been approved and the listing has been archived."
            }
        }

        if status == .pending {
            return "Support is reviewing this request. Nothing changes publicly until it is approved."
        }

        switch self {
        case .approvedApplied:
            return "Support approved this request."
        case .needsPayment:
            return "This listing needs an approved member account with an active subscription before it can be published."
        case .inappropriateWording:
            return "Update the wording so it is clear, local and suitable for public viewing, then send another edit request."
        case .inappropriateImage:
            return "The photo needs to be replaced or removed. Describe the requested image change when you send the listing back to Support."
        case .wrongCategory:
            return "Choose the category that best matches the listing, then resubmit."
        case .wrongDateTime:
            return "Check the event date and time, then send an updated request."
        case .unclearLocation:
            return "Add a clearer venue or location so people can find the event."
        case .duplicateListing:
            return "This appears to duplicate another listing. Use the existing listing or change this one so it is clearly different."
        case .commercialSubmittedAsFree:
            return "This appears commercial. Support may ask for edits or a valid member subscription before it can go live."
        case .promotionUpgradeRequired:
            return "This request needs Support approval before it can be applied."
        case .notEnoughInformation:
            return "Add the missing details people need, such as what is happening, where it is, and who it is for."
        case .other:
            return "Read the Support note below, then update the listing if needed."
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}


/// t275: hands the day tapped in Org Calendar to the Create tab, which then works exactly as normal.
enum CreateListingPrefill {
    static let openNotification = Notification.Name("pcc.createListing.openOnDay")
    @MainActor private static var pendingDate: Date?

    @MainActor
    static func open(on day: Date) {
        pendingDate = Calendar.current.startOfDay(for: day)
        // Let the Org Calendar sheet close first, then switch to the Create tab.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            NotificationCenter.default.post(name: openNotification, object: nil)
        }
    }

    @MainActor
    static func takePendingDate() -> Date? {
        defer { pendingDate = nil }
        return pendingDate
    }
}


/// t302: what the owner sees while an edit waits. The public listing keeps showing the current version.
struct PendingEditOwnerCard: View {
    let request: EventChangeRequest

    private var changedLabels: [String] {
        let keys = ["title", "venue", "town", "category", "start_at", "price_label", "audience",
                    "short_description", "long_description", "contact_name", "contact_email", "contact_phone"]
        guard let event = request.event else { return [] }
        return keys.compactMap { key in
            guard let value = request.proposedChanges[key]?.displayText else { return nil }
            let current: String?
            switch key {
            case "title": current = event.title
            case "venue": current = event.venue
            case "town": current = event.town.rawValue
            case "category": current = event.category.rawValue
            case "price_label": current = event.priceLabel
            case "audience": current = event.audience
            case "short_description": current = event.shortDescription
            case "long_description": current = event.longDescription
            case "contact_name": current = event.contactName ?? ""
            case "contact_email": current = event.contactEmail ?? ""
            case "contact_phone": current = event.contactPhone ?? ""
            case "start_at":
                if let date = ISO8601DateFormatter().date(from: value) {
                    return abs(date.timeIntervalSince(event.startDate)) < 60 ? nil : Self.label(for: key)
                }
                current = nil
            default: current = nil
            }
            if let current, current.trimmingCharacters(in: .whitespacesAndNewlines) == value.trimmingCharacters(in: .whitespacesAndNewlines) {
                return nil
            }
            return Self.label(for: key)
        }
    }

    private static func label(for key: String) -> String {
        switch key {
        case "title": return "Title"
        case "venue": return "Venue"
        case "town": return "Area"
        case "category": return "Category"
        case "start_at": return "Date and time"
        case "price_label": return "Cost"
        case "audience": return "Audience"
        case "short_description": return "Short description"
        case "long_description": return "Extra details"
        case "contact_name": return "Contact name"
        case "contact_email": return "Contact email"
        case "contact_phone": return "Contact phone"
        default: return key
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Edit waiting for Support review", systemImage: "clock.badge.exclamationmark")
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.pohutukawaOrange)
                .accessibilityIdentifier("pendingEditOwnerCard")

            Text("Your public listing still shows the current version. Support will check your changes, and you'll get a notification when they're approved or if anything needs fixing.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            let labels = changedLabels + (request.newImagePath == nil ? [] : ["Photo"])
            if !labels.isEmpty {
                Text("Changes sent: " + labels.joined(separator: ", "))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let photo = request.pendingPhoto {
                VStack(alignment: .leading, spacing: 6) {
                    Text("New photo (not public yet)")
                        .font(.caption.weight(.black))
                        .foregroundStyle(PCCTheme.text)
                    ListingRemoteImageView(image: photo, context: "pending edit photo", contentMode: .fill) {
                        EventImagePlaceholderView()
                    }
                    .frame(height: 120)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PCCTheme.pohutukawaOrange.opacity(0.08), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}
