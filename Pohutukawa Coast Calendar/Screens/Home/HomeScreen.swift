import SwiftUI

struct HomeScreen: View {
    @EnvironmentObject private var appOpenAnalyticsStore: AppOpenAnalyticsStore
    @AppStorage("communityCalendar.home.locationScope") private var selectedLocationScopeID = LocationScope.defaultID
    @AppStorage("communityCalendar.home.locationFocusScope") private var focusedLocationScopeID = LocationScope.defaultID
    @State private var isShowingLocationFinder = false
    @State private var locationCatalog = LocationCatalog.local
    @State private var hasLoadedLocationCatalog = false
    @State private var isUsingBackendLocationFilter = false
    @State private var events: [LocalEvent] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var openedEventID: UUID?
    @AppStorage(HomeViewMode.storageKey) private var viewModeRawValue = HomeViewMode.board.rawValue
    @StateObject private var calendarStore = HomeCalendarStore()
    @EnvironmentObject private var userSessionStore: UserSessionStore
    @StateObject private var noticesStore = HomeNoticesStore()
    @State private var openedNotice: HomeNoticeItem?
    @State private var selectedCalendarDay: Date?

    private let eventService: PublishedEventFetching & LocationScopeFetching = SupabaseEventService()

    private var selectedLocationScope: LocationScope {
        locationCatalog.defaultScope(for: selectedLocationScopeID)
    }

    private var selectedLocationLadder: [LocationScope] {
        locationCatalog.displayLadder(selectedID: selectedLocationScopeID, focusID: focusedLocationScopeID)
    }

    private var viewMode: Binding<HomeViewMode> {
        Binding(
            get: { HomeViewMode(rawValue: viewModeRawValue) ?? .board },
            set: { viewModeRawValue = $0.rawValue }
        )
    }

    private var boardEvents: [LocalEvent] {
        events
            .filter { isUsingBackendLocationFilter || selectedLocationScope.matches($0) }
            .sorted(by: EventFeedOrdering.board)
    }

