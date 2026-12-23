/**
 * What a reader leaves in a book: bookmarks, and lines under words. The same file is in the app Orihon.
 */
import { collapse, compare } from "./foliate/epubcfi.js";

/** Whether a place is on the pages one can see. */
export function isHere(view, place) {
  const { renderer } = view, { cfi, section } = view.lastLocation, first = collapse(cfi);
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
 * The letter at a saved place. The place itself may be the space where one page ends, or the point before a paragraph, while the
 * letter after it is on the page that was left.
 */
export function letterAt(place) {
  if (!place?.collapsed) return place;
  const { startContainer: at, startOffset } = place, isText = at.nodeType === Node.TEXT_NODE;
  const next = isText ? at : at.childNodes?.[startOffset];
  if (!next) return place;
  const walker = next.ownerDocument.createTreeWalker(next.ownerDocument.body ?? next.getRootNode(), NodeFilter.SHOW_TEXT);
  walker.currentNode = next;
  let node = next.nodeType === Node.TEXT_NODE ? next : walker.nextNode(), from = isText ? startOffset : 0, to = -1;
  for (; node && (to = node.data.slice(from).search(/\S/)) < 0; node = walker.nextNode()) from = 0;
  if (!node) return place;
  const letter = place.cloneRange();
  letter.setStart(node, from + to);
  letter.setEnd(node, from + to + 1);
  return letter;
}

/** The pieces of text in a range. What is before and after it isn't gone through: a chapter may be a whole book. */
function* textIn(range) {
  const { startContainer: first, startOffset, commonAncestorContainer: root } = range;
  if (root.nodeType === Node.TEXT_NODE) return yield root;
  const walker = root.ownerDocument.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  walker.currentNode = first.childNodes[startOffset] ?? first;
  for (let node = walker.currentNode.nodeType === Node.TEXT_NODE ? walker.currentNode : walker.nextNode(); node; node = walker.nextNode()) {
    if (range.intersectsNode(node)) yield node;
    else if (range.comparePoint(node, 0) > 0) return;
  }
}

/** The words of a range as one line of text, with room between two paragraphs. */
export function wordsOf(range, most = Infinity) {
  const root = range?.commonAncestorContainer;
  if (!root) return "";
  if (root.nodeType === Node.TEXT_NODE) return range.toString().slice(0, most).replace(/\s+/g, " ").trim();
  let text = "", block = null;
  for (const node of textIn(range)) {
    if (text.length >= most) break;
    // The small numbers of notes are not among the words.
    if (node.parentElement.closest("sup a, a sup")) continue;
    const own = node.parentElement.closest(BLOCKS);
    if (own !== block || node.previousSibling?.nodeName.toLowerCase() === "br") text += " ";
    block = own;
    text += node.data.slice(node === range.startContainer ? range.startOffset : 0, node === range.endContainer ? range.endOffset : undefined);
  }
  return text.replace(/\s+/g, " ").trim();
}
const BLOCKS = "p, li, blockquote, dd, dt, h1, h2, h3, h4, h5, h6, td, th, pre, div, section, article, body";

/** The words of a range, line by line, without the boxes of the paragraphs around them. */
export function rows(range) {
  const doc = range.startContainer.ownerDocument, found = [];
  for (const node of textIn(range)) {
    if (!node.data.trim()) continue;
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
/** A line under the words. A fresh one is drawn as if by hand. */
export function stroke(range, color, isFresh) {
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

/** Draws every line again. The words have moved when their typeface has come, and on iOS while the app was away. */
export function redraw(view) {
  for (const { overlayer } of view?.renderer?.getContents?.() ?? []) overlayer?.redraw();
}

/**
 * The words that are selected, as something to keep: { place, text, before, after, chapter, fraction }. Nothing when no words are.
 * The selection is taken away.
 */
export function takeSelection(view) {
  const content = view && !view.isFixedLayout && view.renderer.getContents()[0], selection = content?.doc.getSelection();
  if (!selection?.rangeCount || selection.isCollapsed) return null;
  const range = selection.getRangeAt(0).cloneRange(), { doc, index } = content, { renderer } = view;
  selection.removeAllRanges();
  const text = wordsOf(range);
  if (!text) return null;
  const around = (start) => {
    const other = doc.createRange();
    other.selectNodeContents(doc.body);
    if (start) other.setEnd(range.startContainer, range.startOffset);
    else other.setStart(range.endContainer, range.endOffset);
    const words = wordsOf(other);
    return start ? words.slice(-400) : words.slice(0, 400);
  };
  // How far down the page it is, so that notes come in the order of the book.
  const [first] = rows(range), { fraction, tocItem, location: pages } = view.lastLocation;
  const across = renderer.scrolled || !first ? 0 : (first.left % renderer.size) / renderer.size, columns = renderer.columnCount ?? 1;
  const down = renderer.scrolled || !first ? 0 : (Math.floor(across * columns) + first.bottom / innerHeight) / columns;
  return { place: view.getCFI(index, range), text, before: around(true), after: around(false), chapter: tocItem?.label?.trim() ?? "", fraction: Math.min(1, (fraction || 0) + (Math.min(0.99, Math.max(0, down)) / (pages?.total || 1))) };
}
