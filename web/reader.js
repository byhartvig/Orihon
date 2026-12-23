/**
 * Shows one book and talks to the app. The app calls the functions on `window.reader`; everything that happens
 * here is sent back with `post`. See ReaderPage.swift for the other end.
 */
import { makeBook } from "./foliate/view.js";
import { collapse, compare } from "./foliate/epubcfi.js";
import { DIM, Guide, noteBehind, sentencesOf } from "./along.js";
import { findInBook, showFound } from "./find.js";

const mount = document.getElementById("book");
const post = (type, body = {}) => window.webkit.messageHandlers.reader.postMessage({ type, ...body });
const failed = (e) => post("error", { message: String(e?.message ?? e) });

const FACES = [["Literata", "normal", "Literata"], ["Literata", "italic", "Literata-Italic"], ["Schibsted Grotesk", "normal", "SchibstedGrotesk"], ["Atkinson", "normal", "Atkinson"], ["Atkinson", "italic", "Atkinson-Italic"]]
  .map(([family, style, file]) => `@font-face { font-family: "${family}"; font-style: ${style}; font-weight: 200 900; src: url("${new URL(`/fonts/${file}.ttf`, location.href)}"); }`)
  .join("\n");

const PARAGRAPHS = "p, li, blockquote, dd";

/**
 * `look` is { size, font, bold, line, align, text, dark, turning, guide }. An empty font or align, and a line of 0, are the book's own.
 * The first sheet goes before the book's, so the book decides when it says something; the second goes after.
 */
const styles = ({ size, font, bold, line, align, text, dark }) => [
  `${FACES}
  html { font-family: "Literata", Georgia, serif; line-height: 1.55; } a { color: inherit; }`,
  // --theme-bg-color is what foliate paints behind the text. The paper is the app's, so the book's own is left out.
  `html { --theme-bg-color: transparent; background: none !important; color-scheme: ${dark ? "dark" : "light"}; color: ${text} !important; font-size: ${size}% !important; -webkit-text-size-adjust: none; cursor: pointer; }
  body, body * { color: inherit !important; background-color: transparent !important; }
  ${font ? `html, body, body *:not(pre, code, pre *, code *) { font-family: ${font} !important; }` : ""}
  ${bold ? `${PARAGRAPHS} { font-weight: 600 !important; }` : ""}
  ${line ? `${PARAGRAPHS} { line-height: ${line} !important; }` : ""}
  ${align ? `${PARAGRAPHS} { text-align: ${align}${align === "start" ? "; hyphens: manual !important; -webkit-hyphens: manual" : "; hyphens: auto !important; -webkit-hyphens: auto"} !important; }` : ""}
  ${DIM(text)}`,
];

let view, renderer, guide;
/** Counts the searches, and the times the book is made ready to be read aloud. Only the last goes on. */
let search = 0, script = 0;

/** Sizes in px and pt would otherwise ignore the chosen text size. */
const scalable = (css) => css.replace(/(font-size\s*:\s*)([\d.]+)(px|pt)/gi, (_, name, n, unit) => `${name}${n / (unit.toLowerCase() === "px" ? 16 : 12)}rem`);

const contents = (items) => (items ?? []).map((i) => ({ id: String(i.id ?? ""), label: i.label?.trim() ?? "", target: i.href ?? "", items: contents(i.subitems) }));

function turn(way) {
  if (guide.step((way === "right") === (view.book.dir !== "rtl") ? 1 : -1)) return post("stepped");
  post("turned");
  return way === "left" ? view.goLeft() : view.goRight();
}

/** Presses at the sides turn the page; in the middle they show or hide the app's controls. */
function presses(doc) {
  doc.addEventListener("click", (e) => {
    if (e.defaultPrevented || e.target.closest?.("a[href], button, input, audio, video") || !doc.getSelection().isCollapsed) return;
    const frame = doc.defaultView.frameElement;
    const box = frame?.getBoundingClientRect();
    const [line] = renderer.getContents?.().find((c) => c.doc === doc)?.overlayer?.hitTest(e) ?? [];
    const x = (frame ? box.left + (e.clientX * box.width) / frame.offsetWidth : e.clientX) / innerWidth;
    // After a touch, foliate settles the page in the next frame. Turning before that would be undone.
    if (line && line !== "found") post("line", { place: line, onLeft: x < 0.5 });
    else if (x < 0.25) requestAnimationFrame(() => turn("left"));
    else if (x > 0.75) requestAnimationFrame(() => turn("right"));
    else post("middle");
  });
}

