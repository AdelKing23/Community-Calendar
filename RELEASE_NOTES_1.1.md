# Coast Calendar iOS 1.1 (build 8) — release notes

Branch `ios-1.1` in the worktree `~/Projects/CoastCalendar-iOS-1.1`. Started 19 Oct 2026 from `9d1f7b4` (the 1.0 / build 7 launch state).
iOS 1.0 (build 7) is in App Store review and is not affected by anything here.

## What's changed (plain English)

- **Version:** 1.1, build 8.
- **Plan prices:** the fallback prices now read $19.99, $49.99 and $149.99 a month, matching the web. (When the App Store prices load, the app shows those instead.)
- **Clearer save button:** if your organisation page isn't approved yet, the button says "Submit for Support review" instead of "Save".
- **"Organisation" instead of "member":** wording across Settings and the Support screens now says organisation page / profile / application, matching the web. Plan names (Local Member, Growth Member, Community Partner) are unchanged.
- **One status card:** the separate "Member page status" box is gone; the latest update now shows inside the "Organisation page status" card.
- **Listing reports work again:** reporting a listing now goes to Support the same way the web does (as a support request with the topic "Listing report"), and Support's Listing Reports list reads them from there. Before, the app used a database table that doesn't exist, so reports failed and the list stayed empty. Listing reports no longer show twice in the Support inbox.
- **Listing allowance per billing period:** plans now describe "new listings or polls each billing period" (1 / 4 / 8). Settings shows "New listings this period: X of N · resets <date>", and if the allowance is used up the app shows a friendly message with the reset date. If the server check isn't available, it quietly falls back to the plan's allowance.

## Pending for 1.1

- [ ] Run `listing_allowance.sql` in Supabase (from Isaac's chat). Until then, the counter shows the plan allowance and no limit is enforced.
- [ ] Test in the Simulator: sign up an organisation, submit, check the button and wording, report a listing, check Support > Listing Reports.
- [ ] Check the App Store Connect prices for `communitycalendar.business.{local,growth,sponsor}.monthly` match $19.99 / $49.99 / $149.99 NZD.
- [ ] Make "Original" the default wallpaper (already live on the web).
- [ ] Optional parity: pin Support's welcome listing first on Home and What's On, like the web.
- [ ] Keep merging web changes that affect the app into this branch, then fix whatever comes back from 1.0 review and feedback.
- [ ] When ready: archive from this worktree (not the live folder), upload build 8, and submit 1.1.
