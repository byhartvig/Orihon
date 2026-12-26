/**
 * Shows one book and talks to the app. The app calls the functions on `window.reader`; everything that happens
 * here is sent back with `post`. See ReaderPage.swift for the other end.
 */
import { Bilingual, languageOfBook } from "./bilingual.js";
import { atLastSpread, openSpreads, readComicInfo } from "./comics.js";
import { makeBook } from "./foliate/view.js";
import { collapse } from "./foliate/epubcfi.js";
import { Guide, noteBehind, pictureAt, sentencesOf } from "./along.js";
import { findInBook, metBefore, placeOf, placesOf, sceneStart, showFound, storyEnd, storyLeft, textsOf } from "./find.js";
import { isHere, letterAt, redraw, stroke, takeSelection, wordsOf } from "./marks.js";
import { fitWidth, scalable, styles } from "./styles.js";
import { wayBack } from "./wayback.js";

const mount = document.getElementById("book");
const post = (type, body = {}) => window.webkit.messageHandlers.reader.postMessage({ type, ...body });
const failed = (e) => post("error", { message: String(e?.message ?? e) });

const FACES = [["Literata", "normal", "Literata"], ["Literata", "italic", "Literata-Italic"], ["Schibsted Grotesk", "normal", "SchibstedGrotesk"], ["Atkinson", "normal", "Atkinson"], ["Atkinson", "italic", "Atkinson-Italic"]]
  .map(([family, style, file]) => `@font-face { font-family: "${family}"; font-style: ${style}; font-weight: 200 900; src: url("${new URL(`/fonts/${file}.ttf`, location.href)}"); }`)
  .join("\n");
/** The typeface from the reader's own files, one rule for each of them. */
const ownFaces = (own = []) => own.map(({ file, weight, style }) => `@font-face { font-family: "Own"; font-style: ${style}; font-weight: ${weight}; src: url("${new URL(`/fonts/own/${file}`, location.href)}"); }`).join("\n");

let view, renderer, guide, bilingual;
/** What the app is translating now, by number. */
const translating = new Map();
let asked = 0;
/** Counts the searches, and the times the book is made ready to be read aloud. Only the last goes on. */
let search = 0, script = 0;

const contents = (items) => (items ?? []).map((i) => ({ id: String(i.id ?? ""), label: i.label?.trim() ?? "", target: i.href ?? "", items: contents(i.subitems) }));

/** Nothing comes after this page. */
const atLast = () => (view.isFixedLayout ? atLastSpread(view) : !!renderer.atEnd && (!renderer.scrolled || renderer.viewSize - renderer.end <= 2));

/** `left` and `right` are sides of the page; `next` and `previous` follow the way the book is read. */
function turn(way) {
  if (way === "next" || way === "previous") way = (way === "next") === (view.book.dir !== "rtl") ? "right" : "left";
  const isForward = (way === "right") === (view.book.dir !== "rtl");
  if (guide.step(isForward ? 1 : -1)) return post("stepped");
  if (isForward && atLast()) return post("ended");
  post("turned");
  touching.clear();
  // The app takes a picture of the page first, and then asks for the next.
  if (isPaper()) return post("leaf", { way });
  return way === "left" ? view.goLeft() : view.goRight();
}

/** Whether the pages turn like paper. The app draws that. */
let likePaper = false;
const isPaper = () => likePaper && !view.isFixedLayout;

/** The app shows it, where it can be brought closer. */
async function showPicture({ src, alt }) {
  // Many a book doesn't say what kind its pictures are, or says something wrong.
  const known = (data) => Object.entries({ "/9j/": "jpeg", iVBOR: "png", R0lG: "gif", UklGR: "webp" }).find(([start]) => data?.startsWith(start))?.[1];
  let data = src.match(/^data:[^,]*;base64,(.*)$/s)?.[1];
  if (!src.startsWith("data:")) {
    const blob = await (await fetch(src)).blob(), reader = new FileReader();
    data = await new Promise((done) => ((reader.onloadend = () => done(reader.result?.split(",")[1])), reader.readAsDataURL(blob)));
  }
  let kind = known(data);
  if (!kind) {
    // A drawing, or something else that only the page can read.
    const image = Object.assign(new Image(), { src }), canvas = document.createElement("canvas");
    await image.decode();
    const { naturalWidth: width, naturalHeight: height } = image, scale = 2000 / Math.max(width, height, 1);
    [canvas.width, canvas.height] = [Math.round(width * scale), Math.round(height * scale)];
    canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
    [kind, data] = ["png", canvas.toDataURL("image/png").split(",")[1]];
  }
  post("picture", { data, kind: `image/${kind}`, name: alt.slice(0, 80) });
}