/**
 * The first word on the page, as one point rather than a range: that is what Audiobookshelf's apps save.
 * A page that begins inside a paragraph is said to begin at the space before its first word, but the space
 * is on the page before, and so that page would be opened.
 */
function firstPlace({ cfi, range, section }) {
  const { startContainer: node, startOffset: from } = range ?? {};
  if (node?.nodeType !== Node.TEXT_NODE) return collapse(cfi);
  const spaces = node.data.slice(from).search(/\S/);
  if (spaces < 1) return collapse(cfi);
  const start = range.cloneRange();
  start.setStart(node, from + spaces);
  start.collapse(true);
  return view.getCFI(section.current, start);
}

/** The bookmarks in this book, as places. The app is told which of them are on the pages one can see. */
let bookmarks = [];
function marked() {
  if (!view?.lastLocation) return;
  post("marked", { places: bookmarks.filter((place) => {
    try {
      return isHere(place);
    } catch {
      return false;
    }
  }) });
}

function isHere(place) {
  const { cfi, section } = view.lastLocation, first = collapse(cfi);
  const { index, anchor } = view.resolveNavigation(place) ?? {};
  if (index !== section?.current) return false;
  const doc = view.isFixedLayout ? null : renderer.getContents()[0]?.doc;
  const across = doc && !renderer.scrolled && doc.defaultView.getComputedStyle(doc.body);
  if (!across || across.direction === "rtl" || across.writingMode !== "horizontal-tb") {
    return compare(place, first) >= 0 && (view.isFixedLayout || compare(place, collapse(cfi, true)) < 0);
  }
  // The page foliate would turn to. What it calls the end of a page may be a line break that belongs to the next.
  const at = anchor(doc);
  let rects = at.getClientRects();
  if (at.collapsed && at.startContainer.nodeType === Node.TEXT_NODE) {
    const range = at.cloneRange();
    range.setEnd(at.startContainer, Math.min(at.startOffset + 1, at.startContainer.length));
    rects = range.getClientRects();
  }
  const rect = [...rects].find((r) => r.width > 0 && r.height > 0) ?? rects[0] ?? at.startContainer.getBoundingClientRect?.();
  return !!rect && Math.floor(rect.left / renderer.size) + 1 === renderer.page;
}

/**
 * What the reader came to: where the page began when it was turned, or the place jumped to. When the layout changes, another
 * page may begin earlier, and foliate would take that beginning as the place the next time the page is touched. After a few
 * looks the book would be pages back.
 */
let kept = null, still = "", isSettling = false;
/** The chapter shown, and when it was turned to. Its first pages are set before its typeface is there, and then set again. */
let chapter = null, arrived = -Infinity;
const pageNow = () => [view.lastLocation?.section?.current, renderer.page, renderer.pages].join();

function settle() {
  if (kept === null || !renderer || renderer.scrolled || view.isFixedLayout) return;
  isSettling = true;
  try {
    renderer.scrollToAnchor(kept);
  } finally {
    isSettling = false;
  }
}

