# PR Desk

Native macOS (26+) dashboard for PRs and issues in `vllm-project/vllm`, and the same desk for the
iPad (an iPad mini first) and iPhone (`PRDeskMobile`, iOS 27+). Product spec: `SPEC.md`.

## Build and run

```sh
tuist generate --no-open
xcodebuild -workspace PRDesk.xcworkspace -scheme PRDesk -derivedDataPath .build/DerivedData build
open .build/DerivedData/Build/Products/Debug/PRDesk.app
```

`scripts/install.sh` builds Release and installs it as `/Applications/PR Desk.app` (quitting any
running copy first) — that is the copy for daily use. Keep the build free of warnings.
The project signs ad hoc; `install.sh` signs the installed copy with this Mac's Apple Development
certificate where there is one (the team is read from the certificate, never written here: the
repo is public), so macOS takes each install for the same app (found by its full name: an expired
certificate of the same team may come first by "Apple Development"). It also gives it entitlements,
with the provisioning profile they need, which Xcode makes with the account in its settings:
iCloud and pushes for the hints between devices (`PRDesk/PRDesk-iCloud.entitlements`, which need a
profile for this app alone), or failing that only its identifier and team for Handoff
(`PRDesk/PRDesk.entitlements`, which the team's wildcard profile covers); it says what it left
out. Test copies stay ad hoc, and must not take either file: without a profile macOS won't start
an app that has them. The iOS target names its own (`PRDeskMobile/PRDeskMobile.entitlements`); a
simulator's unsigned build leaves it out, and the device scripts sign without it, saying so, when
no profile has iCloud.

GitHub links clicked in other apps come to the Mac app through Finicky, the default browser
(installed by hand; SPEC §6): its rules are `scripts/finicky.js`, which `~/.finicky.js` links to.
Quit and reopen Finicky after an edit: it stops noticing them once the file has been replaced, as
git and most editors do. The rules name the repositories and the app's path themselves.
T3 Code's session links are in them too, which has nothing to do with the app.

The iPad and iPhone are installed apart, with `scripts/install-devices.sh`: one Release build,
installed on every paired device in reach (by cable, or over the network at home; an office's
Wi-Fi usually keeps devices apart), the others named and left. A device on another network is
reached over Tailscale, if it is online there and `scripts/setup-bridge.sh` has taken down its
pairing record (once, on one network with the Mac; again after pairing it anew). `devicectl` finds
devices by Bonjour, which Tailscale doesn't carry: the script runs Xcode Tailscale Bridge (built
by `setup-bridge.sh` at a commit that was read first) for the install alone, after the devices in
reach without it, as the bridge announces a device whether or not it is on the Mac's network.
An iPhone on cellular alone, online in Tailscale, refused the connection (iOS wasn't listening for
installs), and the script says so before it builds.
It depends on what Apple doesn't document (`remotepairingd`'s log, the ports it picks), so a
system update can break it. Not after every change, which
would stop the app in the user's hand all day: when pushing, or when asked. It only installs: never
launch the app on a device after it, or ask for one to be unlocked. A new device is set
up once with `setup-device.sh` (below). Every install is stamped with its commit
(`PRDESK_COMMIT` → `AppVersion`), which Settings shows with how far `main` has moved on since, as
a note: that is how to tell which device has what.

Debug builds accept `-PRDeskAppearance dark|light` to force an appearance, `-PRDeskNoSync YES`
to skip syncing on their own (no searches, board, inbox or prefetched details; only what is opened,
and ⌘R), `-PRDeskCompanion YES` to run the Mac as a companion (a first sync of 14 days, no
prefetched details, affiliation work or board rules: for a second Mac starting from an empty
database), and
`-PRDeskDryRunWrites YES` to log writes to GitHub (comments, reviews, marking notifications read,
board fields, subscriptions, files marked viewed, the badges file, messages to Grok Bots, hints to the other devices) instead of sending them — use it whenever a test could trigger a write.
`-PRDeskBadgesFile <path>` shares badges through that local file instead of the repository in
Settings (the Mac writes it at launch, a simulator reads it), with no request. These flags are
compiled out of Release builds: a Release test copy writes to GitHub for real, so only measure with
one (benchmarks, profiling) and never press keys, click rows or select items in it.
Local data lives in `~/Library/Application Support/PR Desk/` (SQLite via GRDB, avatar cache).

## Testing in the running app

Check UI changes in a separate test copy, never the installed app or another session's debug build:

```sh
DD=<your scratch dir>/DerivedData   # not .build/DerivedData, which other sessions build into
xcodebuild -workspace PRDesk.xcworkspace -scheme PRDesk -derivedDataPath "$DD" \
  PRODUCT_BUNDLE_IDENTIFIER=com.bugenzhao.PRDesk.perftest build
open -g -n --env CFFIXED_USER_HOME="$TESTHOME" "$DD/Build/Products/Debug/PRDesk.app" \
  --args -PRDeskDryRunWrites YES -PRDeskNoSync YES
```

`open -g` leaves the user's app in front (launched directly, a copy takes the focus, and they have
typed into it thinking it was theirs), and `-n` makes it a copy of its own. `TESTHOME` is a
directory with a copy of the database, as for a simulator (`.backup` into
`$TESTHOME/Library/Application Support/PR Desk/db.sqlite`), so nothing done in it, by a test or by
the user's mistake, is in theirs; leave `--env` out only to test on the real one. A test copy says
so (`TestCopy`: an orange frame and status bar, its title, name, menu bar extra and icon): keep it
that way. `--stderr <file>` gives its output. Quit it as soon as the test is over.

- Mind the GraphQL quota (5,000 points an hour, shared with the installed app and the user's own
  use; each detail is an expensive nested query). Keep `-PRDeskNoSync YES` unless the test is
  about syncing, open only the items the test needs, and don't relaunch over and over. Check
  `gh api rate_limit --jq .resources.graphql` (free) before and after. Never make a migration
  empty `detailCache`: every copy then refetches every detail; decode old rows leniently instead.

- The own bundle id keeps it apart from `com.bugenzhao.PRDesk` (the installed copy and
  `scripts/install.sh`, which quits that id) and gives it its own preferences (collapsed sections,
  column widths, drafts). Test copies share those, whatever their `TESTHOME`: a draft written in one is in
  the next. `open` without `-n` may just activate another copy.
- The bots' send sheet reads the bot's webhook from the Keychain, where a test copy hangs on the
  system's prompt for the installed app's item (`SecItemCopyMatching` on the main thread).
- Drive it with computer use in the background (`app_screenshot`, `app_click`, `app_menu`,
  `app_zoom` on `com.bugenzhao.PRDesk.perftest`), so the user keeps working. Menu commands go
  through `app_menu`; context menus can't be opened in the background.
- On the real database (no `--env`): selecting an item marks it viewed and read, and adding or pinning
  stores it. Pick items already in Recently viewed, and don't add, pin or set fields unless that is
  what's being tested. Quit the copy when done.
- Web pages (`Shared/Resources/Web/`) can also be checked headless: load `WebResources.page(_:)` into an
  offscreen `WKWebView` with the scripts, render a payload built from `detailCache` rows, and
  `takeSnapshot`. Offscreen views don't animate or tick timers at full rate, so judge timing and
  transitions in the app instead.

### On the iPad and iPhone

