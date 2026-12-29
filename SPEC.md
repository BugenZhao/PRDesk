# PR Desk — Spec

A native workbench for vLLM PRs and issues: dense and keyboard-driven. A clean-room
implementation that doesn't consult the source of any existing tool. Two apps: the Mac's, which
§1–§8 describe, and the same desk for the iPad and iPhone (§9), which says only what differs.

## 1. Scope

- Repository: `vllm-project/vllm`; also the parity agent's staging PRs on `BugenZhao/vllm`, which
  appear only in the Parity tab (§3.2), and my own PRs there, in the Dashboard's Fork group (§3.4)
- Items: PRs and issues
- User: the user signed in to `gh` (BugenZhao); every "me / you" means them
- Source of truth for triage and pins: the GitHub Project **Bugen's Board** (`vllm-project` #56), see §3.1
- Out of scope: Claude / terminal panels, task items, collections, notes, IDE / worktree
  integration, but for showing a PR's code in Zed out of one worktree kept for that (§6, Open in Zed)
- Grok Bot: the app only hands items to bots (§3.3), by their webhooks; it doesn't
  run agents or read bot conversations or state

## 2. Tech stack

| Area | Choice |
|---|---|
| System | macOS 26+ for the Mac app, iOS 27+ for the iPad and iPhone app (§9); both follow the system's light / dark appearance |
| Language | Swift 6 (strict concurrency) |
| Project | Tuist (same as MNGA). Both apps compile one `Shared/` (sync, store, model, the detail's pages and the views both use: about two thirds of the Swift); each adds its own list, layout and platform parts |
| UI | SwiftUI for the shell (window, split view, detail, settings); the main list is an AppKit `NSTableView` (through `NSViewRepresentable`) for density, performance and keyboard feel at hundreds of rows. On the iPad and iPhone the list is a SwiftUI `List` in a `NavigationSplitView` (§9) |
| Body rendering | The whole timeline (event rows, avatars, author badges, collapsing, times, review states and the `bodyHTML` GitHub returns) renders in **one** `WKWebView` page with its own CSS following the system colors, so code blocks, tables, images and `<details>` display correctly. The page stays loaded: switching items only sends new data, which is patched in place by item id, keeping scroll position, expansion state and loaded images; collapsed items don't render their bodies. A table too wide for the pane (a narrow detail pane, a phone) scrolls sideways on its own, laid out at a width it reads well at: its words stay whole, only code breaks. Scrolling, selecting text across comments and find (⌘F) are left to WebKit |
| Storage | SQLite (GRDB), in `~/Library/Application Support/PR Desk/`; each device has its own (§9) |
| Network | Mainly GitHub GraphQL, with REST for the rest (notifications, a few writes) |
| Auth | A PAT saved in Settings (stored in the Keychain) if there is one, otherwise `gh auth token` on the Mac (an iPad has only the PAT) |

## 3. Data sync

- **Tracked set**: items in `repo:vllm-project/vllm` matching any of
  - `involves:@me` (author / assignee / mentioned / commented)
  - `review-requested:@me`, `reviewed-by:@me`
  - `label:rust`
  - on the board (including items added by hand on the web)
  - The first sync looks back 90 days; closed / merged items fade out after 14 days
- **By hand**: add an item to the board on GitHub (no Status means untriaged) and the next sync
  tracks it
- **Incremental**: on a timer (every 5 minutes by default, adjustable in Settings → General, the
  same in the foreground and background), one advanced search fetches what changed:
  `(involves:@me OR review-requested:@me OR reviewed-by:@me OR label:rust) updated:>=<last sync>`,
  20 per page (the first sync uses 50 per page, split into time windows fetched in parallel); ⌘R
  syncs now
- **Detail**: after each sync, details for items in Desk, Good, Inbox, Pinned and Recently
  viewed (not Triage, which runs to hundreds) are prefetched in the background, only where the cache is missing or older than
  the item, 2 at a time. Selecting an item shows the cache first and fetches live when the cache is
  older than the item or more than 2 minutes old. One detail fetch is parallel GraphQL
  queries: one for the body and timeline, and for a PR one for its checks and one for its latest 100
  commits (with the commit of each review and the heads around each force push)
- **Rate limit**: the status bar shows the remaining GraphQL quota; below 500 the polling slows
  down automatically. When GitHub refuses a query for its budget, background work waits until the
  reset in that response's headers (a minute when it gives none): the status bar shows "Rate
  limited until 16:28" instead of "Sync failed", the timer syncs right at the reset, and
  prefetching stops. What the user does (⌘R, opening an item, writes) is still tried: GitHub can
  keep windows with different starts for one user, so `rate_limit` may show points left while
  about half the queries are refused, and a retry often goes through
- **Board**: all board items (Status, Priority, Area, Comment) are read at most every 3 minutes, and
  always on ⌘R; board items that aren't local yet are fetched by id
- **Inbox**: GitHub notifications (only this repository and the parity fork, only participating,
  not watching); the unread count shows on the tab, the Dock and the menu bar; opening an item or
  pressing `n` marks it read on GitHub. Read alongside each sync, not after it, and shown as soon as it
  is in (a failed sync doesn't hold it up); items not local yet and read times follow. Kept locally,
  so a launch starts with the Inbox as it last was; with nothing kept, the list says it is syncing,
  not that nothing is unread

## 3.1 Triage (Bugen's Board)

Triage is a manual decision, written to the board; an item's live state (Turn, approvals, CI,
conflicts, merged / closed) is computed from the API, not maintained by hand. The app never changes
Status on its own, with the single exception of approvals below.

The board is shared with the Grok Bots and Richard sessions. What all of them must agree on (field
and option ids, what each Status means, who writes which field, the board's own workflows, the
Session format) is defined in `notes/bugens-board.md` in the `richard` repository; this section
covers the app's side of it, and where the two disagree, that note wins and this section is fixed.

| Status | Meaning | GitHub subscription |
|---|---|---|
| (not on the board, or no Status) | Untriaged | Unchanged |
| **Desk** | Needs my attention now | Unchanged |
| **Tray** | I want to follow it, but later (including stalled items and ones I'd rather not think about for now) | Unchanged |
| **Shelf** | Low quality or low priority; put aside for now | UNSUBSCRIBED (notified only when participating or mentioned) |
| **Attic** | Not following at all; a friendly close | UNSUBSCRIBED (same as Shelf) |
| **Merging** | Merger has taken the PR on to merge it; set by Merger and by the app on 🚀 (§3.3), never offered as a choice | Unchanged |
| **Done** | Merged or closed; set by the board's own workflow, never by the app | Unchanged |

- The names describe only what I did, not a verdict on the PR, since people in the org may see the
  board
- The four were renamed from Working / Backlog / Skipped / Muted. The app reads either name, and
  writes the old one while the board still has it, so the board's options can be renamed (which
  keeps the items' values) at any time; the `status:` filter takes the old names too
- Setting Shelf / Attic first records the subscription at the time (SUBSCRIBED or UNSUBSCRIBED);
  changing to any other status restores the recorded one, or SUBSCRIBED when there is no record
  (e.g. set before this rule existed). So undoing a shelving returns exactly to the old subscription
- **Shelf and Attic differ only in the app**: GitHub can no longer fully silence notifications
  for a single PR / issue (neither GraphQL's `IGNORED` nor REST's ignored thread setting works; the
  latter only deletes the thread subscription), so on GitHub both are just UNSUBSCRIBED: mentions
  and review requests still notify. In the app:
  - Shelf items can be woken (see below); Attic ones can't and stay in the Attic
  - Inbox and unread counts leave out notifications for Attic items, but count Shelf ones as usual
  - A mention or review request subscribes me again on GitHub, after which every comment notifies
    (on the web and by mail too). A woken Shelf item is renewed by hand (`s`, below); an Attic item never
    wakes, so the sync does it: a mention, team mention or review-request notification on an Attic
    item, newer than its Status and than the last such check, has the subscription looked at, and
    turned back to UNSUBSCRIBED if it is SUBSCRIBED. Only on the primary device. A subscription
    turned back on by hand stands until the next such notification
- Changing subscriptions needs a token with the `notifications` scope
  (`gh auth refresh -h github.com -s notifications`)
- **Items I opened**: with no Status they count as Desk (for display and filtering) and don't go
  to Triage, since there's nothing to triage; this default isn't written to the board. `w` / `b` /
  `s` / `m` write Status as usual; choosing Triage in the detail doesn't clear the default
- **PRs I approve**: the board's own "Code review approved" workflow sets PRs on the board to `Good`
  (counted as Desk; approved ones go to the Good group). It can't reach PRs that aren't on the
  board (or are archived), so the app adds those to the board as `Good`; for PRs already on the
  board it leaves the write to the workflow. Approvals made in the app are added right away;
  approvals made elsewhere (on the web) are added after the sync that reads the board: only
  approvals since the last check (minus the search's index slack) count, and the first check only
  records a starting point, so approvals from before this rule aren't backfilled. A PR that was
  added and then taken off the board isn't added back for the same approval
- **PRs a reviewer I handed them to approves**: when someone on my Request Review list (§4)
  approves an open PR, counted or not, the Mac sets it to `Desk` if it was untriaged or in Tray, so
  their 👍 brings it back to me. My own PRs without a Status count as Desk already and are left;
  Shelf, Attic, Desk, Good, Merging and the other tracker's items too. As for my approvals, only
  approvals since the last check count, the first check only records a starting point, and a PR
  moved away again isn't moved back for the same approval. Desk, Tray and untriaged share one
  subscription, so nothing else changes
- **Priority**: a single-select field on the board: High / Medium / Low
- **Comment**: a text field on the board, the item's note (usually the next step); read-only in the
  app, shown after the title in the list
- **Pinned**: a single-select field on the board with one option, `Pinned`: my pins (`p`), kept on
  the board rather than locally so they're the same wherever the board is read. Pinning an item that
  isn't on the board adds it without a Status (so it shows in Triage unless it's mine; the board's
  automation may still give an approved PR Good). Items of the other tracker can't be pinned
- **Area**: a single-select field on the board, the part of the code an item is about (Model, Chat,
  API, gRPC & Render, …; Outside is what isn't frontend code), read and written by option id as the note says.
  Set by hand in the detail (§6), a row's menu and for several items at once (§4.5, §9); an item not on the board is put on it without a Status, as
  for Pinned. Items not on the board have none, so most of Triage; parity staging PRs never do. An
  area this version doesn't know shows as none
- **Other Statuses**: `Python Parity Backlog` belongs to another tracker; the app ignores those
  items completely (doesn't show or change them). The old `Good` and `Pending` count as Desk,
  `Stale` as Tray; Done on an open item (e.g. reopened) counts as untriaged
- **Woken**: a Shelf item goes back to Triage, with a reason tag, if someone reaches me directly
  after it was shelved, until I answer; Status itself is unchanged. "Reaches me directly" means:
  - I'm mentioned
  - someone requests my review by hand (not the automatic requests the author sends on opening,
    marking ready or pushing)
  - on an item I've taken part in, someone else comments or reviews after my last activity

  The latest of these counts, and only while it is unanswered: a comment or review of mine after
  a mention or a request answers it, and anything of mine after a reply does. Answered, the item
  is back on the Shelf by itself (its subscription is left as GitHub has it: only shelving it
  again by hand turns it back)

  Pressing `s` on a woken item (or choosing Shelf in the detail) shelves it again: Shelf is
  written again, its set time refreshed, and the subscription set back to UNSUBSCRIBED (GitHub
  subscribes automatically on mentions)
- **Status changed on the web**: when a sync finds a Status changed outside the app (different
  from the local cache), the subscription follows the rules above, as if changed in the app; only
  once, at the change, so subscriptions changed by hand on GitHub afterwards aren't reverted. Done
  (set by the board's workflow), removal from the board and archiving don't count; neither does the
  first board read, which has nothing to compare against
- Writes take effect locally right away, then go to GitHub; on sync the board wins

## 3.2 Parity (the Rust parity agent)

The Rust frontend's parity agent (`notes/vllm-rust-parity-agent-runbook.md` in the `richard`
repository) opens staging PRs on the fork every day, which I review. Approving one authorizes the
promote: the agent opens the upstream PR without another word from me. Merging stays mine: once
approved upstream, I send 🚀 to Merger or have the agent merge it. Each staging PR has one T3 thread
that owns it from its first commit until it is merged or closed (the runbook's §6a). The app only
watches this pipeline and lets me review in it; it doesn't run the agent, wake it or read its
ledger: every stage is computed from state on GitHub.

- **Staging PRs**: PRs on `BugenZhao/vllm` opened by `richard-for-bugen[bot]`
  (`author:app/richard-for-bugen`), synced incrementally with the main repository, with the same
  90-day lookback. PRs I opened on the fork myself (e.g. a stack under an upstream PR) aren't
  staging PRs; they don't go to the Parity tab but to the Dashboard's Fork group (§3.4)
- **Matching**: by branch name. Staging branches are `richard/parity-fix-<slug>`,
  `richard/parity-impl-<slug>` or `richard/parity-run-<slug>`; the promoted upstream PR is mine, on
  `bz/rust-parity-<slug>` (a run PR's slug carries the `run-` prefix on both sides). Only open or
  merged upstream PRs count; with several for one slug, the open one wins, then the newest. The
  agent sometimes shortens the slug when promoting (`parity-fix-drop-incomplete-call-markup` →
  `bz/rust-parity-drop-incomplete-call`), so a staging PR with no upstream PR of the same name falls
  back to an upstream PR not claimed by another staging PR, opened after it, with the same title or
  a slug that is its slug cut at a `-` (same title first, then longest slug)
- **Adoptions**: instead of waiting on someone else's small upstream PR in its scope, the agent
  adopts it (the runbook's §8b): a staging PR on `richard/adopt-<n>-<slug>`, built from the author's
  head and titled like it, with the agent's fixes on top; promoting pushes the fixes onto the
  author's branch as my commits, so there is no `bz/` PR, and I post on the upstream PR myself, from
  a comment the agent drafts in the staging PR's body
  - Paired by the number in the branch name. The adopted PR stays where it is on the Dashboard
    throughout: it is someone else's PR, with its own board Status. While the adoption is under
    way (the staging PR is open, or it was promoted), its row carries a `link` mark in the
    corner of its state icon (on the Dashboard, and in the Parity tab's Adopted and Landed; in
    place of a session's, §3.3), whose tooltip names the
    staging PR and where it stands (in review, approved, parked, promoted)
  - Before the promote, the staging PR goes through Review / Discussing / Approved / Parked like any
    other, its Link showing the adopted PR (the tooltip names its author)
  - Promoted once the adopted PR carries a commit of mine (its commits are fetched apart from the
    list, as for stacks, when its head moves) and isn't closed unmerged. Or promoted with nothing
    to push (the runbook's §8b step 9: the agent's only commit was a clean merge of `main`): the
    promote closes the staging PR and leaves the adopted PR for me to approve. Every promote closes
    the staging PR, and I close only ones I haven't approved, so a staging PR I approved that is
    closed counts as promoted, while the adopted PR isn't closed unmerged. From then on it is listed
    in the Parity tab as its upstream PR, in Adopted (apart from my own upstream PRs) and then
    Landed, as well as on the Dashboard
  - Letting go of a promoted adoption: nothing on GitHub undoes a promote (my commits stay on the
    author's branch, my approval of the staging PR stays), and the PR may never land. Its board
    Status says it instead: at Shelf or Attic it leaves Adopted (and the count on the tab), and is
    only on the Dashboard, in that group, its `link` mark and the header's note kept. Back at Desk
    or Tray, it is in Adopted again; merged, in Landed as before
  - Turn of a promoted adopted PR: `me` until I comment or review on it after approving the staging
    PR (the drafted comment; once the recent events no longer reach back that far, it counts as
    posted), then as if it were mine (changes requested since my last push, failed CI, conflicts,
    others talking after me); a review request to me (CODEOWNERS) no longer shows as `review`.
    Promoted with nothing to push, it isn't mine: `me` until I review it (approve or request
    changes) after approving the staging PR, then as any PR I review
  - The detail header notes the other end: `Adopts #63912 by @author` on the staging PR,
    `Adopted by the parity agent in #160` on the adopted PR; clicking opens it. While the drafted
    comment is unposted, the composer on the adopted PR has **Drafted Comment**, which fills the
    editor with it (the fenced block, or else the blockquote, under the staging body's heading
    naming a draft comment) to edit and post
  - Closing an adoption's staging PR means not adopting it: the agent leaves the PR to its author,
    and the confirmation says so
- **My decisions** are actions on GitHub, which the agent reads on its next daily run:
  - Approve: authorizes the promote. Nothing happens at once: the next daily run hands the approval
    to the PR's thread, which promotes it; to have it sooner, tell the thread (`t`)
  - Comment or Request changes: the agent replies or revises on its next run
  - Park (convert to draft): later; the agent parks the item as `backlog`. Resume (mark ready for
    review) undoes it
  - Close: not wanted; the agent records it as `accepted-divergence` (an adoption: leaves the PR to
    its author)
- **Thread**: a staging PR's thread is linked in the board's Session field, the one thing staging
  PRs are on the board for (`notes/bugens-board.md`), and shows like any item's sessions (§3.3): the
  mark on its row, `t`, the detail's button. An upstream PR promoted from it, or adopted through
  it, with no session of its own has the staging PR's, as the thread goes on with it. The app keeps
  these apart from the board's entries, by the PR's node id (the fork's numbers overlap with
  upstream's), and only for `BugenZhao/vllm`; items of other forks are ignored. Staging PRs opened
  before 2026-12-25 mostly have none
- For the app staging PRs have no Status / Priority: the board's workflows give theirs one (Good,
  Done), which means nothing and is neither kept, shown nor written. `w` / `b` / `s` / `m` and the
  number keys do nothing on them; they don't go to the Dashboard either (nor Recently viewed or
  Pinned). Promoted upstream parity PRs, though mine, are also only in the Parity tab: the agent
  writes and merges them, so on the Desk they'd just be noise. Their Status / Priority can still be
  set, their notifications still go to the Inbox, and opening one (links, back and forward) jumps to
  the Parity tab. On the Dashboard, the header of the group they would be in notes how many, e.g.
  `Desk 19 (+10 in Parity)` (open ones only, following the filter)
- **Turn** (staging PRs, adoptions' too): `them` if draft. Approved: `them`, the agent's to promote,
  but `me` if the agent has left a conversation comment since my last activity on it and it isn't
  promoted yet: the agent stopped, and the comment says what it waits for (once promoted, that
  comment is just the upstream link). Otherwise `me` if I've never commented or reviewed, or the
  agent pushed or replied after my last comment / review, and `them` in all other cases
- Unread, the summary and Turn count the agent's comments and pushes as the other side's actions
  (unlike other bots, which don't count); the detail timeline always shows the agent's comments and
  pushes, regardless of "Show automated"
- **Parity tab** groups, top to bottom:
  - **Review**: open, non-draft, unapproved staging PRs with Turn = me
  - **Discussing**: the same with Turn = them: I've commented and am waiting for the agent
  - **Approved**: approved by me, with no upstream PR yet: the next daily run has them promoted.
    Those the agent stopped on (Turn = me) come first
  - **Upstream**: the open upstream parity PRs themselves (`bz/rust-parity-*`), so the Review, CI
    and Turn columns are upstream's. Their staging PRs aren't listed separately
  - **Adopted**: the same for promoted adoptions, other people's upstream PRs carrying the agent's
    fixes as my commits, or waiting for my approval when there was nothing to push; not those at
    Shelf or Attic on the board
  - **Parked**: draft staging PRs, collapsed by default
  - **Landed**: upstream parity PRs, mine or adopted, merged in the last 14 days (listed as
    upstream PRs like Upstream; on merge the same row moves from Upstream or Adopted to Landed),
    collapsed by default
  - **Rejected**: staging PRs closed without merging in the last 14 days, collapsed by default
- The tab sits between Dashboard and Inbox and shows how many wait on me (`Parity 3`): the Review
  group, plus the Approved rows with Turn = me (the agent stopped), and the Upstream and Adopted
  ones (upstream reviews, CI failures, conflicts)
- Columns: Author (the agent or me, but for adopted PRs) becomes **Link**, showing the state icon
  and number of the PR at the other end: upstream PRs in Upstream and Landed show their staging PR,
  an adoption's staging PR the PR it adopts; an author other than the agent or me (an adopted PR's)
  shows as an avatar at the right; hovering shows the repository and title (and that author)
- Avatars of GitHub Apps (such as the agent) can't be fetched by login; use the avatar URL from
  the sync

## 3.3 Sending to Grok Bots

In Grok Bot chats I hand work to bots with emoji; the app uses the same vocabulary to send selected
items to a bot, and results come back in Grok Bot as usual. The message is posted to the bot's
webhook routine (below); without one set, nothing can be sent to it. The message format, what each
emoji does to the board and the Session field's format are part of the board contract (§3.1,
`notes/bugens-board.md` in `richard`); this section covers how the app sends and shows them:

- 👀 Investigate (`e`) → Richard Loop: have the agent look into it further
- 🔥 Track (`f`) → Richard Loop: add it to the Notion tracker for the next workday; Richard sets
  it to Desk on the board, so the app leaves the board alone
- 🫴 Adopt (`d`) → Richard Loop: have the parity agent vet a PR for adoption (§3.2) now rather
  than wait for its daily sweep; it adopts the PR if it qualifies (the runbook's §2 rule 7 and
  §8b), or records why not. Only for open PRs in the repository that are someone else's (not
  mine, nor the agent's own); for other items it's grayed out in the context menu and the key is
  ignored
- 🚀 Merge (`r`) → Merger: drives CI and merges following the merge skill; only for PRs in the
  repository that are open and approved (reviewDecision = APPROVED, the same condition as the Good
  group). For other items it's grayed out in the context menu and the key is ignored (staging PRs
  go through the parity agent). Giving a PR number is authorization, so it always asks before
  sending

**Merging**: Merger tracks what it is merging on the board, so the app sees every merge in flight,
including ones I asked for in the chat rather than with `r`. Before working on a PR, Merger sets
its Status to **Merging** (adding it to the board if it isn't there); once merged, the board's
workflow sets Done. Merger works through what comes up on the way itself (trivial conflicts, CI
failures, possibly in a short-lived Claude session); only when I explicitly take the PR over or
call the merge off does it set the Status back to Desk and write why in the Comment field.
The app sets Merging itself once a 🚀 send goes through, so it shows at once rather than when
Merger gets to it. A PR not on the board yet (or archived) is put on it first, and Merging goes on
only once the board's automation has given it a Status (it sets an approved PR it is given to Good,
which would overwrite Merging), or after 30 s without one; the app shows Merging all along. Merging
is never offered as a choice (the detail shows it while an item has it), and `w` / `b` / `s` / `m`
move an item out as usual. Merging PRs have no group of their
own: they stay in Good (or Desk, once no longer approved), at the bottom, with a purple icon
(§4.1). The board's "Code review approved"
workflow may turn a Merging PR back to Good if someone approves it mid-merge; that's accepted

👀, 🔥 and 🫴 all have Richard open an agent session (Claude Code now, maybe Codex, Kimi and others
later), and it appends the link to the board's **Session** text field (space-separated, oldest
first; for 👀 and 🫴 it adds the item to the board if it isn't there, without setting Status). The app only
reads this field (staging PRs have their thread in it, §3.2): items with a session have a `terminal` mark in the corner of their state icon
(cut out of the icon around it; an adopted PR's `link` mark takes that corner, §3.2), naming the agent on hover (the links are ids, which say nothing); a button at the top of the detail opens the newest (with a menu of all of them when
there are several), and `t` (or Open Agent Session in the context menu) opens the newest for each
selected item. Links can be from any agent, web links or a desktop app's own deep links: agents the
app knows (`AgentSession.known`: Claude Code, Codex, Kimi Code, T3 Code) show their name; Claude Code web
links are rewritten to `claude://code/session_…` to open in the Claude app, and T3 Code's
`https://app.t3.codes/threads/<environment>/<thread>` to `t3code://threads/…` for the T3 Code app
(either kept as the web link when no installed app takes the rewritten one), while Codex's
`codex://threads/<id>` (ChatGPT app) and Kimi Code's `kimi-lite://sessions/<id>` (Kimi Lite) are
handed to the system as is. Other links are named by their domain (deep links by their scheme) and
opened as is. Switching agents only needs Richard to write that agent's session links; to show a
name or rewrite links, add an entry to `known`.

The message is `[Sent from PR Desk] <emoji> <link> <title>`; with several selected, one message with
a line per item (for 🚀, one batch). Holding ⌥ (`⌥E` / `⌥F` / `⌥D` / `⌥R`, or the "…" items that appear in
the context menu while holding ⌥) opens a send panel first, where a note for the bot can be added;
it goes at the end of the message after a blank line, verbatim. 🚀 and re-sends always open this
panel first (the note can be empty; `⌘↩` sends, `esc` cancels). Nothing is drawn on the row: the
status bar shows the send, and what it leads to shows on the board (🔥 → Desk, 👀 / 🔥 / 🫴 → a
Session link, 🫴 → a staging PR if adopted; 🚀 → Merging, which the app sets itself). The local database keeps the last send of each kind (when, and the
note), which is what makes a send a re-send; the context menu checks the kinds already sent.
On the iPad and iPhone the panel is a sheet laid out as a new message in Mail, of the system's own
controls: ✕ and Send in the bar around the request and its bot, the item, and the note over all the
rest. Several items are one row there (how many, their numbers), which opens the list of them.

**Webhooks**: Richard Loop and Merger each have a webhook routine, the same receivers agent
sessions reach with `notify-bot` (`scripts/notify-bot` in `richard`, which keeps each as
`~/.config/grokbot-hooks/<bot>.url` and `.hdr`). Its saved prompt takes a message as mine, so the
app never speaks as me (it used to, through the grokbot CLI), and Merger takes a 🚀 that comes this way as my
authorization, the same as one typed in its chat. Settings → Grok Bot takes each bot's URL and
secret (bare, or the `Authorization: Bearer …` line), kept in the device's Keychain. A send is a
POST of `{"message": …, "source": "PR Desk on the Mac"}` (or `…on the phone`) with the secret as a
bearer token; the message is the same text as above, and only the routine's reply shows in the
chat. The routine takes about 15–20 s to wake (a typed message gets its first reply in about 5), which
doesn't matter here: the send is done once the POST is answered. The phone sends the same way as the
Mac. For a bot without its webhook the send panel still opens, with Send off and a line under the
note saying to set it in Settings; a send that opens no panel says so in an alert. In tests, dry-run
only logs instead of sending.

## 3.4 My PRs on the fork

Besides the agent's, I open PRs on `BugenZhao/vllm` myself for a while: work not ready for upstream,
a stack on the branch of an upstream PR of mine, a draft to run CI on. They are mine and aren't
parity, so they are on the Dashboard, in a group of their own.

- **Sync**: a third small search beside the other two, `repo:BugenZhao/vllm is:pr author:@me`,
  incremental like them with the same 90-day lookback (its first run looks back that far once, also
  where the others are long synced)
- **Fork** group (§4.1): my open fork PRs. They aren't on the board (an org's project, and a mess
  there), so like staging PRs they have no Status, Priority or pin: those keys do nothing on them,
  and they never go to Desk, Good or Pinned. They are in Recently viewed, the Inbox and Recently
  closed (once merged or closed) like any other, and their details are prefetched as Desk's are.
  Turn is as for my own PRs (§8). Other people's PRs on the fork are left alone
- **Stacks across repositories**: an upstream PR I opened holds its head branch on the fork too,
  so a fork PR based on that branch is on it (joined by branch, dashed): the rail in the list, the
  stack panel in the detail and `⌥↑` / `⌥↓` go between them, though the two are in different
  repositories (and usually groups: a short fading line, §4.1)
- **Twin**: a fork PR whose head branch went upstream as a PR of mine (the open one, else the
  newest) is paired with it: `l` goes from one to the other, and the fork PR's row says so
- **Tags** after the title, on fork PRs only: `upstream #68841` (gray) while the twin is open;
  orange once the PR is left over, `upstream #68841 merged` (or closed) for the twin, else `base
  #70361 merged` (or closed) for the PR holding the branch it is based on (the open one, else the
  newest). Left-over PRs go last in the group, after drafts, to be closed by hand: the app never
  closes one itself

## 4. Main window

```
┌ Toolbar:                 Dashboard | Parity n | Inbox n     🔍 Filter (/)  ⟳  ▣ │    Conversation | Changes     ┐
├ List ─────────────────────────────────────────────┬ Detail ────────────────────────────────────────────┤
│                                                   │ #56492 [Core] Extensible KV cache                  │
│ ▾ Recently viewed 8                               │ njhill ◆◆  Draft  ● CI 16 failed                   │
│ ▾ Pinned 2                                        │ opened 3d ago · updated 2h ago · feat/kv → main    │
│ ▾ Good 1                                          │ labels                                             │
│ ▾ Desk 9                                          │ [Status ▾] [Priority ▾] [Pin] [Draft]  [>_] [⟳] [↗]│
│ ▾ Triage 180                                      │ ☐ Show automated · 12 comments  Expand / Collapse  │
│ ▸ Tray 31                                         │ ...timeline...                                     │
│                                                   │ ┌ Comment or review… ───────── ••• [Approve ▾] ┐  │
├───────────────────────────────────────────────────┴────────────────────────────────────────────────────┤
└ Status bar: j/k move · w/b/s/m … (shortcut hints)   BugenZhao · vllm-project/vllm · Board #56 · 403 items · Synced 12s ago · API quota 4,821 left ┘
```

The left of the status bar normally shows shortcut hints; while a write is in flight it shows that
write instead (a spinner plus e.g. `#63887 → Desk`, `🔥 #63887 → Richard Loop`, `Approve #63887`),
then a checkmark for 3 seconds when done before going back; on failure it goes straight back, and
the error still shows in an alert. One that takes over 3 seconds also says for how long it has been
going (`#63887 → Zed 12 s`), and how long it took once done. Open in Zed, the one of several steps,
says after a second which it is at, with git's percentage where there is one (`Fetching from GitHub
45%`; §6). This covers every write to GitHub the viewer makes: board Status / Priority / Pin, sends
to Grok Bots, comments / reviews, reactions, Close, Rename, Ready / Draft and Park / Resume, a
file's Viewed, and marking read what has a notification (not the read that comes of opening an
item); with several at once, the newest shows.

After a relaunch the window comes back as it was: Dashboard / Parity / Inbox, the selected item (only
selected, not opened: not marked read and not added to Recently viewed), and whether the detail
pane is shown.

### 4.1 Groups

Top to bottom:

- **Recently viewed**: the 8 most recently viewed items (local). Selecting an item views it and
  marks it read, with no delay; only my own selections count, not ones the list makes itself (e.g.
  selecting the neighbor when a row leaves the list, or restoring the selection at launch).
  Selecting inside Recently viewed only marks read and doesn't reorder it, so `j` doesn't bounce
  between the top two rows
- **Pinned**: items pinned with `p` (the board's Pinned field, §3.1). A pinned item that would be
  in Good or Desk, right under it, shows here alone; one of another group (Triage, which still waits
  on a decision, or a collapsed one, which says where it goes back to) shows in both
- **Good**: open items with Status = Desk (or Merging), plus open items I opened that have no
  Status, that are approved PRs; mine first, then PRs Merger is merging (Status = Merging) last, so
  what waits for 🚀 comes first. A Merging PR draws its icon purple (the merge color): the open
  glyph, or the conflict glyph when it has conflicts, which Merger works through itself when they
  are mechanical; a draft keeps its own gray icon. The same goes wherever a PR's state icon shows: the detail header, the
  stack panel, Link and the adoption notes
- **Desk**: the same, without approval; mine first
- **Triage**: untriaged open items opened by others, plus woken Shelf items
- **Tray**: open items with Status = Tray, collapsed by default; mine first
- **Fork**: my own open PRs on my fork (§3.4), off the board; drafts, then left-over ones last
- **Recently closed**: items merged / closed in the last 14 days, collapsed by default
- **Shelf**, **Attic**: open items with that Status, collapsed by default

Apart from Recently viewed and Pinned, each item appears in exactly one group (Pinned counting as
its group when it stands in for Good or Desk), and the counts of Good and Desk leave pinned items out. All groups always
show, empty ones too (with a count of 0); a group header's tooltip explains what the group holds
and how it relates to the board. Collapsed state persists, and expanding / collapsing doesn't move
the scroll position. While filtering, all matches show regardless of collapsing. An item whose
Status changes animates to its new group (fading out if the new group is collapsed); expanding /
collapsing and filtering animate too, however many rows. Group headers are separated by lines

**Selected rows stay put**: only I move the selection. Whatever changes about a selected item (a
Status or pin set here, what opening it fetched, a sync, another device), its row shows the change
but stays in its group and place, and goes where it belongs once I select something else; so `j` and
`⌥↓` go on from where I was. All rows of a multiple selection stay, and an item opened from a link
stays in that group after it is added. Another tab or filter shows every row where it belongs. A
neighbor is selected only for an item that is gone or that the new filter or tab leaves out. A held
row whose group is now another says which beside its title (`→ Good`, `→ Pinned`), as a dashed,
faint capsule while a write of mine that moved it is on its way to GitHub and solid once GitHub has
it, so setting a Status or pin from the list shows it took

**Stacks**: PRs of one stack in the same group sit together, base on top and the top of the stack at
the bottom, the whole run placed where the base would sort under the current sort (on any column).
Stacks are GitHub's official stacks (`stack` / `stackEntry`, members joined by position), plus PRs
in the same repository whose base branch is another PR's head branch (or, for a fork PR, the head
branch of an upstream PR from the fork, §3.4), plus PRs whose commits start
with another PR's (stacks GitHub doesn't know about). The last are stacks from forks, whose authors
can't push branches upstream: every level is based on `main` and carries the commits of the levels
below it until they merge. The list query fetches each PR's first and head commits; for PRs that
share their first commit (and repository and base branch) with another, each sync fetches their
first 100 commits once per head. A PR is on the one whose head commit comes last among its own
commits; with none there (the PR below moved on, e.g. merged `main` in, after this one was cut from
it), on the earlier PR its commits share the longest start with, where both went on past it.
Joined by branches or commits, one PR can have several PRs
on top of it, so a stack is a tree: laid
out depth first, each PR's first child (the next level of an official stack first, then by number)
right after it on the same line, other children after the first child's whole subtree, each on a
new line (like `git log --graph`). Members in different groups stay in their own groups with no
placeholder rows; a group with only one member of a stack doesn't link it to anything. A member
whose neighbor in the stack is in another group (or filtered out) gets a short line fading out
from its node toward the top of the row (the PR it is based on is elsewhere) or the bottom (a PR on
it is elsewhere), stopping short of the row's edge so it stays apart from in-group links; a lone
member gets its node for this too. Not drawn where the node already has a line that way. Recently
viewed (ordered by when each item was opened) and Inbox keep their own order and don't gather
stacks; Pinned sorts like the other groups and gathers them. The Parity tab's groups gather them as
well

### 4.2 Columns

| Column | Content |
|---|---|
| (row) | Closed items are faded as a whole row; so are draft PRs (keeping only the unread dot), setting them apart from PRs waiting for review at a glance |
| (marker) | The first, narrow column: `•` for unread activity from others since I last saw the item: opened it here, or read its notification anywhere (on the web, in GitHub's apps), going by when GitHub says each notification updated in the last 14 days was last read. When the item is in a stack, this column draws the stack's lines (see §4.1), with this dot as the node: the accent color when unread, otherwise gray (the icon before the title shows state), hollow for drafts; a forked child turns from its parent onto its own line to the right; official stacks are joined by solid lines, branch- and commit-joined ones by dashed lines. Two lines fit, with narrower spacing for more. Hovering shows the stack number and position, the base branch, the PR whose commits it starts with (for a commit-joined one), and which members are in other groups. Priority has no column of its own, only the row's background (§4.3) |
| # | Number; small icons tell PRs and issues apart |
| Area | The board's Area (§3.1) by a short name (`gRPC`, `SO`, `MM`, `Obs`, `Token`), in full in a tooltip; a dash for Outside, empty for none. Not in the Parity tab. Always there: it never gives way to the title, which keeps all its tags |
| Title | State icon + title (leading `[..]` / `xx:` tags faded), a reason tag on woken items (purple, e.g. `mentioned you`, `@xx replied`; left out when the latest event at the cell's end is the very thing that woke the item, which is then a purple as faint as its gray, so one thing isn't said twice); the matching emoji on items sent to Grok Bots, a mark in the state icon's bottom-trailing corner (as on the iPad and iPhone; it reaches into the space before the title, which stays where it is on every row): `link` on PRs the parity agent is adopting (§3.2), else `terminal` on items with a board Session (§3.3); then the board Comment, if any; a gray summary of the latest event (e.g. `@xx commented 2h`, `you reviewed 2d`) always right-aligned; truncated text (title, comment, summary) shows in full in a tooltip on hover |
| Author | Avatar + login (italic for first-time contributors); trust marks (seal, org badges, see §5, §5.1) right-aligned |
| Review | A bare ✓ + total approvals (including mine): on others' PRs, green when I've approved, gray when only others have; on my own PRs (which I can't approve), green when reviewDecision = APPROVED (approvals meet the merge requirement, the same condition as the Good group), gray otherwise; a red ✗ follows when I've requested changes. Built like the CI column: a small mark + a number, in fixed positions. Where no review is at all, a gray ⏳ says someone the viewer handed the PR to (Request Review, §4) is asked and hasn't reviewed yet. Where no review GitHub counts is there, a colleague's that it doesn't shows as an outlined 👍 / 👎 (gray; 👎 red on my own PR): someone who can't push to the repository (GitHub leaves their reviews out of `latestOpinionatedReviews` and the review decision) with Inferact's full badge — an Inferact engineer who isn't a committer. The tooltip and the item's card name them |
| Turn | `review` (my review requested and not done) / `me` / `them` / empty (closed) |
| CI | A colored dot: green passed / red failed / yellow running / gray cancelled; solid with the `ready` label, hollow without; failed / running counts in the tooltip |
| Size | `+add` on the left, `−del` on the right, in colors a shade darker than the system green / red (GitHub's diff colors), distinct from Review / CI (empty for issues); fits at least `+8888 −8888`. Once a PR's tests are counted at its head, its production lines, with all of it in the tooltip; until then all of its lines, in grays touched with a fifth of the red and green. Tests are only what is surely one by vllm's layout (`TestCode`): `tests/`, `test_*.py`, `conftest.py`, `fixtures/`, under `rust/` `tests/` and `tests.rs`, `*_tests.rs`, `test_*.rs`, and in other Rust files the items under `#[cfg(test)]` or `#[test]`. They are counted from the files' patches when the Files tab loads them, and for the PRs whose details are prefetched (on every device, by REST, once per push) |
| Age / Upd | Relative time |

- Every column sorts on click, Upd descending by default; by Area, descending is the board's order
  with none last, the latest updated first within an area, and mine still come first in the groups
  that say so (§4.1). Column widths, order and visibility
  persist
- Rows are about 20 pt tall, text 11–12 pt, with monospaced digits in number columns
- Monospaced is for code and what is read letter by letter: diffs, inline code, commits' SHAs, branch
  names. Names read as names are in the system font: files' paths (a diff's headers, the trees, over a
  review comment), checks

### 4.3 Colors

- Row background: light orange for H, light yellow for M, none for L and no priority (rows already
  alternate in the system's colors); L has no mark in the list, but `p:l` filters for it. A selected
  row, whose ground hides that, has a bar of the color (orange, yellow) at its leading edge, 4 pt
  wide and the row's whole height
- Turn = me in the body color, bold (no color: color is for priority); merged and closed rows are
  faded as a whole
- The selected row uses the system selection color; every color above has light and dark variants

### 4.4 Filtering

- The filter field sits on the list side of the toolbar (`/` focuses it; return, or esc when empty,
  goes back to the list), at its right end after the list switcher, narrower beside a wide detail
  pane so that the list's controls all fit; free text matches title, number and author
- Tokens: `is:pr` `is:issue` `is:draft` `is:open` `is:unread` `is:pinned` `is:first` `is:regular`
  `status:triage|desk|tray|shelf|attic` (the old names work too) `turn:me` `author:x` `label:x` `ci:fail` `p:h`
  `area:grpc` (a short or full name without spaces, or `none`) `org:redhat` `merged:>=10`; a leading `-` negates

### 4.5 Keyboard shortcuts

| Key | Action |
|---|---|
| `j` / `k`, `↑` / `↓` | Move |
| `esc` | Deselect, returning the detail pane to its empty state; with nothing selected, clear the filter |
| `⌘` / `⇧` click | Multiple selection; the shortcuts below and the context menu act on every selected item (right-clicking a row outside the selection acts on that row only). Toggles act on the whole selection: cleared if all are already set, otherwise set on all |
| `/` | Focus the filter field |
| `w` / `b` / `s` / `m` | Set Status to Desk / Tray / Shelf / Attic; pressing the same key again clears Status (back to untriaged); `s` on a woken Shelf item shelves it again instead of clearing |
| `⌘Z` / `⇧⌘Z` | With the list focused, undo / redo list actions: Status, Priority, Area, Pin (Mark as read and Close can't be undone); board writes for one item go out in order, so an undo never reaches GitHub before the original; those of several items are shown on all of them at once and sent together (20 a request), each item succeeding or failing on its own: what failed is put back and named in the alert; in text fields it's still text undo |
| `1` / `2` / `3` / `0` | Set Priority to H / M / L / clear |
| `p` | Pin / unpin |
| `n` | Mark read; on a read item, mark unread until opened again or `n` is pressed, even if its notification was read (local only, GitHub notifications unchanged); opening it then shows the latest activity by others as new |
| `o` / `↩`, `⌘O` | Open on GitHub, in the browser (`⌘O` works with any focus, on the current selection) |
| `⇧⌘O` | Open the author's GitHub profile, with any focus (also in the row's context menu) |
| `⇧⌘C`, `⌘C` | Copy GitHub links, one per line (`⇧⌘C` works with any focus: all selected items when the list is focused, otherwise the item in the detail; `⌘C` only in the list). Rows can also be dragged out sideways, as links with titles |
| `⌥E` / `⌥F` / `⌥D`, `r` | Send to a Grok Bot: 👀 Investigate / 🔥 Track / 🫴 Adopt by the send panel, with room for a note; 🚀 Merge, which always opens the panel first (§3.3; `⌥R` too). No single key sends at once: a message can't be taken back, and a stray key mustn't send one |
| `t` | Open the agent session (the board's Session field, the newest one; in the desktop app when there is one; §3.3) |
| `z` | Open in Zed: the PR's code, at the line being read (§6) |
| `l` | Go to the linked PR: the other end of a parity pair (§3.2), whichever tab it is in: a staging PR's adopted or promoted upstream PR, or an upstream PR's staging PR; else a fork PR's twin upstream, or its fork PR (§3.4) (also Go to Linked PR in the row's context menu) |
| `a` | Add to Desk: keep an item opened from a link (§6), in Triage |
| `⌥⌘C` | In Changes, copy the diff's selected lines as a Markdown `diff` block (§6), wherever the keyboard is |
| `⌘R` | Sync now |
| `⌘1` / `⌘2` / `⌘3` | Switch to Dashboard / Parity / Inbox |
| `f`, `⌥⌘1` / `⌥⌘2` | Switch a PR's detail between Conversation and Changes / to either, while typing too |
| `i`, `⌘I` | Show / hide the detail pane (kept across relaunches), 480 pt wide at launch and no narrower; in the focus, back to the list with the pane hidden. `⌘I` works while typing too |
| `d`, `⌘D` | Focus on Detail: the detail has the whole window, for reviewing; again, Back to List (§6, Focus); `⌘D` works while typing too. Also the button at the pane's top left. A double-click on the pane's divider widens it as far as it goes, and back: 1000 pt, the tree and a conversation about as wide as in the focus, or what leaves the list its 560 |
| In the focus | `d` or `esc` back to the list; `⇧J` / `⇧K` the list's next / previous item; `j` / `k` the next / previous comment or thread in Conversation, file in Changes, where `v` marks the current file (the outlined one) viewed and goes to the next that isn't. The rest are as in the list |
| `⌃⌥⌘D` | Global: open the issue / PR of Yab's current tab in the desk (§6, back to the desk from the browser) |
| `⌘V` | Outside text fields (in the list or the detail pages, or with nothing focused), open the issue / PR the link on the clipboard points to |
| `⌥↑` / `⌥↓` | Move along the selected PR's stack to the next level (toward the base / the top, §6) |

A row's context menu has the commands that take an item, with their keys beside them, in groups:
where else the item is (Open on GitHub, Open Agent Session, Open in Zed, Copy Link); what I make of it (read,
pin, then Status, Priority and Area as submenus, No Priority and No Area last); the PR on GitHub
(Ready for Review or Convert to Draft for an open PR, Resume or Park for a staging PR, as the first PR
right-clicked has it, which the others that way follow; Request Review), a group left out for issues
and closed PRs; what it is tied to (Go to Linked PR, the author's profile and affiliation, §5); the
Grok Bot requests (§3.3). Status, Priority, Area and the requests
already sent are checked (a dash when only some of the selection has them), and what doesn't
apply is dimmed. The detail has the same menu in the focus, behind its ⋯. The iPad's menu has the same
groups (§9).

**Request Review** offers the people the viewer hands PRs to (Settings, shared by the devices
(§9), in the order added), each checked where already asked; picking one asks them on every open PR selected
that isn't theirs (GitHub's review request: their inbox), or, if all have asked them already, takes
the requests back. Other… asks for a login, who is asked (never a request taken back) and joins the
list; people are also added and removed in Settings. Anyone who can read the repository can be asked, triage included.
Until they review, the Review column shows a gray hourglass where no other review mark is (the
tooltip names them); an Inferact colleague's review then shows as a 👍 / 👎 as usual.

## 5. Org badges

Badges mean "trusted": **vLLM committer**, **Inferact**, **Red Hat**, **NVIDIA**, and the companies
contributing most in the last six months (picked from the top contributors overall and to the Rust
frontend): **AMD**, **Intel**, **IBM**, **Hugging Face**, **Mistral AI**, **Meta**, **Google**,
**DaoCloud**, **Huawei**, **Microsoft**, **Alibaba**, **Ant Group**, **ByteDance**, **Moonshot AI**,
**Arm**, **Samsung**, **EmbeddedLLM**, **Cohere**, and the companies of the people met most often in
the threads the viewer took part in: **Amazon**, **Baseten**, **DigitalOcean**, **Tencent**,
**CoreWeave**, **Prime Intellect**, **Canva**; and **llm-d**, a project several of those companies run
together, which doesn't stand in for anyone's employer. Projects come before companies: vLLM, then
llm-d, then the employer (e.g. llm-d then Red Hat). The icons are bundled in the app, never fetched, and are
transparent graphic marks without text where possible: vLLM, Inferact, NVIDIA, AMD (the arrow),
Meta, Huawei, Mistral AI, DaoCloud, Alibaba (the Alibaba Cloud mark), Ant Group and Moonshot AI
mostly come from Simple Icons (AMD and Moonshot white in dark mode), as do Amazon (the smile, white
in dark mode) and DigitalOcean; Cohere's and Tencent's from Lobe Icons (MIT, Cohere's dark green and
Tencent's blue lightened in dark mode); the GitHub org avatars of Red
Hat, Google, Hugging Face, Microsoft and ByteDance are transparent marks themselves, bundled as
128 px PNGs, and Baseten's (its glyph, cut from the green square, white in dark mode),
CoreWeave's (cut to its circle) and Prime Intellect's (black, white in dark mode) are made
transparent; text-only logos (Intel, IBM, Arm, Samsung, EmbeddedLLM, Canva) are drawn as small squares in
the brand color with an abbreviation; llm-d's is the hexagon mark from its website's logo
(Apache-2.0, with its own dark variant). vLLM also has a lower, gray tier (the logo desaturated) for
members of the `vllm-project` org and repository collaborators (triage permission or above) who
aren't committers. On the Mac list's selected rows, where the accent color swallowed the dark and
blue ones, each logo is a sticker: its light variant, in either appearance, on a white outline that
follows its shape. The avatars there have a thin white ring for the same reason.

Sources, from highest priority to lowest; the first match wins, and hovering shows which one
matched:

1. Manual settings: per person, per org, stored locally (`orgOverride`); badges can be added, or
   forcibly excluded (hiding a detected badge)
   - **Author's Affiliation** in a list row's context menu, and **Affiliation** in the context menu
     of a name in the detail header or timeline: lists every org (with its badge icon), checking
     the ones with a full badge (vLLM's gray tier doesn't count); for a single person, the list and
     timeline menus note each item's source under it (the detected source, or "Added manually" /
     "Hidden manually"); choosing an org toggles it: added by hand if missing (restoring a detected
     badge that was hidden by hand), removed if present (deleted if added by hand, hidden by hand if
     detected). With several rows selected it acts on every author: orgs some have show a dash, and
     choosing one adds it to all
   - **Clear Manual Affiliations** deletes all of a person's manual settings, back to what was
     detected
   - The table in Settings → Affiliations can add and remove too; changes show in the list and
     detail right away
2. vLLM committer: parsed from the repository's `docs/governance/committers.md`, with their areas
   (e.g. "Rust frontend") on hover; people not in it but in `.github/CODEOWNERS` (code owners, which
   needs write permission) also get the colored badge, with the paths they own on hover (the first
   3, the rest counted), and `org:committer` matches them too. Then the gray tier: `vllm-project` org
   members, then repository collaborators (listing collaborators needs push permission; skipped
   without it). `author_association` isn't used: it's attached to a single item, not a person, and
   varies with the viewer's permissions
   - llm-d works the same way: the people in `MAINTAINERS.md` of `llm-d/llm-d` (with their section,
     e.g. "Project Leadership", on hover), then the approvers and reviewers in the `OWNERS` files
     and the people in the `CODEOWNERS` files of every active `llm-d` repository (e.g. "approver of
     llm-d-kv-cache"), fetched in one query; its maintainers are spread across companies (Google,
     IBM, Red Hat and more), and most aren't public members of the org
3. GitHub org membership: the member lists of `Inferact`, `NVIDIA` / `ai-dynamo`,
   `RedHatOfficial` / `redhat-et` / `neuralmagic` and `llm-d` / `llm-d-incubation` are fetched daily (all members are visible for
   orgs you're in, such as Inferact; only public members for the rest); big companies (`amd`,
   `intel`, `google` and so on) have too many public members to list, so only the user's own public
   orgs are checked
4. The profile's company field, matched as whole words (`intel` matches `@intel` and
   `Intel Corporation`, not `Intelligence`), e.g. `@Inferact`, `Red Hat`, `AMD`, `@ROCm`;
   past employers in it don't count (`MOSI, prev @Huawei`, `ex @Alibaba`)
5. The first `@` mention in the bio other than `@vllm-project`, e.g. "Software Engineer @mistralai",
   when it is one of the org's GitHub orgs or matches its company patterns (`@AMD`, `@llm-d`); later
   mentions tend to be projects contributed to or past jobs ("Contributor to @vllm-project, @llm-d",
   "prev @Huawei"); then the company after "at" or "@ " in the bio ("currently works at Huawei",
   "inference systems @ meta"), up to the first ex / former / previously in it, unless the company
   field names another employer
6. The domain of the public email on the profile, e.g. `@intel.com`, unless the company field names
   another org (a public email can be left over from a past job); profiles stored before bios and
   public emails were read get both in one cheap query per 100 people
7. The email domain of the commit authors on the user's PRs (subdomains included, e.g.
   `us.ibm.com`): `redhat.com`, `nvidia.com`, `amd.com`, `intel.com` and so on
8. Login suffixes, e.g. `-redhat`, `-nv`, `-amd`, `-intel`, `-ibm`, `-cohere`, `-aws`, then prefixes
   for work accounts: `amd-`, `nv-` / `nvidia-`, `intel-`, `aws-` / `amzn-`

`ai-dynamo` stays under NVIDIA rather than getting a badge of its own: nearly everyone working on
Dynamo whom the repository sees is at NVIDIA anyway.

User info is cached for 7 days; committers.md, CODEOWNERS, llm-d's maintainers, org members and collaborators refresh
daily.

Filtering: `org:vllm` matches both tiers, `org:committer` only committers, `org:member` only the
gray tier.

Only the Mac works badges out. Settings → Affiliations names a private repository it publishes
what they come from to (the lists, the profiles, the manual settings, the threshold of §5.1), for
the iPad to read rather than work out again (§9, Badges).

## 5.1 Contributor marks

- Counts each author's merged PRs in vllm (GitHub search, 40 people per batch, refreshed weekly;
  daily for those at 0)
- Merged count ≥ threshold (10 by default, adjustable in Settings → Affiliations): a green outlined
  seal icon, right-aligned with the org badges; not shown for authors who already have an org badge
- Merged count = 0 and no org badge at all: the author's name is italic, meaning "no record, worth
  a look", without taking a badge slot (the reason shows on hover); first-time contributors with an
  org badge aren't italic (`is:first` still filters for them)
- Hovering shows the exact number; shown in the list, detail header and timeline
- Filtering: `merged:N`, `merged:>=N` (also `>`, `<`, `<=`), `is:regular`, `is:first`
- Stored only locally; never written to the board and doesn't affect grouping

## 6. Detail pane

- **Header**: title, author and badges, state (draft / open / merged / closed), CI summary,
  mergeable / conflicts, created and updated times, a PR's branches (head → base, once its detail
  is in), labels
  - Double-clicking the title renames the item in place, as in Finder: the title becomes a field
    in the same font and place with its text selected; Return or clicking away renames it on
    GitHub, Escape leaves it as it was (an empty or unchanged title does nothing; line breaks
    become spaces). The new title shows in the header and the list at once and the old one comes
    back if the write fails
  - **Co-authors**: after the author, who the PR's one commit on `main` will be by besides them once
    it is squashed, as in the Changes tab: up to three avatars and "+3" (only "+6" where there is
    no room), nothing where there is no one. Clicking them lists everyone with their badges, "6
    co-authors when squashed". By GitHub's own rule (it held for 98 of 100 merged PRs, the other two
    crediting fewer): the authors and co-authors of all the PR's commits.
    That takes in who only updated the branch, so those come last, as "only merged main". Once
    merged, the merged commit's real ones. Without agents, which GitHub does name there. From the
    latest 100 commits; details cached before this have none until they are fetched again