/** How many fingers are on each of the pages that lie open. Each only hears of its own. */
const touching = new Map();
/** One finger, and where it was put down. */
let finger = null;
const fingers = (doc, e) => (touching.set(doc, e.touches.length), [...touching.values()].reduce((sum, n) => sum + n, 0));

/** Presses at the sides turn the page; in the middle they show or hide the app's controls. */
function presses(doc) {
  // foliate would move the page along with the finger. The app does that with the leaf.
  doc.addEventListener("touchmove", (e) => {
    if (!isPaper() || e.touches.length > 1 || !doc.getSelection().isCollapsed) return;
    e.stopImmediatePropagation();
    if (e.cancelable) e.preventDefault();
  }, { capture: true, passive: false });
  // foliate turns the page after the finger, but says nothing when there is none to turn to. Asked before the page goes along.
  // Pages of a fixed size it doesn't turn at all. Seen closer, the finger moves them about.
  const isWhole = () => visualViewport.scale < 1.01;
  doc.addEventListener("touchstart", (e) => (finger = fingers(doc, e) === 1 && (view.isFixedLayout ? isWhole() : atLast()) ? e.touches[0] : null), { passive: true });
  doc.addEventListener("touchcancel", (e) => (fingers(doc, e), (finger = null)));
  doc.addEventListener("touchend", (e) => {
    const from = finger;
    fingers(doc, e);
    finger = null;
    if (!from || !doc.getSelection().isCollapsed || (view.isFixedLayout && !isWhole())) return;
    const dx = e.changedTouches[0].screenX - from.screenX, dy = e.changedTouches[0].screenY - from.screenY;
    if (Math.abs(dx) < 50 || Math.abs(dx) < 2 * Math.abs(dy)) return;
    if (view.isFixedLayout) turn(dx > 0 ? "left" : "right");
    else if (dx > 0 === (view.book.dir === "rtl")) post("ended");
  });
  // One that fills the page is brought closer with two fingers, since presses on it turn the page.
  let closer = null;
  const apart = ({ touches: [a, b] }) => Math.hypot(a.screenX - b.screenX, a.screenY - b.screenY);
  doc.addEventListener("touchstart", (e) => {
    const picture = e.touches.length === 2 && !view.isFixedLayout && pictureAt(e.touches[0].target);
    closer = picture ? { picture, from: apart(e) } : null;
  }, { passive: true });
  doc.addEventListener("touchmove", (e) => {
    if (!closer || e.touches.length !== 2 || apart(e) < closer.from * 1.2) return;
    showPicture(closer.picture).catch(() => {});
    closer = null;
  }, { passive: true });
  // The app took the fingers for something else, and foliate would leave the page where they had moved it.
  doc.addEventListener("touchcancel", () => requestAnimationFrame(settle));
  doc.addEventListener("click", (e) => {
    if (e.defaultPrevented || e.target.closest?.("a[href], button, input, audio, video") || !doc.getSelection().isCollapsed) return;
    const frame = doc.defaultView.frameElement;
    const box = frame?.getBoundingClientRect();
    const [line] = renderer.getContents?.().find((c) => c.doc === doc)?.overlayer?.hitTest(e) ?? [];
    // Where on the glass that was, only the app knows when the page is seen closer.
    if (view.isFixedLayout && !isWhole()) return post("closer");
    const x = ((frame ? box.left + (e.clientX * box.width) / frame.offsetWidth : e.clientX) - visualViewport.offsetLeft) / visualViewport.width;
    // After a touch, foliate settles the page in the next frame. Turning before that would be undone.
    const picture = !view.isFixedLayout && pictureAt(e.target);
    if (line && line !== "found") post("line", { place: line, onLeft: x < 0.5 });
    else if (picture && !picture.fills) showPicture(picture).catch(() => post("middle"));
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
/** The space there is for the text, and whether its lines run down the page, as in many Japanese books. */
let room = null, isVertical = false;
function marked() {
  if (!view?.lastLocation) return;
  post("marked", { places: bookmarks.filter((place) => {
    try {
      return isHere(view, place);
    } catch {
      return false;
    }
  }) });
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

/** foliate leaves an empty selection where VoiceOver is to go on. Without VoiceOver it is only a cursor nobody sees, which blinks and keeps the phone awake. */
let isSpoken = false;
function dropCursor() {
  if (isSpoken || view.isFixedLayout) return;
  for (const { doc } of renderer.getContents()) {
    const selection = doc.getSelection();
    if (selection?.rangeCount && selection.isCollapsed) selection.removeAllRanges();
  }
}

function moved({ detail: { reason } }) {
  if (reason === "navigation" || reason === "selection") setTimeout(dropCursor);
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
    fraction: view.isFixedLayout && atLast() ? 1 : Math.min(1, fraction || 0),
    chapter: tocItem?.label?.trim() ?? "",
    chapterId: String(tocItem?.id ?? ""),
    // The first words on the page, to know a bookmark by.
    text: wordsOf(range, 400).slice(0, 140),
    // In a book of pictures each is a page. The others are counted by how much is written in them.
    page: view.isFixedLayout ? (section?.current ?? 0) + 1 : Math.min((pages?.current ?? 0) + 1, pages?.total ?? 1),
    pages: (view.isFixedLayout ? section?.total : pages?.total) ?? 1,
    minutesInChapter: time?.section ?? 0,
    minutesInBook: ending ? storyLeft(time?.total ?? 0, view.lastLocation, ending) : (time?.total ?? 0),
    atEnd: view.isFixedLayout ? atLast() : !!renderer.atEnd,
    isPastStory: !!ending && ending.fraction < 1 && (section?.current ?? 0) >= ending.section,
    // True when only the layout changed, as when the phone is folded: the reader is still at the same place. A chapter just
    // turned to is still finding its layout, and only the last place it tells of is the right one.
    byLayout: reason === "anchor" && performance.now() - arrived > 1500,
  });
  marked();
  guide.settle();
  bilingual?.settle();
}

/** The underlined places, and the one just made, which is drawn as if by hand. */
let lines = [], fresh = null;
/** Passages somebody else has underlined, whose notes the reader was lent. */
let lent = [];
/** Where the story ends, before the notes and the thanks. */
let ending = null;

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
    const taken = takeSelection(view);
    if (!taken || lines.includes(taken.place)) return;
    lines.push(taken.place);
    fresh = taken.place;
    view.addAnnotation({ value: taken.place }).then(() => (fresh = null));
    post("underlined", taken);
  },
  /** `places` are all that should be underlined now. */
  setLines(places) {
    const gone = lines.filter((place) => !places.includes(place)), added = places.filter((place) => !lines.includes(place));
    lines = [...places];
    for (const value of gone) if (lent.includes(value)) view.addAnnotation({ value }); else view.deleteAnnotation({ value });
    for (const value of added) view.addAnnotation({ value });
  },
  /** Lines in grey, under those that aren't underlined already. */
  setLent(places) {
    const wanted = places.filter((place) => !lines.includes(place)), gone = lent.filter((place) => !wanted.includes(place)), added = wanted.filter((place) => !lent.includes(place));
    lent = wanted;
    for (const value of gone) if (!lines.includes(value)) view.deleteAnnotation({ value });
    for (const value of added) view.addAnnotation({ value });
  },
  /** `frame`: see `frame` below. `look`: see `styles`. `isLongAgo`: the book opens where the last scene begins. */
  async open({ format, frame, look, location: place, fraction, bookmarks: places, lines: underlined, isLongAgo, voiceOver }) {
    isSpoken = !!voiceOver;
    try {
      bookmarks = places ?? [];
      lines = underlined ?? [];
      this.frame(frame);
      const file = await fetch("/book");
      if (!file.ok) throw new Error(`book ${file.status}`);
      const bytes = new File([await file.blob()], `book.${format}`), book = await makeBook(bytes);
      if (format === "cbz") await readComicInfo(book, bytes);
      book.transformTarget?.addEventListener("data", ({ detail }) => {
        if (detail.type === "text/css") detail.data = Promise.resolve(detail.data).then(scalable);
      });
      view = document.createElement("foliate-view");
      mount.append(view);
      const opened = () => (renderer = view.renderer).addEventListener("relocate", moved);
      if (book.rendition?.layout === "pre-paginated") await openSpreads(view, book, opened);
      else await view.open(book).then(opened);
      guide = new Guide(view);
      if (!view.isFixedLayout) bilingual = new Bilingual(view);
      view.addEventListener("load", ({ detail: { doc } }) => {
        presses(doc);
        doc.fonts.addEventListener("loadingdone", () => redraw(view));
        if (!view.isFixedLayout) fitWidth(doc);
        const runsDown = doc.defaultView.getComputedStyle(doc.body).writingMode.startsWith("vertical");
        if (runsDown === isVertical) return;
        isVertical = runsDown;
        reader.frame(room);
      });
      view.addEventListener("create-overlay", ({ detail: { index } }) => {
        for (const value of [...lines, ...lent]) if (view.resolveNavigation(value)?.index === index) view.addAnnotation({ value });
      });
      view.addEventListener("draw-annotation", ({ detail: { draw, annotation, range } }) => {
        let isFresh = annotation.value === fresh;
        draw(() => {
          const isDark = getComputedStyle(document.documentElement).colorScheme === "dark", isOwn = lines.includes(annotation.value);
          const drawn = stroke(range, isOwn ? (isDark ? "#e5191d" : "#d8080c") : isDark ? "#8e8e93" : "#9a9a9f", isFresh);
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
      presses(document);
      // The words in a comic may be small. In other books it is the text that is made larger.
      if (view.isFixedLayout) document.querySelector("meta[name=viewport]").content = "width=device-width, initial-scale=1, maximum-scale=5, viewport-fit=cover";
      else {
        const jump = renderer.scrollToAnchor.bind(renderer), pull = renderer.scrollBy.bind(renderer), snap = renderer.snap.bind(renderer);
        // foliate finds the nearest page after every touch, also a press. While the page is changing its size, that could be the one before.
        let isPulled = false;
        renderer.scrollBy = (x, y) => {
          isPulled = true;
          return pull(x, y);
        };
        renderer.snap = (x, y) => {
          if (!isPulled) return;
          isPulled = false;
          return snap(x, y);
        };
        renderer.scrollToAnchor = (anchor, select) => {
          kept = anchor;
          return jump(anchor, select);
        };
        this.frame(frame);
        this.look(look);
      }
      try {
        if (!view.isFixedLayout) ending = storyEnd(view);
      } catch (e) {
        console.warn("Unknown end", e);
      }
      await this.resume(place, fraction);
      // The app keeps the place that was just told of, until the reader is back there.
      const scene = isLongAgo && place && !view.isFixedLayout ? await sceneStart(view, place).catch(() => null) : null;
      if (scene && !isHere(view, scene)) {
        post("resumes", await wayBack(view, scene, place).catch((e) => (console.warn("No way back", e), {})));
        await this.resume(scene, fraction);
      }
      post("opened", { contents: contents(book.toc), fixed: view.isFixedLayout, language: languageOfBook(book) });
    } catch (e) {
      failed(e);
    }
  },
  /** Another app may have written a place that can't be read here; then the percentage is used. */
  async resume(place, fraction) {
    try {
      const found = place ? view.resolveNavigation(place) : null;
      if (found && found.index >= 0) return void (await renderer.goTo({ ...found, anchor: (doc) => letterAt(found.anchor(doc)) }));
    } catch (e) {
      console.warn("Unknown place", place, e);
    }
    if (fraction > 0 || view.lastLocation) await view.goToFraction(fraction);
    else await view.init({});
  },
  /** Where the text may be: `top`, `bottom`, `left` and `right` in px, `columns` 1 or 2, and `gap` between them in percent of the width. */
  frame(wide) {
    const { top, bottom, left, right, columns, gap } = (room = wide);
    for (const [name, value] of Object.entries({ top, bottom, left, right })) mount.style.setProperty(`--${name}`, `${value}px`);
    if (!renderer || view.isFixedLayout) return;
    // Where the lines run down the page, foliate measures both by the height: the margins at the sides and how long a line may be.
    const { width, height } = mount.getBoundingClientRect();
    const wanted = isVertical
      ? { margin: "0px", gap: `${(gap * width) / (width / 2 + height)}%`, "max-column-count": "1", "max-inline-size": "1200px" }
      : { margin: "0px", gap: `${gap}%`, "max-column-count": String(columns), "max-inline-size": "560px" };
    for (const [name, value] of Object.entries(wanted)) if (renderer.getAttribute(name) !== value) renderer.setAttribute(name, value);
  },
  look(look) {
    // A frame whose colour scheme differs from its page's gets an opaque background.
    document.documentElement.style.colorScheme = look.dark ? "dark" : "light";
    if (view.isFixedLayout) return;
    const flow = look.turning === "scroll" ? "scrolled" : "paginated";
    if ((renderer.getAttribute("flow") ?? "paginated") !== flow) renderer.setAttribute("flow", flow);
    renderer.toggleAttribute("animated", look.turning === "slide" && !matchMedia("(prefers-reduced-motion: reduce)").matches);
    renderer.setStyles(styles(`${FACES}\n${ownFaces(look.own)}`, look));
    guide.set(look.guide ?? "off");
    likePaper = look.turning === "leaf";
  },
  /** Turns the page at once, under the leaf the app draws. Answers whether there was one to turn to. */
  async leaf(way) {
    if (!renderer || ((way === "right") === (view.book.dir !== "rtl") && atLast())) return false;
    const before = `${renderer.containerPosition} ${chapter}`;
    touching.clear();
    // foliate waits a little after the page has come, to turn only one at a time.
    const isThere = new Promise((done) => renderer.addEventListener("relocate", done, { once: true }));
    await Promise.race([isThere, way === "left" ? view.goLeft() : view.goRight()]);
    return before !== `${renderer.containerPosition} ${chapter}`;
  },
  /** The pages turn by themselves. `pace` is how many times longer than foliate's guess the reader takes, and nothing stops it. */
  handsFree: (pace) => guide?.handsFree(pace ? { pace, turn: () => (atLast() ? guide.step(1) : turn("next")) } : null),
  /** The book from this page on, as sentences to read aloud. All of it, since nothing here goes on while the app is away. */
  async readAloud() {
    const mine = ++script, from = await guide.first();
    if (!from) return post("script", { section: -1, sentences: [], from: 0 });
    for await (const { section, sentences } of sentencesOf(view, from.section)) {
      if (mine !== script) return;
      // An empty one means that the book is over.
      if (!sentences.length) continue;
      post("script", { section, sentences, from: section === from.section ? from.index : 0 });
    }
    if (mine === script) post("script", { section: -1, sentences: [], from: 0 });
  },
  /** A translation under each paragraph, or none when `language` is empty. The app makes it. */
  translate(language) {
    for (const done of translating.values()) done(null);
    translating.clear();
    const ask = (texts) => new Promise((done) => {
      translating.set(++asked, done);
      post("untranslated", { id: asked, texts });
    });
    bilingual?.set(language ? ask : null, language);
  },
  translated({ id, texts }) {
    translating.get(id)?.(texts);
    translating.delete(id);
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
    redraw(view);
    if (!renderer || renderer.scrolled || view.isFixedLayout) return;
    const at = renderer.containerPosition;
    renderer.containerPosition = at + 1;
    requestAnimationFrame(() => {
      if (renderer.containerPosition === at + 1) renderer.containerPosition = at;
      redraw(view);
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
  /** Where a name was met before a place. */
  metBefore: ({ name, place }) => metBefore(view, name, place),
  /** Everything that is written in the book. */
  async texts() {
    const parts = [];
    for await (const part of textsOf(view)) {
      parts.push(part);
      // The reader may turn the page meanwhile.
      await new Promise((done) => setTimeout(done));
    }
    return parts;
  },
  /** Finds passages that only have their words: { id, text, at }. */
  async settle(lines) {
    for await (const { index, ...found } of placesOf(view, lines)) post("settled", { id: lines[index].id, ...found });
  },
  /** The same with words the server found, which only knows about where they are. */
  async showWords(words) {
    const target = await placeOf(view, words);
    if (target) await this.show(target);
    else await view.goTo(words.section);
  },
  /** A passage the reader has underlined. Answers whether it is in this book: one from a Kindle has only its words. */
  async showLine({ place, text, at }) {
    let target = place;
    if (place.startsWith("words:")) {
      target = null;
      for await (const found of placesOf(view, [{ text, at }])) target ??= found.place;
    }
    if (!target) return false;
    await this.show(target);
    return true;
  },
  turn,
  go: (target) => !target.startsWith("words:") && view.goTo(target),
  seek: (fraction) => view.goToFraction(fraction),
};
addEventListener("unhandledrejection", (e) => failed(e.reason));
post("ready");