Build for a simulator and launch it with `simctl`, so debug flags and a token reach it (iOS has
no `gh`; debug builds read `PRDESK_GITHUB_TOKEN` from the environment):

```sh
DD=<your scratch dir>/DerivedDataMobile
xcodebuild -workspace PRDesk.xcworkspace -scheme PRDeskMobile -derivedDataPath "$DD" \
  -destination 'platform=iOS Simulator,id=<udid>' CODE_SIGNING_ALLOWED=NO build
xcrun simctl install <udid> "$DD/Build/Products/Debug-iphonesimulator/PRDeskMobile.app"
SIMCTL_CHILD_PRDESK_GITHUB_TOKEN="$(gh auth token)" xcrun simctl launch --terminate-running-process \
  <udid> com.bugenzhao.PRDesk.mobile -PRDeskDryRunWrites YES
```

- Quote the `-destination`: split by the shell, it quietly builds for a generic device instead and
  the simulator keeps the old app.
- The app has its own database in the simulator's app container. Its syncs spend the same
  GraphQL quota as the Mac's (5,000 points an hour, per user): a first sync is about a thousand
  items. Seed it from the Mac's instead and launch with `-PRDeskNoSync YES`, which costs nothing
  and shows real rows: install the app, then

  ```sh
  D="$(xcrun simctl get_app_container <udid> com.bugenzhao.PRDesk.mobile data)/Library/Application Support/PR Desk"
  mkdir -p "$D" && sqlite3 ~/Library/Application\ Support/PR\ Desk/db.sqlite ".backup '$D/db.sqlite'"
  cp -R ~/Library/Application\ Support/PR\ Desk/avatars "$D/"
  ```

  It is a copy: what the simulator marks read or sets stays in it.
- A real device: `scripts/setup-device.sh <name or udid>` builds Release for it (automatic
  signing with this Mac's development team, which needs an account in Xcode › Settings ›
  Accounts to register a new device), installs it with `devicectl`, and sends this Mac's token,
  bot webhooks and badges repository as one file into the app's Documents, which the app
  imports at launch and deletes (`SetupImport`). A Release build reads no environment and writes
  to GitHub for real.
