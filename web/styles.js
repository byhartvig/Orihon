import { DIM } from "./along.js";
import { BILINGUAL } from "./bilingual.js";

/** How the text of a book is set. The same file is in the app Orihon. */
const PARAGRAPHS = "p, li, blockquote, dd";

/**
 * `look` is { size, font, bold, spaced, line, align, text, dark, turning, guide }. An empty font or align, and a line of 0, are the book's own.
 * `faces` is the @font-face rules for the typefaces. The first sheet goes before the book's, so the book decides when it says
 * something; the second goes after.
 */
export const styles = (faces, { size, font, bold, spaced, line, align, text, dark }) => [
  `${faces}
  html { font-family: "Literata", Georgia, serif; line-height: 1.55; } a { color: inherit; }`,
  // --theme-bg-color is what foliate paints behind the text. The paper is the page's, so the book's own is left out.
  `html { --theme-bg-color: transparent; background: none !important; color-scheme: ${dark ? "dark" : "light"}; color: ${text} !important; font-size: ${size}% !important; -webkit-text-size-adjust: none; }
  /* iOS only sends click events for elements that look pressable. */
  @media (hover: none) { html { cursor: pointer; } }
  body, body * { color: inherit !important; background-color: transparent !important; }
  ${font ? `html, body, body *:not(pre, code, pre *, code *) { font-family: ${font} !important; }` : ""}
  ${bold ? `${PARAGRAPHS} { font-weight: 600 !important; }` : ""}
  ${spaced ? `body, body *:not(pre, code, pre *, code *) { letter-spacing: 0.05em !important; word-spacing: 0.14em !important; }` : ""}
  ${line ? `${PARAGRAPHS} { line-height: ${line} !important; }` : ""}
  ${align ? `${PARAGRAPHS} { text-align: ${align}${align === "start" ? "; hyphens: manual !important; -webkit-hyphens: manual" : "; hyphens: auto !important; -webkit-hyphens: auto"} !important; }` : ""}
  pre { white-space: pre-wrap !important; overflow-wrap: anywhere; }
  ${dark ? "figure[data-at] img { filter: invert(1) hue-rotate(180deg); mix-blend-mode: screen !important; }" : ""}
  ${DIM(text)}${BILINGUAL}`,
];

/** A table or a formula that is wider than the page would lie across the next one. It is made smaller, and what is still too wide is moved with a finger. */
export function fitWidth(doc) {
  const wide = [...doc.querySelectorAll("table, math[display=block]")].filter((e) => !e.parentElement.closest("table"));
  if (!wide.length) return;
  let before = "";
  const fit = () => {
    // All that decides how wide they are.
    const now = [doc.body.clientWidth, doc.fonts.status, ...[doc.documentElement, ...wide.map((e) => e.querySelector("td") ?? e)].map((e) => {
      const { fontSize, fontFamily, fontWeight, letterSpacing, wordSpacing } = doc.defaultView.getComputedStyle(e);
      return [fontSize, fontFamily, fontWeight, letterSpacing, wordSpacing];
    })].join();
    if (now === before) return;
    before = now;
    for (const e of wide) {
      Object.assign(e.style, { zoom: "", display: "", overflowX: "", maxWidth: "" });
      const box = doc.defaultView.getComputedStyle(e.parentElement), room = (e.parentElement.getClientRects()[0]?.width ?? 0) - parseFloat(box.paddingLeft) - parseFloat(box.paddingRight);
      // One that goes on overleaf has a part on each page. A formula is as wide as the page however far it reaches.
      const parts = e.localName === "math" ? [...e.children].map((c) => c.getBoundingClientRect()) : [];
      const width = Math.max(parts.length ? Math.max(...parts.map((r) => r.right)) - Math.min(...parts.map((r) => r.left)) : 0, ...[...e.getClientRects()].map((r) => r.width));
      if (room < 50 || width <= room + 1) continue;
      const zoom = Math.max(0.45, room / width);
      e.style.zoom = zoom;
      if (room / width < zoom) Object.assign(e.style, { display: "block", overflowX: "auto", maxWidth: `${room / zoom}px` });
    }
  };
  const seen = new doc.defaultView.ResizeObserver(fit);
  for (const e of [doc.body, ...wide]) seen.observe(e);
  doc.fonts.addEventListener("loadingdone", fit);
}

/** Sizes in px and pt would otherwise ignore the chosen text size. */
export const scalable = (css) => css.replace(/(font-size\s*:\s*)([\d.]+)(px|pt)/gi, (_, name, n, unit) => `${name}${n / (unit.toLowerCase() === "px" ? 16 : 12)}rem`);
