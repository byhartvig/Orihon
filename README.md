# Orihon

An e-book reader for iPhone, made for iPhone Duo. It reads the books on your own [Audiobookshelf](https://www.audiobookshelf.org)-compatible server and keeps your place there.

- Opened, the phone shows two pages. Half folded, the text keeps clear of the fold.
- Themes, papers, typefaces, size, line spacing, margins, and pages or scrolling.
- Pull the red ribbon down to bookmark a page. Bookmarks are kept on the phone.
- Books on the phone can be read without a network. The page you reached is sent when there is one again.

Needs iOS 26. It reads epub.

## Building

Open `Orihon.xcodeproj` in Xcode 27.1 or newer and run. There are no packages to fetch.

The test goes through the whole app against a small server with a few public domain books, and folds the phone if it can be folded, which takes Xcode 27.3 and the iPhone Duo simulator with iOS 27.1:

```bash
xcodebuild build-for-testing -project Orihon.xcodeproj -scheme Orihon -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64
```

```bash
tests/run.sh "iPhone Duo" 27.1
```

## Made with

- [foliate-js](https://github.com/johnfactotum/foliate-js) lays out the books (MIT), with [zip.js](https://github.com/gildas-lormeau/zip.js) (BSD 3-Clause).
- Literata, Schibsted Grotesk and Atkinson Hyperlegible (SIL Open Font License).
- Covers in the tests are from [Standard Ebooks](https://standardebooks.org) (CC0).
