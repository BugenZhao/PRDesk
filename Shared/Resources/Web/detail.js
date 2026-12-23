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
  setInterval(() => refreshAges(document), 60_000);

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

  function scrollToElement(element) {
    const top = element.getBoundingClientRect().top + scrollY - 10 - topInset;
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
  function requestMenu(target, x, y) {
    const login = target.closest("[data-login]");
    if (login) {
      post({ type: "loginMenu", login: login.dataset.login, x, y });
      return true;
    }
    const head = target.closest(".fhead");
    if (head && !target.closest("a")) {
      const file = head.parentElement;
      const viewed = file.dataset.viewed ? file.dataset.viewed === "VIEWED" : null;
      post({ type: "fileMenu", path: file.dataset.path, url: file.dataset.url || "", viewed, x, y });
      return true;
    }
    return false;
  }

  addEventListener("contextmenu", (event) => {
    if (requestMenu(event.target, event.clientX, event.clientY)) event.preventDefault();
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
    element.className = "card" + (block.cls ? " " + block.cls : "") + (block.fixed ? " fixed" : "");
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
    element.className = block.cls;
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

    const firstNew = data.firstNew && timeline.blocks.get(data.firstNew);
    if (reset) {
      timeline.awaitingNew = !firstNew && !prior;
      // New entries first; otherwise back where the item was left, but for a link to it.
      if (firstNew) scrollToElement(firstNew); else scrollTo(0, prior && !data.fromTop ? prior.scroll : 0);
    } else if (firstNew && timeline.awaitingNew && !userScrolled) {
      timeline.awaitingNew = false;
      scrollToElement(firstNew);
    } else if (stickToBottom) {
      scrollTo(0, document.documentElement.scrollHeight);
    }
  }

  function toggleCard(element) {
    timeline.expanded.set(element.dataset.id, !isExpanded(element));
    applyExpansion(element);
    // Collapsing a card read from its middle would leave the view far below it.
    if (element.classList.contains("collapsed") && element.getBoundingClientRect().top < topInset) scrollToElement(element);
  }

  function setAllCards(open) {
    timeline.expanded.clear();
    timeline.all = open;
    for (const element of timeline.blocks.values()) if (element.dataset.type === "card") applyExpansion(element);
  }

  // MARK: Files

  const files = {
    key: null,
    url: null,
    elements: new Map(),
    expanded: new Map(),
    all: null,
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
   * Unified-diff patch → lines with old/new numbers; `tests` are the patch's lines that are test
   * code, as `[start, end)` pairs of indexes into it.
   */
  function parsePatch(patch, tests) {
    const lines = [];
    let old = 0, now = 0, range = 0;
    patch.split("\n").forEach((raw, index) => {
      while (tests && range < tests.length && tests[range][1] <= index) range++;
      const test = !!tests && range < tests.length && tests[range][0] <= index;
      if (raw.startsWith("@@")) {
        const match = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(raw);
        if (match) { old = Number(match[1]); now = Number(match[2]); }
        lines.push({ kind: "h", text: raw });
      } else if (raw.startsWith("+")) {
        lines.push({ kind: "a", text: raw.slice(1), now: now++, test });
      } else if (raw.startsWith("-")) {
        lines.push({ kind: "d", text: raw.slice(1), old: old++, test });
      } else if (raw.startsWith("\\")) {
        // "\ No newline at end of file"
      } else {
        lines.push({ kind: "x", text: raw.slice(1), old: old++, now: now++, test });
      }
    });
    return lines;
  }

  /** Splits highlighted HTML into lines, closing and reopening spans across line breaks. */
  function splitHighlighted(html) {
    const lines = [];
    const open = [];
    let line = "";
    for (const token of html.match(/<span[^>]*>|<\/span>|\n|[^<\n]+/g) || []) {
      if (token === "\n") {
        lines.push(line + "</span>".repeat(open.length));
        line = open.join("");
      } else {
        if (token.startsWith("<span")) open.push(token);
        else if (token === "</span>") open.pop();
        line += token;
      }
    }
    lines.push(line + "</span>".repeat(open.length));
    return lines;
  }

  /**
   * Highlights each hunk twice, as the old and as the new code, so constructs spanning lines
   * (strings, comments) color the way they read on each side; returns HTML per line.
   */
  function highlightLines(lines, language) {
    const result = lines.map((line) => escapeHTML(line.text));
    if (!language) return result;
    const hunks = [];
    let current = null;
    lines.forEach((line, index) => {
      if (line.kind === "h") { current = null; return; }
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
      splitHighlighted(highlighted).forEach((html, i) => { if (i < indexes.length) result[indexes[i]] = html; });
    };
    for (const hunk of hunks) {
      // Context lines take the new side's coloring.
      apply(hunk.old.filter((i) => lines[i].kind === "d").length ? hunk.old : []);
      apply(hunk.now);
    }
    return result;
  }

  /**
   * A wrapped line continues at its own indentation: the leading spaces become non-breaking (so
   * the line can't break right after them) and the indentation turns into a hanging indent.
   */
  function hangingIndent(html, text) {
    const leading = /^[ \t]*/.exec(text)[0];
    if (!leading) return { html, indent: 0 };
    const indent = [...leading].reduce((width, c) => width + (c === "\t" ? 4 : 1), 0);
    const spaces = leading.replaceAll(" ", "&nbsp;");
    // The highlighted HTML may open spans before the indentation.
    return { html: html.replace(/^((?:<span[^>]*>)*)[ \t]+/, (_, spans) => spans + spaces), indent };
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

  function buildDiff(element) {
    const file = element._file;
    element._built = true;
    const diff = element.children[1];
    if (file.patch == null) {
      diff.innerHTML = '<div class="no-diff">No textual diff (binary or too large).</div>';
      return;
    }
    const lines = parsePatch(file.patch, file.testLines);
    const code = highlightLines(lines, languageFor(file.name));
    const width = String(lines.reduce((max, line) => Math.max(max, line.old || 0, line.now || 0), 0)).length;
    diff.style.setProperty("--nw", `${Math.max(2, width)}ch`);
    diff.style.minHeight = "";
    const parts = ['<div class="lines">'];
    for (let start = 0; start < lines.length; start += linesPerChunk) {
      const count = Math.min(linesPerChunk, lines.length - start);
      parts.push(`<div class="chunk" style="contain-intrinsic-size: auto ${count * lineHeight}px">`);
      for (let i = start; i < start + count; i++) {
        const line = lines[i];
        if (line.kind === "h") {
          parts.push(`<div class="l h">${code[i]}</div>`);
        } else {
          const { html, indent } = hangingIndent(code[i], line.text);
          const style = indent ? ` style="--i: ${indent}ch"` : "";
          parts.push(`<div class="l ${line.kind}${line.test ? " t" : ""}"><span class="n" data-n="${line.old ?? ""}"></span><span class="n" data-n="${line.now ?? ""}"></span><span class="c"${style}>${html}</span></div>`);
        }
      }
      parts.push("</div>");
    }
    parts.push("</div>");
    diff.innerHTML = parts.join("");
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
  }, { rootMargin: "1500px 0px" });

  /**
   * Makes a change to the files' heights. WebKit keeps what is on the screen in its place
   * (`overflow-anchor`); a file gone to is gone to again, as what was built may have made the
   * room it lacked to come up to the top, and is still the one being read.
   */
  function holdingPlace(change) {
    const file = goneTo();
    change();
    if (file) goToFile(file);
  }

  /** As the viewer left it; else open, unless the app has it start folded or it is viewed. */
  function isFileExpanded(element) {
    return files.expanded.get(element.dataset.path) ?? files.all
      ?? !(element._file.folded || viewedState(element) === "VIEWED");
  }

  function applyFileExpansion(element) {
    const open = isFileExpanded(element);
    element.classList.toggle("collapsed", !open);
    if (open && !element._built) {
      // Reserve the diff's height until it is built, so the scroll bar stays honest.
      element.children[1].style.minHeight = `${element._lineCount * lineHeight}px`;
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

  function fileHead(file) {
    const slash = file.name.lastIndexOf("/");
    const dir = slash >= 0 ? file.name.slice(0, slash + 1) : "";
    const base = file.name.slice(slash + 1);
    const from = file.previous ? `<span class="dir">${escapeHTML(file.previous)} → </span>` : "";
    return `<i class="sym chev s-chevron-right"></i><i class="sym ${file.symbol}"></i>`
      + `<span class="fname" title="${escapeHTML(file.previous ? `${file.previous} → ${file.name}` : file.name)}">${from}<span class="dir">${escapeHTML(dir)}</span><span class="base">${escapeHTML(base)}</span></span>`
      + `<span class="spacer"></span>`
      + fileStat(file)
      + `<span class="vbox"><i class="sym s-square"></i><i class="sym s-checkmark-square-fill"></i></span>`
      + (file.url ? `<a class="icon-link head-act" href="${escapeHTML(file.url)}" title="Open on GitHub"><i class="sym s-arrow-up-right"></i></a>` : "")
      // Under a finger, a menu (with the link) rather than the link beside the Viewed box.
      + `<button class="icon-link file-more touch-act" title="More"><i class="sym s-ellipsis"></i></button>`;
  }

  function renderFiles(data) {
    files.url = data.url;
    const reset = data.key !== files.key;
    const prior = reset ? files.saved.get(data.key) : null;
    if (reset) {
      if (files.key !== null) {
        remember(files.saved, files.key, { scroll: scrollY, expanded: new Map(files.expanded), all: files.all });
      }
      files.key = data.key;
      files.elements.clear();
      files.expanded = prior ? new Map(prior.expanded) : new Map();
      files.all = prior ? prior.all : null;
      root.replaceChildren();
    }
    const elements = data.files.map((file) => {
      let element = files.elements.get(file.name);
      if (element && element._file.patch !== file.patch) {
        builder.unobserve(element);
        element = null;
      }
      if (!element) {
        element = document.createElement("section");
        element.className = "file collapsed";
        element.dataset.path = file.name;
        element.innerHTML = '<header class="fhead"></header><div class="diff"></div>';
        element._lineCount = file.patch == null ? 2 : file.patch.split("\n").length;
        files.elements.set(file.name, element);
      }
      if (!element._file || fileHead(element._file) !== fileHead(file)) element.children[0].innerHTML = fileHead(file);
      element._file = file;
      element.classList.toggle("test", !!file.test);
      element.dataset.url = file.url || "";
      applyFileExpansion(element);
      applyViewed(element);
      return element;
    });
    const names = new Set(data.files.map((file) => file.name));
    for (const name of [...files.elements.keys()]) if (!names.has(name)) files.elements.delete(name);
    arrange(root, elements);
    if (reset) {
      gotoFile = null;
      reportedFile = null;
      scrollTo(0, prior ? prior.scroll : 0);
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
    files.expanded.clear();
    files.all = open;
    for (const element of files.elements.values()) applyFileExpansion(element);
  }

  // MARK: Going from file to file

  /**
   * The file being read: the one at the page's top, below what lies over it; or the one gone to,
   * until the viewer scrolls (the last files of a diff can't come up to the top).
   */
  let gotoFile = null;
  let gotoY = 0;
  let reportedFile = null;

  function goneTo() {
    if (!gotoFile?.isConnected || Math.abs(scrollY - gotoY) >= 2) gotoFile = null;
    return gotoFile;
  }

  function currentFile() {
    if (goneTo()) return gotoFile;
    const all = root.children;
    // The files are in order down the page: the last whose top is at the top or above it.
    let low = 0, high = all.length - 1;
    while (low < high) {
      const middle = (low + high + 1) >> 1;
      if (all[middle].getBoundingClientRect().top <= topInset + 12) low = middle; else high = middle - 1;
    }
    return all[low] || null;
  }

  function reportCurrentFile() {
    const path = currentFile()?.dataset.path ?? null;
    if (path === reportedFile) return;
    reportedFile = path;
    post({ type: "currentFile", key: files.key, path });
  }

  if (document.documentElement.dataset.page === "files") {
    let isWaiting = false;
    addEventListener("scroll", () => {
      if (isWaiting) return;
      isWaiting = true;
      requestAnimationFrame(() => { isWaiting = false; reportCurrentFile(); });
    }, { passive: true });
  }

  function goToFile(element) {
    if (!element) return;
    scrollToElement(element);
    gotoFile = element;
    gotoY = scrollY;
    reportCurrentFile();
  }

  /** The next file, or (-1) the start of the one being read, then the one before it. */
  function stepFile(offset) {
    const current = currentFile();
    if (!current) return;
    const isAtStart = current === gotoFile || current.getBoundingClientRect().top >= topInset - 1;
    goToFile(offset < 0 ? (isAtStart ? current.previousElementSibling || current : current) : current.nextElementSibling);
  }

  /** A file asked for by name: gone to, and open. */
  function openFile(element) {
    if (!element) return;
    if (!isFileExpanded(element)) setFileExpanded(element, true);
    goToFile(element);
  }

  /** Marks the file being read viewed, which folds it, and goes to the next. */
  function viewFileAndStep() {
    const current = currentFile();
    if (!current || !viewedState(current)) return;
    if (viewedState(current) !== "VIEWED") toggleViewed(current);
    goToFile(current.nextElementSibling || current);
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

  /** Expands and scrolls to the comment a link's anchor names, if this page shows it. */
  function revealAnchor(hash) {
    const anchor = document.querySelector(`a.icon-link[href$="${CSS.escape(hash)}"]`);
    const card = anchor && anchor.closest(".card");
    if (!card) return false;
    timeline.expanded.set(card.dataset.id, true);
    applyExpansion(card);
    scrollToElement(anchor.closest(".rc-reply, .rc") || card);
    return true;
  }

  /**
   * Links to those repositories' issues and PRs open in the app; a link into the item already shown
   * scrolls to its comment. ⌘-click, the ↗ buttons and other links go to the browser.
   */
  function handleLink(event, link) {
    if (event.metaKey || event.shiftKey || event.altKey || link.closest(".icon-link")) return;
    const target = itemLink(link.href);
    if (!target) return;
    const current = currentItem();
    if (current && target.repo === current.repo && target.number === current.number) {
      if (target.hash ? revealAnchor(target.hash) : !target.subpage) event.preventDefault();
      return;
    }
    event.preventDefault();
    post({ type: "openItem", repo: target.repo, number: Number(target.number) });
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
      const viewed = file.dataset.viewed ? file.dataset.viewed === "VIEWED" : null;
      post({ type: "fileMenu", path: file.dataset.path, url: file.dataset.url || "", viewed, x: rect.left, y: rect.top, width: rect.width, height: rect.height });
      return;
    }
    const viewedBox = event.target.closest(".vbox");
    if (viewedBox) {
      toggleViewed(viewedBox.closest(".file"));
      return;
    }
    const fileHead = event.target.closest(".fhead");
    if (fileHead && !isSelectingIn(fileHead)) toggleFile(fileHead.parentElement);
  });

  post({ type: "ready" });

  return {
    renderTimeline,
    revealAnchor,
    setAllCards,
    renderFiles,
    setAllFiles,
    buildExpandedFiles,
    setViewedFiles,
    openFile(path) { openFile(files.elements.get(path)); },
    stepFile,
    viewFileAndStep,
    mermaidLoaded() { resolveMermaid?.(); },
    toggleViewed(path) { toggleViewed(files.elements.get(path)); },
    setWrap(wrap) { document.documentElement.classList.toggle("nowrap", !wrap); },
    // How wide the page's content is at the most, in the middle of a wider window; null for all of it.
    setReadingWidth(width) { root.style.maxWidth = width ? `${width}px` : ""; root.style.marginInline = width ? "auto" : ""; },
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
