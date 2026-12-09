> Historical design and capture notes. The app now uses the [solid appearance](material-mockup-parity.md), with [depth from the current mockup](surface-depth-mockup-parity.md); earlier glass and depth measurements describe the retired rendering.

# Notification menu parity

## Current phone sheet

The phone layout follows `NotificationsMenu`, `BarMenu` and `ChoiceSwitch`
in the Native mockups. Notifications and Mark all read stay above the feed.
All, Replies, Likes and the remaining filters share an inset toggle group
in the sheet footer. Unread counts appear as tinted badges. The strip scrolls
horizontally and fades where more choices are available.

`DSheetScrollBody` retracts the footer while reading down and restores it
when scrolling back or reaching either end. The last row stays above the
returning footer, including after an iOS bounce. Unread rows show glyphs and
fallback initials directly on the row tint. Read rows retain their circles.
Avatar images are unchanged.

## Earlier layout and validation

Reference: `discourse-native-mockups/src/App.tsx`, `NotificationsMenu`,
`BarMenu`, `MenuTab`, `BarMenuRow`, and `BarMenuMark`; `src/app.css`,
the `glass-inset` rules. The 2026-10-14 screenshot shows the same composition.

Desktop and mobile share a fixed title/action and horizontal filter strip
above an independently scrolling feed. Desktop uses an anchored dropdown:
400px, or 320px in narrow windows. The popup respects the viewport with a
640px height cap, 12px side margin, 6px bottom margin, 12px corners, and 8px
trigger offset. Physical safe areas and keyboard insets constrain the viewport.
On mobile platforms, the header bell opens the Native adaptive bottom sheet.
All notification tabs reserve a 55% opening viewport, including the Native
floating clearance, across loading, short, and empty feeds. The sheet uses
`mobileSheetSizeToContent: false` and expands with an upward pull. The menu
and its feed fill the available sheet height, including on tall screens;
the 640px desktop cap applies only to the anchored dropdown. The title and
filters stay fixed while the feed scrolls. The sheet owns safe
areas, keyboard placement, backdrop dismissal, and downward swipe dismissal.

The Native kit owns the new `DToggleDensity.menuFilter`,
`DButtonDensity.menuAction`, and `DMenuFeedRow` artwork and interaction.
Inactive filters retain a black 16% dark / 4.5% light recessed fill in both
materials, a transparent outer border, the shared inset shadow and rim, and
the palette's 62% text mix. Hover uses white 5% dark / black 7% light. Filters
have 26px base artwork, grow with text, scroll under a directional 28px fade,
and retain the kit's keyboard focus and exact visible hit bounds.

Selected filters in both appearance modes reuse the existing Native writing
capsule's accent tint (76% opacity), radial highlight, 1px rim and inset edge lighting.
This keeps the reference's glass appearance inside the overflow mask without
putting a live refraction shader into that mask's offscreen pass.
The strip's 12px side and 8px/10px vertical padding belongs inside the scroll
viewport, so the soft shadow can extend beyond each pill without being cut
at its corners. The buttons retain their 26px base activation bounds.
The panel mixes raw foreground 3% into the canvas; row actions/read subjects
use 50%, unread subjects 90%, and times 40%, including Solarized palettes.
Collapsed server reply labels and `consolidated_count` use the reply glyph.

Rows have 8px/9px insets, a 30px avatar or glyph, 10px content gaps, a 13px
headline, and a 12.5px subject separated by 1px. Time and the unread dot share
the trailing column. Actors stay bold, read subjects recede, and accessible
text reflows. Actor names and avatar templates come from the server envelope;
type owners supply structured action/subject copy without losing the complete
notification description or their navigation routes.

The All count uses grouped unread counts when available, so marking the bell
seen does not clear it. Messages filters its typed notification feed in the
menu, using the existing session-owned cache and reconciliation machinery.
Bookmarks shows reminder notifications in this menu; the bookmarks page and
standalone bookmark section retain their own content. Bulk-read failure leaves
the menu and unread state available for retry. Contributed notification types
keep their decoder, dismissal, and active-tab navigation contracts.

`test/notification_menu_mockup_parity_test.dart` measures popup, filter, avatar,
row, and time/dot geometry, checks the recessed fill/rim/text recipe across
desktop/mobile, light/dark and Standard/Liquid Glass, verifies a message filter
and bulk-read retry, and checks fixed headers in short viewports. Set
`NOTIFICATION_PARITY_CAPTURES` to export rendered PNGs. Mobile tests also check
iOS/Android, RTL, 200% text, horizontal navigation, live counts, sheet
expansion, swipe/backdrop dismissal, and reopening.
Focused notification navigation, account-session, bookmark, profile-menu, and
Native control suites cover the affected integration contracts.

`integration_test/notification_filter_rendering_test.dart` runs the filter
paint regression on iOS: both ends of a selected pill must retain accent fill
before and after scrolling, and its blurred shadow must extend below the
button without accepting taps. Captures enable real shadow blur; Flutter's
default test setting otherwise produces hard offset blocks at the corners.
The previous live shader fails the pill-fill check under
Impeller. The shared capsule passes in light/dark Standard and Liquid Glass.
Use `--dart-define=NOTIFICATION_FILTER_CAPTURE_DIR=/path` to save PNGs.

Initial menu validation: 362 tests pass across 17 focused files. The remaining button suite
passes 73 tests and has one existing dock assertion expecting 44px instead of
50px; that failure reproduces on unchanged `main` at `f4569a004`. The patch does
not change dock artwork. Focused static analysis is clean.

The glass/color follow-up passes 83 focused checks, including the four native
iOS rendering cases and the desktop/mobile color matrix. Static analysis is
clean for the changed files.

The corner/shadow follow-up passes 59 focused checks, including native iOS
pixel checks for a smooth corner transition, an outer shadow below the pill,
and no button activation when tapping that shadow. Static analysis is clean.

Mobile core notification feeds use a bounded sliver list for All, Replies,
Likes, Messages, and Other. Notification presentation, avatars, and row widgets
are resolved only when the viewport requests them. The sheet keeps one scroll
position, variable row heights, its pinned filters, and its existing Native
row controls. Standalone section widgets retain their box layout.

The 390x800 iOS widget fixture with 200 notifications mounted all 200 rows
before virtualization. It mounts 7 rows at normal text size and 2 at 200%
text after virtualization. These are live row counts, not frame-time or
physical-device FPS measurements. The regression scrolls to notification 200,
checks that the first row has been released and the filters stay fixed, then
marks the last notification read. Run it with
`flutter test test/mobile_notifications_menu_test.dart --plain-name 'long notification feed'`.
The same regression runs on an iPhone simulator through
`integration_test/mobile_notification_scroll_test.dart`.