function moved({ detail: { reason } }) {
  if (isSettling) return;
  if (!view.isFixedLayout && !renderer.scrolled) {
    // Touched, but not turned.
    if (reason === "snap" && still === pageNow()) return settle();
    still = pageNow();
  }
  if (!["anchor", "navigation", "selection"].includes(reason)) kept = view.lastLocation.range ?? kept;
  const { fraction, tocItem, section, location: pages, time, range } = view.lastLocation;
  // While the screen is being folded or is still being drawn there may be no room for a page. Then this is nowhere.
  if (![fraction, pages?.current ?? 0, pages?.total ?? 1, time?.section ?? 0, time?.total ?? 0].every(Number.isFinite)) return;
  if (chapter !== null && section?.current !== chapter) arrived = performance.now();
  chapter = section?.current ?? null;
  post("moved", {
    location: firstPlace(view.lastLocation),
    fraction: Math.min(1, fraction || 0),
    chapter: tocItem?.label?.trim() ?? "",
    chapterId: String(tocItem?.id ?? ""),
    // The first words on the page, to know a bookmark by.
    text: (range?.toString() ?? "").slice(0, 400).replace(/\s+/g, " ").trim().slice(0, 140),
    page: Math.min((pages?.current ?? 0) + 1, pages?.total ?? 1),
    pages: pages?.total ?? 1,
    minutesInChapter: Math.round(time?.section ?? 0),
    minutesInBook: Math.round(time?.total ?? 0),
    atEnd: view.isFixedLayout ? section?.current === view.book.sections.length - 1 : !!renderer.atEnd,
    // True when only the layout changed, as when the phone is folded: the reader is still at the same place. A chapter just
    // turned to is still finding its layout, and only the last place it tells of is the right one.
    byLayout: reason === "anchor" && performance.now() - arrived > 1500,
  });
  marked();
  guide.settle();
}

/** The underlined places, and the one just made, which is drawn as if by hand. */
let lines = [], fresh = null;

/** The words of a range, line by line, without the boxes of the paragraphs around them. */
function rows(range) {
  const doc = range.startContainer.ownerDocument, found = [];
  const walker = doc.createTreeWalker(range.commonAncestorContainer, NodeFilter.SHOW_TEXT);
  for (let node = walker.currentNode.nodeType === Node.TEXT_NODE ? walker.currentNode : walker.nextNode(); node; node = walker.nextNode()) {
    if (!range.intersectsNode(node) || !node.data.trim()) continue;
    const part = doc.createRange();
    part.setStart(node, node === range.startContainer ? range.startOffset : 0);
    part.setEnd(node, node === range.endContainer ? range.endOffset : node.length);
    for (const { left, right, bottom, height, width } of part.getClientRects()) {
      if (width < 0.5) continue;
      const last = found.at(-1);
      // Words in italics are their own box on the same line.
      if (last && Math.abs(last.bottom - bottom) < 2 && Math.abs(last.right - left) < 2) last.right = right;
      else found.push({ left, right, bottom, height });
    }
  }
  return found;
}

const SVG = "http://www.w3.org/2000/svg";
function stroke(range, color, isFresh) {
  const group = document.createElementNS(SVG, "g");
  let delay = 0;
  for (const { left, right, bottom, height } of rows(range)) {
    const el = document.createElementNS(SVG, "rect"), thick = Math.max(1.5, height * 0.065);
    for (const [name, value] of Object.entries({ x: left, y: bottom - height * 0.12, width: right - left, height: thick, rx: thick / 2, fill: color })) el.setAttribute(name, value);
    if (isFresh && !matchMedia("(prefers-reduced-motion: reduce)").matches) {
      const duration = 80 + (right - left) * 0.5;
      el.style.transformBox = "fill-box";
      el.style.transformOrigin = "left";
      el.animate([{ transform: "scaleX(0)" }, { transform: "none" }], { duration, delay, fill: "backwards", easing: "ease-out" });
      delay += duration;
    }
    group.append(el);
  }
  return group;
}

const BLOCKS = "h1, h2, h3, h4, h5, h6, p, li, blockquote, dd, pre";

