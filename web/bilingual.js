/**
 * Puts a translation under each paragraph. The same file is in the app Orihon.
 *
 * The words are drawn by the style sheet from an attribute, in elements without any text that come last in the paragraph. So the places
 * in the book are the same with and without them, and they are never searched, underlined or read aloud.
 */
const BLOCKS = "p, li, blockquote, dd, dt, figcaption, h1, h2, h3, h4, h5, h6, div", BELOW = "bilingual-text";
/** How many letters are translated at a time: first the page one is on, and then more. */
const FIRST = 1200, MORE = 5000;

export const BILINGUAL = `
  ${BELOW} { display: block !important; margin: 0.25em 0 0.5em !important; font-size: 0.86em !important; font-style: normal !important; font-weight: 400 !important; text-indent: 0 !important; text-transform: none !important; opacity: 0.55; }
  ${BELOW} > i { font: inherit !important; }
  ${BELOW} > i::after { content: attr(data-said); }`;

const codeOf = (language) => {
  try {
    return new Intl.Locale(language).language;
  } catch {
    return "";
  }
};
/** The language a book is in, as it says itself. */
export const languageOfBook = (book) => [book.metadata?.language].flat().find((l) => codeOf(l)) ?? "";
/** The first of the reader's languages that isn't the book's. Null when there is none. */
export const languageFor = (book, languages) => (codeOf(languageOfBook(book)) && languages.find((l) => codeOf(l) && codeOf(l) !== codeOf(languageOfBook(book)))) || null;

function wordsIn(block) {
  const copy = block.cloneNode(true);
  for (const el of copy.querySelectorAll(`rt, rp, script, style, ${BELOW}`)) el.remove();
  const words = copy.textContent.replace(/\s+/g, " ").trim();
  return /\p{L}{2}/u.test(words) ? words : "";
}
const blocksOf = (doc) => [...doc.body.querySelectorAll(BLOCKS)].filter((block) => !block.querySelector(BLOCKS));

/** `translate(texts)` gives them in the other language, or null when it can't be done. */
export class Bilingual {
  #view;
  #translate = null;
  #language = "";
  #known = new Map();
  #isBusy = false;
  #failed = () => {};
  constructor(view) {
    this.#view = view;
    const { renderer } = view;
    // Heard before foliate itself. A page that begins in a translation is where the paragraph's own words end.
    renderer.addEventListener("relocate", ({ detail }) => (detail.range &&= ownRange(detail.range)), { capture: true });
    view.addEventListener("load", ({ detail: { doc } }) => this.#translate && this.#put(blocksOf(doc)));
  }
  /** Nothing takes it away. `failed` is told when it couldn't be done. */
  set(translate, language = "", failed = () => {}) {
    if (language !== this.#language) this.#known.clear();
    [this.#translate, this.#language, this.#failed] = [translate, language, failed];
    for (const { doc } of this.#view.renderer.getContents()) for (const el of doc.querySelectorAll(BELOW)) el.remove();
    if (translate) this.settle();
  }
  /** After the page has changed. */
  async settle() {
    if (this.#isBusy) return;
    this.#isBusy = true;
    try {
      for (let next, most = FIRST; this.#translate && (next = await this.#next(most)); most = MORE) {
        const translate = this.#translate, said = await translate(next.map(({ words }) => words));
        if (translate !== this.#translate) continue;
        if (!said) {
          const failed = this.#failed;
          this.set(null);
          return failed();
        }
        next.forEach(({ words }, i) => this.#known.set(words, said[i] ?? ""));
        this.#put(next.map(({ block }) => block));
      }
    } finally {
      this.#isBusy = false;
    }
  }
  /** What isn't translated yet, from the page on, then what is before it, and then the next chapter, so it is there when one comes to it. */
  async #next(most) {
    const [{ doc, index } = {}] = this.#view.renderer.getContents(), { sections } = this.#view.book;
    if (!doc) return null;
    const left = (doc) => blocksOf(doc).map((block) => ({ block, words: wordsIn(block) })).filter(({ words }) => words && !this.#known.has(words));
    let all = left(doc);
    const from = this.#view.lastLocation?.range?.startContainer;
    if (from?.ownerDocument === doc) {
      const isBefore = ({ block }) => block !== from && !block.contains(from) && block.compareDocumentPosition(from) & Node.DOCUMENT_POSITION_FOLLOWING;
      all = [...all.filter((b) => !isBefore(b)), ...all.filter(isBefore)];
    }
    if (!all.length) {
      const ahead = sections.slice(index + 1).find((s) => s.linear !== "no" && s.createDocument);
      if (ahead) all = left(await ahead.createDocument());
    }
    let length = 0;
    const some = all.filter(({ words }, i) => (length += words.length) <= most || !i);
    return some.length ? some : null;
  }
  #put(blocks) {
    for (const block of blocks) {
      const said = this.#known.get(wordsIn(block)), doc = block.ownerDocument;
      if (!said || block.querySelector(BELOW)) continue;
      const below = doc.createElement(BELOW);
      below.lang = this.#language;
      // In small pieces: foliate has to find something on every page that is there as a whole.
      below.append(...said.match(/.{1,40}(?:\s+|$)|.{1,40}/gsu).map((piece) => {
        const line = doc.createElement("i");
        line.setAttribute("data-said", piece);
        return line;
      }));
      block.append(below);
    }
  }
}

function ownRange(range) {
  const doc = range.startContainer.ownerDocument;
  const own = (node, offset) => {
    const below = (node.nodeType === 1 ? node : node.parentElement)?.closest(BELOW);
    if (!below) return [node, offset];
    const walker = doc.createTreeWalker(below.parentNode, NodeFilter.SHOW_TEXT);
    let last = null;
    while (walker.nextNode()) if (walker.currentNode.nodeValue.trim()) last = walker.currentNode;
    return last ? [last, last.length] : [below.parentNode, 0];
  };
  const start = own(range.startContainer, range.startOffset), end = own(range.endContainer, range.endOffset);
  if (start[0] === range.startContainer && end[0] === range.endContainer) return range;
  const made = doc.createRange();
  made.setStart(...start);
  made.setEnd(...end);
  return made;
}