- Check both an iPad mini (on its side: list beside detail; upright: the list floats over it) and an iPhone,
  and window sizes in between: `DeskLayout` is a pure function of the width, so every size must
  come out right whatever came before. An iPad simulator only rotates; an iPhone simulator's app
  can be put on a freely sized display (`devicectl device appResize`, wrapped by the `duo-hinge`
  skill's `resize start|set|stop`, screenshots with `simctl io <udid> screenshot
  --display=resizable`). Also try the keyboard up on the iPad on its side, the shortest the detail
  gets.
- Xcode's own skills are worth reading before SwiftUI work here. Export them into the project
  (`xcrun agent skills export --output-dir "$PWD/.agents/skills"`, an absolute path; the folder
  is ignored by git, being Apple's text in a public repository) and read:
  `swiftui-whats-new-27` (swipe actions outside lists, toolbar overflow), `swiftui-specialist`
  (list rows with one root view, observation) and `app-resizability` (no `UIScreen.main`,
  interface orientation or idiom to lay out by; the window's size instead).

## Layout

Both apps compile `Shared/`; each adds its own views and platform parts. Put new logic in
`Shared/` and keep platform code to the thin files around it, so the apps don't drift.

- `Shared/Sources/GitHub` — `GitHubClient` (GraphQL + REST, retries), queries and mutations
- `Shared/Sources/Sync` — `SyncEngine` (tracked items, details, inbox, the triage board),
  `AffiliationEngine` (badges), `BadgeShare` (the Mac publishes what its badges come from to a
  private repository, the iPad imports it, SPEC §9), `ReviewerShare` (the Request Review list,
  beside it, which every device changes), `CloudHints` (what the other devices should
  fetch again after a write here, through iCloud, SPEC §9)
- `Shared/Sources/Store` — GRDB records and migrations (`AppDatabase`); migrations are append-only
- `Shared/Sources/Model` — pure logic: `ItemInsight` (Turn, unread, review-request classification),
  `RowMarks` (what the Turn, Review and CI columns show, for both lists), filter parsing, sections
  and sorting, state icons
- `Shared/Sources/App` — `AppModel` (the `@Observable` main-actor state both apps drive),
  `DetailPages` (the detail's web pages, what the Changes tab shows, `CommitsState`, and what is being
  written, `ComposerSession`, kept by the window so they outlive the views)
- `Shared/Sources/Support` — `Platform` (opening links, the pasteboard, the badge count),
  `AgentSession` (the board's Session links: agent names, rewrites to desktop-app links),
  `DeviceRole` (only the Mac, the primary, follows the board with rules and prefetches details),
  `AvatarStore`
- `Shared/Sources/Bots` — `GrokBot` messages (SPEC §3.3), posted to a bot's webhook routine
  (`BotHook`, kept in the Keychain) from either app; `PendingBotSend`, what both send sheets go by
- `Shared/Sources/Web` — the detail pages: `WebDocument` (one long-lived `WKWebView` that Swift
  fills with JSON from `TimelineDocument` / `FilesDocument` and `detail.js` patches in place by
  block id), `WebResources`, `AvatarSchemeHandler`
- `Shared/Sources/UI` — SwiftUI views both apps use: the parts of the composer (`Composer`), checks, header components, the
  Changes tab, the trees beside the pages (`TreeList`: a diff's files, a conversation's
  `ConversationOutline`), the stack panel and rail, alerts (`ModelAlerts`, which also shows each
  app's own `BotSendSheet`); `PlatformStyles` for what differs (fonts to measure with, checkboxes, link buttons, row heights)
- `Shared/Resources` — the web pages' styles and scripts (`Web/`, with highlight.js, and VS Code's
  differ and tree-sitter as `scripts/bundle-vscode-diff.mjs` and `bundle-tree-sitter.mjs` make them from npm;
  `highlighter.js` colors whole files in a worker), the asset
  catalog, the app icon
- `PRDesk/Sources` — the Mac: the app entry, `AppModel+Mac` (mouse buttons, Yab), the list (an
  `NSTableView` with drawn cells, `UI/ItemTable/`; `ItemContextMenu` is its rows' menu and the focus's ⋯), the detail pane, `ComposerCard`, `BotSendSheet`, `WebDocument+Mac` (find bar,
  menus), `WebImages+Mac`, `Yab/YabFrontTab` for ⌃⌥⌘D (SPEC §6),
  `Zed/ReadingWorktree` for Open in Zed (SPEC §6)
- `PRDeskMobile/Sources` — the iPad and iPhone (SPEC §9): `UI/DeskView` (a split view: the list
  as the detail's sidebar, or a page on a phone, by `DeskLayout`), `ListPane` and `ItemRowView` (a SwiftUI `List`; rows of
  two lines or one, columns by `RowDensity`), `ChosenItems` (the bar for several chosen items), `DetailPane` (its header scrolls away with the
  page, `Shared/Sources/UI/PageChrome`), `ItemMenu`, `PageMenu` (the pages' menus, as popovers), `ComposerSheet`, `BotSendSheet`,
  `SettingsView`, `DeskCommands` (the menu bar and the Mac's keys), `ListTransition` (the list going to the Full-Width List and back; its rows' part is `ListWidth`), `DeskSplitView` (the split view as UIKit has it); and the
  platform parts: its `WebImages`, `AvatarCache` and web view host

## Apple's coding-assistant docs

Xcode ships guides for its own coding assistant. They cover APIs newer than most training data —
read the relevant one before touching these areas, and prefer it over memory. They live inside
Xcode (not copied here, so they stay current with the installed Xcode):

```sh
XC="$(xcode-select -p)/.."
ls "$XC/PlugIns/IDEIntelligenceChat.framework/Versions/A/Resources/AdditionalDocumentation"  # new SDK APIs
ls "$XC/PlugIns/IDEAnalytics.framework/Versions/A/Resources/TriageDocs"  # crash/hang/launch/energy analysis
```

| Area | Doc |
|---|---|
| Toolbars, toolbar spacers, badges | `AdditionalDocumentation/SwiftUI-New-Toolbar-Features.md` |
| Liquid Glass in SwiftUI / AppKit | `AdditionalDocumentation/SwiftUI-Implementing-Liquid-Glass-Design.md`, `AppKit-Implementing-Liquid-Glass-Design.md` |
| SwiftUI `WebView` / `WebPage` | `AdditionalDocumentation/SwiftUI-WebKit-Integration.md` |
| Rich text editing, `AttributedString` | `AdditionalDocumentation/SwiftUI-Styled-Text-Editing.md`, `Foundation-AttributedString-Updates.md` |
| Swift 6.2 concurrency | `AdditionalDocumentation/Swift-Concurrency-Updates.md` |
| Hangs, launch time, crashes, energy | `TriageDocs/*.md` |

Some snippets in these docs don't match the shipped SDK (e.g. `WebPage.NavigationDeciding`
signatures, `webViewContentBackground`, `attributedTextFormattingDefinition`). Before relying on a
snippet, check the API in the SDK's `.swiftinterface`
(`$(xcrun --sdk macosx --show-sdk-path)/System/Library/Frameworks/<Framework>.framework/Modules/`).

Decisions already made against these docs: keep `WKWebView` for the detail pages (SwiftUI `WebView`
lacks the find bar client, context-menu control and URL scheme handlers they use); don't adopt default `MainActor` isolation (most model types
are used off the main actor); no glass on content (cards, chips, rows).

## Gotchas learned here

- On iOS, UIKit takes any `@Observable` state a view reads during its `layoutSubviews` as a
  reason to lay it out again when that state changes. A KVO or delegate callback can run inside
  a layout (`WKWebView` sets its scroll view's frame there, which moves `contentOffset`): reading
  observed state in it made the web view lay out at every step of a scroll, which put the offset
  back in bounds and killed the overscroll. Such callbacks write observed state and read only
  unobserved copies (`PageScroll`).
- `NavigationSplitView` lays out by the horizontal size class (compact: one column, the list a
  page; regular: the list a sidebar, which the system floats over the detail in a narrower
  window). `DeskLayout` takes the system's class, except for the Full-Width List, where
  `DeskView` sets it to compact on the split view to get the system's own one column on an iPad.
  Don't lay anything else out by the class under it. After having been one column, the split
  view still writes `preferredCompactColumn = .sidebar` while regular: the binding drops the
  selection only while the list is a page. Whether the list is what one column shows is asked of
  the split view itself (`showsListAlone`): the detail's `onAppear` comes as the app starts too,
  with the list on top, and taken for the detail showing it had `settle` renew the compact width
  (the list went wide, narrow, wide at every start).
- Going back in one column, the split view writes `preferredCompactColumn = .sidebar` as the pop
  starts, 0.7 s before the detail is off: the selection dropped then, the pane went to its
  placeholder and that slid away. The write sets `isLeavingDetail` (which the column follows) and
  the selection goes with the detail's `onDisappear`; another row picked, or the same one,
  meanwhile keeps it. Close a detail with `DeskView.closeDetail`, not by setting the selection.
- The detail's bar title is a view of our own in `ToolbarItem(placement: .title)`, which the
  system keeps between the bar's buttons (a `principal` item took the width it liked, over them).
  The bar centers it at the width it asks for, so it asks for more than any bar has
  (`idealWidth`) and aligns its text to the leading end of what it is given.
  `.toolbarTitleDisplayMode(.inlineLarge)`, the system's leading title, is for a text title: it
  left this view centered, and a view in `.largeTitle` didn't show at all. The title is always
  there and fades by opacity once the header's own title has scrolled under the bar. The header
  is an overlay clipped at the bar's edge, or it shows through the bar's buttons.
- A toolbar item whose label is only text or a symbol is a bar button of UIKit's; any other (one
  that can be a spinner) is a custom view, and one view is in one bar. One column and two have
  different bottom bars, and going from one to the other the next bar takes the view; the bar of
  one column, shown again, comes back as it was (the same `ToolbarTAMICAdaptorView`, by the window's
  `recursiveDescription`) and doesn't take it back: glass with nothing in it. Such an item gets an
  `id` by the width class the split view is given (`splitWidthClass`), so a new view comes with
  each change. Seen at every return to the Full-Width List (9 of 10 toggles, the first being the
  bar's own first), and at starts while those took the compact width away and back.
- Known, not fixed: where the two ways a device is held have different list widths (the sidebar
  upright, the Full-Width List on its side), turning it to the one not started in shows no bottom
  bar at all. It is there again on turning back, or once the compact width is renewed.
- Going between one column and two (the Full-Width List), the split view changes at once:
  `withAnimation` around it animates nothing. But the list lives through it (the same hosting
  controller, collection view and cells, put into another navigation controller), so
  `ListTransition` puts the list's column back where it was before the change is seen and moves it
  a frame at a time. What was learned making it (each seen frame by frame in a recording):
  - It is the column's view that is moved (the navigation controller's view's superview): the
    column puts the navigation controller's view back to its own bounds before every commit.
  - Frame by frame, not a `UIView` animation (nor one by a SwiftUI `Animation`): the bars follow
    one, the rows' content jumps to its last layout.
  - The column moves, but the `List` in it keeps the wider end's width (`HeldWidth`), clipped by
    the column, and only its rows' contents go by the width on the way (`movesWithList`): resized,
    the list sized every cell for every frame. The rows are the wider end's throughout and what
    only they have comes and goes by `ListWidth.share` (`Reveal`, `Morph`): rows made anew as the
    width passed a step (`RowDensity`) jumped there, and took 2–3 frames. `ViewThatFits` laid a
    one-line row out three times over: `TitleLine` does it in one, so a note there is no room for
    is laid out at no width, and VoiceOver reads it. Measured on an iPad mini on its side (Release,
    a simulator, an idle Mac), ms a frame: two lines 8–11 (was 12, with 3–5 late frames a move), one
    line 14 (was 16–25, with frames of up to 133). An iPad of 13 inches has twice the rows and takes
    half as long again. Read `ListWidth` in the smallest views.
  - SwiftUI's change is committed without the run loop coming to wait, so a run loop observer saw
    it frames late: a `UIUpdateLink` at `beforeCATransactionCommit` sees it in time. Setting its
    `requiresContinuousUpdates` traps in UIKit (iOS 27.2): a display link asks for the updates.
  - No snapshot of a floating sidebar is true: of the window (or `drawHierarchy`) it has no blur,
    the detail sharp under the rows; of the list alone it has no titles (vibrant). Only the bar
    over the list is crossfaded, and not a floating one's; the rows are never (two texts over each
    other). The ground changes at once: a fade of it was a view in the system's column, in a gray
    set by eye.
  - A touch beside a floating list puts it away: held off while the list moves.
- Known, not fixed: putting the list away with the split view's own button (an iPad on its side,
  iOS 27.2 simulator) can leave the detail on a frame from the middle of the split view's
  animation, 14 pt taller at each end than its column: once the page scrolls, the header shows
  under the bar. UIKit's views are right; SwiftUI's frame stays wrong until the window is laid
  out anew (turned). Not from the desk's writes (off, it still happens); a layout pass, a change
  of the safe area or no animation for that change didn't help, only making the detail's views
  again did. Look again after a system update.
- The split view writes `columnVisibility` itself: `.detailOnly` when the window gets narrower
  or comes out of one column, and in the background (snapshots at other sizes), and it writes
  *before* the view sees the new width. Don't take a write for the viewer's choice at once, and
  don't hand it a computed binding (a getter that still says `.all` after the system showed
  `.detailOnly` moves nothing). `DeskView` keeps real `@State`, records a write as the choice
  only if no rearrangement follows within 400 ms, and puts the choice back after each
  rearrangement (`settle`). What must survive the app being stopped is `@SceneStorage`.
- `xcrun simctl spawn <udid> defaults write <bundle id>` does not reach the app: an app reads
  the plist in its own container (`Library/Preferences/<bundle id>.plist`). Edit that with
  `plutil` while the app is stopped. `simctl get_app_container` changes after a reinstall.
- The pages' web views are `.mobile` content mode on iOS: an iPad's default (desktop) sizes text
  by rules of its own, and CSS `zoom` on the root then moved the boxes and left the text at
  13 px. The zoom is set from Swift (`PRDesk.setTextScale`: 1.2 times the Dynamic Type factor).
  `@ScaledMetric` of 1 comes back rounded to 1 at every size; scale 100 and divide. The composer's
  preview (`HTMLBodyView`) is a web view of its own and needs the same; its zoom makes the text the
  editor's size.
- The list switcher is a real `UITabBar` on its own (`ListTabBar`): the user requires the
  system's selection lens, which only the real control has (a SwiftUI imitation in the bar's
  glass was tried and rejected for lacking it, and felt slow). A tab bar isn't made for a
  toolbar, so `TabBarHost` lays it out 1000 pt wide, finds where it drew its capsule (its first
  subview's frame) and shows exactly that; `ListTabBar` sizes the item from the measure. Don't
  put set frames, crops or offsets back. What was learned measuring it:
  - `traitOverrides.horizontalSizeClass = .regular` always: there the capsule is as wide as
    its items need. Compact, the capsule fills the bar's width.
  - The capsule's height follows the bar's (54 → 34, 64 → 44): the host tries heights until the
    capsule is 44, the bar buttons' height.
  - Measure only in a window. Before, the bar lays out otherwise (three even items, 274 pt),
    and an item reported too wide is dropped from the bar for good, never to be measured again:
    until measured the item is three buttons wide.
  - Symbols: `SymbolConfiguration(textStyle: .body, scale: .large)` with medium weight is the
    bar buttons' own (the same magnifying glass measured 42 px in both, at the same height);
    a point size set by eye was 9% small.
  - Symbols alone, always (the user's call, after names that opened out at full width proved
    one trick too many). A tab bar's items have names wherever the system uses one, and without
    them two things come out wrong, each measured in the laid-out bar and made up for:
    - A symbol is 3 pt past the middle of its button. `centerSymbols` gives the items pictures
      of the symbols with that room (twice the shift) added after them. An alignment rectangle
      on the symbol does the same for `image` only: the bar drops it from `selectedImage`.
      `imageInsets` does nothing in this bar.
    - The bar's own badge (`badgeValue`) is in the air past its symbol: it goes at the end of
      the name. It can't be moved: `badgePositionAdjustment` does nothing in this bar, a
      transform on the badge's view is gone once the badge has appeared, and a move of the
      view the badges are in the bar makes up for at its next layout (it lays a badge out by
      converting from its item), so the badge jumped back and forth between symbols at every
      selection. The badges are the host's own views instead (`placeBadges`), over the bar:
      middle on the symbol's trailing edge, top at the button's top, in the system badge's
      measures, with a rim in the ground's color (a blue badge on a chosen list's blue
      symbol ran into it). They draw themselves: a `UILabel` in a bar's glass is drawn in one
      color with the glass's other content and came out a white disc.
  - Under a finger the lens draws the chosen item at 1.16 times its size and animates it back.
    Taken out of its window meanwhile (⤢ right after picking a list: the split view rebuilds
    its columns), the bar loses the animation and the item stays large: `settleLens` puts the
    buttons' transforms back when the host is in a window again.
  - UIKit doesn't fill the chosen item's symbol as a SwiftUI `TabView` does: `selectedImage`.
  - `didSelect` hands the change to the model on the next turn of the run loop, so rebuilding
    the list doesn't hold up the bar's own selection.
  - A simulator's pixels are antialiased where its window, shown smaller than the device, is
    not: judge an edge by `simctl io screenshot`, enlarged, not by the window.
  A segmented `Picker` could not do this either: a segment is text or an image, never both,
  draws an image small and light whatever its font, and takes no badge.
- The system's search button joins the capsule of whatever is at the bar's end unless it is
  placed by name (`DefaultToolbarItem(kind: .search, placement: .topBarTrailing)`) with a
  `ToolbarSpacer(.fixed)` on each side; in a compact window it is placed in the bottom bar.
- Liquid Glass (read `SwiftUI-Implementing-Liquid-Glass-Design.md` first; the exported skills
  don't cover it): buttons are the system's glass ones (`.buttonStyle(.glass)`, `.glassProminent`
  for the one that matters) with the labels the system gives them, which are the label color,
  not the tint; never bordered or tinted-blue buttons. Give the buttons of a row labels of one height
  (symbols in a square frame), or two symbols come out as circles of two sizes.
- The composer, as the user chose it: on the Mac one card under the conversation (not a column beside
  it, whose lines were short and which took the eyes back and forth), on iOS a sheet or a popover with
  the verdict as segments and one Send (a card of glass over the page, with all its buttons on it, came
  before and was not native and without order). The preview's symbol is `text.page`: the user rejected
  the eye as unpleasant to look at, so don't bring it back; `doc.richtext` is muddy at the Mac's size.
- macOS draws a button with a menu (`Menu(primaryAction:)`) gray, `.borderedProminent` or not: the
  prominent one of a row has to be a plain `Button`, with the menu on another.
- A foreground style set around a view takes over the labels of the buttons and menus inside it
  (a prominent button's white comes out black, a bar's `Menu` all but vanishes).
- Gray text and symbols in a view an iPad shows take `.secondaryText` / `.tertiaryText`
  (`PlatformColors`: the hierarchical styles on the Mac, the Mac's values as colors on iOS, in
  `detail.css` too; the user chose the Mac's own values over darker ones that made up for the
  Mac's heavier text smoothing), never `.secondary` / `.tertiary`. iOS's grays are lighter than
  the Mac's, and setting darker ones around a view
  (`foregroundStyle(_:_:_:)`) didn't reach a `Text` styled itself: tags came out as iOS's
  tertiary, the latest event (tertiary in a secondary line) as its quaternary. Check a gray by
  its pixels in a simulator screenshot (50% black on white is 128, 26% is 189).
- In a web page under a finger, WebKit sends a click only to what it takes for clickable: a
  link, a button, an element with a click listener of its own, or, when the *document* has a
  click listener, an element with `cursor: pointer`. A listener on the window (a bare
  `addEventListener`) counts for nothing: touch and pointer events arrived and no click did, so
  cards didn't fold and files didn't open on the iPad. `detail.js` listens on `document`, and
  `detail.css` gives the page's own controls a pointer cursor on iOS; give a new tappable
  element one too.
- Hints between devices (`CloudHints`, SPEC §9 Other devices) run only in a copy signed for
  iCloud: `make` checks the Mac's own entitlements, and on iOS the container in the
  `embedded.mobileprovision` (iOS has no call for its entitlements); a copy without them would
  crash at its first CloudKit call. So they can't be tried in a test copy or a simulator, only in
  installed copies, which use CloudKit's Development environment (all are development-signed, so
  they see each other's records; a copy signed for distribution would be in Production, apart).
  The container (`iCloud.com.bugenzhao.PRDesk`) and the App IDs with iCloud and pushes are made by
  Xcode's automatic signing in the install scripts, which needs an account in Xcode › Settings ›
  Accounts; a container can't be deleted once made. `xcodebuild` takes an empty
  `CODE_SIGN_ENTITLEMENTS=` as no override at all: the scripts sign without iCloud by giving it
  an empty file. With `-PRDeskDryRunWrites YES` hints are logged, not sent. Measured between an
  iPhone and the Mac: CloudKit's work at its default priority is discretionary, and on the phone
  it never ran (hints pending, no request in the container's log), hence the user-initiated
  operation group on every send and fetch; and a push reached the phone within a second but the
  Mac 40 s to 20 minutes late, held on Apple's (sandbox) server until the Mac's push connection
  next showed activity (`apsd`'s keep-alive, every 20–25 minutes, or another push), the app in
  front or not; hence the Mac's own look every 10 s in front, 30 s behind (`CloudHints.poll`, which reads the
  zone's changes itself: the engine's `fetchChanges` asks the server only after a push or the app
  coming to the front, and otherwise says there is nothing to fetch). A device's own log needs root;
  each copy keeps a short trace in `cloud-hints.json` (`devicectl device copy from` the app's
  data container), and CloudKit Console's Logs list every request by platform. A hint names items and
  parts only; never put a change's content in one (GitHub is the one source of truth).
- Handoff (`ItemHandoff`, a view of no size in each app's root background) can't be tried in a
  simulator or a test copy: the system hands off only between apps signed by one team on
  devices of one iCloud account. Both apps declare the type in `NSUserActivityTypes` (the Mac's
  `Info.plist`, `Project.swift` for iOS), and a new type needs both. The two directions take
  the team from different places: an activity is *received* by the team of the app's
  certificate, but *offered* under the team in its `application-identifier` entitlement
  (`useractivityd`). The Mac app signed with the certificate alone took activities from the
  phone, while the phone was offered the Mac's as its web page in Safari: hence the
  entitlements in `install.sh`.
- iOS suspends an app seconds after it is left, while its requests' 60 s go on: back in front they all
  fail at once (`-1001 timed out`, or a lost connection), and a sync showed as failed at every return, to
  wait out the backoff. A sync on its way is finished under a background task (`Platform.finishing`),
  the timer starts none in the background, and `AppModel.cameToFront` syncs at once after a failure.
  To try it: leave the app 2 s into a sync that reads the board (set `boardSyncedAt` and
  `boardRefreshedAt` back in `meta`), `kill -STOP` its process for 66 s, `-CONT`, open it. `simctl push`
  doesn't wake a simulator's copy, which isn't registered for pushes.
- `removeTarget(nil, action: nil, for:)` on a `UIRefreshControl` takes off the targets it works by
  itself: it is in place and follows the pull, but neither shows nor fires. The pages' containers each
  have their own. It fires at a pull of 20% of the view's height, the system's doing.
- A link held in a page: `contextMenuConfigurationForElement` answered with nil isn't "no menu"
  but the system's own (a preview of the web page). Implementing `willCommitWithAnimator` takes
  over the tap on that preview as well, so it must open such a link itself.
- Links' previews can't be hovered in a background test copy (no pointer): dispatch a `mousemove`
  in the page instead (with a new `screenX`; the page ignores a move that isn't one). Popovers come
  out dark in `app_screenshot` (glass without its ground), the checks' too.
- A popover's `attachmentAnchor: .rect(.rect(…))` is in the space of the view the popover is
  on, not the window's. A page gives its menus' points in the window (`webView.convert(_:to:
  nil)`), and the desk begins below the status bar on a phone, so the pages' popovers pointed
  62 pt too low: `DeskView` takes its own origin off. Left to itself a popover goes beside its
  anchor where it likes, even where it doesn't fit: the reactions say `arrowEdge: .top`.
- The pages' colors are WebKit's system color keywords, and several are the Mac's alone
  (`-apple-system-control-accent`, `-control-background`, `-text-background`): on iOS a custom
  property holding one is invalid where it is used, quietly, so links had the text's color and
  cards no ground. `detail.css` sets those by value for iOS; check a new keyword on both.
- Bodies are `overflow-wrap: anywhere`, which also lets a table's columns shrink to a letter's
  width: in a narrow pane a wide table was never too wide, just a column of single letters, so
  `overflow-x: auto` on it never scrolled. `fragment()` puts each table in a `.tscroll` box
  and `markdown.css` lays the table out at `max-content` up to `max(100%, 46em)` with words
  whole (`overflow-wrap: normal`) and code breakable; `break-word` would be whole words too,
  as it doesn't count for a column's minimum. Without the box (`display: block` on the table)
  the table can only be as wide as the pane or its longest words.
- A bottom-bar item taken out of `.toolbar` in the same change that brings the keyboard up left
  the detail pane laid out about a hundred points too high (header over the bar, what was at its foot
  under the keyboard). Leave the item in; a bar can be hidden with `toolbarVisibility`.
- A sheet's own `.bottomBar` stays under the keyboard: what is to be over it goes in
  `safeAreaBar(edge: .bottom)`.
- One `.popover` with `presentationCompactAdaptation` is the popover on an iPad and the sheet on a
  phone, detents and all (`DetailPane.composer`), but the detent a sheet made that way is pulled to
  is not written to `presentationDetents(selection:)`: it is read off the sheet's height. And the view it is on must stay
  one view: on a button that was another once there was a draft, the sheet was made anew at the
  first letter typed and forgot the verdict picked.
- A menu bar command with a single key (`j`, `w`) also acts while a sheet is open whose text doesn't
  have the keyboard: with the preview showing, `j` moved the list behind it, and `w` would have set a
  board field. `AppModel.takesSingleKeys` is asked first.
- What writes acts on what it holds itself, not on an item a view passes it: a ⌘↩ just after a change
  of item was seen (twice, then not again) sending the text to the item before, whose button
  SwiftUI still had. `ComposerSession` sends for its own `item`.
- A touch on the detail's pager while it slides to a tab stops it at the nearest page with the
  `ScrollPosition` still naming the tab asked for: once the scroll is idle after a touch, the
  tab is set from the offset (`onScrollPhaseChange`). Only after a touch: a pager just made
  reports idle on its first page before it goes to the tab asked for, and setting the tab from
  that took a link's Files back to Conversation on a phone.
- GitHub's links name things by number (`#event-40185227112`), which GraphQL doesn't give for most
  events. Its ids hold them (`NodeID`: checked against every comment and review stored, and an issue's
  events over REST), so nothing more is fetched and cached details work too. The number in
  `#ref-pullrequest-…` is the mentioning PR's as an *issue*, which its GraphQL id doesn't hold.
- A row in a chunk of a diff that isn't near the screen (`content-visibility: auto`) is measured by its
  real lines, while the chunk is still as tall as it was taken for: with wrapped lines the row came out
  past its file's end, and scrolling there showed the next file. `goToLine` lays the chunk out first.
- WebKit lays such a chunk out only once it is on the screen, with no margin: a fling showed files as
  white boxes for a frame or two (a recording at 9,000 pt/s: 23 frames of 221 with a quarter of the
  screen or more blank). `nearby` lays chunks out within 2,000 px of the screen (`.near`), and files are
  built within 3,000 (1 frame then). What is left at twice that speed is WebKit's own tiles, in the
  page's gray.
- A link can arrive before the stored items are read (Handoff or the hot key starting the
  app): `AppModel.open` holds it until the first snapshot. Opened at once it found nothing,
  fetched the item and listed it as opened from a link on the tab last shown.
- A menu bar command with a key the system's menus have (⌘A, ⌘Z) makes UIKit throw as it builds
  the menu, which is at the first key pressed on a keyboard, not at launch: the app crashes then.
  ⌘Z works by registering with the window's undo manager (`AppModel.use`); nothing answers ⌘A.
- `List(selection:)` with a `Set` (choosing several, `ListPane`): the two-finger gesture sets
  `editMode` first, then the selection. An iPad's keyboard then walks the list even out of edit
  mode, and its arrows take whole runs out of what is chosen: selections are taken only around a
  touch (`ListTouches`; presses don't come by it). A chosen row in a list the window wide is drawn
  as on the accent color (white text where a color isn't said, a white disc for its circle), unlike
  in a sidebar. A row's modifiers for the list (`tag`, insets) are lost under `onGeometryChange`:
  put that inside. A row's `contextMenu` and swipes don't come in edit mode. A search that is
  active hides the bar over the list: `searchPresentationToolbarBehavior(.avoidHidingContent)` keeps
  it on a phone, not on an iPad, where the field is in its place (`ChoosingStrip`, over the list's
  foot: anything put in at its head moves the rows from under the fingers choosing them).
- While the search field is a button, `searchFocused` and `searchable(isPresented:)` set to true do
  nothing but say they did (the search bar is in no window): `/` left the keys typed next as
  commands. `FilterField` activates the list's `UISearchController` itself, once the list isn't in a
  transition, and no single key is a command meanwhile (`isFocusingFilter`).
- Views in a `ScrollView` can't reach under the bars with `ignoresSafeArea`, and a
  `safeAreaInset` on the scroll view pushes its content down. The detail's pager (`DetailPager`)
  gives each page negative padding to the window's edges and `safeAreaPadding` back, and the
  header is an overlay. `scrollPosition(id:)` with a hand-made `Binding` scrolled one way only;
  it uses a `ScrollPosition` and two `onChange`s.
- On an iPad on its side the split view runs the detail's column under the list, its width a
  leading safe area, and a horizontal `ScrollView` there reaches under it too: the window wide,
  that width a content inset, while `containerRelativeFrame` pages are the pane wide. `.paging`
  steps by the scroll view's width (swipes settled back on the first page, turns lost the tab)
  and `.viewAligned` didn't move at all. The detail's pager ignores the sides and overlaps its
  pages by them, and keeps the system's `.paging`: a `ScrollTargetBehavior` of our own snapping by
  the pane's width was right but lost the system's feel (`.paging` sets up the scroll view through
  inputs a custom behavior doesn't get), which the user rejected. Measure such things in UIKit's numbers
  (the `UIScrollView`'s frame, `adjustedContentInset`), not SwiftUI's frames.
- Swipes and turns can be tried without the simulator panel: an XCUITest in a scratch Tuist
  project drives the installed app by bundle id (`XCUIApplication(bundleIdentifier:)`,
  `XCUIDevice.shared.orientation`), launched with the debug flags, and writes screenshots to a
  host path. Give gestures in points from elements' frames: on a phone on its side the header
  takes most of the height, and a swipe there is the system's back gesture. Its `typeKey(.return)` and
  `.escape` do nothing in the simulator; `typeKey("\n", modifierFlags: .command)` is ⌘↩.
- The split view's edge swipe (the list out over the detail, iPad upright) gives way to any
  horizontal scroll view's pan under the finger once that pan begins, even one at its start with
  bounces off, or made to wait on an edge recognizer of our own. The detail's pager turns its pan
  off for a touch that lands at the window's edge on its first page (`FirstPageEdgeYield`).
- A context menu's preview (`contextMenu(menuItems:preview:)`) is shown at its own size only up
  to the system's limit (iOS 27.2: 343 pt wide on an iPad wherever the list is, the window less
  16.5 pt a side on a phone). Past it UIKit shrinks the frame by one factor while SwiftUI lays the
  view out in the smaller frame, cut at every side: `ItemPreview` keeps within
  `DeskLayout.previewMaxWidth` and scales itself down if it is still given less.
- Animating the list's rows (`.animation(value: model.rows)`) when another list (tab) is chosen
  left a pinned section header's blur stretched over a section's rows, once the list was
  scrolled back to its top (the list's own blur: it did so with no background of ours on the
  header): the change of list isn't animated.
- A view whose body reads the detail's tab re-makes its toolbar items when the tab changes, which
  cuts the segments' animation short: `DetailPane.body` leaves the tab to `ActivePage`,
  `DetailTabs` and `DetailPager`.
- A segmented `Picker` in a toolbar is glass itself: give its `ToolbarItem`
  `.sharedBackgroundVisibility(.hidden)`, or it sits in a second sheet of it. Items share one
  capsule unless a `ToolbarSpacer(.fixed)` parts them, and what doesn't fit a phone's bar is
  folded into a menu the system makes (unlabelled), so give a narrow bar less.
- The Mac's detail pane is SwiftUI's `.inspector`, which takes a width range but has no width to
  set: `DetailWidth` moves the divider of the `NSSplitView` it is in (`setPosition`; the pane
  begins at the position itself, its divider's thickness not between), found from a view in the
  pane. SwiftUI makes that view twice, one never in a window: take the one in
  `viewDidMoveToWindow`. Showing the pane slides it in, growing from nothing to the width it kept,
  and the slide ends after its last resize by putting the divider back: moved during it, the pane
  was left at the old width with its content laid out wider. A pane to be put at a width is shown
  without the slide (`disablesAnimations`), then moved. Hidden and shown, or after a relaunch, the
  inspector comes back at its own width, not one set this way, and every slide reports each width
  on the way: whether the pane is widened is read off its width (within a point: the divider sits
  on pixels), never remembered. The window's `minSize` is the list's minimum and the pane's width as
  it is, not the least it may be: a window set narrower was widened again right after, unless the pane
  gives way in the window's own resize notification (`windowDidResize`).
- The focus (`DetailFocus`) makes a second `DetailView` over the list; the pages and the Changes
  tab's state are the window's (`DetailPages`), so they move rather than start over. SwiftUI
  updates the view going away once more after making the new one: a representable that takes the
  shared web view at every update took it back, and the focus was blank. A container takes it as
  it comes into the window, and at an update only when it is in none (`WebDocumentContainer`).
  Anything a view fetches as it appears is fetched again at every switch: keep what was asked for
  in that state (`CommitsState.loadMarks`; the Viewed marks were read each time, and the thirteenth
  switch within a minute set off `RequestGuard`).
- What was in the inspector as it is put away stays, hidden, and isn't updated: its content closure
  saying otherwise in the same change isn't asked. A hidden view still takes key equivalents:
  under the focus the pane's composer took ⌘↩ and sent its own old text (`isUnderFocus` takes it
  out as the focus begins). Try a key that sends with different text in the two.
  It is still laid out, too, now and then after the focus has the pages: a container sets the frame of
  a web view only while it is its superview (the page was left as wide as the pane in the focus, the
  outline over it, at some of the entries after the first).
- Mentions (`MentionCompletion`) are drawn by us in the text view of the `TextEditor`: the system's
  inline predictions take no words from an app. The Mac's text view has ⇥ and the arrows before
  `onKeyPress`, so a local event monitor takes them while a name shows. On iOS a name taken by the
  space bar is put in within the text's change notification: a turn of the run loop later, the next key
  was in already and the caret ended up before it.
- Going into the focus and back (`FocusStage`), learned from recordings, frame by frame:
  - One layer slides, by Core Animation, so it moves while the main thread is busy. What takes long
    (the toolbar's items, the inspector, the file tree) changes 30 ms later (`hasWindow`): first,
    it held up the start by 200 ms.
  - What changes at once is under a `CATransition` on the layer around it: the window server keeps
    the picture of before, web pages included. With `fillMode = .both`, or the new layout flashes
    for a frame before the fade.
  - A web view keeps what it has drawn when it goes straight from one superview to another in the
    window. Removed first, or put into a view not in the window yet, it comes back empty for 100 ms.
  - Don't count on `dismantleNSView` in a nested hosting view to hand anything over: it comes late
    or never. `DetailFocus.left` gives the pages to the pane's containers itself (`claimAll`).
  - Pressed again on the way, it turns round where it is; a slide taken over from still calls its
    completion, which must do nothing (it hid the list). Check with presses 0 to 600 ms apart.
  - The inspector writes its `isPresented` after the focus has put it away or back, some of it late:
    taken for the viewer's, it hid the pane for good. And shown without its slide it makes the
    window wider where the screen has room, whatever its item's `collapseBehavior`: a constraint
    holds the window's width meanwhile (`DetailWidth`).
- The focus's header has the inspector's own ground (`InspectorGround`: a split view's inspector
  item with nothing in it), which takes on the desktop's color. The user asked for that very one:
  no material looks like it (`.sidebar` is darker), nor does `NSGlassEffectView`'s public style.
  Everything in the focus is on it, the pages' margins too, only cards and diffs being opaque (the
  user's pick of four such ranges, after having tried less). Its color shows only in a window
  really in front on the screen: pictures of a window by itself come out gray. The toolbar's own
  background is hidden there, or it comes back white once a page scrolls. The list and the pane
  under the focus are hidden by AppKit once it is all over them (`DetailWidth.setCovered`): only out
  of sight, the list still followed the pointer and showed its tooltips.
- Hiding the toolbar's background makes the title bar clear, and a clear one lets clicks through
  where it has no control: double-clicks zoomed nothing in the focus. `FocusStageView` takes them.
  It moves the window by saying `mouseDownCanMoveWindow` alone, which puts it in the region the
  window server drags by; it must keep the press (`mouseDown`) to itself, or AppKit begins a second
  move (`performDrag`) on top of the server's. With both, the user saw the window come away from the
  pointer between displays; that couldn't be reproduced with the tools here, only the second move.
  Don't answer `hitTest` with the title bar: it asks what is below it, for good, and the app
  crashes at the click.
- SwiftUI lays an `NSViewRepresentable`'s view out in the window the first time it is shown, and
  before it is in it when it is shown again: what starts at a `layout` with a window
  (`FocusStageView`'s slide) also needs `needsLayout` in `viewDidMoveToWindow`. Try such things
  more than once a launch.
- The steps of the focus's slide are told apart by the display's frames (`FrameWait`), not by a
  time: a layout that takes longer than the time is shown only together with the next step's.
  On the way back the sliding view takes the pane's layout first, then the toolbar and the pane
  under it change, so what ends over the pane is the same as the pane.
- A diff's lines are flex rows, not grid ones: with the page at another width WebKit left a grid's
  rows as tall as they were (lines over each other, or apart) until something laid them out anew.
- A SwiftUI `List` with `focusable(false)` still takes the keyboard when clicked on the Mac, and
  its selection goes to the accent color: the file tree sets `refusesFirstResponder` on the table.
- `detail.js` leaves holding the place to WebKit where rows are added or files built above
  (`overflow-anchor` works there; a correction of our own on top moved the page twice). Only a
  file whose rows are all made anew needs it by hand (`rebuildDiff`).
- On iOS the detail pager's insets are padding of its own (`safeAreaPadding`): a `GeometryReader`
  in a page reads them, but `ignoresSafeArea` around it reads none, and inside it reaches past the
  top only. The file tree's column is laid out by the numbers (`ScrollingTree`).
- On iOS the trees are the system's plain `List` with rows of our own (`TreeList`), only their content the
  Mac's: its sidebar style there has a `DisclosureGroup`'s arrow at the trailing end, large and black,
  and rows of 37 pt at least, whatever `sidebarRowSize` says. In a column moved by an offset it also
  draws its rows over what is above it unless clipped. A popover on a bar's button gets the bar's
  `imageScale(.large)`.
- Folders fold by the list's own animation on both, given that the change is made in `withAnimation`: a
  row moves as one. Rows in a stack with a `Transition` of our own were tried on iOS: busy, and a row's
  symbol and text came apart on the way. The rows in the column have its ground, or those moving up show
  through those fading out.
- `ScrollViewProxy.scrollTo` with an optional id (`condition ? a?.id : b`) compiles and does nothing: the
  rows' ids aren't optional. Room for a bar over a list's foot is `safeAreaPadding`: content margins count
  as in sight, and the row scrolled to ended up under the bar.
- The tree beside a page slides by `slidesTree`, an `.animation(value:)` on what holds both, as on iOS
  the button is elsewhere. The page is laid out anew at each step and keeps up: every frame on the Mac,
  two or three late at its right edge on iOS. Not clipped on iOS, where the page reaches under the bars.
- A test copy behind other windows has its pages hidden (`document.visibilityState`): rendering,
  `resize` and observers come up to a second late there. Pictures drawn in the process
  (`cacheDisplay`) show the system's selections and materials black or blank.
- The Mac's toolbar never shrinks an item: one that doesn't fit at its own width goes into the
  overflow menu (»), and a new width for an item it already has isn't taken in (the filter, from
  220 to 167, overlapped the switcher and took Sync into its capsule). So the filter has two
  widths, each its own item (`ToolbarItem(id:)`), by the room the list has beside the detail pane.
  Without the window's title the list's controls fit beside the widest detail pane (the list's
  560). `.primaryAction` items follow the `.navigation` ones unless a flexible spacer comes first.
- Every step of the detail pane's divider lays the window out, and SwiftUI looks again at whatever
  reads a width kept in `@State`. Keep what the layout asks (`onGeometryChange(for: Bool.self)`: does the
  outline fit?), not the width, and make nothing costly in such a body: the conversation's
  `TimelineDocument` was made anew at each step (15 ms). No `ViewThatFits` in the pane either: it makes
  the views it tries anew each time it is asked, several times a step (14 ms for the row of controls;
  `FoldingRow` instead). Measured by moving the divider from code in a Release build (`setPosition`,
  layout, `CATransaction.flush`) and `sample`: about 23 ms a step, most of it the list's own drawing and
  AppKit's layout; it was 47–73 with those two.
- Never give views in the window a vertical `fixedSize` or a layout that grows tall at tiny widths:
  the window measures its minimum size with a very narrow proposal, and the result can force the
  window taller than the screen. `NSViewRepresentable`s should implement `sizeThatFits`.
- Don't touch `NSApplication.shared` in `App.init`; the app uses its own `PRDesk/Info.plist`
  (Tuist's default names a storyboard that doesn't exist).
- Every request passes `RequestGuard` (in `GitHubClient`), the last line against a fetch that
  re-triggers itself and spends the quota (it happened: a detail fetch stored its item, the
  change asked for the detail again and restarted the fetch, for good). The same request more
  than 12 times a minute (writes: 4) is held for 10 minutes; the budget falling by 30% in 10
  minutes while the app sent 60+ GraphQL requests stops everything until Resume. Either shows an
  alert and a red sync status. Pressing Refresh a dozen times in a minute trips it too, as it
  should. Bodies are encoded with sorted keys: `JSONEncoder`'s own order varies between
  encodings, which hid repeats. A fetch that writes observed state (the item row, the board)
  writes once it has every part, never before a step that can still fail, and loops over pages
  go through `nextPageCursor` (a page cap, and a cursor that must move). Writes aren't retried
  after a 5xx: GitHub may have made them.
- Board writes are `BoardChange`s (`BoardWrites.swift`): `apply` shows them all locally, `send` sends
  them as aliases of one mutation (`GitHubClient.mutate`), whose errors are told apart by `path`.
  Between the two, and until sent, a board being read leaves those entries (`pendingBoardWrites`),
  so `apply` must always be followed by a send. A failed one is put back and read again from GitHub,
  which may have made it without answering.
- GitHub GraphQL mutations must be run with `strict: true`: a failed write comes back as `data`
  with `errors`, not an HTTP error.
- Heavy fields in the list search (e.g. comment bodies) push pages past GitHub's time limit
  (502s and truncated JSON); keep the list query lean and fetch detail on selection.
- Never post to GitHub (comments, reviews, marking notifications read, board fields,
  subscriptions) or message Grok Bots while testing; use the dry-run flag above. A dry-run
  write takes about as long as GitHub (so what shows meanwhile can be seen). A dry-run send
  still marks the item
  sent in the shared database; clear the `*SentAt` columns of `itemState`
  afterwards.
- Yab's `native_context` and `tabs` only see the space on screen, `native_context` gives tab URLs
  as origins only (join with `tabs` by the first 8 characters of the id). `yab exec` is documented to open a hidden Yab if none is running. Stay on
  `yab exec` rather than AppleScript: a copy signed ad hoc (any test copy, and the installed one on
  a Mac without a development certificate) gets the Automation prompt again after each build.
- The triage board (GitHub Project `vllm-project` #56) is the source of truth for Status, Priority,
  Comment and pins (its Pinned field) (SPEC §3.1). The app writes them only on an explicit user action, never from a rule (an off-board PR the user approves is added as Good, standing in for the board's own approval workflow; a PR approved by someone the user hands PRs to goes from Triage or Tray to Desk, on the Mac; and 🚀 sets Merging once the board's automation has had its say);
  it also shares the board with another tracker (`Python Parity Backlog`), whose items it must
  leave alone.
- Menu commands live in `AppCommands`, apart from the scenes, and read only observed flags that
  change when they flip (`hasSelection`, `canGoBack`, `selectionIsPullRequest`): reading the
  selection there rebuilds the menus and redraws the menu bar extra on every move.
- A background test copy sometimes shows the detail web pages empty (seen on builds old and new)
  while the page reports every render as done; this hasn't been seen in the front app. Don't
  bisect on it from background screenshots alone.
- List rows draw their cells into the row's layer (`canDrawSubviewsIntoLayer`). Never fade a cell
  with `alphaValue` (AppKit then renders it offscreen, ~50 ms a row; use `RunsCellView.opacity`),
  and don't set per-cell tooltips (the table shows one for the hovered cell, worked out lazily).
- Ask `AppModel.badges(for:)` for a person's badges, not `Affiliations.badges(for:)`: working them
  out reads the profile with regexes, and every row drawn and name in a conversation asks (it was
  most of the 0.1–0.3 s the main thread was held by a change of selection).
- Only user-initiated selection counts as opening an item (viewed, unread cleared, notification
  marked read). Selections the table makes itself go through `AppModel.autoSelect`; otherwise a
  row leaving the list selects its neighbor, which gets read and leaves too, in a chain.
- PR state icons in `Shared/Resources/Assets.xcassets` (`pr-open`, `pr-draft`, `pr-conflict`, `pr-merged`,
  `pr-closed`) are GitHub Octicons at 16 px (MIT, `Shared/Resources/octicons.LICENSE`). Octicons has no
  conflict glyph: `pr-conflict` is `git-pull-request` with its top-left node swapped for the ✕ and
  stem of `git-pull-request-closed`. The repo is public: don't add assets taken from other apps.
- Org badge logos (`org-*.imageset`) all have one optical size, the standard for every new one:
  after adding or replacing a logo (SVG preferred, with its dark variant beside it), run
  `scripts/normalize-badges.py` (needs `rsvg-convert`), which measures each logo's ink box (its
  density left out: weighing it shrank solid logos too far) and sets an SVG's `viewBox` (or
  redraws a PNG) to that size, a dark variant taking its light logo's measures. Don't size a logo by hand or at run time. On iOS a badge is the catalog's image drawn
  by SwiftUI (`Image(name)`, desaturated for a secondary one), never a `UIImage` of it: SwiftUI
  draws one of those at its own size and scales the pixels, which left stairs at every edge.
- The app icon is an Icon Composer bundle (`Shared/Resources/AppIcon.icon`: `icon.json` + SVG layers on a
  1024 canvas). Layers must be filled shapes — strokes render as solid fills. Keep same-colored
  parts in one layer and make pieces overlap rather than abut, or the glass rendering shows
  hairline seams. The `.icns` that `actool` emits is a flat iOS 26-style fallback; judge the
  design by what the OS draws instead: compile with `actool` into a throwaway `.app` (needs an
  executable and `CFBundleIconName`) and render `NSWorkspace.shared.icon(forFile:)`.
  Icon Composer's `ictool` (inside `Icon Composer.app`) renders the other appearances:
  `ictool X.icon --export-image --output-file o.png --platform iOS --rendition Dark --width 1024
  --height 1024 --scale 1`. Spare icons are kept in `docs/app-icons/`, outside every target, so they
  aren't in the apps: `ink-desk` and `blue-branches` (the icon until December 2026). To use one,
  put it in the place of `AppIcon.icon`.