    @ViewBuilder
    private var noticesRows: some View {
        Text("Notices from organisations you Belong with")
            .pccScreenTitleStyle()
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
            .accessibilityAddTraits(.isHeader)

        ForEach(noticesStore.feed.items.prefix(5)) { item in
            Button {
                openedNotice = item
            } label: {
                HomeNoticeCard(item: item)
            }
            .buttonStyle(.plain)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        }

        HomeNoticesHelpNote(hasNotices: !noticesStore.feed.items.isEmpty)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 14, trailing: 16))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PCCScreenBackground()

                List {
                    HomeHero(
                        selectedScope: selectedLocationScope,
                        siblingScopes: locationCatalog.primaryChips(of: selectedLocationScopeID),
                        ancestorScopes: locationCatalog.ancestorScopes(of: selectedLocationScopeID),
                        eventCount: boardEvents.count,
                        weeklyViewCount: appOpenAnalyticsStore.weeklyOpenCount,
                        onChangeArea: { isShowingLocationFinder = true },
                        onSelectSibling: selectLocationScope,
                        viewMode: viewMode
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 76, leading: 16, bottom: 12, trailing: 16))

                    if viewMode.wrappedValue == .board, (userSessionStore.isSignedIn || HomeNoticesStore.fixtureActive), noticesStore.feed.followedCount > 0 {
                        noticesRows
                    }

                    if viewMode.wrappedValue == .calendar {
                        calendarRows
                    } else if isLoading {
                        LoadingEventsCard()
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    } else if let loadError {
                        FeedMessageCard(
                            icon: "wifi.exclamationmark",
                            title: "Local board could not be loaded",
                            message: loadError
                        ) {
                            Task { await loadEvents() }
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    } else if boardEvents.isEmpty {
                        FeedMessageCard(
                            icon: "newspaper",
                            title: "It’s a quiet time right now",
                            message: "List something to be the first thing this week.",
                            retry: nil
                        )
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    } else {
                        ForEach(boardEvents) { event in
                            HomeBoardCard(
                                event: event,
                                onOpen: { openedEventID = event.id }
                            )
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                        }
                    }
                }
                .pccTabBarClearance() // t270: last card and its buttons scroll fully above the tab bar
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
            }
            .navigationBarHidden(true)
            .navigationDestination(isPresented: Binding(
                get: { openedEventID != nil },
                set: { if !$0 { openedEventID = nil } }
            )) {
                if let event = events.first(where: { $0.id == openedEventID }) {
                    EventDetailScreen(event: event)
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { selectedCalendarDay != nil },
                set: { if !$0 { selectedCalendarDay = nil } }
            )) {
                if let selectedCalendarDay {
                    HomeCalendarDayScreen(day: selectedCalendarDay, areaName: selectedLocationScope.name, store: calendarStore)
                }
            }
        }
        .sheet(item: $openedNotice) { item in
            MemberNoticeDetailScreen(notice: item.notice, organiserName: item.organiserName)
                .environmentObject(userSessionStore)
        }
        .task(id: userSessionStore.session?.userID) {
            await noticesStore.reload(session: userSessionStore.session)
        }
        .onReceive(NotificationCenter.default.publisher(for: HomeNoticesStore.followDidChangeNotification)) { _ in
            Task { await noticesStore.reload(session: userSessionStore.session) }
        }
        .onReceive(NotificationCenter.default.publisher(for: BlockedContentSnapshot.didChangeNotification)) { _ in
            noticesStore.refilterBlocked()
            Task { await noticesStore.reload(session: userSessionStore.session) }
        }
        // Keyboard dismiss tap stolen Home card buttons; dismiss via scroll instead.
        .task {
            await appOpenAnalyticsStore.refreshWeeklyCount()
            await loadEvents()
        }
        .task(id: selectedLocationScopeID) {
            await loadEvents()
        }
        .task(id: "\(selectedLocationScopeID)|\(viewModeRawValue)|\(hasLoadedLocationCatalog)") {
            guard viewMode.wrappedValue == .calendar, hasLoadedLocationCatalog else { return }
            await calendarStore.prepare(scope: selectedLocationScope)
        }
        .refreshable {
            await noticesStore.reload(session: userSessionStore.session)
            await loadEvents()
            if viewMode.wrappedValue == .calendar {
                await calendarStore.reload(scope: selectedLocationScope)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: BlockedContentSnapshot.didChangeNotification)) { _ in
            // Build 24 (1.2): a block or unblock refreshes the board and calendar straight away.
            Task {
                await loadEvents()
                if viewMode.wrappedValue == .calendar {
                    await calendarStore.reload(scope: selectedLocationScope)
                }
            }
        }
        .sheet(isPresented: $isShowingLocationFinder) {
            LocationFinderSheet(
                selectedScope: selectedLocationScope,
                displayLadder: selectedLocationLadder,
                locationCatalog: locationCatalog,
                onSelectScope: { scope in
                    selectLocationScope(scope)
                    isShowingLocationFinder = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder
    private var calendarRows: some View {
        HomeCalendarLegend()
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

        ForEach(calendarStore.monthStarts, id: \.self) { month in
            HomeCalendarMonthCard(
                monthStart: month,
                topicsByDay: calendarStore.topicsByDay(forMonth: month),
                calendar: calendarStore.calendar,
                isLoading: calendarStore.loadingMonths.contains(month),
                didFail: calendarStore.failedMonths.contains(month),
                onRetry: { Task { await calendarStore.retry(month: month, scope: selectedLocationScope) } },
                onSelectDay: { selectedCalendarDay = $0 }
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            .onAppear {
                guard month == calendarStore.monthStarts.last, calendarStore.canLoadMore else { return }
                Task { await calendarStore.loadMore(scope: selectedLocationScope) }
            }
        }

        Color.clear
            .frame(height: 96)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func selectLocationScope(_ scope: LocationScope) {
        LocationRecentScopeStore.record(scope)

        withAnimation(.spring(response: 0.26, dampingFraction: 0.9)) {
            if selectedLocationLadder.contains(where: { $0.id == scope.id }) {
                focusedLocationScopeID = selectedLocationLadder.first?.id ?? scope.id
            } else {
                focusedLocationScopeID = scope.id
            }
            selectedLocationScopeID = scope.id
            UserDefaults.standard.set(scope.id, forKey: "communityCalendar.whatsOn.locationScope")
            UserDefaults.standard.set(scope.id, forKey: "communityCalendar.whatsOn.locationFocusScope")
            UserDefaults.standard.set(scope.id, forKey: "communityCalendar.hosts.locationScope")

        }
    }

    @MainActor
    private func loadEvents() async {
        isLoading = events.isEmpty
        loadError = nil

        do {
            if !hasLoadedLocationCatalog {
                locationCatalog = (try? await eventService.fetchLocationCatalog()) ?? .local
                hasLoadedLocationCatalog = true
            }

            do {
                events = try await eventService.fetchPublishedEvents(locationScopeID: selectedLocationScope.id)
                    .filter(\.isPubliclyVisible)
                isUsingBackendLocationFilter = true
                print("[Home] scoped board ok scope=\(selectedLocationScope.id) count=\(events.count)")
            } catch {
                print("[Home] scoped board failed scope=\(selectedLocationScope.id) error=\(error)")
                do {
                    events = try await eventService.fetchPublishedEvents()
                        .filter(\.isPubliclyVisible)
                    isUsingBackendLocationFilter = false
                    print("[Home] unscoped board ok count=\(events.count)")
                } catch {
                    print("[Home] unscoped board failed error=\(error)")
                    throw error
                }
            }
            isLoading = false
        } catch {
            isLoading = false
            loadError = "Please try again soon."
            print("[Home] board dead: \(error)")
        }
    }
}

struct HomeHero: View {
    @EnvironmentObject private var userSessionStore: UserSessionStore
    let selectedScope: LocationScope
    let siblingScopes: [LocationScope]
    let ancestorScopes: [LocationScope]
    let eventCount: Int
    let weeklyViewCount: Int?
    let onChangeArea: () -> Void
    let onSelectSibling: (LocationScope) -> Void
    var viewMode: Binding<HomeViewMode>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let greeting = PCCPersonalGreeting.line(name: userSessionStore.session?.greetingName) {
                Text(greeting)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(CommunityArea.appBrandName.components(separatedBy: " ").first ?? CommunityArea.appBrandName)
                    .font(.system(size: 38, weight: .black, design: .serif))
                    .minimumScaleFactor(0.78)
                    .lineLimit(1)

                Text(CommunityArea.appBrandName.components(separatedBy: " ").dropFirst().joined(separator: " "))
                    .font(.system(size: 44, weight: .black, design: .serif))
                    .minimumScaleFactor(0.78)
                    .lineLimit(1)
                    .foregroundStyle(PCCTheme.pohutukawaOrange)
            }

            HStack(alignment: .center, spacing: 12) {
                Button(action: onChangeArea) {
                    HStack(spacing: 8) {
                        Image(systemName: "mappin.and.ellipse")
                        Text(selectedScope.name)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.black))
                    }
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    // t259: current-area pill is solid opaque like web (#1A211F on #FFFDF8 ~16:1), never translucent
                    .background(Color(red: 1, green: 253 / 255, blue: 248 / 255), in: Capsule())
                    .overlay(Capsule().stroke(PCCTheme.ink, lineWidth: 2))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if let viewMode {
                    HomeViewModeToggle(mode: viewMode)
                }
            }

            if !siblingScopes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(siblingScopes) { scope in
                            Button {
                                onSelectSibling(scope)
                            } label: {
                                Text(scope.name)
                                    .lineLimit(1)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(PCCTheme.locationChildPill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(scope.name), nearby area")
                        }
                    }
                }
            }

            if !ancestorScopes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ancestorScopes) { scope in
                            Button {
                                onSelectSibling(scope)
                            } label: {
                                Text(scope.name)
                                    .lineLimit(1)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(PCCTheme.locationParentPill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(scope.name), wider area")
                        }
                    }
                }
            }

            Text("Your local guide to markets, music, family days, fundraisers and everything happening around \(selectedScope.name).")
                .font(.body.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .lineSpacing(3)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    counterContent
                }

                VStack(spacing: 10) {
                    counterContent
                }
            }
        }
        .foregroundStyle(PCCTheme.ink)
        .padding(20)
        .pccCardStyle()
    }

    @ViewBuilder
    private var counterContent: some View {
        HeroCounter(
            value: weeklyViewText,
            label: "views this week",
            icon: "eye.fill"
        )

        HeroCounter(
            value: "\(eventCount)",
            label: eventCount == 1 ? "listing" : "listings",
            icon: "rectangle.stack.fill"
        )
    }

    private var weeklyViewText: String {
        guard let weeklyViewCount else { return "—" }
        return weeklyViewCount.formatted()
    }
}

private struct HeroCounter: View {
    let value: String
    let label: String
    let icon: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.pohutukawaOrange)
                .frame(width: 34, height: 34)
                .background(PCCTheme.pohutukawaOrange.opacity(0.10), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.title3.weight(.black))
                    .foregroundStyle(PCCTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)

                Text(label)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(.white.opacity(0.80), in: RoundedRectangle(cornerRadius: PCCTheme.smallRadius, style: .continuous))
    }
}


struct HomeBoardCard: View {
    let event: LocalEvent
    let onOpen: () -> Void

    var body: some View {
        Group {
            if event.isPoll {
                PollPostCard(event: event, onOpen: onOpen)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: onOpen) {
                        HomePostCard(event: event, showsEngagement: false)
                    }
                    .buttonStyle(.plain)

                    EngagementActionRow(event: event)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                        .zIndex(2)
                }
                .pccCardStyle()
            }
        }
        .compositingGroup()
    }
}
