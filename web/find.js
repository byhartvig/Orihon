/** Finding words in a book. Case, accents, the kind of quotation mark and how the lines are broken make no difference. The same file is in the app Orihon. */
const SAME = { "‘": "'", "’": "'", "“": '"', "”": '"', "–": "-", "—": "-" };
const lower = (text) => {
  const small = text.toLowerCase();
  // A few letters become two, and then the places would be wrong.
  return (small.length === text.length ? small : text.replace(/./gs, (c) => (c.toLowerCase().length === c.length ? c.toLowerCase() : c))).replace(/[‘’“”–—]/g, (c) => SAME[c]);
};
const bare = (text) => text.replace(/[\u00c0-\u024f\u1e00-\u1eff]/g, (c) => c.normalize("NFD")[0]);
const tidy = (text) => text.replace(/\u00ad/g, "").replace(/\s+/g, " ");
const AROUND = 44;

/** Each place the words are in a text, with a little of what is around them. */
export function* matches(text, query) {
  const wanted = tidy(lower(query)).trim();
  if (!wanted) return;
  // "fur" also finds "für", but "für" only finds itself.
  const isBare = bare(wanted) === wanted, inside = isBare ? bare(lower(text)) : lower(text);
  const pattern = [...wanted].map((c) => (c === " " ? "\\s+" : c.replace(/[\\^$.*+?()[\]{}|/]/g, "\\$&"))).join("\u00ad*");
  for (const { index: start, 0: { length } } of inside.matchAll(new RegExp(pattern, "gu"))) {
    const end = start + length;
    const before = tidy(text.slice(Math.max(0, start - AROUND), start)).trimStart(), after = tidy(text.slice(end, end + AROUND * 2)).trimEnd();
    yield { start, end, before: start > AROUND ? before.replace(/^\S*\s/, "…") : before, match: tidy(text.slice(start, end)), after: end + AROUND * 2 < text.length ? after.replace(/[.,;:]?\s\S*$/, "…") : after };
  }
}

const BLOCKS = "p, div, li, h1, h2, h3, h4, h5, h6, blockquote, dt, dd, td, th, section, article, figure, body";

/** The same in a page of a book. Each has its place as a range. */
export function* findIn(doc, query) {
  const walker = doc.createTreeWalker(doc.body ?? doc.documentElement, NodeFilter.SHOW_TEXT, (node) => (node.parentElement?.closest("script, style, title") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT));
  const nodes = [], starts = [];
  let text = "", block = null;
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const own = node.parentElement?.closest(BLOCKS);
    // Two paragraphs are two words.
    if (own !== block && text) text += "\n";
    block = own;
    nodes.push(node);
    starts.push(text.length);
    text += node.data;
  }
  for (const { start, end, ...words } of matches(text, query)) {
    const first = starts.findLastIndex((s) => s <= start), last = starts.findLastIndex((s) => s < end);
    const range = doc.createRange();
    range.setStart(nodes[first], Math.min(start - starts[first], nodes[first].length));
    range.setEnd(nodes[last], Math.min(end - starts[last], nodes[last].length));
    yield { ...words, range };
  }
}

/** Everywhere in a book that foliate has opened. Each has a label, the name of its chapter, and a place to go to. */
export async function* findInBook(view, query) {
  for (const [index, section] of view.book.sections.entries()) {
    if (!section.createDocument) continue;
    const doc = await section.createDocument();
    for (const { range, ...words } of findIn(doc, query)) yield { ...words, label: view.getProgressOf(index, range).tocItem?.label?.trim() ?? "", target: view.getCFI(index, range) };
  }
}

/**
 * Where a name was met before this place: the first time and the last, as from `findInBook`. Nothing later in the book is told.
 * An ordinary word, which is written small, isn't looked for.
 */
export async function metBefore(view, name, place) {
  const { index: last, anchor } = view.resolveNavigation(place) ?? {}, wanted = name.replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "").replace(/['’]s$/, ""), hasSpaces = !/\p{Lo}/u.test(wanted), met = [];
  if (!(last >= 0) || !/^[\p{Lu}\p{Lo}]/u.test(wanted)) return met;
  for (let index = 0; index <= last; index++) {
    const section = view.book.sections[index];
    if (!section.createDocument || section.linear === "no") continue;
    const doc = await section.createDocument(), here = index === last ? anchor(doc) : null;
    for (const { range, ...words } of findIn(doc, wanted)) {
      if (here?.startContainer && range.compareBoundaryPoints(Range.START_TO_START, here) >= 0) break;
      const { startContainer: a, startOffset: from, endContainer: b, endOffset: to } = range;
      // "Ann" isn't met in "Anna".
      if (hasSpaces && (/\p{L}/u.test(a.data[from - 1] ?? "") || /\p{L}/u.test(b.data[to] ?? ""))) continue;
      met[met.length ? 1 : 0] = { ...words, label: view.getProgressOf(index, range).tocItem?.label?.trim() ?? "", target: view.getCFI(index, range) };
    }
  }
  return met;
}

/** The place of words that the server found in a part of the book, or null. It tells what is just before and after them, as they may be there more than once. */
export async function placeOf(view, { section, before, match, after }) {
  const doc = await view.book.sections[section]?.createDocument?.();
  if (!doc) return null;
  const alike = (a, b) => {
    let n = 0;
    while (n < a.length && a[n] === b[n]) n++;
    return n;
  };
  const back = (text) => [...tidy(text)].reverse(), wanted = back(before), next = [...tidy(after)];
  let best = null, most = -1;
  for (const f of findIn(doc, match)) {
    const score = alike(back(f.before), wanted) + alike([...f.after], next);
    if (score > most) [best, most] = [f.range, score];
  }
  return best && view.getCFI(section, best);
}

/** All the text of a book, for the server to look in: { section, label, text }, with a line for each paragraph. */
export async function* textsOf(view) {
  for (const [section, { createDocument }] of view.book.sections.entries()) {
    if (!createDocument) continue;
    const doc = await view.book.sections[section].createDocument(), range = doc.createRange();
    const walker = doc.createTreeWalker(doc.body ?? doc.documentElement, NodeFilter.SHOW_TEXT, (node) => (node.parentElement?.closest("script, style, title") ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT));
    let text = "", block = null, label = null;
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const own = node.parentElement?.closest(BLOCKS);
      if (own !== block && /\S/.test(node.data)) {
        block = own;
        range.selectNodeContents(node);
        const chapter = view.getProgressOf(section, range).tocItem?.label?.trim() ?? "";
        if (label !== null && chapter !== label && text) {
          yield { section, label, text };
          text = "";
        }
        label = chapter;
        if (text) text += "\n";
      }
      text += tidy(node.data);
    }
    if (text.trim()) yield { section, label: label ?? "", text };
  }
}

