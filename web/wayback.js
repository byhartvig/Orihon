/**
 * What helps one who has been away from a book for long: the last that was read, and who was there. All of it is the book's own words,
 * and nothing that comes after the place.
 */
import { languageOfBook } from "./bilingual.js";

const BLOCKS = "h1, h2, h3, h4, h5, h6, p, li, blockquote, dd, pre, div";
const tidy = (text) => text.replace(/\s+/g, " ").trim();
/** Written large without being anybody. */
const NOBODY = /^(I|I['’]\w+|Mr|Mrs|Ms|Miss|Dr|Sir|Lady|Lord|God|Lord God|Chapter|(Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day|January|February|March|April|May|June|July|August|September|October|November|December|Christmas|Easter|English|Englishm[ae]n|French|Frenchm[ae]n|German|Germans|Latin|Greek|American|Americans|Italian|Spanish|Danish|Russian|Roman|Romans|European|Europe|England|France|Germany|America|OK|TV)$/;

/** The paragraphs from one place to another. */
async function paragraphs(view, from, to) {
  const start = view.resolveNavigation(from), end = view.resolveNavigation(to), found = [];
  const edge = (doc, anchor) => {
    const at = anchor(doc);
    if (at?.startContainer) return at;
    const range = doc.createRange();
    range.setStartBefore(at);
    return range;
  };
  for (let index = start.index; index <= end.index; index++) {
    const section = view.book.sections[index];
    if (!section?.createDocument || section.linear === "no") continue;
    const doc = await section.createDocument();
    const first = index === start.index ? edge(doc, start.anchor) : null, last = index === end.index ? edge(doc, end.anchor) : null;
    for (const block of doc.body?.querySelectorAll(BLOCKS) ?? []) {
      if (block.querySelector(BLOCKS)) continue;
      const own = doc.createRange();
      own.selectNodeContents(block);
      if (first) {
        if (own.comparePoint(first.startContainer, first.startOffset) > 0) continue;
        if (own.isPointInRange(first.startContainer, first.startOffset)) own.setStart(first.startContainer, first.startOffset);
      }
      if (last) {
        if (own.comparePoint(last.startContainer, last.startOffset) < 0) return found;
        if (own.isPointInRange(last.startContainer, last.startOffset)) own.setEnd(last.startContainer, last.startOffset);
      }
      const text = tidy(own.toString());
      if (text) found.push({ text, isTitle: /^h/i.test(block.localName) });
    }
  }
  return found;
}

/** The last sentences before the place, as many as there is room for. */
function lastWords(texts, language) {
  const sentences = [], cut = new Intl.Segmenter(language || "en", { granularity: "sentence" });
  let length = 0;
  for (const { text, isTitle } of texts.toReversed()) {
    // Stars between two scenes, or the name of the chapter one had just come to.
    if (isTitle || !/[\p{L}\p{N}]/u.test(text)) {
      if (sentences.length) break;
      continue;
    }
    for (const { segment } of [...cut.segment(text)].reverse()) {
      // "Why?" asked Alice: the second half is nothing without the first.
      const isHalf = /^\p{Ll}/u.test(sentences.at(-1) ?? "");
      if (sentences.length && !isHalf && (length + segment.length > 300 || sentences.length === 3)) return sentences.reverse().join(" ");
      // The page ended in the middle of it.
      sentences.push(segment.trim() + (sentences.length || /[^\p{L}\p{N},;\s]\s*$/u.test(segment) ? "" : " …"));
      length += segment.length;
    }
  }
  return sentences.reverse().join(" ");
}

/** Those who are named in the scene, the most often first. In German all nouns are written large, so there nobody can be told from a thing. */
function names(texts, language) {
  if (/^de\b/i.test(language)) return [];
  const all = texts.filter((t) => !t.isTitle).map((t) => t.text).join("\n"), count = new Map();
  // Only inside a sentence, for every word is written large where one begins.
  for (const [, name] of all.matchAll(/(?<=[\p{Ll},;]['’”"]? )((?:\p{Lu}\p{Ll}[\p{L}\-]*)(?: \p{Lu}\p{Ll}[\p{L}\-]*){0,2})/gu)) if (!NOBODY.test(name)) count.set(name, (count.get(name) ?? 0) + 1);
  const isAlsoSmall = (name) => new RegExp(`(?<!\\p{L})${name.toLowerCase()}(?!\\p{L})`, "u").test(all);
  const found = [...count].filter(([name, n]) => n > 1 && !isAlsoSmall(name)).sort((a, b) => b[1] - a[1]).map(([name]) => name);
  // "Hatter" says no more than "Mad Hatter".
  return found.filter((name) => !found.some((other) => other !== name && ` ${other} `.includes(` ${name} `))).slice(0, 5);
}

export async function wayBack(view, scene, place) {
  const texts = await paragraphs(view, scene, place), language = languageOfBook(view.book);
  return { last: lastWords(texts, language), names: names(texts, language) };
}