window.reader = {
  /** The text from the top of the page and a little on, by paragraph. The app sets it in other looks. */
  sample() {
    const range = view.lastLocation?.range, texts = [];
    let length = 0;
    for (const block of range?.startContainer.ownerDocument.body.querySelectorAll(BLOCKS) ?? []) {
      if (length > 2500) break;
      if (block.querySelector(BLOCKS)) continue;
      const own = block.ownerDocument.createRange();
      own.selectNodeContents(block);
      if (own.compareBoundaryPoints(Range.START_TO_END, range) <= 0) continue;
      if (own.compareBoundaryPoints(Range.START_TO_START, range) < 0) own.setStart(range.startContainer, range.startOffset);
      const text = own.toString().replace(/\s+/g, " ").trim();
      if (!text) continue;
      texts.push(text);
      length += text.length;
    }
    return texts;
  },
  /** Underlines the words that are selected, when there are any. */
  underline() {
    const content = view && !view.isFixedLayout && renderer.getContents()[0], selection = content?.doc.getSelection();
    if (!selection?.rangeCount || selection.isCollapsed) return;
    const range = selection.getRangeAt(0).cloneRange(), { doc, index } = content;
    selection.removeAllRanges();
    const text = range.toString().replace(/\s+/g, " ").trim();
    if (!text) return;
    const place = view.getCFI(index, range);
    if (lines.includes(place)) return;
    const around = (start) => {
      const other = doc.createRange();
      other.selectNodeContents(doc.body);
      if (start) other.setEnd(range.startContainer, range.startOffset);
      else other.setStart(range.endContainer, range.endOffset);
      const words = other.toString().replace(/\s+/g, " ").trim();
      return start ? words.slice(-400) : words.slice(0, 400);
    };
    // How far down the page it is, so that notes come in the order of the book.
    const [first] = rows(range), { fraction, tocItem, location: pages } = view.lastLocation;
    const across = renderer.scrolled || !first ? 0 : (first.left % renderer.size) / renderer.size, columns = renderer.columnCount ?? 1;
    const down = renderer.scrolled || !first ? 0 : (Math.floor(across * columns) + first.bottom / innerHeight) / columns;
    lines.push(place);
    fresh = place;
    view.addAnnotation({ value: place }).then(() => (fresh = null));
    post("underlined", { place, text, before: around(true), after: around(false), chapter: tocItem?.label?.trim() ?? "", fraction: Math.min(1, (fraction || 0) + (Math.min(0.99, Math.max(0, down)) / (pages?.total || 1))) });
  },
  /** `places` are all that should be underlined now. */
  setLines(places) {
    const gone = lines.filter((place) => !places.includes(place)), added = places.filter((place) => !lines.includes(place));
    lines = [...places];
    for (const value of gone) view.deleteAnnotation({ value });
    for (const value of added) view.addAnnotation({ value });
  },
  /** `frame`: see `frame` below. `look`: see `styles`. */
  async open({ format, frame, look, location: place, fraction, bookmarks: places, lines: underlined }) {
    try {
      bookmarks = places ?? [];
      lines = underlined ?? [];
      this.frame(frame);
      const file = await fetch("/book");
      if (!file.ok) throw new Error(`book ${file.status}`);
      const book = await makeBook(new File([await file.blob()], `book.${format}`));
      // A comic's contents would only be the names of its pictures.
      if (format === "cbz") book.toc = [];
      book.transformTarget?.addEventListener("data", ({ detail }) => {
        if (detail.type === "text/css") detail.data = Promise.resolve(detail.data).then(scalable);
      });
      view = document.createElement("foliate-view");
      mount.append(view);
      if (book.rendition && innerHeight > innerWidth) book.rendition.spread = "none";
      await view.open(book);
      renderer = view.renderer;
      guide = new Guide(view);
      view.addEventListener("load", ({ detail: { doc } }) => presses(doc));
      view.addEventListener("create-overlay", ({ detail: { index } }) => {
        for (const value of lines) if (view.resolveNavigation(value)?.index === index) view.addAnnotation({ value });
      });
      view.addEventListener("draw-annotation", ({ detail: { draw, annotation, range } }) => {
        let isFresh = annotation.value === fresh;
        draw(() => {
          const drawn = stroke(range, getComputedStyle(document.documentElement).colorScheme === "dark" ? "#e5191d" : "#d8080c", isFresh);
          isFresh = false;
          return drawn;
        });
      });
      view.addEventListener("link", async (e) => {
        e.preventDefault();
        const { a, href } = e.detail, note = await noteBehind(view.book, a, href).catch(() => null);
        if (note) return post("note", note);
        post("jumped");
        view.goTo(href);
      });
      view.addEventListener("external-link", (e) => {
        e.preventDefault();
        post("link", { href: String(e.detail.href) });
      });
      renderer.addEventListener("relocate", moved);
      presses(document);
      if (!view.isFixedLayout) {
        renderer.setAttribute("max-inline-size", "560px");
        const jump = renderer.scrollToAnchor.bind(renderer);
        renderer.scrollToAnchor = (anchor, select) => {
          kept = anchor;
          return jump(anchor, select);
        };
        this.frame(frame);
        this.look(look);
      }
      await this.resume(place, fraction);
      post("opened", { contents: contents(book.toc), fixed: view.isFixedLayout });
    } catch (e) {
      failed(e);
    }
  },
  /** Another app may have written a place that can't be read here; then the percentage is used. */
  async resume(place, fraction) {
    try {
      const found = place ? view.resolveNavigation(place) : null;
      if (found && found.index >= 0) return void (await renderer.goTo(found));
    } catch (e) {
      console.warn("Unknown place", place, e);
    }
    if (fraction > 0 || view.lastLocation) await view.goToFraction(fraction);
    else await view.init({});
  },
  /** Where the text may be: `top`, `bottom`, `left` and `right` in px, `columns` 1 or 2, and `gap` between them in percent of the width. */
  frame({ top, bottom, left, right, columns, gap }) {
    for (const [name, value] of Object.entries({ top, bottom, left, right })) mount.style.setProperty(`--${name}`, `${value}px`);
    if (!renderer || view.isFixedLayout) return;
    const wanted = { margin: "0px", gap: `${gap}%`, "max-column-count": String(columns) };
    for (const [name, value] of Object.entries(wanted)) if (renderer.getAttribute(name) !== value) renderer.setAttribute(name, value);
  },
  look(look) {
    // A frame whose colour scheme differs from its page's gets an opaque background.
    document.documentElement.style.colorScheme = look.dark ? "dark" : "light";
    if (view.isFixedLayout) return;
    const flow = look.turning === "scroll" ? "scrolled" : "paginated";
    if ((renderer.getAttribute("flow") ?? "paginated") !== flow) renderer.setAttribute("flow", flow);
    renderer.toggleAttribute("animated", look.turning === "slide" && !matchMedia("(prefers-reduced-motion: reduce)").matches);
    renderer.setStyles(styles(look));
    guide.set(look.guide ?? "off");
  },
  /** The book from this page on, as sentences to read aloud. All of it, since nothing here goes on while the app is away. */
  async readAloud() {
    const mine = ++script, from = guide.first();
    if (!from) return;
    for await (const { section, sentences } of sentencesOf(view, from.section)) {
      if (mine !== script) return;
      post("script", { section, sentences, from: section === from.section ? from.index : 0 });
    }
    if (mine === script) post("script", { section: -1, sentences: [], from: 0 });
  },
  /** The sentence that is read aloud now, or nothing when it is over. */
  aloud(section, index) {
    if (section === undefined) {
      script++;
      return guide.follow(null);
    }
    return guide.follow({ section, index, go: (range) => renderer.scrollToAnchor(range) });
  },
  /** The app has been away. iOS may then show an older page than the one the book is at, until something moves. */
  wake() {
    settle();
    if (!renderer || renderer.scrolled || view.isFixedLayout) return;
    const at = renderer.containerPosition;
    renderer.containerPosition = at + 1;
    requestAnimationFrame(() => {
      if (renderer.containerPosition === at + 1) renderer.containerPosition = at;
    });
  },
  mark(places) {
    bookmarks = places;
    marked();
  },
  /** Sends the places a few at a time, so the first are there at once. Without words it only stops the search that goes on. */
  async find(words) {
    const mine = ++search;
    if (!words) return;
    let places = [], count = 0, sent = performance.now();
    const send = (done) => {
      post("found", { words, places, done });
      places = [];
      sent = performance.now();
    };
    try {
      for await (const { label, before, match, after, target } of findInBook(view, words)) {
        if (mine !== search) return;
        places.push({ label, before, match, after, target });
        if (++count >= 200) break;
        if (performance.now() - sent > 150) send(false);
      }
    } catch (e) {
      console.error(e);
    }
    if (mine === search) send(true);
  },
  async show(target) {
    await view.goTo(target);
    showFound(view, target);
  },
  turn,
  go: (target) => view.goTo(target),
  seek: (fraction) => view.goToFraction(fraction),
};
addEventListener("unhandledrejection", (e) => failed(e.reason));
post("ready");
