/**
 * What helps while one reads: the note behind a small number, one sentence or line at a time, and the whole book as sentences
 * to read aloud. The same file is in the app Orihon.
 */
const BLOCKS = "p, div, li, h1, h2, h3, h4, h5, h6, blockquote, dt, dd, td, th, pre, caption, figcaption, section, article, aside, figure, body";
const EPUB = "http://www.idpf.org/2007/ops", XML = "http://www.w3.org/XML/1998/namespace";
const kinds = (el) => `${el.getAttributeNS?.(EPUB, "type") ?? ""} ${el.getAttribute?.("role") ?? ""}`;
/** Not part of the running text: readings above Japanese words, page numbers, and the small numbers of notes. */
const isAside = (el) => /^(script|style|title|rt|rp|svg|math|audio|video|noscript)$/i.test(el.localName) || el.hidden || /\b(pagebreak|doc-pagebreak|noteref|doc-noteref)\b/.test(kinds(el)) || (el.localName === "aside" && /\b(foot|rear|end)note\b/.test(kinds(el))) || (el.localName === "sup" && !!el.querySelector("a[href]")) || (el.localName === "a" && !!el.closest("sup"));
const tidy = (text) => text.replace(/\u00ad/g, "").replace(/\s+/g, " ").trim();

/** The paragraphs of a page, each as one text that knows what nodes it came from. */
function* paragraphs(root) {
  const walker = root.ownerDocument.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, (node) => (node.nodeType === Node.ELEMENT_NODE && isAside(node) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT));
  let now = null;
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (node.nodeType === Node.ELEMENT_NODE) {
      if (now && node.localName === "br") now.text += "\n";
      continue;
    }
    const block = node.parentElement?.closest(BLOCKS) ?? root;
    if (now?.block !== block) {
      if (now?.text.trim()) yield now;
      now = { block, nodes: [], starts: [], text: "" };
    }
    now.nodes.push(node);
    now.starts.push(now.text.length);
    now.text += node.data;
  }
  if (now?.text.trim()) yield now;
}

function rangeIn({ nodes, starts, text }, from, to) {
  while (from < to && /\s/.test(text[from])) from++;
  while (to > from && /\s/.test(text[to - 1])) to--;
  if (from === to) return null;
  const first = starts.findLastIndex((s) => s <= from), last = starts.findLastIndex((s) => s < to), range = nodes[0].ownerDocument.createRange();
  range.setStart(nodes[first], Math.min(from - starts[first], nodes[first].length));
  range.setEnd(nodes[last], Math.min(to - starts[last], nodes[last].length));
  return range;
}

