# Orihon

An e-book reader for iPhone, made for iPhone Duo. It reads the books on your own [Audiobookshelf](https://www.audiobookshelf.org)-compatible server and keeps your place there.

- Opened, the phone shows two pages. Half folded, the text keeps clear of the fold.
- Themes, papers, typefaces, size, line spacing, margins, and pages or scrolling.
- Pull the red ribbon down to bookmark a page. Bookmarks and notes are kept on the phone.
- Hold a word and draw over the text to underline it. Press the line to write a note, and to have it looked up if the server can: two or three sentences, each with its source.
- Underline in books on paper too: photograph the page and draw over the words. They are read on the phone, and the picture isn't kept.
- Pull the ribbon all the way down to read for ten minutes. It has risen again when they are over.
- One of your own lines greets you on the shelf, another each day.
- Closed, an iPhone Duo shows how far you are as a red thread in a tube of glass at its side, with a dot for each chapter left. Press the page, and it can be pulled.
- Widgets for the Home Screen and the Lock Screen: your book, and the line of the day.
- "Find details" on a book's page has the server find what the book lacks: a description, a cover, its series, subjects, original title and when it first came out. This and looking things up need Bogreol as the server and a key for DeepSeek, which the app asks for once and the server keeps.
- Books on the phone can be read without a network. The page you reached is sent when there is one again.

Needs iOS 26. It reads epub.

## Building

Open `Orihon.xcodeproj` in Xcode 27.1 or newer and run. There are no packages to fetch.

The test goes through the whole app against a small server with a few public domain books, and folds the phone if it can be folded, which takes Xcode 27.3 and iOS 27.3 (fetched if it isn't there):

```bash
xcodebuild build-for-testing -project Orihon.xcodeproj -scheme Orihon -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64
```

```bash
tests/run.sh "iPhone Duo" 27.3
```

## Made with

- [foliate-js](https://github.com/johnfactotum/foliate-js) lays out the books (MIT), with [zip.js](https://github.com/gildas-lormeau/zip.js) (BSD 3-Clause).
- Literata, Schibsted Grotesk and Atkinson Hyperlegible (SIL Open Font License).
- Covers in the tests are from [Standard Ebooks](https://standardebooks.org) (CC0).
