/**
 * Books whose pages are set, as pictures are, and what a comic tells of itself in ComicInfo.xml: that it is read from the right, as manga is, where its chapters begin, and which pictures fill two pages.
 * The same file is in Bogreol.
 */
import { BlobReader, configure, TextWriter, ZipReader } from "./foliate/vendor/zip.js";

/** `book` is what foliate made of `file`, and is changed before it is opened. */
export async function readComicInfo(book, file) {
  // foliate's own contents would only be the names of the pictures.
  book.toc = [];
  try {
    configure({ useWebWorkers: false });
    const entry = (await new ZipReader(new BlobReader(file)).getEntries()).find((e) => e.filename.toLowerCase() === "comicinfo.xml");
    if (!entry || entry.uncompressedSize > 1024 * 1024) return;
    const info = new DOMParser().parseFromString((await entry.getData(new TextWriter())).replace(/^\uFEFF/, ""), "text/xml");
    const told = (name) => info.querySelector(`ComicInfo > ${name}`)?.textContent.trim().toLowerCase() ?? "";
    // "Yes" only says that it is manga, and a translation may have been turned around.
    if (told("Manga") === "yesandrighttoleft" || (told("Manga") === "yes" && told("LanguageISO").startsWith("ja"))) book.dir = "rtl";
    for (const page of info.querySelectorAll("Pages > Page")) {
      const section = book.sections[Number(page.getAttribute("Image") ?? NaN)], label = page.getAttribute("Bookmark")?.trim();
      if (!section) continue;
      // One picture across both pages has them to itself.
      if (page.getAttribute("DoublePage") === "true" || Number(page.getAttribute("ImageWidth")) > Number(page.getAttribute("ImageHeight"))) section.pageSpread = "center";
      if (label) book.toc.push({ label, href: section.id });
    }
  } catch (e) {
    console.warn("ComicInfo.xml", e);
  }
}

/** The pages that lie open beside each other have the same number. */
const spreadOf = (view, index) => view.renderer.getSpreadOf(view.book.sections[index])?.index;

/** Nothing comes after the pages that lie open. */
export const atLastSpread = (view) => spreadOf(view, view.book.sections.length - 1) === spreadOf(view, view.lastLocation?.section?.current ?? 0);

/**
 * Opens a book whose pages are set, and opens it again at the same page when the screen gets room for two pages or loses it, as
 * when a phone is folded: foliate only asks once. Upright it would show one page of a spread and always report the right one.
 * `opened` is called each time, before the page is there.
 */
export async function openSpreads(view, book, opened) {
  const { spread } = book.rendition, isTall = () => innerHeight > innerWidth;
  let wasTall = isTall(), waiting;
  const open = async () => {
    book.rendition.spread = wasTall ? "none" : spread;
    await view.open(book);
    opened();
  };
  await open();
  addEventListener("resize", () => {
    clearTimeout(waiting);
    waiting = setTimeout(async () => {
      const now = view.lastLocation?.section?.current;
      if (isTall() === wasTall || now === undefined) return;
      const page = book.sections.findIndex((_, i) => spreadOf(view, i) === spreadOf(view, now));
      wasTall = isTall();
      view.close();
      await open();
      await view.renderer.goTo({ index: page });
    }, 150);
  });
}