const languageOf = (el) => {
  for (; el; el = el.parentElement) {
    const lang = el.getAttribute("lang") || el.getAttributeNS(XML, "lang");
    if (lang) return lang;
  }
  return "";
};
/** A full stop that doesn't end anything. */
const SHORT = /(?:^|[\s("“‘])(?:Mr|Mrs|Ms|Dr|St|Prof|Rev|Hon|Sr|Jr|Capt|Col|Gen|Lt|Sgt|Mme|Mlle|Messrs|vs|e\.g|i\.e|No|Vol|Hr|Fr|bl\.a|f\.eks|dvs|kl|nr|ca|\p{Lu})\.\s*$/u;
const segmenters = new Map();
function segmenter(lang) {
  if (!segmenters.has(lang)) {
    let made;
    try {
      made = new Intl.Segmenter(lang || undefined, { granularity: "sentence" });
    } catch {
      made = new Intl.Segmenter(undefined, { granularity: "sentence" });
    }
    segmenters.set(lang, made);
  }
  return segmenters.get(lang);
}

/** The sentences of a page of a book: { range, text, lang, isLast }, where the last is that of its paragraph. `lang` is the book's own, for pages that don't say. */
export function* sentencesIn(doc, lang = "") {
  for (const paragraph of paragraphs(doc.body ?? doc.documentElement)) {
    const own = languageOf(paragraph.block) || lang, ends = [];
    let from = 0;
    for (const { index, segment } of segmenter(own).segment(paragraph.text.replace(/\s/g, " "))) {
      // “What?” said Alice, is one sentence, and Mr. Darcy is one person.
      if (index > from && !/^\p{Ll}/u.test(segment) && !SHORT.test(paragraph.text.slice(from, index))) ends.push([from, (from = index)]);
    }
    ends.push([from, paragraph.text.length]);
    for (const [start, end] of ends) {
      const range = rangeIn(paragraph, start, end), text = tidy(paragraph.text.slice(start, end));
      if (range && /[\p{L}\p{N}]/u.test(text)) yield { range, text, lang: own, isLast: end === paragraph.text.length };
    }
  }
}

/** In seconds: "0:01:02.5", "62.5s", "62500ms" or "62.5". */
function seconds(clock) {
  const [, number, unit] = clock?.trim().match(/^([\d.]+)(h|min|s|ms)$/) ?? [];
  if (unit) return Number(number) * { h: 3600, min: 60, s: 1, ms: 0.001 }[unit];
  return clock ? clock.split(":").reduce((sum, part) => sum * 60 + Number(part), 0) : null;
}

const read = new WeakMap();
/** What a narrator has read of a chapter: [{ id, src, begin, end }], where `id` is what it is called on the page. Null when nothing has. */
function narrationOf(book, index) {
  const { mediaOverlay, id: page } = book.sections[index] ?? {};
  if (!mediaOverlay || !book.loadText) return null;
  if (!read.has(mediaOverlay)) read.set(mediaOverlay, (async () => {
    const doc = new DOMParser().parseFromString((await book.loadText(mediaOverlay.href)) ?? "", "application/xml"), root = "book:/";
    const target = (node) => new URL(node.getAttribute("src"), root + encodeURI(mediaOverlay.href)), path = ({ pathname }) => decodeURI(pathname).replace(/^\//, "");
    return [...doc.getElementsByTagNameNS("*", "par")].flatMap((par) => {
      const [text] = par.getElementsByTagNameNS("*", "text"), [audio] = par.getElementsByTagNameNS("*", "audio");
      if (!text?.getAttribute("src") || !audio?.getAttribute("src") || path(target(text)) !== page) return [];
      return [{ id: decodeURIComponent(target(text).hash.slice(1)), src: path(target(audio)), begin: seconds(audio.getAttribute("clipBegin")) ?? 0, end: seconds(audio.getAttribute("clipEnd")) }];
    });
  })().catch((e) => (console.warn("The narration of a chapter couldn’t be read", e), [])));
  return read.get(mediaOverlay);
}

/** What is said of a chapter, one piece at a time: the sentences, or what the narrator read, each with its `clip` of the sound. */
async function saidIn(view, index, doc, lang) {
  const { sections } = view.book;
  if (!sections.some((s) => s.mediaOverlay)) return [...sentencesIn(doc, lang)];
  return ((await narrationOf(view.book, index)) ?? []).flatMap(({ id, ...clip }) => {
    const el = doc.getElementById(id), range = doc.createRange();
    if (!el) return [];
    range.selectNodeContents(el);
    return [{ range, text: tidy(el.textContent), lang: languageOf(el) || lang, isLast: false, clip }];
  });
}

/** The whole book as sentences, one chapter at a time: { section, sentences: [{ text, lang, isLast, place, fraction, clip }] }. */
export async function* sentencesOf(view, from = 0) {
  const { sections } = view.book, shares = view.getSectionFractions(), lang = view.language?.canonical ?? "";
  for (let section = from; section < sections.length; section++) {
    if (!sections[section].createDocument || sections[section].linear === "no") continue;
    const all = await saidIn(view, section, await sections[section].createDocument(), lang), share = (shares[section + 1] ?? 1) - (shares[section] ?? 0);
    const length = all.reduce((sum, { text }) => sum + text.length, 0) || 1;
    let before = 0;
    yield { section, sentences: all.map(({ range, text, lang, isLast, clip }) => {
      const fraction = Math.min(1, (shares[section] ?? 0) + (before / length) * share);
      before += text.length;
      range.collapse(true);
      return { text, lang, isLast, place: view.getCFI(section, range), fraction, clip };
    }) };
  }
}

/** The lines on a page as they are broken now. */
function* linesIn(doc, isShown) {
  let line = null;
  const isVertical = doc.defaultView.getComputedStyle(doc.body).writingMode.startsWith("vertical");
  const across = (r) => (isVertical ? [r.left, r.right] : [r.top, r.bottom]);
  const isSame = (a, b) => Math.min(a[1], b[1]) - Math.max(a[0], b[0]) > Math.min(a[1] - a[0], b[1] - b[0]) / 2;
  for (const { nodes } of paragraphs(doc.body)) {
    const own = doc.createRange();
    own.setStart(nodes[0], 0);
    own.setEnd(nodes.at(-1), nodes.at(-1).length);
    if (![...own.getClientRects()].some(isShown)) continue;
    if (line) yield line.range;
    line = null;
    for (const node of nodes) {
      for (const { index, 0: word } of node.data.matchAll(/\S+/g)) {
        const part = doc.createRange();
        const take = (from, to) => {
          part.setStart(node, from);
          part.setEnd(node, to);
          return [...part.getClientRects()].filter((r) => r.width > 0 && r.height > 0);
        };
        const pieces = [];
        const rects = take(index, index + word.length);
        if (rects.length < 2 || rects.every((r) => isSame(across(r), across(rects[0])))) pieces.push([index, index + word.length, rects[0]]);
        else {
          // A word that is divided, or text without spaces between the words.
          for (let at = index; at < index + word.length; at++) {
            const [rect] = take(at, at + 1), last = pieces.at(-1);
            if (last && (!rect || (last[2] && isSame(across(rect), across(last[2]))))) last[1] = at + 1;
            else pieces.push([at, at + 1, rect]);
          }
        }
        for (const [from, to, rect] of pieces) {
          if (!rect) continue;
          if (!line || !isSame(across(rect), line.at)) {
            if (line) yield line.range;
            line = { range: doc.createRange() };
            line.range.setStart(node, from);
          }
          line.at = across(rect);
          line.range.setEnd(node, to);
        }
      }
    }
  }
  if (line) yield line.range;
}

/** Lets everything but a passage fade. `styles` must have `DIM`. */
export function light(doc, range) {
  const { CSS, Highlight } = doc.defaultView ?? {};
  if (!CSS?.highlights) return;
  if (!range) return void CSS.highlights.delete("dim");
  const before = doc.createRange(), after = doc.createRange();
  before.selectNodeContents(doc.body);
  before.setEnd(range.startContainer, range.startOffset);
  after.selectNodeContents(doc.body);
  after.setStart(range.endContainer, range.endOffset);
  CSS.highlights.set("dim", new Highlight(before, after));
}
export const DIM = (colour) => `::highlight(dim) { color: color-mix(in srgb, ${colour} 32%, transparent); }`;

/** In a minute, as foliate guesses it: letters in the file, with everything that isn't shown. */
const LETTERS = 1600;
/** In milliseconds: a page or a passage with hardly any words is still looked at. And whoever has touched nothing for an hour has fallen asleep. */
const LEAST = { page: 4000, passage: 1200 }, ASLEEP = 3_600_000;

/**
 * One line, sentence or paragraph at a time. `step` goes to the next, and answers false when there are no more on the page: then it
 * is the page that should be turned.
 */
export class Guide {
  kind = "off";
  #view;
  #doc = null;
  #units = [];
  #at = -1;
  /** Where a new page is begun: at its end when one came backwards. */
  #way = 1;
  #hasStepped = false;
  /** The sentence read aloud: { section, index, go(range) }. */
  #aloud = null;
  /** The sentences of the page it is on. */
  #spoken = { doc: null, ranges: [] };
  /** Goes on without a hand on the page: { pace, turn(), isResting() }. */
  #free = null;
  #timer = 0;
  #frame = 0;
  #touched = 0;
  /** When it last turned the page by itself. */
  #turned = 0;
  #isTurning = false;
  constructor(view) {
    this.#view = view;
  }
  /**
   * Goes on by itself. `pace` is how many times longer than foliate's guess the reader takes, `turn` goes to the next line or page, and
   * while `isResting` nothing happens. Without anything it stops.
   */
  handsFree(free) {
    this.#free = free ?? null;
    this.#touched = performance.now();
    this.#wait();
  }
  /** How long it takes to read what is lit now, or else the page, in milliseconds. A page with nothing to light is looked at as a whole. */
  get #isPage() {
    return this.kind === "off" || !this.#units.length;
  }
  #time() {
    const { doc, index } = this.#content ?? {}, range = this.#isPage ? this.#view.lastLocation?.range : this.#units[this.#at]?.range;
    if (!doc?.body || !range) return 0;
    const all = doc.body.textContent.length || 1, whole = this.#view.book.sections[index]?.size || all;
    return ((range.toString().length / all) * whole * this.#free.pace * 60_000) / LETTERS;
  }
  get #isHeld() {
    if (this.#free.isResting?.()) this.#touched = performance.now() + 1;
    return document.hidden || this.#touched > performance.now() || this.#content?.doc.getSelection()?.isCollapsed === false || performance.now() - this.#touched > ASLEEP;
  }
  #wait() {
    clearTimeout(this.#timer);
    cancelAnimationFrame(this.#frame);
    if (!this.#free || this.#aloud || !this.#content) return;
    if (this.#view.renderer.scrolled && this.kind === "off") return this.#glide();
    // Only the time the page can be read counts.
    let left = Math.max(this.#isPage ? LEAST.page : LEAST.passage, this.#time());
    const go = (passed) => {
      if (!this.#isHeld) left -= passed;
      if (left <= 0) return this.#turn();
      const next = Math.min(left, 500);
      this.#timer = setTimeout(go, next, next);
    };
    go(0);
  }
  #turn() {
    this.#isTurning = true;
    this.#turned = performance.now();
    this.#free.turn();
    this.#isTurning = false;
  }
  /** Text that runs down the screen runs on slowly. At the end of a chapter there is time to read the last of it. */
  #glide() {
    const { renderer } = this.#view, speed = renderer.size / Math.max(LEAST.page, this.#time()), way = Math.sign(renderer.containerPosition) || (getComputedStyle(this.#content.doc.body).writingMode === "vertical-rl" ? -1 : 1);
    let at = renderer.containerPosition, before = performance.now(), told = before;
    const run = (now) => {
      this.#frame = requestAnimationFrame(run);
      const passed = Math.min(100, now - before), here = renderer.containerPosition;
      before = now;
      // A finger has moved it meanwhile.
      if (Math.abs(here - at) > 2) this.#touched = now;
      if (this.#isHeld || Math.abs(here - at) > 2) return void (at = here);
      const left = renderer.viewSize - renderer.end;
      // foliate only tells of a new place when the page stands still, or when it is asked to turn.
      if (left > 20 && now - told > 2000) return void ((told = this.#turned = now), renderer.next(1));
      if (left > 2) return void (renderer.containerPosition = at += way * speed * passed);
      cancelAnimationFrame(this.#frame);
      this.#timer = setTimeout(() => (this.#isHeld ? this.#wait() : this.#turn()), (renderer.size / speed) * 0.7);
    };
    this.#frame = requestAnimationFrame(run);
  }
  get #content() {
    return this.#view.isFixedLayout ? null : this.#view.renderer.getContents?.()[0];
  }
  /** Whether something is on the page one sees, and not on those beside it. */
  #isShown(doc) {
    const frame = doc.defaultView.frameElement.getBoundingClientRect(), page = this.#view.renderer.getBoundingClientRect();
    return (r) => {
      const x = frame.left + (r.left + r.right) / 2, y = frame.top + (r.top + r.bottom) / 2;
      return r.width > 0 && r.height > 0 && x > page.left && x < page.right && y > page.top && y < page.bottom;
    };
  }
  #all(doc, kind) {
    const shown = this.#isShown(doc);
    const ranges = kind === "line" ? [...linesIn(doc, shown)] : kind === "paragraph" ? [...paragraphs(doc.body)].map((p) => rangeIn(p, 0, p.text.length)) : [...sentencesIn(doc)].map((s) => s.range);
    return ranges.map((range, index) => ({ range, index })).filter(({ range }) => [...range.getClientRects()].some(shown));
  }
  set(kind) {
    if (this.kind === kind) return;
    this.kind = kind;
    this.#at = -1;
    this.settle();
  }
  /** The page has been turned or set again. */
  settle() {
    // Turned by a hand, unless it was done here a moment ago.
    if (performance.now() - this.#turned > 3000) this.#touched = performance.now();
    this.#settle();
    this.#wait();
  }
  #settle() {
    const { doc, index } = this.#content ?? {};
    if (!doc?.body) return;
    if (this.#aloud) {
      if (this.#aloud.section === index) this.#follow();
      else light(doc, null);
      return;
    }
    if (this.kind === "off") return void light(doc, null);
    // The same page set in another way keeps its passage, if it is still there.
    const old = this.#doc === doc && this.#hasStepped ? this.#units[this.#at]?.range : null;
    this.#doc = doc;
    this.#units = this.#all(doc, this.kind);
    const same = old ? this.#units.findIndex(({ range }) => range.comparePoint(old.startContainer, old.startOffset) === 0) : -1;
    this.#hasStepped = same >= 0;
    this.#at = same >= 0 ? same : this.#way < 0 ? this.#units.length - 1 : 0;
    light(doc, this.#units[this.#at]?.range ?? null);
  }
  step(way) {
    if (!this.#isTurning) this.#touched = performance.now();
    if (this.kind === "off" || this.#aloud || !this.#units[this.#at + way]) {
      this.#way = way;
      return false;
    }
    [this.#way, this.#hasStepped] = [1, true];
    light(this.#doc, this.#units[(this.#at += way)].range);
    this.#wait();
    return true;
  }
  /** The first sentence that begins on the page: { section, index }, as in `sentencesOf`. */
  async first() {
    // Pages that are pictures with words on them are read from the top.
    if (this.#view.isFixedLayout) return { section: this.#view.lastLocation?.section?.current ?? 0, index: 0 };
    const { doc, index: section } = this.#content ?? {};
    if (!doc?.body) return null;
    const shown = this.#isShown(doc), all = (await saidIn(this.#view, section, doc)).map(({ range }, index) => ({ range, index })), units = all.filter(({ range }) => [...range.getClientRects()].some(shown));
    if (!units.length) {
      // Nothing is said on the page, such as one with a picture. Then it is what comes after.
      const page = this.#view.lastLocation?.range, next = page?.startContainer.ownerDocument === doc ? all.find(({ range }) => range.compareBoundaryPoints(Range.START_TO_START, page) >= 0) : all[0];
      return next ? { section, index: next.index } : { section: section + 1, index: 0 };
    }
    const begins = units.find(({ range }) => {
      const rect = [...range.getClientRects()].find((r) => r.width > 0 && r.height > 0);
      return rect && shown(rect);
    });
    return { section, index: (begins ?? units[0]).index };
  }
  /** Follows a sentence that is read aloud, to another page or chapter if it is there. `null` when the reading is over. */
  async follow(sentence) {
    this.#aloud = sentence;
    if (this.#view.isFixedLayout) {
      if (sentence && !this.#view.renderer.getContents().some(({ index }) => index === sentence.section)) await this.#view.goTo(sentence.section);
      return;
    }
    if (!sentence) return this.settle();
    // The voice turns the pages now.
    clearTimeout(this.#timer);
    cancelAnimationFrame(this.#frame);
    if (this.#content?.index !== sentence.section) await this.#view.renderer.goTo({ index: sentence.section, anchor: () => 0 });
    if (this.#aloud === sentence) await this.#follow();
  }
  async #follow() {
    const { doc, index } = this.#content ?? {}, now = this.#aloud;
    if (!doc?.body || index !== now.section) return;
    if (this.#spoken.doc !== doc) {
      const ranges = (await saidIn(this.#view, index, doc)).map((s) => s.range);
      if (this.#aloud !== now || this.#content?.doc !== doc) return;
      this.#spoken = { doc, ranges };
    }
    const range = this.#spoken.ranges[now.index];
    if (!range) return;
    light(doc, range);
    const rects = [...range.getClientRects()].filter((r) => r.width > 0 && r.height > 0), shown = this.#isShown(doc);
    if (now.isHere || !rects[0]) return;
    // Only once: the reader may turn the page meanwhile.
    now.isHere = true;
    if (!shown(rects[0]) || (this.#view.renderer.scrolled && !rects.every(shown))) await now.go(range);
  }
}

const SIGN = /^[\s[(]*(\d{1,4}|[ivxlc]{1,6}|[a-z*†‡§¶#]{1,3}|[↩↑^←]\ufe0e?)[\s\]).:]*$/iu;
const isRaised = (el) => el.localName === "sup" || /super|top/.test(el.ownerDocument.defaultView?.getComputedStyle(el).verticalAlign ?? "");

/**
 * What a small number in the text stands for: { text: [paragraph], target }. Nothing for a link that is something else, or for a note
 * too long to be shown by itself; then the link is followed.
 */
export async function noteBehind(book, a, href) {
  const kind = kinds(a);
  if (/backlink/.test(kind)) return null;
  const isNote = /\b(doc-)?(noteref|biblioref|glossref)\b/.test(kind);
  if (!isNote && !(SIGN.test(a.textContent) && (isRaised(a) || isRaised(a.parentElement) || (a.children.length === 1 && isRaised(a.children[0]))))) return null;
  const { index, anchor } = (await book.resolveHref(href)) ?? {};
  const doc = await book.sections[index]?.createDocument?.();
  const found = doc && anchor?.(doc);
  let el = found?.startContainer ? found.startContainer.parentElement : found;
  if (!el?.closest) return null;
  // A place may be marked by an empty link in front of the note.
  while (/^(a|span|sup|sub|em|strong|i|b|small)$/.test(el.localName) && el.parentElement) el = el.parentElement;
  el = el.closest("aside, li, dd") ?? el;
  if (el === doc.body || /^(h\d|section|article|body)$/.test(el.localName) && !/note/.test(kinds(el))) return null;
  for (const link of el.querySelectorAll("a[href], sup")) if (SIGN.test(link.textContent) || /backlink/.test(kinds(link))) link.remove();
  const text = [...paragraphs(el)].map((p) => tidy(p.text)).filter(Boolean);
  const sign = a.textContent.replace(/[^\p{L}\p{N}*†‡§]/gu, "");
  if (sign && text[0]?.replace(/^[[(]/, "").startsWith(sign)) text[0] = text[0].replace(/^[[(]/, "").slice(sign.length).replace(/^[\s\]).:]+/, "") || text[0];
  if (text[0]) text[0] = text[0].replace(/^[\])}.:,;]+\s*/, "");
  const all = text.join(" ");
  return all && all.length < 3000 ? { text, target: href } : null;
}

/** A picture in the text that can be shown larger, or null. `fills` when it is all there is on the page, so presses on it still turn it. */
export function pictureAt(target) {
  const src = target.localName === "img" ? target.currentSrc || target.src : target.localName === "image" ? target.href?.baseVal : null;
  if (!src || !target.ownerDocument.body) return null;
  const { width, height } = target.getBoundingClientRect(), page = target.ownerDocument.defaultView.innerHeight;
  // A smaller one is an ornament, or a letter that isn't in the typeface.
  return Math.min(width, height) < 64 ? null : { src: new URL(src, target.baseURI).href, alt: (target.getAttribute("alt") ?? "").trim(), fills: height > page * 0.7 };
}