- **Stack**: when the PR is in a stack (the official stack, stored once for all its PRs and brought
  up to date, here and in the lists, by the detail of any of them; plus PRs found by
  following base branches (or the commits a PR starts with) down and open PRs on any of those
  branches (or starting with those PRs' commits), all looked up among local items), the header
  shows a small table with the same tree rail as the list on its left (nodes in place of state
  icons; staging PRs merged by promotion in purple): a title row `Stack 66533 · 3 of 4 · 2 merged`
  (`Stacked by branch` / `Stacked by commits` in place of the number for stacks GitHub doesn't
  know about), then the base branch (`main`) as the first row, then positions
  1…N. Adjacent PRs merged together (within a minute, i.e. one stack merge) fold into one row
  `2 merged together · 5h ago` that expands on click; PRs merged on their own get a row each as
  usual. Each row is a state icon, number and title (as in the list: when any row's title doesn't
  fit, every row's leading tags are abbreviated alike, e.g. `[RF][Fix]`), with notes on the right:
  when it was merged / closed; the upstream PR a parity staging PR was promoted to (`⬆#65636` and its
  state, so a closed level on the fork isn't mistaken for a rejection); an orange `on merged #N` for
  an open PR still on the branch, or still carrying the commits, of a merged or closed PR. The current PR is bold and highlighted;
  clicking another row opens it in the app. `⌥↑` / `⌥↓` (with the list or conversation focused)
  move along the stack toward the base / the top. The timeline shows stack join / leave events
- **Focus** (`d`, `⌘D`): reviewing is done with the detail over the whole window, the list kept
  underneath as it was. Never entered by itself; `esc` leaves it, as does having nothing selected,
  and the pane comes back as wide as it was. It slides out from the pane's place over the list, and
  back, laid out as the pane from the start of the way (a fade alone with Reduce Motion); pressed
  on the way, it turns round. Both tabs stay, each
  where it was scrolled to:
  - The header is two lines: the title, then the people, state and CI with the stack (`2 / 3`) and
    the labels folded into popovers where they don't fit, and the actions at the end. (Beside the
    list it is whole: that is where triage is done, which reads it)
  - A conversation is 820 pt wide, in the middle of the window, under the tabs, whatever is beside
    it, the outline in the margin before it (only in a window with less margin than it takes does it
    move aside). The composer (Writes, below) is under it, in line with its cards and as wide: a
    column beside the conversation was tried, whose lines were short and which took the eyes back and
    forth. Its text grows to 40% of the window's height before it scrolls
  - Changes has its list of commits in a popover from the range's name, as on iOS, leaving the
    height to the diff
- **Actions**: Status (Triage / Desk / Tray / Shelf / Attic), Priority (High / Medium / Low /
  none) and Area (by its short name) as menu buttons, each as wide as what is set (a pop-up is as
  wide as its longest option, and the areas' full names took the row's room), or its own name in gray
  with nothing set, Add to Desk (`+ Desk`) on an item opened from a link, Pin (Ready for Review and
  Convert to Draft are in the row's context menu). At the trailing end: the agent session where the board
  has one (§3.3), Refresh (a spinner in its place while loading; everything shown is fetched again, the
  diff and the Viewed marks too), and Open ↗, and in the focus, where the list is out of sight, ⋯ with
  all of a row's context menu; in a pane too narrow for
  the row these three and Add to Desk are in a ⋯ menu, and a priority is its symbol. Parity staging PRs get
  only Park / Resume, the same switch under the agent's names (§3.2), and none of the board's controls
- **Conversation**:
  - The timeline includes comments, reviews (with summaries and diff hunks of inline comments),
    pushes, labels and state changes. Labels one person added and removed in a row, each within an
    hour of the last, are one line ("added a b and removed c"). Those asked for a review or assigned have
    their avatar and name, lighter than the event's own author, with their badges in the tooltip: four
    at most, or three and how many others
    - What one person did in a row, with nothing said in between, names them once, on its first line;
      the lines below have their symbol and what was done, under the name, and an age only where
      it is another than the line above says (the time is in the tooltip). What is new begins with a
      name again
    - A push of one commit is one line, with its sha and title; of several, a line for each below. A
      force push to the commit pushed right before it is the same push: "force-pushed 2 commits".
      A commit's co-authors are at its line's end, as in the Changes tab
  - **Outline**: the conversation as a tree, as the file tree is to a diff. In the focus and in a
    pane 900 pt wide or more it is beside the page, put away by the bar's first button (remembered);
    in a narrower one that button has it in a popover. It is there however short the conversation:
    - Under "opened" and each push (consecutive ones with nothing said in between are one, by the
      last's name), and a merge, close or reopening, what was said after it. These only fold. An
      item without a push (most issues) has no such level
    - The description, each comment and each review, by its author's avatar and its first words,
      past the quotes it begins with (a comment that is only a quote shows that). Picking one goes
      to it and opens its card
    - In a long description, its headings; in a review, its inline threads as `file:line`, dimmed
      once resolved. One on code that has changed since (outdated) and not resolved has a small
      clock and isn't dimmed: most such threads still wait for an answer. One person's consecutive reviews of one thread each are one entry, and a
      review that is only one thread is that thread
    - Labels, mentions, review requests and commands to tooling aren't listed
    - The entry at the top of the page is selected as it scrolls, or the folded one it is in. All
      is open at first
    - An entry new since the item was last open has a blue dot until it is read: picked, or on
      screen for a second (scrolling or not) with the app in front. Its marks on the page go with
      it: a card's blue frame and New with the last dot of what is in it, a reply's New and an
      event's blue bar by themselves. A later reply brings them back
  - "Show automated" is off by default; when off, automated content is hidden:
    - events by bot and agent accounts (`[bot]` accounts, mergify, github-actions, vllm-agent,
      claude, codex and so on: `Automation`, the one list of them, which co-authors go by too)
    - a script's notes under a person's account (`[AUTOMATED] …`)
  - The list's summary, Turn and unread ignore these accounts' actions (the list doesn't read
    `[AUTOMATED]`, so such notes still count as taking part there)
  - A person's comment of nothing but commands to tooling (every line one, 3 lines at most) is
    named by what its first does, in the timeline as a line of its own (consecutive alike ones by
    one person in one, "retried CI 4 times"; the commands as written on hover) and in the list's
    summary: `ran CI` (`/ci run`, `/intel-ci run --allow-stale`: any `/…ci run`), `retried CI`
    (`/…ci retry`), `asked Claude` (an agent or bot summoned: `@claude review`, `@codex …`,
    `/gemini review`, `@mergify rebase`), `ran /assign` (any other slash command, by its name; a
    CI one with its subcommand). It isn't conversation: it makes nothing unread and changes no
    Turn, the viewer's own included. The list reads each comment's Markdown (`body`) for it, and
    keeps only what it found
  - Clicking a name or avatar opens their GitHub profile (the author name in the detail header
    too); right-clicking a name offers affiliations, opening the profile and copying the login
  - Everything can be expanded / collapsed at once; comments and reviews without a body (mostly
    approvals with no text) show just a header line and can't expand
  - Reactions show under the description, comments, reviews and inline comments (hover to see
    who); clicking one adds or removes mine; a smiley button on card and inline comment headers
    (shown on hover) offers all 8. Clicks take effect locally first and revert if the write fails
  - New content since the last view is highlighted, and the page scrolls to the first new item
- **Changes**: the PR's changes, fetched again once the PR is pushed to or goes to another base, as one
  `WKWebView` page of files and their diffs, under a bar
  saying what they are (the range, files, +/− without tests, all of it in the tooltip; each file's header has all of its +/−, each side in a color between the red or green and gray by its share of production lines, a test file's gray, and its test lines are marked at the edge of their numbers;
  how many are viewed; the diff's options behind
  a button at its end), and the PR's latest 100 commits, newest first, folded away under the bar
  (on the Mac a chevron with the commit count at its start shows or hides them, remembered; iOS, §9). Each row: the commit's CI as a dot, the author's avatar, the short
  sha, the headline (tags dimmed, and shortened in every row once one doesn't fit, as in the
  stack), "new" for commits since the viewer last opened the PR, and the age (hover for the
  author and size; right-click to open it on GitHub or copy the sha). Force pushes sit between
  the commits, above the head they left, in orange. Merges (more than one parent) show a merge
  icon instead of the CI dot and a gray headline; selected alone, a merge's diff (everything it
  brought in) isn't loaded: a note offers Show Diff Anyway and Open on GitHub
  - **Co-authors**: the people a commit was made with, before its age: up to three avatars, each over the
    one before, and "+9" for the rest, so a dozen take no more room than four. Without the author
    and without agents (by account, by an address like `noreply@…`, or by name where no account is
    behind it), and each person once. Those without a GitHub account are only counted. All the
    names are in the tooltip, and with their avatars on the card that holding a commit shows on the
    iPad and iPhone. Details cached before this have none until they are fetched again
  - **File tree**: the changed files by folder (one that holds only another in one row with it),
    beside the diff where the tab is 900 pt wide or more, else in a popover from the bar's first
    button, which also puts the tree away. Each file has its +/− without tests, a test file all in
    gray, a check once viewed; a folder folded has the sum. A folder has the check once all in it
    is viewed, and a light one, in the tests' gray, while only tests are left (how many, on hover);
    a filter doesn't change that. The file being read is selected as the
    diff scrolls, picking one goes to it (and opens it), and a field filters them by path. Folding a
    folder, here and in the outline, slides what is in it back under it, with the rows below;
    the tree itself slides in and out at the side, the page widening and narrowing with it.
    Right-clicking (or holding) a file has its header's menu: Viewed, Show Whole File (which goes to
    it), Copy Path, Open on GitHub, Open in Zed; a folder has Copy Path
  - **Open in Zed** (the Mac): for the PRs read closely, where the definitions elsewhere matter; Viewed,
    comments and the rest stay here. `z`, or a row's menu, a file's, or that of a line of the diff. The code is in
    one git worktree kept for reading, on this Mac or a host Zed opens over ssh: Settings › General
    has where (`ssh://host/path`, or a path; kept on this Mac alone), and without it there is no such
    command. The app switches it (over `ssh`, for a host) to the commit shown, fetching it from
    GitHub only if it isn't there (the connection, most of the wait, is kept for an hour after its last
    use, or until the app quits, and made again if it has died), then has Zed open the worktree and the file at the line: the one
    right-clicked or selected, else the first in sight of the current file; from the conversation or the list
    the worktree alone, as for a file the change deletes. One PR at a time; the status bar says
    the step meanwhile (connecting, or making a lost connection again; checking the worktree; fetching;
    switching files; opening in Zed, whose own connecting after that isn't seen), and a failure is an
    alert that names the step, with Zed not opened, as it would show another PR's code. A
    worktree on a branch is refused (it is one worked in), and files changed by hand are never
    overwritten. The app doesn't make the worktree, nor look for the one an agent's session had: those for
    a review are gone when it is done, and which was the PR's can't be told
  - The diff: files start folded, for an overview of the PR beside the list. In the Mac's focus,
    where the diff is what is read, they start open except what a review seldom reads line by line:
    tests (unless there is nothing else), files with nothing but the tests inside them changed,
    generated files (by name: lock files, `_pb2.py`,
    `.min.js`, …), deleted and merely renamed ones, any of more than 400 changed lines (without the tests folded in it), and those
    viewed. A file opened or folded by hand stays so in both, and the one being read stays in its
    place, and open, on going from one to the other. File headers stick
    while scrolling; code is colored by its language (see **Colors**); copying leaves out line numbers and +/-, and Copy as
    Diff Block (`⌥⌘C`, or right-clicking a selection, on the Mac) copies its lines whole with them, as a
    Markdown `diff` code block under the file's name (side by side, both sides' lines), with the PR and
    what of it is shown first (`owner/repo#1 @ 0123abc`, all of it as of that commit; `owner/repo#1 commit
    0123abc`, that commit alone; `@ base...head`, several), where a patch may have any text and GitHub
    makes no link or mention of it; soft wrap can be
    toggled (what is wrapped continues 4 columns deeper than its line begins, so it doesn't read as
    a line of its own, but starts no further in than about 3/5 of the width), and all files expanded
    or collapsed; an expanded file's diff is generated only when
    it nears the screen, and filled in before ⌘F finds
  - **A file's path**, in its header, is shortened by two rules, the same for a file in every PR.
    `rust/src/`, where all of vllm's crates are, is left out, and `›` is between a part of a crate and
    the files in it: `chat › renderer/deepseek.rs` (its `src`, not named), `chat/tests › chat.rs`,
    `parser/benches › utils/unified.rs`; what is beside those has none (`chat/Cargo.toml`). And the bold
    name is the last one that tells what the file is about, passing over those that only say what kind
    it is (`mod.rs`, `lib.rs`, `main.rs`, `tests.rs`, `test_utils.rs`, `build.rs`, `Cargo.toml`,
    `Cargo.lock`, `README.md`, `AGENTS.md`, `CLAUDE.md`, `__init__.py`, `conftest.py`, and folders named
    `src`, `tests`, `benches`, `examples`): chat › renderer/**ergo**/tests.rs, **chat**/Cargo.toml. No two
    files of vllm come out the same. The crate always shows: without the room, the folders before the
    bold name are cut, from their start, then what follows it (`/tests.rs`), and only then the end of a
    crate's name of more than 11 letters. Whatever is left out leaves an ellipsis. The tooltip, Copy
    Path and the tree have the whole path
  - **What changed in a line**: the lines are GitHub's, with their numbers and counts, gone over with
    VS Code's differ (the page does it as a file is built, from the patch alone): the parts changed are
    a deeper red or green. Lines nearly all new are left as whole lines, but for one between lines
    that aren't, as where a formatter breaks a line in several and one is new. Side by side, lines go
    beside those they were. A file that takes longer than 0.1 s shows the rest as GitHub has it.
    Lines with only the whitespace at their ends changed (an indentation, mostly) go by the language:
    where it means nothing (Rust, C++, JavaScript, JSON, …) the new line alone, as an unchanged one with
    a faint `~`; where it does (Python, YAML, Markdown, any language not known, and within strings of
    several lines) both lines, faint, with spaces added or taken at a line's end marked. Copy as Diff
    Block has them as GitHub does
  - **Colors**: a file is colored as a whole, its old and new sides apart: from the diff alone a hunk
    that starts within a string or comment came out inside out (one in ten of vllm's Rust hunks, one in
    fifty of its Python's). Rust and Python are parsed (tree-sitter), and names told apart by the
    file's scopes: types teal, functions and macros purple, constants and enum variants blue, and
    parameters orange wherever their function uses them; variables, fields and Python's `self` stay
    black, to keep the page calm. What another file would tell isn't known. The other languages have
    highlight.js, as have those two in Lockdown Mode, which has no WebAssembly. The diff shows at once
    with the colors of its hunks, and takes the file's as it nears the screen, off the main thread, its
    rows and what is marked in them staying as they are (while some of it is selected, after that). The
    text is the one the lines around the changes come from: one REST request a changed file, none for
    one added or deleted whole, nor for JSON and TOML, whose lines read the same alone
  - **The current file**: the one the tree has selected and, in the Mac's focus, `j`, `k` and `v` are
    for, outlined there in the accent color on its header. It is the file at the top as the diff
    scrolls; over the last screenful the place that counts goes down to the foot, so the last files
    have their turn. A key moves it to a folded file in sight without scrolling, a click on a
    header picks that file, and one picked stays current until it is out of sight or what is read
    comes to it. `v` skips files already viewed, and leaves the folded file before the next in sight
    over it, so the check is seen to land; after the last it stays. Files stand 16 pt apart, folded
    ones close together as a list, each in a clear edge with a line under its header (no gray one:
    the user disliked it), and names are semibold
  - **Around the changes**: what is left out between the hunks is a row saying how many lines and
    the function they are in (the code darker than the count), which brings out 20 from either end or all of them; a button in the
    file's header (also in its menu) shows the whole file, and the changes alone again. The file's
    text comes from REST `contents/<path>` at the head of the range, once, kept for the run; if the
    diff doesn't agree with it (a push since), the row says so instead
  - **Tests inside a file** (`mod tests` at the end of a Rust file, mostly) are folded wherever the file
    is open, if they have changes: a row as those of unchanged lines, `Tests +49 −12` and the item
    they are in, their count in the tests' gray. What is left out right before them is in the same
    row, with its own buttons; what is between them, or after them to the file's end, goes with
    them. Pressed, it shows all of them, from the patch alone. Fold Tests in the file's menu folds them
    again; Show Whole File shows them and, pressed again, folds them; Expand All shows every file's,
    Collapse All folds them. A link to a line in them shows them. ⌘F doesn't find what is folded, and Copy as
    Diff Block leaves it out, as with the lines between changes. Not in a file with nothing else
    changed, which is as a test file: folded as a whole, and with its tests shown once open. Python
    tests outside test files aren't told apart
  - **Layout**, in the diff's options: Automatic, Unified, or Side by Side (the old file and the
    new, deletions beside the additions that took their place, always wrapped). Automatic is side
    by side from 1,400 pt of diff. A selection stays in the column it began in. A file added or
    deleted whole has one column in either
  - It opens on **All changes**, the PR's files. A menu in the bar picks another range: **Since
    your last review** (from the commit of the viewer's latest review to the head) or **Since
    you last looked** (from the head stored when the viewer last opened the PR), offered when
    they have anything. Selecting a commit shows just it; selecting several (shift / ⌘-click)
    shows from the oldest to the newest of them; selecting a force push shows what it changed.
    A range starting from a commit no longer on the branch gets a warning that a rebase onto the
    base branch shows up in it too
  - All changes has GitHub's Viewed checkbox on the file headers (just the box, no text, before
    the name on the Mac, where the header's whole height takes the click, and at the end on iOS; also in
    the file header's context menu), synced with the GitHub website: checking collapses the
    file, unchecking expands it again; a file changed by a new push since it was checked gets an
    orange box; the bar shows how many are viewed. Clicks take effect locally first and revert if
    the write fails; without the marks, no checkboxes show. Other ranges have none: GitHub keeps
    the marks for the PR's files as a whole
  - Opening a PR stores its head as seen once its detail is in. All changes come from REST
    `pulls/<n>/files`, kept until the PR is updated; single commits from REST `commits/<sha>`,
    ranges from `compare/<base>...<head>` (REST quota, not GraphQL), kept for the run; the
    Viewed marks from GraphQL, again after each update
- **Checks**: no tab of their own. Clicking the CI status in the header opens a popover (a sheet
  on the phone, half height, pulled up for more) with the check runs and statuses grouped by state,
  failures on top; failed and pending groups start expanded, or the passed one when there are
  neither; clicking a check opens its log URL and leaves the popover open; "Open on GitHub" opens
  the PR's checks page
- **Links within the repo**: links in the detail to issues / PRs in this repository open in the
  app: ones already in the list are jumped to (expanding their group and clearing the filter if
  needed); others are fetched on the spot into an **Opened from links** group at the top of the
  list (kept only for this run, not stored; a parity item, §3.2, at the top of the Parity tab), where they can be added with Add to Desk (`a`, into
  Triage), and setting Status / Priority / Pin adds them as well. They open at the place they name
  (**Places in links**, below), in the item shown too; one in it that the app doesn't know is
  opened in the browser. ⌘-click and the ↗ button still open the browser
  - **Places in links**: the same for a link clicked, pasted, dropped, typed in the filter field, of
    the browser's tab in front, or shared to the iPad and iPhone; the same link again goes there again
    - In the conversation: the description (`#issue-…`), a comment (`#issuecomment-…`), a review
      (`#pullrequestreview-…`), a comment on a line or a reply to one (`#discussion_r…`, and `#r…` of
      the files' page), an event (`#event-…`), pushed commits (`#commits-pushed-…`), a mention by another
      item (`#ref-issue-…`, `#ref-pullrequest-…`: GitHub is asked which one, by REST). The card
      opens, and what was linked is ringed for two seconds. Automation hidden there shows if it is
      what the link names, until another link or item is opened. A place the detail doesn't have
      may be newer than it: the detail is fetched again, once
    - In the Changes tab: all changes (`/files`, `/changes`), one commit (`/commits/<sha>`,
      `/changes/<sha>`), everything up to one (`/files/<sha>`, as GitHub links a review's files), a stretch
      (`/files/<a>..<b>`); as rows of the list where they are ones, else (commits pushed over since)
      as a range of its own, named in the bar. With `#diff-…`, the file is opened and gone to, and with
      lines (`R12`, `L5-R8`) those, in yellow until another link is followed; lines the diff leaves
      out are brought out first
    - Also the item open beside a project's board (`…/projects/56?…&issue=…`), and the PR of an Actions run
      (`…/actions/runs/…?pr=…`), with its checks
  - **Previews**: the pointer resting on such a link (0.4 s; sooner from one link to the next)
    shows the item's card, a native popover: state, whole title, the beginning of the description,
    the author and their badges, Status, the latest event and whose turn it is, reviews, CI and
    size, labels. On the iPad and iPhone holding the link shows the card above a menu (GitHub, Copy
    Link, Open, and Add to Desk for an item not on it), and tapping the card opens the item; a tap
    on the link still opens it at once. The Mac's card is only to look at: the pointer goes through
    it, and a key, a click or a scroll puts it away. An item the app has shows at once (the
    description only from a stored detail); another is fetched by a small query of its own, kept
    for this run only (an open one 10 minutes, a failure one minute). Looking isn't opening:
    nothing is stored, or marked viewed or read. Not for links to the item itself, the ↗ buttons or
    other repositories (which the system previews on iOS); a link to a comment shows its item
- **Handoff**: the item being looked at is offered on my other devices (the Mac's Dock, the
  iPad's, the phone's app switcher), and picking it there opens the same item on the same tab
  (Conversation or Changes), by the rules for links below (also when it starts the app:
  the link waits for the stored items to be read). The activity is the item's
  page on GitHub, so a device without the app opens it in a browser. Between the Mac, the iPad
  and the iPhone alike; it is the system's Handoff, which needs the apps signed by one team and
  the devices on one iCloud account (not a copy signed ad hoc)
- **Back to the desk from the browser**: `⌃⌥⌘D` (a global shortcut, a Carbon hot key that needs no
  Accessibility permission; also in the Go menu and the menu bar icon's menu) reads Yab's frontmost
  tab (`yab exec`, read-only), brings the window forward, and opens the issue / PR it points to by
  the rules for links above: selected if in the list; expanded / filter cleared and then selected
  if on the desk but hidden; otherwise fetched into **Opened from links**. This counts as opening
  (marked read, added to Recently viewed). It opens at the place the link names (**Places in links**,
  above), and `/checks` opens the checks popover. If the tab isn't an issue / PR of these two repositories, an alert says so.
  Without Yab: `⌘V` to paste a link outside text fields, dropping a link on the list, or typing a
  link in the filter field and pressing `↩` does the same; `#123` in the filter field is fetched on
  `↩` only when nothing in the list matches, otherwise `↩` goes back to the list as usual
- **Links from other apps** (Mac): macOS gives every web link to the default browser, and only
  GitHub could give an app its links (universal links need a file on github.com). So a link router
  set as the default browser (Finicky, its rules in `scripts/finicky.js`, which `~/.finicky.js`
  links to) hands the issues and PRs of these two repositories to the app and everything else to
  Yab. The app says it opens web links (`CFBundleURLTypes`), brings its window up and opens the item
  by the rules for links above, also when the link starts it; any other link gets an alert, and
  isn't passed on, as the router may send it straight back. It isn't meant to be the default browser
  itself. The router's rule must leave out links opened by PR Desk (its `opener`), or Open on GitHub
  comes back here, and name the app by its path, as builds of it have the same bundle id
- **Back / forward**: ⌘[ / ⌘] (and the mouse's side buttons) move between items that were
  selected, restoring each one's scroll position and expansion state on return. Deselecting
  (on a phone, going back to the list) is no step of its own and keeps what is forward; opening
  another item drops it
- **Mentions**: an `@` in the comment box shows a name in gray after the caret, as the system's own
  predictions do, with no list to choose from: the author's, and with letters typed the first
  that begins with them. Those offered are who is involved: the author, then who spoke (the latest
  first), the reviewers, the assignees and those asked for a review, without bots, teams and me.
  Space or `⇥` takes it (on iOS a tap on it too), `↓` `↑` go to the next who fits, `esc` puts it
  away, typing on ignores it, and `⌘Z` takes back the name alone. Only at a line's end, and not
  while an input method composes
- **Writes**: a Markdown composer under the conversation, one card in line with the cards above it
  (iPad and iPhone: §9). Open items can be closed: PRs directly, issues as completed / not planned.
  With text written, it's posted as a comment first and then closed (Close with Comment); should the
  closing then fail, the text is gone from the composer, as it is posted. Closing asks for
  confirmation and has no shortcut
  - Empty and without the keyboard, the composer is one row: the placeholder, ••• and Approve. With
    either it is open: the text, growing up to 200 pt before it scrolls, over a row with the preview (a page of
    text), the parity agent's drafted comment where there is one, and ••• (Close) at the start, and
    Approve and Comment at the end. Opening it leaves the conversation where it is; one read at its
    end stays at its end
  - Comment is the prominent button, and `⌘↩`. Approve needs no text and takes what there is; its
    menu has Request Changes, which needs some. Both are whole reviews with a body. Issues, closed
    items and the viewer's own PRs have Comment only
  - While something is sent a spinner is in the row and nothing else can be; a failure is said there,
    in red, and the text stays. For an item no longer shown it is an alert
  - What is written is kept as the item's draft, and is the same in the pane and in the focus
  - Inline code comments are for v2, in Changes

## 7. Local state (SQLite)

- `item`: PR / issue snapshot fields + the raw JSON, with the repository (numbers are only unique
  within one)
- `itemState`: when the item was viewed and seen, marked unread, when its notification was last
  read on GitHub, the last send time and note of each kind of Grok Bot request (keyed by the
  item's node id)
- `boardItem`: the cache of board items (item id, Status and when it was set, Priority, Comment,
  Session, Pinned, Area's option id), of `vllm-project/vllm` alone
- `forkSession`: the Session of the parity fork's PRs on the board, by node id (§3.2)
- `userInfo`: login, company, orgs, email domains, bio, merged count, when fetched
- `orgOverride`: the manual affiliations
- `detailCache`: the detail cache (with the item's updated time, which prefetching uses to judge
  staleness). Never emptied by a migration: every copy would fetch every detail again
- `meta`: sync metadata and the lists the badges come from (committers, members and so on)

Migrations are append-only. Each device has its own database; nothing syncs between them but
through GitHub (§9).

## 8. Turn rules (`me` / `them`)

**I'm the PR author**: `me` if any of these holds, `them` otherwise:

- Unaddressed changes requested
- Comments or reviews from others since my last activity
- CI failing
- Conflicts

**I'm a reviewer**:

- A review request waiting on me (and the PR isn't a draft) → `me`
- I've reviewed, and the author pushed or commented after my last review → `me`
- Otherwise → `them`

**Issues**:

- Assigned to me or mentioning me, with others' latest comment newer than mine → `me`
- Otherwise → `them`

**Merging PRs** (Status = Merging, whoever the author): `me` once the PR is no longer approved,
`them` otherwise; Merger works through conflicts and CI itself.

Empty for closed items.

## 9. On the iPad and iPhone

The same desk away from the Mac: for an iPad mini first, a small Mac version rather than a phone
app, and usable on an iPhone. iOS 27, SwiftUI throughout, with the detail's pages in the same
`WKWebView` as on the Mac. It shares the Mac's model, sync and pages (`Shared/`); what follows is
only what differs.

**Authority.** GitHub is the only source of truth: the board and notifications. There is no
server and no state syncs between the devices; they only tell each other what to fetch again
(Other devices, below). The Mac alone follows the board with rules
(subscriptions for Shelf and Attic, approved PRs added as Good, PRs a reviewer approved to Desk) and prefetches details; the iPad
writes what I do on it, and the Mac follows up as it would after an edit on the web. It keeps its
own database and its own token (a PAT in Settings, in the Keychain; there is no `gh`).

**Setting up.** Settings takes the token, how often to sync, each bot's webhook and id (§3.3) and
the badges repository (below). From the Mac, `scripts/setup-device.sh` does it in one go for a
device attached to it: it builds and installs the app and sends the Mac's token, webhooks, ids
and repository in one file, which the app takes into its Keychain and preferences when it next
starts, and deletes.

**Versions.** The Mac, the iPad and the iPhone are each installed on their own, so Settings ›
About says which commit a copy was built from and how many commits the repository's `main` is
ahead of it ("7d0a972 · 26 commits behind main"), on the Mac too. A note, with no warning: a
copy some commits behind is as good as it was.

**While it is open.** The app syncs on its timer while it is open, and when the list is pulled or
⌘R asks. Coming back to the front it syncs at once if a round is due or the last one failed; one on
its way as the app is left is finished. It starts none in the background (a push from another device
wakes it only for that device's changes) and sends no notifications, so the unread count is on
the Inbox's symbol in the app, not on the app's icon (which takes the permission to notify).

**Other devices.** When a write of mine to GitHub has gone through on one device (a comment, a
review, closing, a rename, draft or ready, a reaction, a file marked viewed, Status, Priority, Area or a
pin on the board, a notification marked read), it tells my other devices which items to fetch
again and which parts of them: the row, the board entry, the conversation, the files' marks, the
inbox. Never the change itself, which they read from GitHub as they would at their next sync,
only sooner: within seconds instead of minutes. A board entry is read alone, and the Mac follows
a new Status with the subscription at once rather than at its next read of the board; an item
another device put on the board is fetched as a sync would. The hint is a small record in my
iCloud's private database (`CloudHints`, with `CKSyncEngine`), and CloudKit's silent push says
there is one; the Mac, which such pushes reach late (Apple's servers hold them, 40 s to 20 minutes here), also
looks itself: every 10 s while it is in front, every 30 s otherwise.
A push missed while the app was stopped or in the background is caught up when it
comes back to the front; a hint older than a quarter of an hour is left to the regular sync, and
every hint is deleted after a day. Nothing local is shared: what I have seen or read, Recently
viewed, Grok Bot marks and badges set by hand stay on each device. Only an installed copy signed
for iCloud has this (Settings shows Other Devices: when this copy last told the others and last
heard from one).

**Layout.** A pure function of the window (its width and size class), my choices and the
selection, so rotation, multitasking and a resized window always land on the layout the new size
calls for. The desk is always a split view (a `NavigationSplitView`, laid out as the system lays
one out, with its own button, edge swipe and animation), the list its sidebar:

```
900 pt and wider: the list beside the detail           narrower: the list floats over the detail
┌ ▤  ⇄8  ⊔      ⌕  ⤢  ◧    ┬──────────── >_ ↗  ••• ┐   ┌ ◧  ⑂ [RF] Count …                >_ ↗  ••• ┐
├ List (400–480 pt)        │ #69856 [RF] Count …   │   │    #69856 author · +90 −14  (once scrolled) │
│ ▾ Good 5                 │ author · Open · CI    │   ├ Detail (the whole width) ───────────────────┤
│  title              7h   │ opened 2d · x → main  │   │ #69856 [RF] Count …                         │
│  #n author · event me ✓● │ [Triage Desk …] [HML–]│   │ author · Open · CI                          │
│                          │ Conversation|Changes|…│   │ (◧ brings the list over it; picking a row   │
│ ⟳                   •••  │ …                   ✎ │   │  puts the list away again)                ✎ │
└──────────────────────────┴───────────────────────┘   └─────────────────────────────────────────────┘
```

▤ ⇄ ⊔ are Dashboard, Parity and Inbox as symbols, with a badge for what waits; ⌕ the filter,
⤢ Full-Width List and ◧ the sidebar; `>_` the agent session and ↗ GitHub; ⟳ the sync status;
✎ the composer.

- Beside the detail, ◧ (⌘B) puts the list away and the detail has the window. Floating, the list
  is out while nothing is selected. Whether it is out is the viewer's choice alone:
  it is kept across turning the iPad, resizing the window, leaving the app and coming back (also
  when the system has stopped the app meanwhile), although the system puts sidebars away by
  itself at such times. In a compact window (a phone) the split view is one column:
  the list is a page, and a row pushes its detail over it
- **Full-Width List** (⤢ in the bar over the list, ⇧⌘B) is a third state on an iPad, for reading the list
  with room for every column: the split view is told its width is compact, so it is the system's
  own one column, the list the whole window wide; a row pushes its detail over it, with the way
  back. Kept for wide and for narrower windows apart; turning it off brings the sidebar back.
  Rows of one line or two is a choice of its own (••• too), the same for the table and the sidebar.
  Going between full width and the sidebar, the list's edge moves, its rows with it,
  where they are scrolled to kept: what only the wider rows have (the number, the author's name,
  the size, the tags in full) comes or goes little by little; beside the detail it pushes the detail out
  and lets it in again, floating it covers and uncovers it. Where no list is on screen to move
  (⇧⌘B with the list away, or with a detail over the Full-Width List) the window dissolves from
  one to the other
- The list keeps the desk's own white ground as a sidebar, not a sidebar's tint: the rows' colors
  say things
- The bar over the list holds the lists and, on an iPad, the filter, ⤢ and ◧, the last two
  (about where the list is) side by side. The lists are the system's own tab bar: a capsule of glass with the
  system's selection (the lens that follows a finger across it), the chosen one tinted and its
  symbol filled, and badges in the system's manner for what waits in Parity and the Inbox, in
  the blue of the unread dots. A list in a frame for Dashboard, two arrows passing in a circle for
  Parity, a full tray for the Inbox: symbols alone, everywhere, each in the middle of its button, a badge on its symbol's
  corner. As tall as the bar's buttons;
  at its foot are the sync status button and ••• (rows, sorting, Settings), and on a phone,
  whose top bar has no room for it, the filter
- Going from one to the other keeps the selection, the detail's tab, its pages (scroll position,
  loaded diffs) and a comment being written. Nothing remembers which layout came before

**List.** The Mac's sections, tints, fading, stacks' rails and marks (§4.1–§4.3), in rows of two
lines or one (•••, two by default):

- A section's title and count are a band of plain material from edge to edge (not glass, which
  glints as rows pass under it): pinned at the list's top, rows show dimly under it. Touching it
  folds the section

- Two lines: the area's tag (below) and the title with its tags and that time, which says whose turn it is as well, with no
  word for it (`review`, `me` and `them` are three widths, and kept what follows from lining
  up): the label color and a medium weight when the move is mine, a review asked of me included; gray
  when it is theirs, fainter once theirs has been quiet for a week. Under it the number, author
  and marks of trust,
  the latest event (or the board's Comment; purple in place of a woken item's tag when it is
  what woke it, as on the Mac; what the author did goes without "author", right after the
  author's name: `pushed 9d`), then the size (+n −n, at any width: a sidebar or a
  phone is never wide enough for a Size column), Review and CI
- One line: the Mac's columns under sortable column titles. They give way as the list narrows so
  the title keeps the most room: Author's name under 960 pt (the picture stays), Age under 800,
  Size under 720,
  the number, Area, the Comment and the latest event under 640 (Area going to its tag before the
  title). Tags are shortened ("[RF]") under 960
  too, so everywhere but a table on an iPad on its side
- The board's Area, where there is no column for it (two lines, or a list under 640 pt), is a tag
  before the title, set as the title's tags are, on a gray ground in place of brackets and hardly
  taller than they are. It stands for
  the title's own tags that say no more, left out of the title there: `[Rust Frontend]` and those
  that name the area (`gRPC` and `Stream…` for `[Rust Frontend][gRPC] Stream…`); other tags stay.
  Nothing for Outside, whose title stays whole. VoiceOver and the item's card have the whole title,
  the detail's header too, and the filter matches it
- Narrower than 450 pt rows are always two lines, and ••• doesn't offer the choice
- ••• also sorts (the same keys as the Mac's columns). Pulling down syncs
- A row has room for one time, at its end: when the item was last updated (the Mac's Upd), or
  how long ago it was opened (Age) while the list is sorted by that. The other is in the
  detail's header. A one-line table 800 pt and wider has both, as the Mac's Age and Upd columns
- A swipe does one thing, all the way across or by its button. Right: read / unread. Left: the
  item's next place on the board, by the Status it has (not the section the row is in, since an
  item is in several): onto the Desk from Tray, Shelf or Attic, off the Desk to the Shelf (Good
  is Desk too), and in Triage, where that choice is made, Desk with Shelf beside it. Nothing for
  a PR Merger is merging. Tray, Attic and the pin are in the row's menu and the detail
- Holding a row opens the Mac's row menu, in this order: Select (below), where else the item is, as a row of
  buttons at its head (GitHub, the agent session, Copy Link); what I make of it (read, pin,
  Status, Priority, Area, add to Desk); the item itself (linked PR, author, ready / draft); the Grok Bot
  requests, again as a row of buttons under their emoji. What doesn't apply to the item isn't in
  the menu at all (the Mac's shows it dimmed). The Mac's row menu has the same groups in the same
  order, as one flat list with each command's key beside it, and the author's affiliation
- **Choosing several** (the Mac's multiple selection, §4.5): the system's list in edit mode, with
  its circles and its gestures. It starts with two fingers over the rows (which chooses them), with
  Select at the head of a row's menu (with that row) or in •••, with a click with ⌘ or ⇧ (from the
  open row on), or ⇧⌘A (all of them; ⌘A is the system's). A touch on a row then chooses it or not,
  one finger down the circles a run, and the bar over the list says how many, with Select All and
  ✓, which ends it. So do `esc`, another list, and putting the list away
  - Choosing an item doesn't open it: nothing is viewed or read, and the detail stays. What is
    chosen are items, not rows: one in two sections is chosen in both and counts once. What the
    list no longer shows (filtered out, folded) is no longer chosen. The filter stays, and can be
    changed meanwhile
  - At the list's foot: read / unread, the pin, Status, Priority and Area (as menus: checked where all
    have it, a dash where only some), and ••• with Copy Links, Add to Desk, the Grok Bot requests
    (one message for all) and Undo. The Mac's rules for several items hold; what opens something
    (GitHub, a session, a profile) is for one item and isn't there. The single keys act on the
    chosen items too, those that open something on the open one
  - It goes on after an action, with the rows staying put (§4.1) until it ends, and how a write goes
    is said over its foot. Swipes and a row's menu aren't there meanwhile
- `⌘Z` / `⇧⌘Z`, and the system's undo gestures, undo and redo list actions as on the Mac
- The filter (§4.4) is the system's search field, behind a button: in the bar over the list on
  an iPad, at the list's foot on a phone. Return on a link or a `#123` opens that item, as on
  the Mac (§6), and otherwise puts the keyboard away. `/` brings the list back if it is away (back
  from the detail where it is a page) and puts the field in front. While choosing with a search in
  the iPad's bar, what that bar has (how many, Select All, ✓) is in a capsule over the list's foot
- At the list's foot, one button stands for the Mac's status bar. It says how things
  stand at a glance: the system's spinner while a sync or a write is on its way (nothing turns
  in the corner of the eye), a green check for a few seconds once a write is through, else two
  arrows (orange when the quota runs low), a red mark for a failed sync, an hourglass when rate
  limited. Its menu says it in words (the write, the last sync or the error,
  the item count, the quota and when it resets) and has Sync Now

**Detail.** As §6, with Status and Priority as segmented controls (one touch; Triage and – clear)
where the pane is wide enough for both on one row, and as two menus on that row where it isn't (a
phone), each a glass capsule saying what is set; Area, with too many for segments, as such a capsule everywhere,
with its short name;
the checks in a popover from the CI status, and a round glass button for the pin. In the pane's
bar, one capsule holds where else the item is: its linked PR (⇄, the other end of a parity pair,
§3.2, where it has one), its agent session (`terminal`, where the board has
one; the newest, with a menu of them all when there are several, §3.3) and GitHub (↗, the symbol
GitHub has in the menus too). Not on a phone, whose bar is short of room: there the last two are
buttons at the menu's head, and the linked PR is further down it. The rest (•••) is beside it: the row menu with Refresh near its
head and Rename among the item's own, then the conversation's Show Automated / Expand All / Collapse All.
Either page pulled down refreshes the item too, with the system's control.
Back and forward (§6) are one capsule at the leading end of the bar at the pane's foot, across from
the composer's button: not there until there is somewhere to go, then both, the one with nowhere to
go dimmed. In
Changes the commits aren't listed over the diff: the bar begins with what it shows (`All changes · 12
commits`; the accent's color with less than all of it, e.g. one commit's headline, `3 of 12 commits`), a
button for the presets and the commits, in one list in the system's popover, or a sheet from half a
phone's height. A tap picks one commit (again for the preset) and a row's menu extends the selection
to it; either puts the list away. A commit's row is the Mac's without the sha, which leaves its headline
the room. The bar of a phone leaves out how many files there are beside how
many are viewed, which says it as well.
A diff's options (Wrap Lines, Expand All, Collapse All) are behind ••• at the end of its bar, which
has to fit a phone. The outline and the file tree (§6) are behind a button at the leading end of
the bar at the pane's foot, the one of the tab showing: beside the page where the pane has the room
(an iPad on its side with the list put away), going up with the header, else in a popover
as tall as its rows need, up to the window's height, or a sheet on a phone (all of the height for more
than 9 rows, else half; dragged between the two), which a pick puts away. Show Whole File is in a file's ⋯.

A pull request's Conversation and Changes are pages side by side: a swipe turns them, as do the
tabs, and each keeps its own place. Changes loads when first shown or swiped towards.

A write (§4's status bar lists them) says how it goes in a capsule of glass over the pane's foot,
above the bar there, in the Mac status bar's words (its seconds too): a spinner, then a green
check for three seconds; a failure takes it away and is an alert. Touches go through it. Not while
the list floats over the pane, whose own button says it. Wherever it was made, a write that goes
through and one that fails are also felt, on an iPhone (an iPad has nothing to feel them by).

The page gets the whole pane:

- The header going with the page, what is scrolled past isn't seen: an item followed to by a link
  (in a page, shared to the app, its linked PR) starts at its header, as a web page would, unless
  the link names a place in it, and so does one never opened on this device. One picked from the list
  that was open before goes to its first new entry or where it was left (§6), and back and forward
  do too
- The header, the tabs and a tab's own bars (the commits and their options, the files' counts) lie
  over the page's top and scroll away with it under the pane's bar, as if they were its
  beginning. Once the title is under the bar, the item fades into the bar's title place in two
  lines of our own, from the bar's leading end: its state icon and title, and under them the
  number, the author (picture, name, marks of trust), Draft and the size, as a two-line row of
  the list has them. No CI status there. Touching it scrolls back to the top. The header's stack, labels, dates and
  the board's Comment also fold away under a chevron
- Pulled past its top the page gives as any scroll view does, and the header goes down with it
- The composer is a button of the system's bar at the pane's foot (in every tab; it goes to the
  conversation), which grows the word Draft when one waits. It opens as a new message in Mail does: a
  sheet on a phone, a popover at the button on an iPad, beside which the conversation can still be
  read and scrolled. In its bar are ✕, Review and the item's number, and Send; under it Comment,
  Approve and Request Changes as segments, which say what Send will do; then the text, and over the
  keyboard the preview, the drafted comment and ••• (Close). Issues, closed items and the viewer's
  own PRs have no segments, and the title is Comment
  - It is a comment each time it opens: a verdict is always one just picked. Send (`⌘↩` on a keyboard)
    waits for text unless it is Approve
  - While something is sent a spinner is in Send's place. It closes once that is through; a failure is
    said over the text, which stays, or in an alert if the sheet was put away meanwhile. ✕, or
    pulling it down, keeps the text as the draft
  - Without the keyboard a phone's sheet can be pulled down to half the window; the conversation then
    scrolls behind it, up to its last comment
  - While it is open, a keyboard's single keys are no commands, in the preview neither
- In the pages a tap does what a click does on the Mac: folds a card, opens a file's diff, marks
  it viewed, reacts
- The page runs to the window's foot, under the home indicator, with room left under its end

**Ground.** The detail's pages are on a grouped list's ground (light gray; black in dark mode),
and their cards and diffs are that list's cells in color (white; dark gray), so a card stands
out as it does on the Mac's window, with rounder corners than the Mac's. The ground begins where the header (and a tab's own bars)
ends and moves with it; the header and the pane's bar stay on white, as the list's are. Links are
the system's blue.

**Text.** Secondary and tertiary text (authors, events, ages, a card's "commented 6d ago") are
the Mac's grays (50% and 26% black, 55% and 25% white in dark mode), a little darker than iOS's
own label colors, in the list and in the pages. The pages' text is the size of the list's titles (their 13 px base a size
up) and follows the viewer's text size (Dynamic Type) as the rest of the app does, while it is
running too.

**Menus in the pages.** The smiley on a card offers the reactions in a row hanging under it,
mine marked (picking one of those takes it back). Holding a person offers their profile, their name to copy and,
unless the Mac's badges are read (below), the orgs to tie them to by hand (§5); holding a file's header offers Viewed, Show Whole File, its path and its page on
GitHub.

**Keys.** With a keyboard attached the Mac's keys work (§4.5), and the iPad's menu bar lists them:
`j` / `k` and `esc`, `w` / `b` / `s` / `m`, `1` / `2` / `3` / `0`, `p`, `n`, `o`, `l`,
`t`, `r` (🚀, asking first, with room for a note; 👀 / 🔥 / 🫴 are in the menu without a key), `/`, ⌘R, ⌘1–3, ⌥⌘1–3,
⌘[ / ⌘], ⇧⌘C; and the iPad's own: ⌘B for the list, `c` for the composer and `u` for the author's profile. They act on the selected item and give way to typing in a text field.

**Badges.** The iPad doesn't work out affiliations (§5) or merged counts itself: that takes many
requests a day, which are the Mac's to spend, and two devices with entries set by hand on each
would show two answers. The Mac publishes what its badges come from instead, and the iPad reads it:

- One file, `pr-desk/affiliations.json` in a private repository of mine named in Settings on both
  (GitHub stays all the devices share): the lists, the profiles, the manual entries and the
  regular contributor's threshold, with nothing that changes when no badge could
- The Mac writes it after a refresh that changed it, at most every three hours, and at once after
  a manual entry or Publish Now. It refuses a repository that isn't private: the file names
  members of private organizations. Settings says when it last published (or, on the iPad,
  read), kept across launches, and "changes waiting" while a change waits its turn
- The iPad looks at each sync (at most every ten minutes) and puts a new file in place of all it
  had, so both show the same badges by the same rules. While it reads the Mac's it sets none by
  hand; without a repository it shows only those it sets by hand, as before

**Request Review list.** The people of Request Review (§4) are one list for every device, in
`pr-desk/reviewers.json` beside the badges' file. Unlike that one, any device changes it: an add
or a removal is made to the file as GitHub has it (written over the version read, made again on
a newer one), so two devices' changes both stay, and each device reads it back at its syncs (at
most every ten minutes). The first time with a repository, a device's own people join the file's.
Without a repository the list stays on the device. The Mac's rule (§3.1) goes by this list.

Not there yet: more than one window, find in a page,
notifications and syncing in the background, and anything of Yab's.

## 10. Milestones

1. Project skeleton, auth, GraphQL client, first and incremental sync, the list showing items
2. Groups, local state, shortcuts, filtering, colors, persisted sorting and columns
3. Org badges (automatic sources + manual settings)
4. Detail: header, Conversation (native timeline + WebView bodies), checks
5. Writes: comments, reviews, closing; Inbox
6. Polish: Files diff, unread counts in the menu bar and Dock, performance
7. The iPad and iPhone (§9): what both apps use moved into `Shared/`, the desk as a split view
   with the list as its sidebar, a page or a table the window wide, the detail's pages under a
   header that scrolls away with them, writes, the Mac's badges read from a shared file
