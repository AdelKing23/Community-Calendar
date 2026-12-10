import SwiftUI

/// Build 24 (Guideline 1.2): the list of hosts and people this person has blocked, with Unblock.
struct BlockedHostsScreen: View {
    @ObservedObject private var store = BlockedContentStore.shared

    var body: some View {
        ZStack {
            PCCScreenBackground()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Blocked hosts")
                        .font(.system(size: 34, weight: .black, design: .serif))
                        .pccOnWallpaper(.title)
                        .pccBellClearance() // the floating bell sits top right on pushed pages
                        .accessibilityAddTraits(.isHeader)

                    Text("You don't see listings, polls, notices or host pages from anyone on this list. They aren't told when you block or unblock them. If you're signed in, this list is saved to your account. To report something unsafe, use Report this listing on the listing page.")
                        .font(.subheadline.weight(.medium))
                        .lineSpacing(2)
                        .pccOnWallpaper(.body)
                        .pccBellClearance()

                    if store.blocked.isEmpty {
                        Text("You haven't blocked anyone. You can block a host from any listing page or from the host's page.")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(PCCTheme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .pccCardStyle()
                    } else {
                        ForEach(store.blocked.sorted { $0.blockedAt > $1.blockedAt }) { host in
                            HStack(spacing: 12) {
                                Image(systemName: host.kind == .organisation ? "building.2.fill" : "person.fill")
                                    .font(.headline.weight(.black))
                                    .foregroundStyle(PCCTheme.text)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.displayName)
                                        .font(.headline.weight(.black))
                                        .foregroundStyle(PCCTheme.ink)
                                    Text("Blocked \(host.blockedAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(PCCTheme.text)
                                }

                                Spacer()

                                Button("Unblock") {
                                    store.unblock(id: host.id)
                                    PCCFeedback.info("\(host.displayName) is unblocked")
                                }
                                .font(.subheadline.weight(.black))
                                .foregroundStyle(PCCTheme.leafGreen)
                                .accessibilityLabel("Unblock \(host.displayName)")
                            }
                            .padding(18)
                            .pccCardStyle()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, PCCKeyboardSpacing.standardTopPadding) // pushed from a tab page with no bar: clear the nav bar
                .padding(.bottom, 16)
            }
            .pccTabBarClearance()
            .pccClipBelowNavigationBar() // no bar behind the title: content stops at the bottom of the bar
        }
        // The page has its own large "Blocked hosts" title on the wallpaper, so the bar has no second copy of it.
        .navigationBarTitleDisplayMode(.inline)
        .pccClearNavigationBar()
    }
}
