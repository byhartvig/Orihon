/**
 * Shows one epub and talks to the app. The app calls the functions on `window.reader`; everything that happens
 * here is sent back with `post`. See ReaderPage.swift for the other end.
 */
import { makeBook } from "./foliate/view.js";
import { collapse } from "./foliate/epubcfi.js";

const mount = document.getElementById("book");
const post = (type, body = {}) => window.webkit.messageHandlers.reader.postMessage({ type, ...body });
const failed = (e) => post("error", { message: String(e?.message ?? e) });

const FACES = [["Literata", "normal", "Literata"], ["Literata", "italic", "Literata-Italic"], ["Schibsted Grotesk", "normal", "SchibstedGrotesk"], ["Atkinson", "normal", "Atkinson"], ["Atkinson", "italic", "Atkinson-Italic"]]
  .map(([family, style, file]) => `@font-face { font-family: "${family}"; font-style: ${style}; font-weight: 200 900; src: url("${new URL(`/fonts/${file}.ttf`, location.href)}"); }`)
  .join("\n");

const PARAGRAPHS = "p, li, blockquote, dd";

/**
 * `look` is { size, font, bold, line, align, text, dark, turning }. An empty font or align, and a line of 0, are the book's own.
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
  ${align ? `${PARAGRAPHS} { text-align: ${align}${align === "start" ? "; hyphens: manual !important; -webkit-hyphens: manual" : "; hyphens: auto !important; -webkit-hyphens: auto"} !important; }` : ""}`,
];

let view, renderer;

/** Sizes in px and pt would otherwise ignore the chosen text size. */
const scalable = (css) => css.replace(/(font-size\s*:\s*)([\d.]+)(px|pt)/gi, (_, name, n, unit) => `${name}${n / (unit.toLowerCase() === "px" ? 16 : 12)}rem`);

const contents = (items) => (items ?? []).map((i) => ({ id: String(i.id ?? ""), label: i.label?.trim() ?? "", target: i.href ?? "", items: contents(i.subitems) }));

function turn(way) {
  post("turned");
  return way === "left" ? view.goLeft() : view.goRight();
}

/** Presses at the sides turn the page; in the middle they show or hide the app's controls. */
function presses(doc) {
  doc.addEventListener("click", (e) => {
    if (e.defaultPrevented || e.target.closest?.("a[href], button, input, audio, video") || !doc.getSelection().isCollapsed) return;
    const frame = doc.defaultView.frameElement;
    const box = frame?.getBoundingClientRect();
    const x = (frame ? box.left + (e.clientX * box.width) / frame.offsetWidth : e.clientX) / innerWidth;
    // After a touch, foliate settles the page in the next frame. Turning before that would be undone.
    if (x < 0.25) requestAnimationFrame(() => turn("left"));
    else if (x > 0.75) requestAnimationFrame(() => turn("right"));
    else post("middle");
  });
}

function moved({ detail: { reason } }) {
  const { cfi, fraction, tocItem, section, location: pages, time } = view.lastLocation;
  post("moved", {
    // One point rather than a range: that is what Audiobookshelf's apps save.
    location: collapse(cfi),
    fraction: Math.min(1, fraction || 0),
    chapter: tocItem?.label?.trim() ?? "",
    chapterId: String(tocItem?.id ?? ""),
    page: Math.min((pages?.current ?? 0) + 1, pages?.total ?? 1),
    pages: pages?.total ?? 1,
    minutesInChapter: Math.round(time?.section ?? 0),
    minutesInBook: Math.round(time?.total ?? 0),
    atEnd: view.isFixedLayout ? section?.current === view.book.sections.length - 1 : !!renderer.atEnd,
    // True when only the layout changed, as when the phone is folded: the reader is still at the same place.
    byLayout: reason === "anchor",
  });
}

window.reader = {
  /** `frame`: see `frame` below. `look`: see `styles`. */
  async open({ frame, look, location: place, fraction }) {
    try {
      this.frame(frame);
      const file = await fetch("/book.epub");
      if (!file.ok) throw new Error(`book.epub ${file.status}`);
      const book = await makeBook(new File([await file.blob()], "book.epub"));
      book.transformTarget?.addEventListener("data", ({ detail }) => {
        if (detail.type === "text/css") detail.data = Promise.resolve(detail.data).then(scalable);
      });
      view = document.createElement("foliate-view");
      mount.append(view);
      if (book.rendition && innerHeight > innerWidth) book.rendition.spread = "none";
      await view.open(book);
      renderer = view.renderer;
      view.addEventListener("load", ({ detail: { doc } }) => presses(doc));
      view.addEventListener("link", () => post("jumped"));
      view.addEventListener("external-link", (e) => {
        e.preventDefault();
        post("link", { href: String(e.detail.href) });
      });
      renderer.addEventListener("relocate", moved);
      presses(document);
      if (!view.isFixedLayout) {
        renderer.setAttribute("max-inline-size", "560px");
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
  },
  turn,
  go: (target) => view.goTo(target),
  seek: (fraction) => view.goToFraction(fraction),
};
addEventListener("unhandledrejection", (e) => failed(e.reason));
post("ready");
