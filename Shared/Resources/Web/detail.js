"use strict";

// Drives the detail pane's conversation and files pages. The app sends whole documents as JSON;
// they are patched in place by block id, so scrolling, expansion and loaded images survive updates.
const PRDesk = (() => {
  const root = document.getElementById("root");
  const post = (message) => window.webkit.messageHandlers.prdesk.postMessage(message);

  // MARK: Shared

  /** Same as Swift's `Date.compactAge`. */
  function compactAge(at) {
    const seconds = Math.max(0, (Date.now() - at) / 1000);
    const minutes = Math.floor(seconds / 60), hours = Math.floor(minutes / 60), days = Math.floor(hours / 24);
    if (seconds < 60) return "now";
    if (seconds < 3600) return `${minutes}m`;
    if (seconds < 86400) return `${hours}h`;
    if (seconds < 60 * 86400) return `${days}d`;
    if (seconds < 365 * 86400) return `${Math.floor(days / 30)}mo`;
    return `${Math.floor(days / 365)}y`;
  }

  function refreshAges(scope) {
    for (const element of scope.querySelectorAll("[data-at]")) {
      const text = compactAge(Number(element.dataset.at)) + " ago";
      if (element.textContent !== text) element.textContent = text;
    }
  }
  setInterval(() => { refreshAges(document); foldAges(); }, 60_000);

  /** In a run of one person's events an age is said once, until it is another; the lines without
      one have their time in the tooltip. */
  function foldAges() {
    let above = null;
    for (const element of root.children) {
      const row = element.matches(".commits") ? element.firstElementChild : element;
      const age = row?.matches(".row") ? row.querySelector(":scope > .age") : null;
      const isSame = age != null && row.matches(".follows") && age.textContent === above;
      if (age) {
        age.classList.toggle("same", isSame);
        if (isSame) row.title = age.title; else row.removeAttribute("title");
      }
      above = age?.textContent ?? null;
    }
  }

  /** Parses HTML without loading anything yet, so images can be made lazy first. */
  function fragment(html) {
    const template = document.createElement("template");
    template.innerHTML = html;
    for (const image of template.content.querySelectorAll("img")) image.loading = "lazy";
    // A table gets a box of its own to scroll sideways in (see `.tscroll`).
    for (const table of template.content.querySelectorAll("table")) {
      const box = document.createElement("div");
      box.className = "tscroll";
      table.replaceWith(box);
      box.append(table);
    }
    enrich(template.content);
    return template.content;
  }

  // MARK: Diagrams

  // GitHub leaves some code blocks (mermaid, GeoJSON, STL…) for a viewer frame of github.com to
  // draw, with a spinner meanwhile; here they keep their source, and mermaid is drawn locally.
  // mermaid.js is a few megabytes, so the app sends it only for a page with a diagram on it.
  let mermaidLoaded = null;
  let resolveMermaid = null;
  let diagramCount = 0;
  let drawing = Promise.resolve();
  const darkScheme = matchMedia("(prefers-color-scheme: dark)");
  const mermaidTheme = () => (darkScheme.matches ? "dark" : "default");
  // What each source came out as, by theme: `{ svg, id }`, or null for one that doesn't parse. A
  // block drawn again (a new render of the item, coming back to it) then shows its diagram at once,
  // without the source showing first and the page's height changing under the reader.
  const drawnDiagrams = new Map();

  function enrich(content) {
    for (const section of content.querySelectorAll("section.js-render-needs-enrichment")) {
      for (const loader of section.querySelectorAll(".js-render-enrichment-loader")) loader.remove();
      if (section.dataset.type !== "mermaid") continue;
      const target = section.querySelector(".js-render-enrichment-target");
      const source = target?.dataset.plain ?? section.querySelector("pre")?.textContent;
      if (!source) continue;
      const diagram = document.createElement("div");
      diagram.className = "diagram";
      diagram.dataset.source = source;
      section.append(diagram);
      const key = mermaidTheme() + "\n" + source;
      if (drawnDiagrams.has(key)) showDiagram(diagram, drawnDiagrams.get(key)); else draw(diagram);
    }
  }

  function loadMermaid() {
    if (!mermaidLoaded) {
      mermaidLoaded = new Promise((resolve) => { resolveMermaid = resolve; });
      post({ type: "loadMermaid" });
    }
    return mermaidLoaded;
  }

  /** Draws a diagram (after the ones before it: mermaid lays out one at a time). */
  function draw(diagram) {
    drawing = drawing.then(async () => {
      await loadMermaid();
      if (!diagram.isConnected) return;
      const theme = mermaidTheme();
      const key = theme + "\n" + diagram.dataset.source;
      if (!drawnDiagrams.has(key)) {
        const id = `diagram-${++diagramCount}`;
        try {
          // Labels in the body's own type, not mermaid's 16px.
          const fontFamily = "-apple-system, system-ui, sans-serif";
          mermaid.initialize({ startOnLoad: false, theme, fontFamily, themeVariables: { fontFamily, fontSize: "13px" } });
          const { svg } = await mermaid.render(id, diagram.dataset.source, measuringBox());
          remember(drawnDiagrams, key, { svg, id });
        } catch (error) {
          // The source stays, as on GitHub when a diagram doesn't parse.
          remember(drawnDiagrams, key, null);
          document.getElementById("d" + id)?.remove();
        }
      }
      if (diagram.isConnected) showDiagram(diagram, drawnDiagrams.get(key));
    });
  }

  /** Where mermaid lays a diagram out to measure its labels: at no zoom. Under the page's (the
      iPad's and iPhone's text size, `setTextScale`) it measured them zoomed, as wider than they
      are drawn, and cut every label to one size of box. */
  function measuringBox() {
    let box = document.getElementById("diagram-measuring");
    if (!box) {
      box = document.createElement("div");
      box.id = "diagram-measuring";
      box.style.cssText = "position: absolute; top: 0; left: 0; width: 100%; height: 0; overflow: hidden; visibility: hidden; pointer-events: none;";
      document.body.append(box);
    }
    box.style.zoom = 1 / (parseFloat(getComputedStyle(document.documentElement).zoom) || 1);
    return box;
  }

  function showDiagram(diagram, drawn) {
    if (!drawn) {
      diagram.parentElement?.classList.remove("drawn");
      diagram.replaceChildren();
      return;
    }
    // Ids of its own (its styles and arrowheads go by them), should the source show twice.
    diagram.innerHTML = drawn.svg.replaceAll(drawn.id, `diagram-${++diagramCount}`);
    diagram.parentElement?.classList.add("drawn");
  }

  darkScheme.addEventListener("change", () => {
    for (const diagram of document.querySelectorAll(".diagram")) draw(diagram);
  });

  const escapeHTML = (text) => text.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

  /** Whether the user is selecting text inside `element` (a click then shouldn't toggle it). */
  function isSelectingIn(element) {
    const selection = getSelection();
    return selection.type === "Range" && element.contains(selection.anchorNode);
  }

  let userScrolled = false;
  for (const type of ["wheel", "keydown", "mousedown", "touchstart"]) {
    addEventListener(type, () => { userScrolled = true; }, { passive: true, capture: true });
  }

  // How much of the page's top lies under bars drawn over it (on iOS, where the page scrolls
  // beneath the navigation bar): what is scrolled to lands below them. See `setInsets`.
  let topInset = 0;
  // The insets last asked for, in points, to lay out again when the page's zoom changes.
  let insets = null;

  function applyInsets() {
    if (!insets) return;
    const zoom = parseFloat(getComputedStyle(document.documentElement).zoom) || 1;
    document.body.style.paddingTop = `${insets.total / zoom}px`;
    document.body.style.paddingBottom = `${insets.bottom / zoom}px`;
    // Where what sticks to the page's top (a file's header) stops: below the bars, not under them.
    document.documentElement.style.setProperty("--bars", `${topInset / zoom}px`);
  }

  /** Where what is read begins for `element`: below the bars, and for something in a card below
      the card's head too, which is held at the page's top over it. */
  function readingTop(element) {
    const head = element.closest(".card")?.querySelector(".head");
    return topInset + (head && !element.contains(head) ? head.getBoundingClientRect().height : 0);
  }

  function scrollToElement(element, gap = element.closest(".card, .file") === element ? 10 : 4) {
    const top = element.getBoundingClientRect().top + scrollY - gap - readingTop(element);
    scrollTo(0, Math.max(0, top));
  }

  const nearBottom = () => innerHeight + scrollY >= document.documentElement.scrollHeight - 24;

  /** Places `elements` as `container`'s children in order, moving only what is out of place. */
  function arrange(container, elements) {
    let cursor = container.firstChild;
    for (const element of elements) {
      if (element === cursor) {
        cursor = cursor.nextSibling;
      } else {
        container.insertBefore(element, cursor);
      }
    }
    while (cursor) {
      const next = cursor.nextSibling;
      cursor.remove();
      cursor = next;
    }
  }

  // Right-clicking a person or a file's header offers the app's menu instead of WebKit's.
  /** What a file's menu says: its marks are null where there is nothing to mark. */
  function menuState(element) {
    const { path, url, viewed } = element.dataset;
    return {
      path, url: url || "", viewed: viewed ? viewed === "VIEWED" : null,
      whole: isExpandable(element) ? isWholeShown(element) : null,
      testsFolded: testRunsOf(element).length ? !testRunsOf(element).some(isTestsOpen) : null,
    };
  }

  function requestMenu(target, x, y) {
    const login = target.closest("[data-login]");
    if (login) {
      post({ type: "loginMenu", login: login.dataset.login, x, y });
      return true;
    }
    const head = target.closest(".fhead");
    if (head && !target.closest("a")) {
      const file = head.parentElement;
      post({ type: "fileMenu", ...menuState(file), x, y });
      return true;
    }
    return false;
  }

  addEventListener("contextmenu", (event) => {
    if (requestMenu(event.target, event.clientX, event.clientY)) event.preventDefault();
    else if (document.documentElement.dataset.page === "files") post({ type: "diffSelection", block: selectedDiffBlock(), ...placeAt(event.target) });
  });

  // Under a finger, holding stands in for the right click. The click that follows the hold's end
  // is not one: it would open the person's profile or fold the file.
  let hold = null;
  let heldJustNow = false;
  addEventListener("touchstart", (event) => {
    clearTimeout(hold);
    heldJustNow = false;
    if (event.touches.length !== 1 || !event.target.closest("[data-login], .fhead")) return;
    const { target } = event;
    const { clientX: x, clientY: y } = event.touches[0];
    hold = setTimeout(() => { heldJustNow = requestMenu(target, x, y); }, 450);
  }, { passive: true });
  for (const type of ["touchmove", "touchcancel", "touchend"]) {
    addEventListener(type, () => clearTimeout(hold), { passive: true });
  }
  addEventListener("click", (event) => {
    if (!heldJustNow) return;
    heldJustNow = false;
    event.preventDefault();
    event.stopPropagation();
  }, true);

  // MARK: Timeline

  const timeline = {
    key: null,
    /** The shown item's own link. */
    url: null,
    blocks: new Map(),
    /** Expansion the user chose per card, over the default. */
    expanded: new Map(),
    /** Expand all / Collapse all, over the defaults (not over later per-card choices). */
    all: null,
    /** Set when the page opened without new entries, so new ones arriving later can be shown. */
    awaitingNew: false,
    /** What was new and has been read since the item was opened: how new it was then, by its id. */
    read: new Map(),
    /** Scroll and expansion of items shown before, restored on coming back to them. */
    saved: new Map(),
  };

  /** Remembers `state` under `key`, keeping the most recent few dozen. */
  function remember(saved, key, state) {
    saved.delete(key);
    saved.set(key, state);
    if (saved.size > 50) saved.delete(saved.keys().next().value);
  }

  function isExpanded(element) {
    if (element._block.fixed) return true;
    return timeline.expanded.get(element.dataset.id) ?? timeline.all ?? element._block.expanded;
  }

  function applyExpansion(element) {
    const open = isExpanded(element);
    element.classList.toggle("collapsed", !open);
    if (open && element._bodyStale) {
      element._bodyStale = false;
      element.children[2].replaceChildren(fragment(element._block.body));
      showNew(element);
    }
  }

  function makeCard(block) {
    const element = document.createElement("article");
    element.dataset.id = block.id;
    element.innerHTML = '<header class="head"></header><div class="preview"></div><div class="body"></div><footer class="foot"></footer>';
    return element;
  }

  function updateCard(element, block) {
    const old = element._block || {};
    element._block = block;
    element.className = "card" + (block.cls ? " " + block.cls : "") + (block.fixed ? " fixed" : "") + (element.matches(".linked") ? " linked" : "");
    if (old.head !== block.head) {
      element.children[0].innerHTML = block.head;
      refreshAges(element.children[0]);
    }
    if (old.preview !== block.preview) element.children[1].textContent = block.preview || "";
    if (old.foot !== block.foot) element.children[3].innerHTML = block.foot || "";
    // A body is only built once it is shown; collapsed cards stay cheap.
    if (old.body !== block.body) element._bodyStale = true;
    applyExpansion(element);
  }

  function updateRow(element, block) {
    if (element._block && element._block.html === block.html && element._block.cls === block.cls) return;
    element._block = block;
    element.className = block.cls + (element.matches(".linked") ? " linked" : "");
    element.innerHTML = block.html;
    enrich(element);
    refreshAges(element);
  }

  function renderTimeline(data) {
    timeline.url = data.url;
    const reset = data.key !== timeline.key;
    const prior = reset ? timeline.saved.get(data.key) : null;
    if (reset) {
      if (timeline.key !== null) {
        remember(timeline.saved, timeline.key, { scroll: scrollY, expanded: new Map(timeline.expanded), all: timeline.all });
      }
      timeline.key = data.key;
      timeline.blocks.clear();
      timeline.expanded = prior ? new Map(prior.expanded) : new Map();
      timeline.all = prior ? prior.all : null;
      timeline.read.clear();
      looks.clear();
      pickedEntry = null;
      root.replaceChildren();
      userScrolled = false;
    }
    const stickToBottom = !reset && nearBottom() && scrollY > 0;
    const elements = data.blocks.map((block) => {
      let element = timeline.blocks.get(block.id);
      if (element && (element.dataset.type !== block.type)) element = null;
      if (!element) {
        element = block.type === "card" ? makeCard(block) : document.createElement("div");
        element.dataset.id = block.id;
        element.dataset.type = block.type;
        timeline.blocks.set(block.id, element);
      }
      if (block.type === "card") updateCard(element, block); else updateRow(element, block);
      return element;
    });
    const ids = new Set(data.blocks.map((block) => block.id));
    for (const id of [...timeline.blocks.keys()]) if (!ids.has(id)) timeline.blocks.delete(id);
    arrange(root, elements);
    foldAges();
    if (reset) goneToEntry = null;
    outline = data.outline || [];
    showAllNew();

    const firstNew = data.firstNew && timeline.blocks.get(data.firstNew);
    if (reset) {
      timeline.awaitingNew = !firstNew && !prior;
      // New entries first; otherwise back where the item was left, but for a link to it.
      if (firstNew) goToBlock(firstNew); else scrollTo(0, prior && !data.fromTop ? prior.scroll : 0);
    } else if (firstNew && timeline.awaitingNew && !userScrolled) {
      timeline.awaitingNew = false;
      goToBlock(firstNew);
    } else if (stickToBottom) {
      scrollTo(0, document.documentElement.scrollHeight);
    }
    reportCurrentEntry(reset);
  }

  function toggleCard(element) {
    timeline.expanded.set(element.dataset.id, !isExpanded(element));
    applyExpansion(element);
    // Collapsing a card read from its middle would leave the view far below it.
    if (element.classList.contains("collapsed") && element.getBoundingClientRect().top < topInset) scrollToElement(element);
    reportCurrentEntry();
  }

  function setAllCards(open) {
    timeline.expanded.clear();
    timeline.all = open;
    for (const element of timeline.blocks.values()) if (element.dataset.type === "card") applyExpansion(element);
    reportCurrentEntry();
  }

  // MARK: The conversation's outline

  /** What the tree beside the page lists, in the page's order (`ConversationOutline.Anchor`). */
  let outline = [];
  /** The entry gone to, the current one until the viewer scrolls: as `gotoFile`. */
  let goneToEntry = null;
  let goneToEntryY = 0;
  let reportedEntry;

  /** Where an entry is; null while the card it is in is collapsed, or a section around it. */
  function elementOf(entry) {
    const block = timeline.blocks.get(entry.block);
    if (!block || (entry.comment == null && entry.heading == null)) return block ?? null;
    if (block.classList.contains("collapsed")) return null;
    const element = entry.comment != null
      ? block.querySelector(`.rc[data-id="${CSS.escape(entry.comment)}"]`)
      : block.querySelectorAll(".body > .md :is(h1, h2, h3, h4, h5, h6)")[entry.heading];
    return element?.getClientRects().length ? element : null;
  }

  function currentEntry() {
    if (goneToEntry && Math.abs(scrollY - goneToEntryY) < 2) {
      const entry = outline.find((entry) => entry.id === goneToEntry);
      if (entry) return entry;
    }
    goneToEntry = null;
    // The last whose top is where reading begins or above it (as `scrollToElement` leaves it);
    // from the end, where the newest are. Nearer for what is in a card: a card gone to has its
    // first heading or thread right below its head, and is itself the one.
    for (let index = outline.length - 1; index > 0; index--) {
      const element = elementOf(outline[index]);
      if (!element) continue;
      const slack = element === timeline.blocks.get(outline[index].block) ? 12 : 7;
      if (element.getBoundingClientRect().top <= readingTop(element) + slack) return outline[index];
    }
    // At the top the section and what it begins with are at one place: the latter.
    return outline.find((entry) => !entry.isSection) ?? null;
  }

  // MARK: What is new

  /** Whether something new (an outline's entry, a block) hasn't been read since. */
  const isUnread = ({ id, newAt }) => newAt != null && !(timeline.read.get(id) >= newAt);

  /** Marks a block new, or no longer: a card for as long as an entry of it in the outline is, so
      its frame goes with the last blue dot beside it. */
  function showNew(element) {
    const block = element._block;
    if (block.newAt == null) return;
    const entries = outline.filter((entry) => entry.block === block.id && entry.newAt != null);
    element.classList.toggle(block.type === "card" ? "new" : "new-bar", (entries.length ? entries : [block]).some(isUnread));
    for (const reply of element.querySelectorAll(".rc-reply.new")) {
      if (timeline.read.has(reply.dataset.id)) reply.classList.remove("new");
    }
  }

  function showAllNew() {
    for (const element of timeline.blocks.values()) showNew(element);
    hasUnread = root.querySelector(".card.new, .new-bar, .rc-reply.new") != null;
  }

  /** The conversation is what is in front of the viewer: only then is anything read. */
  let isInSight = false;
  function setInSight(inSight) {
    isInSight = inSight;
    watchNew();
  }

  /** Something new on the page is unread. */
  let hasUnread = false;
  let newTimer = null;
  /** How many looks in a row have found something new on screen, by its id. */
  let looks = new Map();
  /** The entry last picked in the outline, which is read wherever its new part is. */
  let pickedEntry = null;

  /** What is new counts as read once it has been on screen for a second, the page scrolling or
      not: looked for four times a second while there is any. */
  function watchNew() {
    if (newTimer != null || !hasUnread) return;
    newTimer = setTimeout(() => {
      newTimer = null;
      const found = isInSight && !document.hidden ? unreadOnScreen() : [];
      const before = looks;
      looks = new Map(found.map(({ id }) => [id, (before.get(id) ?? 0) + 1]));
      const read = found.filter(({ id }) => looks.get(id) > 4);
      if (read.length) markRead(read);
      if (found.length) watchNew();
    }, 250);
  }

  function unreadOnScreen() {
    const found = outline.filter((entry) => isUnread(entry) && (entry.id === pickedEntry || isOnScreen(newPartOf(entry))));
    // Lines of events, which the outline doesn't have.
    const listed = new Set(outline.filter((entry) => entry.newAt != null).map((entry) => entry.block));
    for (const element of timeline.blocks.values()) {
      if (!listed.has(element._block.id) && isUnread(element._block) && isOnScreen(element)) found.push(element._block);
    }
    for (const reply of root.querySelectorAll(".rc-reply.new")) if (isOnScreen(reply)) found.push({ id: reply.dataset.id, newAt: 0 });
    return found;
  }

  function markRead(marks) {
    const seen = {};
    for (const mark of marks) {
      // The replies before a thread's last are read with it.
      const replies = outline.includes(mark) ? newRepliesIn(mark) : [];
      timeline.read.set(mark.id, mark.newAt);
      for (const reply of replies) timeline.read.set(reply.dataset.id, 0);
      if (outline.includes(mark)) seen[mark.id] = mark.newAt;
      if (mark.id === pickedEntry) pickedEntry = null;
    }
    showAllNew();
    if (Object.keys(seen).length) post({ type: "entriesSeen", key: timeline.key, seen });
  }

  /** The new replies of an entry that is a thread, or a card that is only one. */
  function newRepliesIn(entry) {
    const isThread = entry.comment != null || !outline.some((other) => other.block === entry.block && other.comment != null);
    return isThread ? [...(elementOf(entry)?.querySelectorAll(".rc-reply.new") ?? [])] : [];
  }

  /** What is new of an entry: a thread is as new as its last reply, which can be far below its start. */
  function newPartOf(entry) {
    return newRepliesIn(entry).filter((reply) => reply.getClientRects().length).pop() ?? elementOf(entry);
  }

  /** Whether some lines of an element are on screen, or all of less. */
  function isOnScreen(element) {
    if (!element?.getClientRects().length) return false;
    const rect = element.getBoundingClientRect();
    const bottom = innerHeight - (insets?.bottom ?? 0);
    return Math.min(rect.bottom, bottom) - Math.max(rect.top, readingTop(element)) >= Math.min(rect.height, 40) - 1;
  }

  document.addEventListener("visibilitychange", watchNew);

  function reportCurrentEntry(always) {
    watchNew();
    const id = currentEntry()?.id ?? null;
    if (id === reportedEntry && !always) return;
    reportedEntry = id;
    post({ type: "currentEntry", key: timeline.key, id });
  }

  function goToEntry(entry) {
    const element = elementOf(entry) ?? timeline.blocks.get(entry.block);
    if (!element) return;
    scrollToElement(element);
    goneToEntry = entry.id;
    goneToEntryY = scrollY;
    reportCurrentEntry();
  }

  /** Goes to a block, and to its entry if the outline has it. */
  function goToBlock(element) {
    const entry = outline.find((entry) => entry.block === element.dataset.id && !entry.isSection);
    if (entry) goToEntry(entry); else scrollToElement(element);
  }

  /** An entry asked for by name: gone to, its card open. */
  function openEntry(id) {
    const entry = outline.find((entry) => entry.id === id);
    const block = entry && timeline.blocks.get(entry.block);
    if (!block) return;
    if (block.dataset.type === "card" && !isExpanded(block)) {
      timeline.expanded.set(block.dataset.id, true);
      applyExpansion(block);
    }
    pickedEntry = entry.id;
    goToEntry(entry);
  }

  function clearFlash() {
    document.querySelectorAll(".linked").forEach((element) => element.classList.remove("linked"));
  }

  /** Points out what a link led to, for a moment. */
  function flash(element) {
    clearFlash();
    // Laid out without it, or it doesn't start over.
    void element.offsetWidth;
    element.classList.add("linked");
    element.addEventListener("animationend", (event) => {
      if (event.target === element) element.classList.remove("linked");
    }, { once: true });
  }

  /** Goes to the place a link names, a block or a comment in it; false if it isn't here. */
  function revealEntry({ block, part }) {
    const element = timeline.blocks.get(block);
    if (!element) return false;
    if (element.dataset.type === "card" && !isExpanded(element)) {
      timeline.expanded.set(block, true);
      applyExpansion(element);
    }
    const target = (part && element.querySelector(`[data-id="${CSS.escape(part)}"]`)) || element;
    // A line of its own is read with what is around it.
    if (element.dataset.type === "row") scrollToElement(target, innerHeight / 5); else scrollToElement(target);
    const entry = outline.find((entry) => part && entry.comment === part)
      ?? outline.find((entry) => entry.block === block && !entry.isSection) ?? outline.find((entry) => entry.block === block);
    goneToEntry = entry?.id ?? null;
    goneToEntryY = scrollY;
    // What is new and comes later doesn't take the page from it.
    timeline.awaitingNew = false;
    reportCurrentEntry();
    flash(target);
    return true;
  }

  /** Goes to what a link names, on either page; false if it isn't here (yet). */
  function reveal(place) {
    return document.documentElement.dataset.page === "files" ? revealFile(place) : revealEntry(place);
  }

  /** The next comment or thread in sight, past the description's headings, or (-1) the start of
      the entry being read, then the one before it. */
  function stepEntry(offset) {
    const current = currentEntry();
    const shown = outline.filter((entry) => entry === current || (!entry.isSection && entry.heading == null && elementOf(entry)));
    const index = shown.indexOf(current);
    if (index < 0) return;
    const element = elementOf(current);
    const isAtStart = current.id === goneToEntry || !element || element.getBoundingClientRect().top >= readingTop(element) - 1;
    const next = offset > 0 || isAtStart ? shown[index + offset] : current;
    if (next) goToEntry(next);
  }

  // MARK: Files

  const files = {
    key: null,
    url: null,
    elements: new Map(),
    expanded: new Map(),
    all: null,
    startFolded: true,
    saved: new Map(),
    /** The viewer's "Viewed" marks by path, for the item `key`; null until known. */
    viewed: { key: null, states: null },
  };

  const languages = {
    py: "python", pyi: "python", pyx: "python", pxd: "python",
    c: "c", h: "cpp", cc: "cpp", cpp: "cpp", cxx: "cpp", hpp: "cpp", hh: "cpp", cu: "cpp", cuh: "cpp", inl: "cpp",
    m: "objectivec", mm: "objectivec", metal: "cpp",
    sh: "bash", bash: "bash", zsh: "bash",
    yml: "yaml", yaml: "yaml", json: "json", jsonl: "json", md: "markdown", rst: "plaintext",
    toml: "ini", ini: "ini", cfg: "ini", rs: "rust", go: "go", java: "java", kt: "kotlin", swift: "swift",
    js: "javascript", mjs: "javascript", cjs: "javascript", ts: "typescript", tsx: "typescript", jsx: "javascript",
    html: "xml", xml: "xml", svg: "xml", css: "css", scss: "scss", sql: "sql", lua: "lua", rb: "ruby", r: "r",
    cmake: "cmake", mk: "makefile", graphql: "graphql", proto: "c",
  };

  function languageFor(path) {
    const name = path.split("/").pop();
    if (name === "CMakeLists.txt") return "cmake";
    if (name === "Makefile") return "makefile";
    if (/^Dockerfile|\.Dockerfile$|^Containerfile/.test(name)) return "dockerfile";
    const extension = name.includes(".") ? name.split(".").pop().toLowerCase() : "";
    const language = languages[extension];
    return language && window.hljs && hljs.getLanguage(language) ? language : null;
  }

  /**
   * Unified-diff patch → its hunks: their lines with old/new numbers, the numbers they start at
   * and those after their last line, and the heading GitHub gives them (the function they are
   * in). `tests` are the patch's lines that are test code, as `[start, end)` pairs of indexes
   * into it.
   */
  function parsePatch(patch, tests) {
    const hunks = [];
    let old = 0, now = 0, range = 0, hunk = null;
    patch.split("\n").forEach((raw, index) => {
      while (tests && range < tests.length && tests[range][1] <= index) range++;
      const test = !!tests && range < tests.length && tests[range][0] <= index;
      const match = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)/.exec(raw);
      if (match) {
        // A side with no lines is numbered by the line before it.
        old = Number(match[1]) + (match[2] === "0" ? 1 : 0);
        now = Number(match[3]) + (match[4] === "0" ? 1 : 0);
        hunk = { old, now, oldEnd: old, nowEnd: now, heading: match[5], lines: [],
          isWhole: (match[1] === "0" && match[2] === "0") || (match[3] === "0" && match[4] === "0") };
        hunks.push(hunk);
        return;
      }
      if (!hunk) return;
      if (raw.startsWith("+")) {
        hunk.lines.push({ kind: "a", text: raw.slice(1), now: now++, test });
      } else if (raw.startsWith("-")) {
        hunk.lines.push({ kind: "d", text: raw.slice(1), old: old++, test });
      } else if (raw.startsWith("\\")) {
        // "\ No newline at end of file"
      } else {
        hunk.lines.push({ kind: "x", text: raw.slice(1), old: old++, now: now++, test });
      }
      hunk.oldEnd = old;
      hunk.nowEnd = now;
    });
    return hunks;
  }

  /**
   * The tests inside a file (`TestCode`), to be folded: its hunks' lines as runs of them, across
   * the hunks and what is left out between, with the blank lines before one. Each line of a run has
   * it as `fold`. Only runs with a change in them, as only those take room.
   */
  function findTestRuns(hunks) {
    for (const { lines } of hunks) {
      for (let i = lines.length - 1; i >= 0; i--) {
        lines[i].isFolding = lines[i].test || (!lines[i].text.trim() && !!lines[i + 1]?.isFolding);
      }
      for (const [from, middle, to] of changeRuns(lines)) partTests(lines, from, middle, to);
    }
    const runs = [];
    let run = null;
    for (const hunk of hunks) {
      for (const line of hunk.lines) {
        if (!line.isFolding) { run = null; continue; }
        if (!run) runs.push(run = { lines: [], hunks: new Set(), additions: 0, deletions: 0, heading: "" });
        run.hunks.add(hunk);
        run.lines.push(line);
        if (line.test && line.kind === "a") run.additions++;
        if (line.test && line.kind === "d") run.deletions++;
      }
    }
    // A run that goes on to the end of the diff is in a test item still, as is the file after it.
    if (run) run.isLast = true;
    const changed = runs.filter((run) => run.additions + run.deletions);
    for (const run of changed) {
      for (const line of run.lines) line.fold = run;
      run.heading = testHeading(run);
    }
    return changed;
  }

  /**
   * Changed lines in a row, some of them tests: put so that the tests, old and new, are together,
   * which leaves the order of either file as it is. Where they can't be, none of them folds.
   */
  function partTests(lines, from, middle, to) {
    const sides = [lines.slice(from, middle), lines.slice(middle, to)];
    const all = sides.flat();
    if (from === middle || middle === to || all.every((line) => line.isFolding === all[0].isFolding)) return;
    const goes = (first) => sides.every((side) => {
      const turn = side.findIndex((line) => line.isFolding !== first);
      return turn < 0 || side.slice(turn).every((line) => line.isFolding !== first);
    });
    const first = [false, true].find(goes);
    if (first === undefined) {
      for (const line of all) line.isFolding = false;
      return;
    }
    const part = (isFolding) => sides.flatMap((side) => side.filter((line) => line.isFolding === isFolding));
    lines.splice(from, all.length, ...part(first), ...part(!first));
  }

  /** What a run of tests is in: the item it begins with, else the one its hunk is in. */
  function testHeading({ lines, hunks }) {
    const [first, second] = hunks;
    const begins = lines.find((line) => line.text.trim());
    if (!begins || /^[\s})\]]/.test(begins.text)) return first.heading;
    // Only its attribute may be in the first hunk, which is in what comes before.
    return lines.find((line) => /^[^\s#/})\]]/.test(line.text))?.text ?? second?.heading ?? "";
  }

  /** As the viewer left it; else folded, unless every file was opened (Expand All). */
  function isTestsOpen(run) {
    return run.isOpen ?? files.all === true;
  }

  /**
   * Highlights each hunk twice, as the old and as the new code, so constructs spanning lines
   * (strings, comments) color the way they read on each side; returns HTML per line, and the
   * lines (by index) that start within a string, and that end in one. It is what shows until the
   * whole file is colored (`askForColors`): a hunk that starts within a string comes out wrong.
   */
  function highlightLines(lines, language) {
    const result = lines.map((line) => escapeHTML(line.text));
    const inString = { start: new Set(), end: new Set() };
    if (!language) return { code: result, inString };
    const hunks = [];
    let current = null;
    lines.forEach((line, index) => {
      if (line.kind === "g") { current = null; return; }
      if (!current) { current = { old: [], now: [] }; hunks.push(current); }
      if (line.kind !== "a") current.old.push(index);
      if (line.kind !== "d") current.now.push(index);
    });
    const apply = (indexes) => {
      if (!indexes.length) return;
      let highlighted;
      try {
        highlighted = hljs.highlight(indexes.map((i) => lines[i].text).join("\n"), { language, ignoreIllegals: true }).value;
      } catch {
        return;
      }
      const split = codeColors.split(highlighted);
      split.lines.forEach((html, i) => { if (i < indexes.length) result[indexes[i]] = html; });
      for (const i of split.stringBreaks) {
        inString.end.add(indexes[i]);
        inString.start.add(indexes[i + 1]);
      }
    };
    for (const hunk of hunks) {
      // Context lines take the new side's coloring.
      apply(hunk.old.filter((i) => lines[i].kind === "d").length ? hunk.old : []);
      apply(hunk.now);
    }
    return { code: result, inString };
  }

  // MARK: Colors from the whole file

  /** Languages whose lines read the same without those around them: not worth a request each. */
  const linewiseLanguages = new Set(["json", "ini", "plaintext"]);

  /** Longer texts keep the colors of their hunks. */
  const colorLimit = 2_000_000;

  let highlighter = null;
  let resolveHighlighter = null;
  const colorJobs = new Map();
  let colorJobCount = 0;

  /** The worker coloring files (`highlighter.js`), or null without one; its parts come from the app. */
  function loadHighlighter() {
    if (!highlighter) {
      highlighter = new Promise((resolve) => { resolveHighlighter = resolve; });
      post({ type: "loadHighlighter" });
    }
    return highlighter;
  }

  function startHighlighter(source, modules) {
    try {
      const url = URL.createObjectURL(new Blob([source, "\ncodeColors.serve();"], { type: "text/javascript" }));
      const worker = new Worker(url);
      worker.onmessage = ({ data }) => {
        colorJobs.get(data.id)?.(data.sides);
        colorJobs.delete(data.id);
      };
      worker.onerror = () => {
        highlighter = Promise.resolve(null);
        for (const resolve of colorJobs.values()) resolve([]);
        colorJobs.clear();
      };
      worker.postMessage({ modules });
      resolveHighlighter?.(worker);
    } catch {
      resolveHighlighter?.(null);
    }
  }

  /** Has a file colored as a whole, once, as it nears the screen; its text comes from the app. */
  function askForColors(element) {
    if (element._asksForColors) return;
    element._asksForColors = true;
    const language = languageFor(element._file.name);
    if (!language || linewiseLanguages.has(language) || !hunksOf(element).length) return;
    if (!isExpandable(element)) {
      const [{ lines }] = hunksOf(element);
      const side = (kind) => lines.filter((line) => line.kind === kind).map((line) => line.text);
      colorWhole(element, side("a"), side("d"));
    } else if (element._fileText) {
      colorWhole(element, element._fileText);
    } else {
      askForText(element);
    }
  }

  /** The file before the change: the new one with the diff taken back. */
  function oldText(element, text) {
    const lines = [];
    let next = 0;
    for (const hunk of hunksOf(element)) {
      for (; next < hunk.now - 1; next++) lines.push(text[next]);
      for (const line of hunk.lines) if (line.kind !== "a") lines.push(line.text);
      next = hunk.nowEnd - 1;
    }
    for (; next < text.length; next++) lines.push(text[next]);
    return lines;
  }

  async function colorWhole(element, now, old = null) {
    const isDeleting = hunksOf(element).some((hunk) => hunk.lines.some((line) => line.kind === "d"));
    old ??= isDeleting ? oldText(element, now) : [];
    const texts = [now, old].map((lines) => (lines.length ? lines.join("\n") : null));
    if (texts.some((text) => text?.length > colorLimit)) return;
    const worker = await loadHighlighter();
    if (!worker || files.elements.get(element.dataset.path) !== element) return;
    const id = ++colorJobCount;
    const sides = await new Promise((resolve) => {
      colorJobs.set(id, resolve);
      worker.postMessage({ id, language: languageFor(element._file.name), texts });
    });
    if (texts.some((text, i) => text !== null && !sides[i])) return;
    element._colors = sides.map((side) => ({ lines: side?.lines ?? [], stringBreaks: new Set(side?.stringBreaks) }));
    recolor(element);
  }

  /** As `highlightLines`, from the colors of the whole file. */
  function wholeColors([now, old], lines) {
    const inString = { start: new Set(), end: new Set() };
    const code = lines.map((line, i) => {
      const side = line.kind === "d" ? old : now;
      const index = (line.kind === "d" ? line.old : line.now) - 1;
      if (side.stringBreaks.has(index - 1)) inString.start.add(i);
      if (side.stringBreaks.has(index)) inString.end.add(i);
      return side.lines[index] ?? escapeHTML(line.text);
    });
    return { code, inString };
  }

  /**
   * Shows the new colors in the rows there are, which stay as they are: the text is the same. While
   * some of it is selected, once it no longer is, as the selection would go with what it is in.
   */
  function recolor(element) {
    if (!element._built) return;
    if (isSelectionIn(element)) {
      element._waitsForSelection = true;
      return;
    }
    const lines = composeLines(element);
    const { code, inString } = wholeColors(element._colors, lines);
    const quiet = quietLines(lines, languageFor(element._file.name), inString);
    // What is a string's whitespace wasn't known from the hunk: other rows, then.
    if (quiet.symmetricDifference(element._quiet).size) {
      if (element.classList.contains("collapsed")) buildDiff(element); else rebuildDiff(element);
      return;
    }
    const isSideBySide = element.children[1].classList.contains("split");
    element.querySelectorAll(".l").forEach((row, index) => {
      const [left, right] = element._rows[index];
      if (lines[right ?? left].kind === "g") return;
      const cells = row.querySelectorAll(".c");
      const shown = isSideBySide ? [left, right] : [right];
      shown.forEach((i, side) => { if (i !== null) cells[side].innerHTML = lineHTML(lines[i], code[i], quiet.has(i)).html; });
    });
  }

  function isSelectionIn(element) {
    const selection = getSelection();
    return !selection.isCollapsed && selection.rangeCount > 0 && selection.getRangeAt(0).intersectsNode(element);
  }

  addEventListener("selectionchange", () => {
    if (document.documentElement.dataset.page !== "files") return;
    for (const element of files.elements.values()) {
      if (!element._waitsForSelection || isSelectionIn(element)) continue;
      element._waitsForSelection = false;
      recolor(element);
    }
  }, { capture: true });

  // MARK: What changed in a change

  /** Time for finding what changed within a file's changes; past it the rest show as whole lines. */
  const differBudget = 100;

  /** Languages an indentation means nothing in, outside strings of several lines. */
  const freeFormLanguages = new Set([
    "c", "cpp", "objectivec", "rust", "go", "java", "kotlin", "swift", "javascript", "typescript", "json",
    "css", "scss", "sql", "graphql", "cmake",
  ]);

  /**
   * Goes over the runs of deletions and the additions after them, GitHub's lines, with VS Code's
   * differ (`vscode-diff.js`), and leaves what it finds in them, once a file:
   *
   * - `steps`, on a run's first line: how its old and new lines go beside each other, as
   *   `[old, new]` counts;
   * - `twin`, on lines whose only change is the whitespace at their ends: the line's other side;
   * - `changed`, on lines with a part changed: that part, as `[start, end)` pairs.
   *
   * Run by run rather than a hunk at once: it could take other lines for the unchanged ones than
   * GitHub did, and found next to nothing more.
   */
  function findChanges(element) {
    if (element._hasChanges) return;
    element._hasChanges = true;
    if (!window.vscodeDiff) return;
    const end = performance.now() + differBudget;
    for (const { lines } of hunksOf(element)) {
      for (const [from, middle, to] of changeRuns(lines)) {
        if (from === middle || middle === to) continue;
        const left = end - performance.now();
        if (left < 1) return;
        const old = lines.slice(from, middle), now = lines.slice(middle, to);
        const diff = vscodeDiff.computeDiff(old.map((line) => line.text), now.map((line) => line.text), {
          ignoreTrimWhitespace: true, maxComputationTimeMs: Math.ceil(left), computeMoves: false,
        });
        if (diff.hitTimeout) return;
        old[0].steps = stepsOf(diff.changes, old, now);
        for (const change of diff.changes) markChange(change, old, now);
      }
    }
  }

  /**
   * The runs of changed lines, as `[first, first added, end)`; every other line is outside them.
   * Tests that fold are apart from what is beside them, folded or not.
   */
  function changeRuns(lines) {
    const runs = [];
    for (let index = 0; index < lines.length;) {
      const from = index;
      const isOf = (kind) => lines[index]?.kind === kind && lines[index].fold === lines[from].fold;
      while (isOf("d")) index++;
      const middle = index;
      while (isOf("a")) index++;
      if (index > from) runs.push([from, middle, index]); else index++;
    }
    return runs;
  }

  function stepsOf(changes, old, now) {
    const steps = [];
    let left = 0, right = 0;
    const same = (until) => {
      for (; left < until; left++, right++) {
        steps.push([1, 1]);
        if (old[left].text === now[right].text) continue;
        old[left].twin = now[right];
        now[right].twin = old[left];
      }
    };
    for (const { original, modified } of changes) {
      same(original.startLineNumber - 1);
      steps.push([original.length, modified.length]);
      left = original.endLineNumberExclusive - 1;
      right = modified.endLineNumberExclusive - 1;
    }
    same(old.length);
    return steps;
  }

  /**
   * Marks the parts changed in one change. Not where nearly all of it is: whole lines say that.
   * A new line between two that aren't is marked whole, or it would read as one that isn't new.
   */
  function markChange({ original, modified, innerChanges }, old, now) {
    if (!innerChanges || original.isEmpty || modified.isEmpty) return;
    const sides = [[old, original, "originalRange"], [now, modified, "modifiedRange"]].map(([lines, range, side]) => {
      const marked = [];
      for (let number = range.startLineNumber; number < range.endLineNumberExclusive; number++) {
        const line = lines[number - 1];
        marked.push({ line, ...changedPart(line.text, number, innerChanges.map((inner) => inner[side])) });
      }
      const isPart = (entry) => !entry.isWhole;
      const first = marked.findIndex(isPart), last = marked.findLastIndex(isPart);
      return first < 0 ? [] : marked.slice(first, last + 1);
    });
    const entries = sides.flat();
    const sum = (count) => entries.reduce((total, entry) => total + count(entry), 0);
    if (!sides[0].length || !sides[1].length || sum((entry) => entry.count) > sum((entry) => entry.length) * 0.7) return;
    // A space alone is worth pointing out only where nothing else changed.
    const isSpace = ({ line }) => ([start, end]) => !line.text.slice(start, end).trim();
    const onlySpaces = entries.every((entry) => entry.parts.every(isSpace(entry)));
    for (const entry of entries) {
      const parts = onlySpaces ? entry.parts : entry.parts.filter((part) => !isSpace(entry)(part));
      if (parts.length) entry.line.changed = parts;
    }
  }

  /** What of a line's text, without the whitespace at its ends, is in the ranges. */
  function changedPart(text, number, ranges) {
    const start = text.length - text.trimStart().length, end = text.trimEnd().length;
    const parts = [];
    for (const range of ranges) {
      if (number < range.startLineNumber || number > range.endLineNumber) continue;
      let from = number === range.startLineNumber ? range.startColumn - 1 : 0;
      let to = number === range.endLineNumber ? range.endColumn - 1 : text.length;
      // Not half a character of two units (an emoji).
      if (isLowSurrogate(text, from)) from--;
      if (isLowSurrogate(text, to)) to++;
      from = Math.max(from, start);
      to = Math.min(to, end);
      if (from < to) parts.push([from, to]);
    }
    const length = Math.max(0, end - start);
    const count = parts.reduce((total, [from, to]) => total + to - from, 0);
    const isWhole = count >= length * 0.8;
    // An empty line is as those around it are.
    return isWhole ? { parts: length ? [[start, end]] : [], count: length, length, isWhole } : { parts, count, length, isWhole };
  }

  function isLowSurrogate(text, index) {
    const unit = text.charCodeAt(index);
    return unit >= 0xdc00 && unit <= 0xdfff;
  }

  /**
   * Highlighted HTML with parts of its text (`[start, end)`) marked: a span for each piece of one
   * between the highlighter's own, the first and the last of them rounded.
   */
  function markParts(html, parts) {
    let at = 0, result = "";
    for (const token of html.match(/<[^>]+>|&[^;]+;|[^<&]+/g) || []) {
      if (token[0] === "<") { result += token; continue; }
      const isEntity = token[0] === "&";
      const end = at + (isEntity ? 1 : token.length);
      let done = at;
      const take = (to) => { const text = isEntity ? (to > done ? token : "") : token.slice(done - at, to - at); done = to; return text; };
      for (const [start, stop] of parts) {
        const from = Math.max(start, at), to = Math.min(stop, end);
        if (from >= to) continue;
        result += take(from) + `<span class="ch${from === start ? " first" : ""}${to === stop ? " last" : ""}">${take(to)}</span>`;
      }
      result += take(end);
      at = end;
    }
    return result;
  }

  /**
   * The lines (by index) shown as unchanged, though their whitespace did: their old side is left
   * out. Not where that whitespace is a string's.
   */
  function quietLines(lines, language, inString) {
    if (!freeFormLanguages.has(language)) return new Set();
    const kept = new Set();
    lines.forEach((line, i) => {
      const { twin } = line;
      if (!twin) return;
      if (inString.start.has(i) || (inString.end.has(i) && endSpaces(line.text) !== endSpaces(twin.text))) kept.add(line).add(twin);
    });
    return new Set(lines.keys().filter((i) => lines[i].twin && !kept.has(lines[i])));
  }

  function endSpaces(text) {
    return text.slice(text.trimEnd().length);
  }

  /**
   * The diff's rows, as pairs of indexes into its lines, null for no line. In one column a row is
   * one line (the same index twice), or both sides of one whose whitespace alone changed; those
   * around it come as if it hadn't. In two, the old file's line and the new one's.
   */
  function rowsOf(lines, isSideBySide, quiet) {
    const rows = [];
    const one = (from, to) => { for (let i = from; i < to; i++) rows.push([i, i]); };
    let index = 0;
    for (const [from, middle, to] of changeRuns(lines)) {
      one(index, from);
      index = to;
      let old = from, now = middle;
      const beside = (left, right) => {
        for (let i = 0; i < Math.max(left, right); i++) rows.push([i < left ? old + i : null, i < right ? now + i : null]);
        old += left;
        now += right;
      };
      const steps = lines[from].steps ?? [[middle - from, to - middle]];
      if (isSideBySide) {
        for (const [left, right] of steps) beside(left, right);
        continue;
      }
      let left = 0, right = 0;
      const flush = () => {
        one(old, old + left);
        one(now, now + right);
        old += left;
        now += right;
        left = right = 0;
      };
      for (const step of steps) {
        if (step[0] === 1 && step[1] === 1 && quiet.has(old + left) && lines[old + left].twin === lines[now + right]) {
          flush();
          beside(1, 1);
        } else {
          left += step[0];
          right += step[1];
        }
      }
      flush();
    }
    one(index, lines.length);
    return rows;
  }

  /**
   * A wrapped line continues a level deeper than its own indentation (`--hang` in `detail.css`):
   * the leading spaces become non-breaking (so the line can't break right after them), and the
   * indentation's width goes to the hanging indent.
   */
  function hangingIndent(html, text) {
    const leading = /^[ \t]*/.exec(text)[0];
    if (!leading) return { html, indent: 0 };
    const indent = [...leading].reduce((width, c) => width + (c === "\t" ? 4 : 1), 0);
    const spaces = leading.replaceAll(" ", "&nbsp;");
    // The highlighted HTML may open spans before the indentation.
    return { html: html.replace(/^((?:<span[^>]*>)*)[ \t]+/, (_, spans) => spans + spaces), indent };
  }

  /** A line as it shows: its highlighted code with what changed in it marked, and its indentation. */
  function lineHTML({ text, twin, changed }, code, isQuiet) {
    let marked = code;
    if (changed) marked = markParts(marked, changed);
    // Spaces at a line's end that its other side doesn't have, which nothing else shows.
    if (twin && !isQuiet && endSpaces(text) !== endSpaces(twin.text)) {
      marked = markParts(marked, [[text.trimEnd().length, text.length]]);
    }
    return hangingIndent(marked, text);
  }

  // Copies of the diff get ordinary spaces back.
  addEventListener("copy", (event) => {
    if (document.documentElement.dataset.page !== "files") return;
    const text = getSelection().toString();
    if (!text.includes("\u00a0")) return;
    event.clipboardData.setData("text/plain", text.replaceAll("\u00a0", " "));
    event.preventDefault();
  });

  const linesPerChunk = 200;
  const lineHeight = 16;

  /** Lines one press on ⌃ or ⌄ brings out. */
  const expandStep = 20;

  /** Whether the diff leaves anything of the file out: not of one added or deleted whole. */
  function isExpandable(element) {
    const hunks = hunksOf(element);
    return hunks.length > 0 && !hunks[0].isWhole;
  }

  function hunksOf(element) {
    const file = element._file;
    return element._hunks ??= file.patch == null ? [] : parsePatch(file.patch, file.testLines);
  }

  /** The runs of tests that fold in a file, if the app has them do so in this one (`FileFolding`). */
  function testRunsOf(element) {
    return element._testRuns ??= element._file.foldsTests ? findTestRuns(hunksOf(element)) : [];
  }

  /**
   * The diff's lines as they show: the hunks', and between them the lines brought out of the
   * file (`element._shown`: by gap, how many from its top and from its foot) and a row of kind
   * "g" for the rest of the gap. The gap after the last hunk is as long as the file, unknown
   * (null) until its text is here. A run of tests that is folded is such a row too (`tests`), or
   * in the one of the gap right before it; the gaps within it go with it.
   */
  function composeLines(element) {
    const hunks = hunksOf(element);
    const runs = testRunsOf(element);
    const lines = [];
    const foldedAt = (line) => (line?.fold && !isTestsOpen(line.fold) ? line.fold : null);
    const addHunk = (hunk) => {
      for (const line of hunk.lines) {
        const tests = foldedAt(line);
        if (!tests) { lines.push(line); continue; }
        if (tests.lines[0] !== line) continue;
        const above = lines[lines.length - 1];
        // The row of a gap that ends here, not of tests before it.
        const row = above?.kind === "g" && !above.tests ? above : null;
        if (row) Object.assign(row, { tests: runs.indexOf(tests), heading: tests.heading });
        else lines.push({ kind: "g", text: "", hidden: 0, tests: runs.indexOf(tests), heading: tests.heading });
      }
    };
    if (!isExpandable(element)) {
      hunks.forEach(addHunk);
      return lines;
    }
    const text = element._text;
    const gap = (index, start, end, offset, heading) => {
      const total = end === null ? null : end - start;
      if (total !== null && total <= 0) return;
      const shown = (text && element._shown.get(index)) || { top: 0, foot: 0 };
      const top = Math.min(shown.top, total ?? 0);
      const foot = Math.min(shown.foot, (total ?? 0) - top);
      const bringOut = (from, to) => {
        for (let now = from; now < to; now++) lines.push({ kind: "x", text: text[now - 1], old: now + offset, now });
      };
      bringOut(start, start + top);
      const hidden = total === null ? null : total - top - foot;
      if (hidden !== 0) {
        lines.push({ kind: "g", text: "", gap: index, hidden, start: start + top, heading, isFirst: index === 0, isLast: index === hunks.length });
      }
      if (foot) bringOut(end - foot, end);
    };
    hunks.forEach((hunk, index) => {
      const before = hunks[index - 1];
      const tests = foldedAt(before?.lines.at(-1));
      if (!tests || tests !== hunk.lines[0]?.fold) gap(index, before ? before.nowEnd : 1, hunk.now, hunk.old - hunk.now, hunk.heading);
      addHunk(hunk);
    });
    const last = hunks[hunks.length - 1];
    if (foldedAt(last.lines.at(-1))) return lines;
    // Fewer than three lines after the last change: the file ends there.
    const context = last.lines.length - 1 - last.lines.findLastIndex((line) => line.kind !== "x");
    if (context >= 3) gap(hunks.length, last.nowEnd, text ? text.length + 1 : null, last.oldEnd - last.nowEnd, "");
    return lines;
  }

  /**
   * The row standing for lines left out: ⌄ and ⌃ bring out a few, the count all of them; and for
   * tests folded, whose changes it counts.
   */
  function gapRow(line, runs, state) {
    const run = runs[line.tests];
    const heading = `<span class="gap-heading">${escapeHTML(line.heading)}</span></span></div>`;
    const sizes = run && [run.additions && `+${run.additions}`, run.deletions && `−${run.deletions}`].filter(Boolean).join(" ");
    const tests = run
      ? `<button class="gap-all" data-tests="${line.tests}" title="Show the tests">Tests <span class="gap-size">${sizes}</span></button>` : "";
    if (line.gap === undefined) return `<div class="l g"><span class="gap-body"><span class="gap-steps"></span>${tests}${heading}`;
    const count = line.hidden === null ? "Rest of the file" : `${line.hidden} unchanged line${line.hidden === 1 ? "" : "s"}`;
    const steps = line.hidden === null || line.hidden > expandStep;
    const button = (how, symbol, title) => `<button class="gap-act" data-how="${how}" title="${title}"><i class="sym s-${symbol}"></i></button>`;
    const note = state === "failed" ? '<span class="gap-note">The file couldn’t be loaded</span>'
      : state === "changed" ? '<span class="gap-note">The file has changed since; refresh to see it</span>' : "";
    return `<div class="l g" data-gap="${line.gap}"><span class="gap-body"><span class="gap-steps">`
      + (steps && !line.isFirst ? button("top", "chevron-down", `Show ${expandStep} more lines from above`) : "")
      // Before tests folded, only what is after the code above is worth a few lines.
      + (steps && !line.isLast && (!run || line.isFirst) ? button("foot", "chevron-up", `Show ${expandStep} more lines from below`) : "")
      + `</span><button class="gap-all" data-how="all" title="Show all of them">${count}</button>`
      + note + tests + heading;
  }

  /** Builds the diff's rows, anew when something about them changed. */
  function buildDiff(element) {
    const file = element._file;
    element._built = true;
    const diff = element.children[1];
    diff.style.minHeight = "";
    if (file.patch == null) {
      const moved = file.previous && file.additions + file.deletions === 0;
      diff.innerHTML = `<div class="no-diff">${moved ? "Renamed without changes." : "No textual diff (binary or too large)."}</div>`;
      return;
    }
    const lines = composeLines(element);
    findChanges(element);
    const language = languageFor(file.name);
    const { code, inString } = element._colors ? wholeColors(element._colors, lines) : highlightLines(lines, language);
    const quiet = element._quiet = quietLines(lines, language, inString);
    const width = String(lines.reduce((max, line) => Math.max(max, line.old || 0, line.now || 0), 0)).length;
    diff.style.setProperty("--nw", `${Math.max(2, width)}ch`);
    // A file added or deleted whole has one side only.
    const split = isSplit && hunksOf(element).some((hunk) => !hunk.isWhole);
    diff.classList.toggle("split", split);
    const number = (n, side = "") => `<span class="n${side}" data-n="${n ?? ""}"></span>`;
    const content = (i, side = "") => {
      const { html, indent } = lineHTML(lines[i], code[i], quiet.has(i));
      return `<span class="c${side}${lines[i].text.startsWith("\t") ? " tabs" : ""}"${indent ? ` style="--i: ${indent}ch"` : ""}>${html}</span>`;
    };
    /** A line's classes: one whose whitespace alone changed is faint (`dim`), or as if unchanged (`quiet`). */
    const kindOf = (i) => (quiet.has(i) ? "x quiet" : lines[i].twin ? `${lines[i].kind} dim` : lines[i].kind) + (lines[i].test ? " t" : "");
    const half = (i, side) => {
      if (i === null) return `<span class="n ${side} none"></span><span class="c ${side} none"></span>`;
      const line = lines[i];
      const kinds = ` ${side} ${kindOf(i)}`;
      return number(side === "o" ? line.old : line.now, kinds) + content(i, kinds);
    };
    const rows = element._rows = rowsOf(lines, split, quiet);
    const parts = ['<div class="lines">'];
    for (let start = 0; start < rows.length; start += linesPerChunk) {
      const end = Math.min(start + linesPerChunk, rows.length);
      parts.push(`<div class="chunk" style="contain-intrinsic-size: auto ${(end - start) * lineHeight}px">`);
      for (let row = start; row < end; row++) {
        const [left, right] = rows[row];
        const line = lines[right ?? left];
        if (line.kind === "g") {
          parts.push(gapRow(line, testRunsOf(element), element._textState));
        } else if (split) {
          parts.push(`<div class="l">${half(left, "o")}${half(right, "w")}</div>`);
        } else {
          parts.push(`<div class="l ${kindOf(right)}">${number(lines[left].old)}${number(line.now)}${content(right)}</div>`);
        }
      }
      parts.push("</div>");
    }
    parts.push("</div>");
    diff.innerHTML = parts.join("");
    for (const chunk of diff.querySelectorAll(".chunk")) nearby.observe(chunk);
    markLinked(element);
  }

  // MARK: Copying as a diff

  /**
   * The lines of a file the selection is in, whole: side by side, those of both files next to it.
   * In runs, parted where lines between are left out.
   */
  function selectedLines(element, range) {
    if (!isFileExpanded(element) || element._file.patch == null || !range.intersectsNode(element.children[1])) return [];
    const diff = element.children[1];
    const lines = composeLines(element);
    const isSideBySide = diff.classList.contains("split");
    const rows = element._built ? element._rows : lines.map((_, i) => [i, i]);
    const cell = isSideBySide ? `.c.${diff.dataset.side ?? "w"}` : ".c";
    const elements = element._built ? diff.querySelectorAll(".l") : [];
    const runs = [[]];
    const picked = [];
    // A change's old lines come before its new ones, as in any diff, whatever row they are in.
    const flush = () => {
      runs[runs.length - 1].push(...[...new Set(picked.splice(0))].sort((a, b) => a - b).map((i) => lines[i]));
    };
    rows.forEach(([left, right], index) => {
      if (lines[right ?? left].kind === "g") {
        flush();
        runs.push([]);
      } else if (!element._built || isSelected(elements[index], cell, range)) {
        picked.push(...[left, right].filter((i) => i !== null));
      }
    });
    flush();
    return runs.filter((run) => run.length);
  }

  /** Whether some of a row's text is selected; an empty line's, if the selection goes over it. */
  function isSelected(row, cell, range) {
    if (!range.intersectsNode(row)) return false;
    const code = row.querySelector(cell);
    const part = document.createRange();
    part.selectNodeContents(code);
    if (range.compareBoundaryPoints(Range.START_TO_START, part) > 0) part.setStart(range.startContainer, range.startOffset);
    if (range.compareBoundaryPoints(Range.END_TO_END, part) < 0) part.setEnd(range.endContainer, range.endOffset);
    return part.toString() !== "" || (code.textContent === "" && range.intersectsNode(code));
  }

  /**
   * The selected lines as a Markdown code block with their +, - and space, under their file's name;
   * null when none are. Lines apart from each other have their numbers over them (`@@`). First comes
   * the PR and commit they are from: a patch may have any text before its files, and in a code block
   * GitHub makes no link of it, nor a mention in that PR.
   */
  function selectedDiffBlock() {
    const selection = getSelection();
    if (selection.isCollapsed || !selection.rangeCount) return null;
    const range = selection.getRangeAt(0);
    const picked = [...files.elements.values()]
      .map((element) => ({ file: element._file, runs: selectedLines(element, range) }))
      .filter(({ runs }) => runs.length);
    if (!picked.length) return null;
    const signs = { a: "+", d: "-" };
    const text = [files.source, ...picked.flatMap(({ file, runs }) => [
      `--- a/${file.previous ?? file.name}`,
      `+++ b/${file.name}`,
      ...runs.flatMap((run) => [
        ...(runs.length > 1 ? [hunkHeader(run)] : []),
        ...run.map((line) => (signs[line.kind] ?? " ") + line.text),
      ]),
    ])].join("\n");
    // Longer than any fence in the code itself.
    const fence = "`".repeat(Math.max(3, ...[...text.matchAll(/`{3,}/g)].map(([ticks]) => ticks.length + 1)));
    return `${fence}diff\n${text}\n${fence}\n`;
  }

  function hunkHeader(run) {
    const side = (kind, number) => {
      const own = run.filter((line) => line.kind !== kind);
      return `${own[0]?.[number] ?? 0},${own.length}`;
    };
    return `@@ -${side("a", "old")} +${side("d", "now")} @@`;
  }

  // MARK: The file around the changes

  /**
   * The row a line of the new file is in (or, for one still hidden, the gap's), to find a place
   * again once the rows are made anew.
   */
  function rowOf(element, now) {
    let gap = null;
    for (const row of element.querySelectorAll(".l")) {
      if (row.classList.contains("g")) { gap = row; continue; }
      const number = Number(row.querySelector(".n.w, .n:nth-child(2)").dataset.n);
      if (!number) continue;
      if (number === now) return row;
      if (number > now) return gap ?? row;
      gap = null;
    }
    return gap;
  }

  /** The first line of the new file on the screen, below its header, and where it is. */
  function visibleLine(element) {
    const top = topInset + element.children[0].offsetHeight;
    for (const chunk of element.querySelectorAll(".chunk")) {
      if (chunk.getBoundingClientRect().bottom <= top) continue;
      for (const row of chunk.children) {
        const rect = row.getBoundingClientRect();
        if (rect.bottom <= top || row.classList.contains("g")) continue;
        const now = Number(row.querySelector(".n.w, .n:nth-child(2)").dataset.n);
        if (now) return { now, top: rect.top };
      }
    }
    return null;
  }

  /** The file a node of the diff is in, and the line of the new file there: a deleted one's, the next. */
  function placeAt(node) {
    const row = (node?.closest ? node : node?.parentElement)?.closest(".file .l");
    if (!row) return null;
    const file = row.closest(".file");
    const rows = [...file.querySelectorAll(".l:not(.g)")];
    const after = rows.slice(Math.max(0, rows.indexOf(row)));
    const line = after.map((row) => Number(row.querySelector(".n.w, .n:nth-child(2)")?.dataset.n)).find(Boolean);
    return { path: file.dataset.path, line: line ?? null };
  }

  /** What is being read, by file and line: what is selected, else the top of the current file in sight. */
  function placeBeingRead() {
    const selection = getSelection();
    const selected = !selection.isCollapsed && selection.rangeCount ? placeAt(selection.getRangeAt(0).startContainer) : null;
    if (selected) return selected;
    const file = currentFile();
    return file ? { path: file.dataset.path, line: isFileExpanded(file) ? visibleLine(file)?.now ?? null : null } : null;
  }

  /** Makes a file's rows anew with a line of it (`place`) staying where it is on the screen. */
  function rebuildDiff(element, place = visibleLine(element)) {
    // Only what is scrolled into has a place to keep; from its top, a file grows downward.
    const isInside = element.getBoundingClientRect().top < topInset;
    holdingPlace(() => {
      buildDiff(element);
      const row = place && (isInside || place.isAsked) ? rowOf(element, place.now) : null;
      // What is read is laid out at once, not once it is seen to be near (`nearby`): with nothing of it
      // laid out, WebKit held the place by a file further down, and wrapped lines pushed this one away.
      const chunk = row?.parentElement ?? element.querySelector(".chunk");
      for (const near of [chunk, chunk?.nextElementSibling]) near?.classList.add("near");
      if (row) scrollBy(0, row.getBoundingClientRect().top - place.top);
    });
  }

  /** Brings lines out of a gap: "top" and "foot" a few from that end of it, "all" the rest. */
  function expandGap(element, index, how) {
    const shown = element._shown.get(index) || { top: 0, foot: 0 };
    if (how === "all") shown.top = Infinity;
    else shown[how] += expandStep;
    element._shown.set(index, shown);
    showExpanded(element, index);
  }

  /** Shows a run of tests that is folded, from where its row is. */
  function openTests(element, index) {
    const run = testRunsOf(element)[index];
    const row = element.querySelector(`[data-tests="${index}"]`)?.closest(".l");
    const now = composeLines(element).find((line) => line.tests === index)?.start ?? run.lines.find((line) => line.now)?.now;
    run.isOpen = true;
    rebuildDiff(element, row && now ? { now, top: row.getBoundingClientRect().top, isAsked: true } : undefined);
  }

  /** Folds a file's tests, or shows them all once they are. */
  function toggleTests(element) {
    const runs = element ? testRunsOf(element) : [];
    if (!runs.length) return;
    const open = !runs.some(isTestsOpen);
    for (const run of runs) run.isOpen = open;
    if (open && !isFileExpanded(element)) setFileExpanded(element, true);
    if (isFileExpanded(element)) rebuildDiff(element);
    else element._built = false;
  }

  function isWholeShown(element) {
    return isExpandable(element) && !!element._text && !composeLines(element).some((line) => line.kind === "g");
  }

  /** The whole file, or back to the changes alone. */
  function toggleWholeFile(element) {
    if (!element || !isExpandable(element)) return;
    const show = !isWholeShown(element);
    element._shown.clear();
    if (show) for (let i = 0; i <= hunksOf(element).length; i++) element._shown.set(i, { top: Infinity, foot: 0 });
    const tests = testRunsOf(element);
    const hidesTests = tests.some((run) => !isTestsOpen(run));
    for (const run of tests) run.isOpen = show || undefined;
    if (!isFileExpanded(element)) setFileExpanded(element, true);
    // The tests are here already, whatever comes of the file's text.
    if (!show || hidesTests) rebuildDiff(element);
    if (show) showExpanded(element);
  }

  /** Shows what was asked for, once the file's text is here: the app fetches it, once a file. */
  function showExpanded(element, gap) {
    if (!element._text && element._fileText) {
      element._text = element._fileText;
      element._textState = "ready";
    }
    if (element._text) return rebuildDiff(element, placeOf(element, gap));
    element._gap = gap;
    if (element._textState === "loading") return;
    element._textState = "loading";
    element.classList.add("loading");
    askForText(element);
  }

  /** Asks the app for the file's text, for its colors or the lines between the changes. */
  function askForText(element) {
    if (element._asksForText) return;
    element._asksForText = true;
    post({ type: "fileText", key: files.key, path: element.dataset.path });
  }

  /** Where the gap pressed is: what comes out of it does so from there. */
  function placeOf(element, gap) {
    const row = gap === undefined ? null : element.querySelector(`[data-gap="${gap}"]`);
    if (!row) return visibleLine(element);
    const before = hunksOf(element)[gap - 1];
    const line = composeLines(element).find((line) => line.gap === gap);
    // The row is of what was shown before this press: its first hidden line.
    const above = row.previousElementSibling ?? row.parentElement.previousElementSibling?.lastElementChild;
    const now = Number(above?.querySelector(".n.w, .n:nth-child(2)")?.dataset.n);
    return { now: now ? now + 1 : line?.start ?? before?.nowEnd ?? 1, top: row.getBoundingClientRect().top, isAsked: true };
  }

  /** The app's answer: the file's text at the head of what is shown, or null if it has none. */
  function setFileText(key, path, text) {
    const element = files.elements.get(path);
    if (key !== files.key || !element?._asksForText) return;
    element._asksForText = false;
    const lines = text === null ? null : text.split("\n");
    if (lines && lines[lines.length - 1] === "") lines.pop();
    // The text must be the one the diff leads to, or the lines between would be others'.
    const agrees = lines && hunksOf(element).every((hunk) => hunk.lines.every((line) => line.kind === "d" || lines[line.now - 1] === line.text));
    if (agrees) {
      element._fileText = lines;
      if (element._asksForColors && !element._colors) colorWhole(element, lines);
    }
    // Only its colors wanted it.
    if (element._textState !== "loading") return;
    element.classList.remove("loading");
    const place = placeOf(element, element._gap);
    element._textState = !lines ? "failed" : agrees ? "ready" : "changed";
    if (agrees) element._text = lines;
    else element._shown.clear();
    if (element.classList.contains("collapsed")) element._built = false;
    else rebuildDiff(element, place);
    if (element._linkWaits) {
      element._linkWaits = false;
      if (!goToLine(element)) {
        goToFile(element);
        flash(element.children[0]);
      }
    }
  }

  // MARK: Side by side

  /** How wide the page has to be for two columns of it to hold a line of code each. */
  const splitWidth = 1400;
  let diffMode = "auto";
  let isSplit = false;

  function applyDiffMode() {
    const split = diffMode === "split" || (diffMode === "auto" && innerWidth >= splitWidth);
    if (split === isSplit) return;
    isSplit = split;
    remakeRows(files.elements.values());
  }

  /** Makes files' rows anew: at once on the screen, the rest as they come near it. */
  function remakeRows(elements) {
    const reading = currentFile();
    const onScreen = [];
    let isReadingIn = false;
    for (const element of elements) {
      if (!element._built) continue;
      const diff = element.children[1];
      const isOpen = !element.classList.contains("collapsed");
      const rect = element.getBoundingClientRect();
      if (isOpen && element !== reading && rect.bottom > 0 && rect.top < innerHeight) onScreen.push(element);
      if (isOpen && element === reading) isReadingIn = true;
      if (isOpen && (element === reading || onScreen.includes(element))) continue;
      // The rest is made anew as it comes near the screen.
      if (isOpen) diff.style.minHeight = `${diff.offsetHeight}px`;
      diff.replaceChildren();
      element._built = false;
      if (isOpen) builder.observe(element);
    }
    if (isReadingIn) rebuildDiff(reading);
    onScreen.forEach(buildDiff);
  }

  /**
   * How deep a wrapped line's further parts may begin: about 3/5 of the code's width, unified and
   * side by side. In steps of 8 columns, as each change styles every line anew; so does any new
   * width with container units or queries in the stylesheet (45 to 110 ms for 7,000 lines, not 4).
   */
  function limitHang() {
    const zoom = parseFloat(getComputedStyle(document.documentElement).zoom) || 1;
    // The page's width in columns of 11 px type; the numbers and the padding take 14 of them, or 9 of each half.
    const columns = root.getBoundingClientRect().width / zoom / 6.8;
    const most = (code) => `${Math.max(1, Math.round((code * 0.6 - 2) / 8)) * 8}ch`;
    for (const [name, value] of [["--most", most(columns - 14)], ["--most-split", most(columns / 2 - 9)]]) {
      if (root.style.getPropertyValue(name) !== value) root.style.setProperty(name, value);
    }
  }

  if (document.documentElement.dataset.page === "files") {
    addEventListener("resize", applyDiffMode);
    new ResizeObserver(limitHang).observe(root);
    // A selection made in one column stays in it, as does what is copied.
    addEventListener("pointerdown", (event) => {
      const diff = event.target.closest?.(".diff.split");
      const cell = event.target.closest?.(".c, .n");
      if (diff && cell) diff.dataset.side = cell.classList.contains("o") ? "o" : "w";
    }, { passive: true, capture: true });
  }

  // Diffs are built when an expanded file comes near the screen, so Expand all stays instant.
  const builder = new IntersectionObserver((entries) => {
    holdingPlace(() => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        const element = entry.target;
        builder.unobserve(element);
        if (!element._built && !element.classList.contains("collapsed")) buildDiff(element);
      }
    });
  }, { rootMargin: "3000px 0px" });

  // Rows are laid out some way from the screen: left to `content-visibility: auto`, WebKit does it
  // only once they are on it, and a fling showed files as white boxes for a frame or two.
  const nearby = new IntersectionObserver((entries) => {
    holdingPlace(() => {
      for (const { target, isIntersecting } of entries) target.classList.toggle("near", isIntersecting);
    });
    for (const { target, isIntersecting } of entries) if (isIntersecting && target.isConnected) askForColors(target.closest(".file"));
  }, { rootMargin: "2000px 0px" });

  /**
   * Makes a change to the files' heights. WebKit keeps what is on the screen in its place
   * (`overflow-anchor`); a file gone to is gone to again, as what was built may have made the
   * room it lacked to come up to the top, and is still the one being read.
   */
  function holdingPlace(change) {
    const file = goneTo();
    const isAtLine = gotoLine;
    change();
    if (file && !(isAtLine && goToLine(file))) goToFile(file, gotoGap);
  }

  /**
   * As the viewer left it; else folded, or where the diff is what is being read (the Mac's focus)
   * open, unless the app has it start folded or it is viewed.
   */
  function isFileExpanded(element) {
    return files.expanded.get(element.dataset.path) ?? files.all
      ?? !(files.startFolded || element._file.folded || viewedState(element) === "VIEWED");
  }

  /**
   * Whether files start folded, which changes with the focus. The one being read stays where it
   * is, and open if it is scrolled into.
   */
  function setStartFolded(folded) {
    if (folded === files.startFolded) return;
    const reading = scrollY > 0 ? currentFile() : null;
    const top = reading?.getBoundingClientRect().top;
    if (reading && isFileExpanded(reading) && top < topInset) files.expanded.set(reading.dataset.path, true);
    files.startFolded = folded;
    // In the focus the keys are for the diff: the file they are for is marked.
    document.documentElement.classList.toggle("focused", !folded);
    holdingPlace(() => {
      for (const element of files.elements.values()) applyFileExpansion(element);
      if (reading) scrollBy(0, reading.getBoundingClientRect().top - top);
    });
  }

  /** About how many rows a file's diff has, before it is built. */
  function lineCount(element) {
    return testRunsOf(element).reduce((count, run) => count - (isTestsOpen(run) ? 0 : run.lines.length), element._lineCount);
  }

  function applyFileExpansion(element) {
    const open = isFileExpanded(element);
    element.classList.toggle("collapsed", !open);
    if (open && !element._built) {
      // Reserve the diff's height until it is built, so the scroll bar stays honest.
      element.children[1].style.minHeight = `${lineCount(element) * lineHeight}px`;
      builder.observe(element);
    }
  }

  /**
   * The file's size, all of it, each side in a color between the diff's red or green and gray by
   * the share of production lines in it (`TestCode`): a test file's in gray, one without tests in
   * full color. One with tests inside it says its production lines in the tooltip.
   */
  function fileStat(file) {
    const testAdditions = file.test ? file.additions : file.testAdditions || 0;
    const testDeletions = file.test ? file.deletions : file.testDeletions || 0;
    // A side with no lines takes the file's share as a whole (a test file's "−0" is gray too).
    const lines = file.additions + file.deletions, testLines = testAdditions + testDeletions;
    const whole = lines ? ((lines - testLines) / lines) * 100 : 100;
    const share = (all, tests) => Math.round(all ? ((all - tests) / all) * 100 : whole);
    const tint = (color, percent) => `color: color-mix(in srgb, var(${color}) ${percent}%, var(--diff-gray))`;
    const title = file.test ? "A test file"
      : testAdditions + testDeletions ? `+${file.additions - testAdditions} −${file.deletions - testDeletions} without tests` : "";
    return `<span class="fstat"${title ? ` title="${title}"` : ""}>`
      + `<span style="${tint("--diff-added", share(file.additions, testAdditions))}">+${file.additions}</span>`
      + `<span style="${tint("--diff-removed", share(file.deletions, testDeletions))}">−${file.deletions}</span></span>`;
  }

  /** Names that say what kind of file it is, not what it is about: the name before them does. */
  const genericFiles = new Set(["mod.rs", "lib.rs", "main.rs", "tests.rs", "test_utils.rs", "build.rs", "Cargo.toml", "Cargo.lock",
    "README.md", "AGENTS.md", "CLAUDE.md", "__init__.py", "conftest.py"]);
  const genericFolders = new Set(["src", "tests", "benches", "examples"]);

  /**
   * A path as its file's header has it, in parts: the crate it is in (`crate`, and `into` it), the
   * folders on the way (`dir`), the name that tells it (`base`) and what kind of file of that it is
   * (`rest`). vllm's crates are all in `rust/src`, which is left out, and `›` is between a part of a
   * crate and the files in it, its `src` not named: `chat›renderer/ergo/mod.rs`, `chat/tests›chat.rs`.
   */
  function pathParts(path) {
    const inCrate = path.match(/^rust\/src\/([^/]+)\/(?:(src|tests|benches|examples)\/)?(.+)$/);
    const [, crate = "", folder, inside = path] = inCrate || [];
    const into = !inCrate ? "" : folder === "src" ? "›" : folder ? `/${folder}›` : "/";
    const names = inside.split("/");
    const text = (from, to) => names.slice(from, to).map((name, i) => name + (from + i < names.length - 1 ? "/" : "")).join("");
    let base = names.length - 1;
    if (genericFiles.has(names[base])) {
      const named = names.findLastIndex((name, i) => i < base && !genericFolders.has(name));
      if (named < 0 && crate) return { crate: "", into: "", dir: "", base: crate, rest: into + inside };
      if (named >= 0) base = named;
    }
    return { crate, into, dir: text(0, base), base: names[base], rest: (base < names.length - 1 ? "/" : "") + text(base + 1) };
  }

  function filePath(file) {
    const html = (text) => escapeHTML(text).replace("›", `<span class="into">›</span>`);
    const span = (name, text) => text ? `<span class="${name}">${html(text)}</span>` : "";
    // Cut at its start, where it is laid out from the right; its text still reads from the left.
    const cutAtStart = (name, text) => text ? `<span class="${name}"><bdi>${html(text)}</bdi></span>` : "";
    const { crate, into, dir, base, rest } = pathParts(file.name);
    const title = file.previous ? `${file.previous} → ${file.name}` : file.name;
    return `<span class="fname" title="${escapeHTML(title)}">`
      + (file.previous ? cutAtStart("from", Object.values(pathParts(file.previous)).join("")) + span("arrow", " → ") : "")
      + span(crate.length > 11 ? "crate long" : "crate", crate) + span(into.length > 1 ? "folder" : "", into) + cutAtStart("dir", dir) + span("base", base) + span("rest", rest) + "</span>";
  }

  function fileHead(file) {
    return `<i class="sym chev s-chevron-right"></i><i class="sym ${file.symbol}"></i>`
      + filePath(file)
      + `<button class="icon-link whole-act" title="Show the whole file, or the changes alone"><i class="sym s-arrow-up-and-down-text-horizontal"></i></button>`
      + fileStat(file)
      + `<span class="vbox"><i class="sym s-square"></i><i class="sym s-checkmark-square-fill"></i></span>`
      + (file.url ? `<a class="icon-link head-act" href="${escapeHTML(file.url)}" title="Open on GitHub"><i class="sym s-arrow-up-right"></i></a>` : "")
      // Under a finger, a menu (with the link) rather than the link beside the Viewed box.
      + `<button class="icon-link file-more touch-act" title="More"><i class="sym s-ellipsis"></i></button>`;
  }

  function renderFiles(data) {
    files.url = data.url;
    files.source = data.source;
    const reset = data.key !== files.key;
    const prior = reset ? files.saved.get(data.key) : null;
    if (reset) {
      if (files.key !== null) {
        remember(files.saved, files.key, {
          scroll: scrollY, reading: currentFile()?.dataset.path, startFolded: files.startFolded,
          expanded: new Map(files.expanded), all: files.all,
        });
      }
      files.key = data.key;
      files.elements.clear();
      files.expanded = prior ? new Map(prior.expanded) : new Map();
      files.all = prior ? prior.all : null;
      root.replaceChildren();
    }
    const elements = data.files.map((file) => {
      let element = files.elements.get(file.name);
      if (element && (element._file.patch !== file.patch || element._file.foldsTests !== file.foldsTests)) {
        builder.unobserve(element);
        element = null;
      }
      if (!element) {
        element = document.createElement("section");
        element.className = "file collapsed";
        element.dataset.path = file.name;
        element.innerHTML = '<header class="fhead"></header><div class="diff"></div>';
        element._shown = new Map();
        element._lineCount = file.patch == null ? 2 : file.patch.split("\n").length;
        files.elements.set(file.name, element);
      }
      if (!element._file || fileHead(element._file) !== fileHead(file)) element.children[0].innerHTML = fileHead(file);
      element._file = file;
      element.classList.toggle("test", !!file.test);
      element.dataset.url = file.url || "";
      element.classList.toggle("expandable", isExpandable(element));
      applyFileExpansion(element);
      applyViewed(element);
      return element;
    });
    const names = new Set(data.files.map((file) => file.name));
    for (const name of [...files.elements.keys()]) if (!names.has(name)) files.elements.delete(name);
    arrange(root, elements);
    if (reset) {
      gotoFile = null;
      cursor = null;
      reportedFile = null;
      scrollTo(0, prior ? prior.scroll : 0);
      // Other files are open than were then: the place is only told by the file.
      if (prior?.scroll && prior.startFolded !== files.startFolded) goToFile(files.elements.get(prior.reading));
    }
    reportCurrentFile();
  }

  function setFileExpanded(element, open) {
    files.expanded.set(element.dataset.path, open);
    applyFileExpansion(element);
    if (!open && element.getBoundingClientRect().top < topInset) scrollToElement(element);
  }

  function toggleFile(element) {
    setFileExpanded(element, !isFileExpanded(element));
  }

  function viewedState(element) {
    const { key, states } = files.viewed;
    return key === files.key && states ? states[element.dataset.path] ?? null : null;
  }

  function applyViewed(element) {
    const state = viewedState(element);
    if (state) element.dataset.viewed = state;
    else delete element.dataset.viewed;
    element.querySelector(".vbox").title = state === "DISMISSED"
      ? "Changed since you marked it viewed" : state === "VIEWED" ? "Unmark as viewed" : "Mark as viewed";
  }

  /** The app's marks for item `key`, sent whenever they change. */
  function setViewedFiles(key, states) {
    files.viewed = { key, states };
    holdingPlace(() => {
      for (const element of files.elements.values()) {
        applyViewed(element);
        applyFileExpansion(element);
      }
    });
    reportCurrentFile();
  }

  /** Ticking "Viewed" folds the file, as on GitHub; clearing it unfolds it. */
  function toggleViewed(element) {
    if (!element || !viewedState(element)) return;
    const viewed = viewedState(element) !== "VIEWED";
    files.viewed.states[element.dataset.path] = viewed ? "VIEWED" : "UNVIEWED";
    applyViewed(element);
    setFileExpanded(element, !viewed);
    post({ type: "fileViewed", path: element.dataset.path, viewed });
  }

  /** Builds every expanded diff in slices of a few milliseconds, so find can reach them all. */
  function buildExpandedFiles() {
    const pending = [...files.elements.values()].filter((element) => !element._built && !element.classList.contains("collapsed"));
    const slice = () => {
      const start = performance.now();
      while (pending.length && performance.now() - start < 12) {
        const element = pending.shift();
        if (element._built || element.classList.contains("collapsed")) continue;
        builder.unobserve(element);
        buildDiff(element);
      }
      if (pending.length) setTimeout(slice, 0);
    };
    slice();
  }

  function setAllFiles(open) {
    const elements = [...files.elements.values()];
    const openTests = (element) => testRunsOf(element).filter(isTestsOpen).length;
    const before = elements.map(openTests);
    files.expanded.clear();
    files.all = open;
    for (const element of elements) {
      for (const run of testRunsOf(element)) run.isOpen = undefined;
      applyFileExpansion(element);
    }
    remakeRows(elements.filter((element, i) => openTests(element) !== before[i]));
    reportCurrentFile();
  }

  // MARK: Going from file to file

  /** The file gone to, until the viewer scrolls, and how far below the top it was put. */
  let gotoFile = null;
  let gotoY = 0;
  let gotoGap = 10;
  /**
   * The file picked by a key or a click where the scroll alone would say another: a folded one
   * further down, or one of the last. It is the current one until it is out of sight, or until
   * what is read comes to it and the scroll says it again.
   */
  let cursor = null;
  /** It was gone to for the lines a link names in it. */
  let gotoLine = false;
  let reportedFile = null;

  function goneTo() {
    if (!gotoFile?.isConnected || Math.abs(scrollY - gotoY) >= 2) gotoFile = null;
    return gotoFile;
  }

  /** Whether a file's header is on the screen, in its own place (not held at the top). */
  function isHeadInSight(element) {
    const top = element.getBoundingClientRect().top;
    const height = element.children[0].getBoundingClientRect().height;
    return top >= topInset - 1 && top + height <= innerHeight - (insets?.bottom ?? 0);
  }

  /**
   * The file being read, by the scroll: the last whose top is at the page's top or above it. Over
   * the last screenful the line goes from the top down to the foot, as the files there can't come
   * up to the top.
   */
  function fileAtTop() {
    const all = root.children;
    const end = document.documentElement.scrollHeight - innerHeight;
    const stretch = Math.min(innerHeight, end);
    const share = stretch > 0 ? Math.min(1, Math.max(0, 1 - (end - scrollY) / stretch)) : 0;
    const line = topInset + 12 + share * (innerHeight - topInset - 12);
    let low = 0, high = all.length - 1;
    while (low < high) {
      const middle = (low + high + 1) >> 1;
      if (all[middle].getBoundingClientRect().top <= line) low = middle; else high = middle - 1;
    }
    const file = all[low] || null, next = file?.nextElementSibling;
    // One marked viewed, left in sight over the next (`viewFileAndStep`), is done with.
    const isDone = next && file.classList.contains("collapsed") && viewedState(file) === "VIEWED";
    return isDone && next.getBoundingClientRect().top <= line + 48 ? next : file;
  }

  /** The file the keys are for, and the tree has selected: the one gone to or picked, else the one read. */
  function currentFile() {
    if (goneTo()) return gotoFile;
    const read = fileAtTop();
    if (cursor === read || !cursor?.isConnected || !isHeadInSight(cursor)) cursor = null;
    return cursor ?? read;
  }

  let markedFile = null;

  function reportCurrentFile() {
    const file = currentFile();
    if (file !== markedFile) {
      markedFile?.classList.remove("current");
      file?.classList.add("current");
      markedFile = file;
    }
    const path = file?.dataset.path ?? null;
    if (path === reportedFile) return;
    reportedFile = path;
    post({ type: "currentFile", key: files.key, path });
  }

  {
    const report = document.documentElement.dataset.page === "files" ? reportCurrentFile : () => reportCurrentEntry();
    let isWaiting = false;
    // A conversation read to its end stays there as the composer under it opens and grows.
    if (document.documentElement.dataset.page !== "files") {
      let width = innerWidth, height = innerHeight;
      addEventListener("resize", () => {
        const end = document.documentElement.scrollHeight;
        const wasAtEnd = innerWidth === width && innerHeight < height && scrollY + height >= end - 20;
        width = innerWidth;
        height = innerHeight;
        if (wasAtEnd) scrollTo(0, end);
      });
    }
    addEventListener("scroll", () => {
      if (isWaiting) return;
      isWaiting = true;
      requestAnimationFrame(() => { isWaiting = false; report(); });
    }, { passive: true });
  }

  function goToFile(element, gap = 10) {
    if (!element) return;
    scrollToElement(element, gap);
    gotoFile = cursor = element;
    gotoLine = false;
    gotoY = scrollY;
    gotoGap = gap;
    reportCurrentFile();
  }

  /** Makes a file the current one where it is. */
  function pickFile(element) {
    gotoFile = null;
    cursor = element;
    reportCurrentFile();
  }

  /** On to a file by a key: a folded one in sight is picked where it is, as in a list. */
  function moveToFile(element, gap) {
    if (!element) return;
    if (element.classList.contains("collapsed") && isHeadInSight(element)) pickFile(element);
    else goToFile(element, gap);
  }

  // MARK: Lines a link names

  /** The row a line is in, numbered as in the old file or the new; null if it isn't shown. */
  function rowOfLine(element, { old, number }) {
    return element.querySelector(
      `.split .n.${old ? "o" : "w"}[data-n="${number}"], .diff:not(.split) .n:nth-child(${old ? 1 : 2})[data-n="${number}"]`
    )?.parentElement ?? null;
  }

  /** Marks the lines a link named, for as long as another isn't followed. */
  function markLinked(element) {
    const linked = element._linked;
    const from = linked && rowOfLine(element, linked.from), to = linked && rowOfLine(element, linked.to);
    if (!from && !to) return;
    const rows = [...element.querySelectorAll(".l")];
    const ends = [rows.indexOf(from ?? to), rows.indexOf(to ?? from)].sort((a, b) => a - b);
    for (const row of rows.slice(ends[0], ends[1] + 1)) row.classList.add("on");
  }

  /** Has the lines left out of the diff around one brought out; false if it isn't among them. */
  function bringOut(element, { old, number }) {
    const hunks = hunksOf(element);
    const [first, end] = old ? ["old", "oldEnd"] : ["now", "nowEnd"];
    for (let index = 0; index <= hunks.length; index++) {
      const start = index ? hunks[index - 1][end] : 1;
      const next = index < hunks.length ? hunks[index][first] : Infinity;
      if (number < start || number >= next) continue;
      const shown = element._shown.get(index) || { top: 0, foot: 0 };
      // From the nearer end, and a few lines past it.
      if (number - start < next - number) shown.top = Math.max(shown.top, number - start + 1 + expandStep);
      else shown.foot = Math.max(shown.foot, next - number + expandStep);
      element._shown.set(index, shown);
      return true;
    }
    return false;
  }

  /** Shows the folded tests a line is in, or in a gap of; false if it is in none. */
  function openTestsAt(element, { old, number }) {
    const side = old ? "old" : "now";
    const run = testRunsOf(element).find((run) => {
      if (isTestsOpen(run)) return false;
      const numbers = run.lines.map((line) => line[side]).filter(Boolean);
      return numbers.length > 0 && number >= numbers[0] && (run.isLast || number <= numbers.at(-1));
    });
    if (run) run.isOpen = true;
    return !!run;
  }

  /** Scrolls to the lines a link named, a few lines above them in sight; false if they aren't shown. */
  function goToLine(element) {
    const linked = element._linked;
    const row = linked && (rowOfLine(element, linked.from) ?? rowOfLine(element, linked.to));
    if (!row) return false;
    // Laid out for good, not only near the screen (`.chunk`): until then it is as tall as it is
    // taken for, less than its wrapped lines, and the row measured past the file's own end.
    row.parentElement.style.contentVisibility = "visible";
    const scroll = () => {
      const above = topInset + element.children[0].getBoundingClientRect().height + 4 * lineHeight;
      scrollTo(0, Math.max(0, row.getBoundingClientRect().top + scrollY - above));
      gotoFile = cursor = element;
      gotoLine = true;
      gotoY = scrollY;
    };
    scroll();
    reportCurrentFile();
    // The rows above it are laid out once they are near the screen: again after that.
    let frames = 3;
    const settle = () => {
      if (!row.isConnected || goneTo() !== element || !gotoLine) return;
      scroll();
      if (--frames) requestAnimationFrame(settle);
    };
    requestAnimationFrame(settle);
    return true;
  }

  /** Opens and goes to the file a link names (by its path's hash), and the lines; false if it isn't here. */
  function revealFile({ file, from, to }) {
    const element = [...files.elements.values()].find((element) => element.dataset.url.endsWith(`#diff-${file}`));
    if (!element) return false;
    clearFlash();
    for (const other of files.elements.values()) {
      if (!other._linked) continue;
      other._linked = null;
      other.querySelectorAll(".l.on").forEach((row) => row.classList.remove("on"));
    }
    if (!isFileExpanded(element)) setFileExpanded(element, true);
    if (from) {
      element._linked = { from, to: to ?? from };
      const hidden = isExpandable(element) && element._textState !== "failed" && element._textState !== "changed";
      if (!element._built) {
        builder.unobserve(element);
        buildDiff(element);
      } else {
        markLinked(element);
      }
      const isMissing = (line) => !rowOfLine(element, line);
      if ([from, to ?? from].filter(isMissing).filter((line) => openTestsAt(element, line)).length) buildDiff(element);
      const missing = [from, to ?? from].filter(isMissing);
      if (hidden && missing.filter((line) => bringOut(element, line)).length) {
        if (element._text) {
          buildDiff(element);
        } else {
          element._linkWaits = true;
          showExpanded(element);
        }
      }
      if (goToLine(element)) return true;
    }
    goToFile(element);
    // Lines still to come are marked when they do.
    if (!element._linkWaits) flash(element.children[0]);
    return true;
  }

  /** The next file, or (-1) the start of the one being read, then the one before it. */
  function stepFile(offset) {
    const current = currentFile();
    if (!current) return;
    const isAtStart = current === gotoFile || current.getBoundingClientRect().top >= topInset - 1;
    moveToFile(offset < 0 ? (isAtStart ? current.previousElementSibling || current : current) : current.nextElementSibling);
  }

  /** A file asked for by name: gone to, and open. */
  function openFile(element) {
    if (!element) return;
    if (!isFileExpanded(element)) setFileExpanded(element, true);
    goToFile(element);
  }

  /**
   * Marks the current file viewed, which folds it, and goes to the next that isn't; the folded one
   * before that stays in sight, so the mark is seen to land.
   */
  function viewFileAndStep() {
    const current = currentFile();
    if (!current || !viewedState(current)) return;
    if (viewedState(current) !== "VIEWED") toggleViewed(current);
    let next = current.nextElementSibling;
    while (next && [null, "VIEWED"].includes(viewedState(next))) next = next.nextElementSibling;
    if (!next) return pickFile(current);
    const before = next.previousElementSibling;
    const isBeforeFolded = before.classList.contains("collapsed");
    moveToFile(next, isBeforeFolded ? next.getBoundingClientRect().top - before.getBoundingClientRect().top + 6 : 10);
  }

  // MARK: Clicks

  /**
   * The issue or PR a link points to, if it is in a repository the app shows (vllm and the parity
   * agent's fork).
   */
  function itemLink(href) {
    const repos = document.documentElement.dataset.repos.toLowerCase().split(" ");
    const match = /^https:\/\/github\.com\/([^/]+\/[^/]+)\/(?:pull|issues)\/(\d+)(\/[^?#]*)?(?:\?[^#]*)?(#.+)?$/i.exec(href);
    if (!match || !repos.includes(match[1].toLowerCase())) return null;
    return { repo: match[1].toLowerCase(), number: match[2], subpage: match[3] && match[3] !== "/", hash: match[4] };
  }

  /** The item the page is of. */
  function currentItem() {
    return itemLink((document.documentElement.dataset.page === "files" ? files.url : timeline.url) || "");
  }

  /**
   * Links to those repositories' issues and PRs open in the app, at the place they name, in the
   * item shown too. ⌘-click, the ↗ buttons and other links go to the browser.
   */
  function handleLink(event, link) {
    if (event.metaKey || event.shiftKey || event.altKey || link.closest(".icon-link")) return;
    const target = itemLink(link.href);
    if (!target) return;
    event.preventDefault();
    const current = currentItem();
    const isHere = current && target.repo === current.repo && target.number === current.number;
    if (!isHere || target.hash || target.subpage) post({ type: "openItem", url: link.href });
  }

  // The pointer on a link to another item, for the app to preview it (the Mac; under a finger
  // holding it does, by the app itself). Only as the pointer itself moves: a page scrolled under
  // it sends moves as well.
  let hovered = null;
  let pointerAt = null;
  function hover(link) {
    if (link === hovered) return;
    hovered = link;
    if (!link) post({ type: "linkLeave" });
  }
  if (document.documentElement.dataset.platform !== "phone") {
    document.addEventListener("mousemove", (event) => {
      const at = `${event.screenX},${event.screenY}`;
      if (at === pointerAt) return;
      pointerAt = at;
      if (event.buttons) return hover(null);
      const link = event.target.closest?.("a[href]");
      if (!link || link.closest(".icon-link")) return hover(null);
      if (link === hovered) return;
      const target = itemLink(link.href);
      const current = currentItem();
      if (!target || (current && target.repo === current.repo && target.number === current.number)) return hover(null);
      hover(link);
      // A link over two lines is pointed at by the one the pointer is on.
      const { clientX, clientY } = event;
      const rects = [...link.getClientRects()];
      const rect = rects.find((r) => clientX >= r.left - 1 && clientX <= r.right + 1 && clientY >= r.top - 1 && clientY <= r.bottom + 1)
        || link.getBoundingClientRect();
      post({ type: "linkHover", repo: target.repo, number: Number(target.number), x: rect.left, y: rect.top, width: rect.width, height: rect.height });
    });
    document.documentElement.addEventListener("mouseleave", () => hover(null));
    addEventListener("scroll", () => hover(null), { passive: true, capture: true });
  }

  // On the document, not the window: under a finger WebKit sends a click only to what it takes
  // for clickable, which is what has a click listener itself or, when the document has one, a
  // pointer cursor (the stylesheet gives the page's own controls one on iOS).
  document.addEventListener("click", (event) => {
    if (event.button !== 0) return;
    const link = event.target.closest("a[href]");
    if (link) {
      handleLink(event, link);
      return;
    }
    // A person's name or avatar opens their GitHub profile; under a finger, where nothing hovers
    // to say who they are, their menu, which says it and opens the profile.
    const person = event.target.closest("[data-login]");
    if (person) {
      if (document.documentElement.dataset.platform === "phone") {
        const rect = person.getBoundingClientRect();
        post({ type: "loginMenu", login: person.dataset.login, x: rect.left + rect.width / 2, y: rect.bottom });
      } else {
        post({ type: "openProfile", login: person.dataset.login });
      }
      return;
    }
    if (event.target.closest(".login")) return;
    const reactAdd = event.target.closest(".react-add");
    if (reactAdd) {
      const rect = reactAdd.getBoundingClientRect();
      // Under the button's leading end for the Mac's menu; under its middle for a popover's arrow.
      const x = document.documentElement.dataset.platform === "phone" ? rect.left + rect.width / 2 : rect.left;
      post({ type: "reactionMenu", subject: reactAdd.dataset.subject, x, y: rect.bottom + 2 });
      return;
    }
    // The comment's link, in a menu: on iOS it is in the foot, a tap away from leaving the app.
    const moreLink = event.target.closest(".more-link");
    if (moreLink) {
      const rect = moreLink.getBoundingClientRect();
      post({ type: "linkMenu", url: moreLink.dataset.url, x: rect.left, y: rect.top, width: rect.width, height: rect.height });
      return;
    }
    const reaction = event.target.closest(".reaction");
    if (reaction) {
      post({ type: "react", subject: reaction.dataset.subject, content: reaction.dataset.content });
      return;
    }
    const head = event.target.closest(".card:not(.fixed) > .head, .card > .preview");
    if (head && !isSelectingIn(head)) {
      toggleCard(head.parentElement);
      return;
    }
    const fileMore = event.target.closest(".file-more");
    if (fileMore) {
      const file = fileMore.closest(".file");
      const rect = fileMore.getBoundingClientRect();
      post({ type: "fileMenu", ...menuState(file), x: rect.left, y: rect.top, width: rect.width, height: rect.height });
      return;
    }
    const viewedBox = event.target.closest(".vbox");
    if (viewedBox) {
      const file = viewedBox.closest(".file");
      toggleViewed(file);
      pickFile(file);
      return;
    }
    if (event.target.closest(".whole-act")) {
      toggleWholeFile(event.target.closest(".file"));
      return;
    }
    const gapButton = event.target.closest(".gap-act, .gap-all");
    if (gapButton?.dataset.tests) {
      openTests(gapButton.closest(".file"), Number(gapButton.dataset.tests));
      return;
    }
    if (gapButton) {
      expandGap(gapButton.closest(".file"), Number(gapButton.closest(".g").dataset.gap), gapButton.dataset.how);
      return;
    }
    const fileHead = event.target.closest(".fhead");
    if (fileHead && !isSelectingIn(fileHead)) {
      toggleFile(fileHead.parentElement);
      pickFile(fileHead.parentElement);
    }
  });

  post({ type: "ready" });

  return {
    renderTimeline,
    reveal,
    setAllCards,
    openEntry,
    stepEntry,
    reportCurrentEntry,
    setInSight,
    renderFiles,
    setAllFiles,
    setStartFolded,
    buildExpandedFiles,
    setViewedFiles,
    openFile(path) { openFile(files.elements.get(path)); },
    stepFile,
    viewFileAndStep,
    selectedDiffBlock,
    mermaidLoaded() { resolveMermaid?.(); },
    startHighlighter,
    setFileText,
    toggleWholeFile(path) { toggleWholeFile(files.elements.get(path)); },
    toggleTests(path) { toggleTests(files.elements.get(path)); },
    showWholeFile(path) {
      const file = files.elements.get(path);
      if (!file) return;
      openFile(file);
      if (!isWholeShown(file)) toggleWholeFile(file);
    },
    placeBeingRead,
    setDiffMode(mode) { diffMode = mode; applyDiffMode(); },
    toggleViewed(path) { toggleViewed(files.elements.get(path)); },
    setWrap(wrap) { document.documentElement.classList.toggle("nowrap", !wrap); },
    // How wide the page's content is at the most, in the middle of a wider window; null for all of it.
    // The root's own padding of 10 px is around it.
    setReadingWidth(width) {
      root.style.maxWidth = width ? `${width}px` : "";
      root.style.marginInline = width ? "auto" : "";
    },
    // `bars`: what stays over the page's top; `total`: with what scrolls away with the page,
    // which the page leaves room for at its top; `bottom`: the room to leave under its end, for
    // what lies over the window's foot (in points; the page may be zoomed).
    setInsets(bars, total, bottom) {
      topInset = bars;
      insets = { total, bottom };
      applyInsets();
    },
    // The page's size as a whole, which the app sets from the device and the viewer's text size
    // (iOS; the stylesheet's own zoom is only where it starts).
    setTextScale(scale) {
      document.documentElement.style.zoom = scale;
      applyInsets();
    },
  };
})();