/** From which letter to which some words the server found are in a text, or null. Only letters and numbers count, since a word may be divided at the end of a line. */
export function lettersOf(text, { before, match, after }) {
  const whole = letters(text), around = [letters(before), letters(match), letters(after)], at = whole.indexOf(around.join("")), first = at < 0 ? whole.indexOf(around[1]) : at + around[0].length;
  if (first < 0 || !around[1]) return null;
  let count = 0, start = -1, i = 0;
  for (const c of text) {
    const n = letters(c).length;
    if (n && start < 0 && count + n > first) start = i;
    i += c.length;
    count += n;
    if (n && count >= first + around[1].length) return [start, i];
  }
  return null;
}

const letters = (text) => bare(lower(text)).replace(/[^\p{L}\p{N}]/gu, "");

/** Finds where in the book some passages are, such as those from a Kindle: { index, place, label, fraction } for each that is there. */
export async function* placesOf(view, texts) {
  const { sections } = view.book, shares = view.getSectionFractions(), left = new Map(texts.map((text, index) => [index, letters(text)]).filter(([, all]) => all));
  for (const [section, { createDocument, linear }] of sections.entries()) {
    if (!left.size) return;
    if (!createDocument || linear === "no") continue;
    const doc = await sections[section].createDocument(), whole = letters((doc.body ?? doc.documentElement).textContent);
    for (const [index, all] of left) {
      const at = whole.indexOf(all);
      if (at < 0) continue;
      // Another edition may have set the quotation marks or the dashes in another way, so the letters count.
      const range = lettersIn(doc, at, at + all.length);
      if (!range) continue;
      left.delete(index);
      const before = shares[section] ?? 0, share = (shares[section + 1] ?? 1) - before;
      yield { index, place: view.getCFI(section, range), label: view.getProgressOf(section, range).tocItem?.label?.trim() ?? "", fraction: before + (at / whole.length) * share };
    }
  }
}

/** The words from one letter to another, when only letters and numbers are counted. */
function lettersIn(doc, from, to) {
  const walker = doc.createTreeWalker(doc.body ?? doc.documentElement, NodeFilter.SHOW_TEXT), range = doc.createRange();
  let count = 0, hasStarted = false;
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const own = letters(node.data).length;
    if (count + own > from) {
      let at = 0;
      for (const c of node.data) {
        const n = letters(c).length;
        if (n && !hasStarted && count + n > from) (range.setStart(node, at), (hasStarted = true));
        at += c.length;
        count += n;
        if (n && count >= to) return (range.setEnd(node, at), range);
      }
    } else count += own;
  }
  return null;
}

/** Marks the words one went to, and lets the mark fade when the eye has found them. */
export function showFound(view, target) {
  const content = view.isFixedLayout ? null : view.renderer.getContents()[0], { index, anchor } = view.resolveNavigation(target) ?? {};
  if (!content?.overlayer || content.index !== index) return;
  const { overlayer, doc } = content;
  overlayer.add("found", anchor(doc), (rects) => {
    const group = document.createElementNS("http://www.w3.org/2000/svg", "g");
    group.setAttribute("fill", doc.defaultView.getComputedStyle(doc.body).color);
    for (const { left, top, width, height } of rects) {
      if (width < 0.5) continue;
      const rect = document.createElementNS("http://www.w3.org/2000/svg", "rect");
      for (const [name, value] of Object.entries({ x: left - 3, y: top - 1, width: width + 6, height: height + 2, rx: 5 })) rect.setAttribute(name, value);
      group.append(rect);
    }
    group.style.opacity = 0;
    group.animate([{ opacity: 0.2 }, { opacity: 0.2, offset: 0.75 }, { opacity: 0 }], 3200);
    return group;
  });
  setTimeout(() => overlayer.remove("found"), 3300);
}
