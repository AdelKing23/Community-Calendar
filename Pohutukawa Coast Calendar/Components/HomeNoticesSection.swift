import SwiftUI

/// Build 24 (10 Dec): the "Notices" part of the Home feed for a signed-in person who Belongs with organisations.
/// Each Notice is clearly labelled NOTICE with the organisation's name; tapping opens it. Letters are not shown here yet.
struct HomeNoticeCard: View {
    let item: HomeNoticeItem

    private var dateText: String {
        (item.notice.publishedAt ?? item.notice.createdAt).formatted(.dateTime.day().month(.wide))
    }

    private var summary: String? {
        guard let text = item.notice.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("NOTICE", systemImage: "megaphone.fill")
                    .font(.caption.weight(.black))
                    .tracking(0.8)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PCCTheme.pohutukawaOrange, in: Capsule())

                Text(item.organiserName)
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(PCCTheme.leafGreen)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }

            Text(item.notice.title)
                .font(.headline.weight(.black))
                .foregroundStyle(PCCTheme.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            if let summary {
                Text(summary)
                    .font(.body.weight(.medium))
                    .foregroundStyle(PCCTheme.text)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Text(dateText)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PCCTheme.text)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text("Read")
                    Image(systemName: "chevron.right")
                }
                .font(.caption.weight(.black))
                .foregroundStyle(PCCTheme.leafGreen)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .pccCardStyle()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Notice from \(item.organiserName): \(item.notice.title)")
        .accessibilityHint("Opens the notice")
    }
}

/// A short, plain help note so people know where else Notices live.
struct HomeNoticesHelpNote: View {
    var hasNotices: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.headline)
                .foregroundStyle(PCCTheme.leafGreen)
                .accessibilityHidden(true)
            Text(hasNotices
                 ? "You can also find an organisation's Notices on its page, under Notices."
                 : "No new Notices right now. When an organisation you Belong with posts one, it shows here. You can also find Notices on the organisation's page, under Notices.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PCCTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .pccCardStyle()
        .accessibilityElement(children: .combine)
    }
}
