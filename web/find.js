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

/** The text of a page of a book, the nodes it is in, and where in it each of them begins. */
function textIn(doc) {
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
  return { text, nodes, starts };
}

/** The same in a page of a book. Each has its place as a range. */
export function* findIn(doc, query) {
  const { text, nodes, starts } = textIn(doc);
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

/** How much of a book a Kindle counts as one, and how few letters may begin or end inside a word. */
const COUNTED = 150, LONG = 12;

/**
 * Finds where in the book some passages are, such as those from a Kindle: { index, place, label, fraction } for each that is there.
 * Each is { text, at }, where `at` is how far into the book the Kindle counted. That tells which one it is, when the words are there
 * more than once.
 */
export async function* placesOf(view, passages) {
  const { sections } = view.book, shares = view.getSectionFractions(), wanted = passages.map(({ text }) => letters(text)), found = passages.map(() => []);
  for (const [section, { createDocument, linear }] of sections.entries()) {
    if (!createDocument || linear === "no") continue;
    const { text } = textIn(await sections[section].createDocument()), begins = new Set(), ends = new Set(), before = shares[section] ?? 0, share = (shares[section + 1] ?? 1) - before;
    let whole = "";
    for (const [word] of text.matchAll(/[\p{L}\p{N}\p{M}'’\u00ad]+/gu)) {
      begins.add(whole.length);
      whole += letters(word);
      ends.add(whole.length);
    }
    for (const [index, all] of wanted.entries()) {
      // "Ear" isn't in "Tears". Chinese and Japanese have no spaces between the words.
      const isLoose = all.length >= LONG || /\p{Lo}/u.test(all);
      for (let at = all ? whole.indexOf(all) : -1; at >= 0; at = whole.indexOf(all, at + 1)) {
        const isWhole = begins.has(at) && ends.has(at + all.length);
        if (isWhole || isLoose) found[index].push({ section, at, isWhole, fraction: before + (at / whole.length) * share });
      }
    }
  }
  const known = found.flatMap((all, index) => (all.length === 1 && passages[index].at ? [{ at: passages[index].at, fraction: all[0].fraction }] : []));
  const speeds = known.map(({ at, fraction }) => fraction / at).sort((a, b) => a - b), speed = speeds[speeds.length >> 1] || COUNTED / (sections.reduce((sum, { size, linear }) => sum + (linear === "no" ? 0 : (size ?? 0)), 0) || Infinity);
  const guess = (at) => {
    const near = known.reduce((best, one) => (Math.abs(one.at - at) < Math.abs(best.at - at) ? one : best), { at: 0, fraction: 0 });
    return near.fraction + (at - near.at) * speed;
  };
  const chosen = found.flatMap((all, index) => {
    const whole = all.filter((one) => one.isWhole), some = whole.length ? whole : all, near = guess(passages[index].at || 0);
    return some.length ? [{ index, ...some.reduce((best, one) => (Math.abs(one.fraction - near) < Math.abs(best.fraction - near) ? one : best)) }] : [];
  });
  for (const section of new Set(chosen.map((one) => one.section))) {
    const doc = await sections[section].createDocument();
    for (const { index, at, fraction } of chosen.filter((one) => one.section === section)) {
      // Another edition may have set the quotation marks or the dashes in another way, so the letters count.
      const range = lettersIn(doc, at, at + wanted[index].length, passages[index].text);
      if (range) yield { index, place: view.getCFI(section, range), label: view.getProgressOf(section, range).tocItem?.label?.trim() ?? "", fraction };
    }
  }
}

/** The words from one letter to another, when only letters and numbers are counted. The signs at the ends of `passage` come along if they are there. */
function lettersIn(doc, from, to, passage) {
  const range = doc.createRange(), [, first, last] = lower(passage.trim()).match(/^([^\p{L}\p{N}]*).*?([^\p{L}\p{N}]*)$/su);
  let count = 0, hasStarted = false;
  for (const node of textIn(doc).nodes) {
    const own = letters(node.data).length;
    if (count + own <= from) {
      count += own;
      continue;
    }
    const text = lower(node.data);
    let at = 0;
    for (const c of node.data) {
      const n = letters(c).length;
      if (n && !hasStarted && count + n > from) {
        range.setStart(node, first && text.slice(0, at).endsWith(first) ? at - first.length : at);
        hasStarted = true;
      }
      at += c.length;
      count += n;
      if (n && count >= to) return (range.setEnd(node, last && text.startsWith(last, at) ? at + last.length : at), range);
    }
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
