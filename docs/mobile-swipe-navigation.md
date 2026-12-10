# Mobile swipe navigation

On a phone, the Menu button in the dock and a completed right swipe at the root open the same adaptive bottom sheet. The sheet shows the current forum’s navigation, including Categories and Tags. The forum icon opens the forum picker.

## Gesture regions

- Swipe right across a root page to open Menu. The page, header, and dock stay in place until release. More than 90 logical pixels of travel or a flick faster than 500 logical pixels per second opens the sheet.
- With a previous visit, swipe right to go Back. Swipe left from the trailing 48 logical pixels to go Forward. History swipes commit at 64 logical pixels or with a flick.
- Right-to-left layouts mirror these directions. Descendant horizontal controls keep their gestures.
- A cancelled swipe leaves the current page in place. Opening and dismissing Menu preserves the selected tab, current visit, and Forward history.
- Foreground sheets own dismissal. Use the sheet handle, system Back, or Escape to dismiss Menu.

## Desktop trackpad

On desktop, `TrackpadHistoryRegion` takes a two-finger sideways swipe over a panel's content as Back or Forward.
Fingers moving right go Back. The buttons' own action runs, so the same history moves and the same availability applies.

A run is one pan-zoom gesture from start to end, which is what the macOS and Linux engines deliver, and momentum is not part of it.
One run is at most one step, however far it travels. It commits at 80 logical pixels of sideways travel.
An update counts only when it is more sideways than vertical, and the run so far must be too, so a vertical scroll never commits.

The region listens beside the gesture arena rather than joining it, so scrolling keeps working unchanged.
A horizontal `Scrollable` under the pointer keeps the swipe for as long as it has room in that direction. Only travel it cannot take counts.
Web views keep the swipe natively, so it never becomes a pan. On macOS `MainFlutterWindow` hands a gesture that starts over one to the web view's reader as a vertical scroll. On Linux the web view is a GTK overlay that receives its own scroll events.

## Ownership and verification

The phone shell supplies `DHistoryNavigation.onOpen` at the history root. `DHistoryTransition` recognizes the swipe and invokes the callback on release. The dock uses the same sheet presenter. Reading sheets keep their previous visit available as a dismissal underlay.

Widget coverage lives in `test/d_history_transition_test.dart`, `test/mobile_shell_test.dart`, and `test/mobile_navigation_transitions_test.dart`.
