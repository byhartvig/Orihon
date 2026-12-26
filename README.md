# Orihon

An e-book reader for iPhone, made for iPhone Duo. It opens the books on your phone, and those on your own [Audiobookshelf](https://www.audiobookshelf.org)-compatible server, where it keeps your place.

- Begin without a login: a classic is there to read, and your own files can be added. Sign in later, and the books and notes go along.
- Opened, the phone shows two pages. Half folded, the text keeps clear of the fold.
- Two books beside each other on the open phone, such as one and its translation.
- Themes, papers, typefaces, size, line spacing, margins, and pages or scrolling.
- Pull the red ribbon down to bookmark a page. Bookmarks and notes are kept on the phone.
- Hold a word and draw over the text to underline it. Press the line to write a note, and to have it looked up if the server can: two or three sentences, each with its source.
- Scan a book on paper: hold the phone over it and turn the pages. It takes both pages by itself, says “Next page”, notices the ones you skipped, and makes an ordinary book of it. The words are read on the phone, and only the cover is kept as a picture.
- Pull the ribbon all the way down to read for ten minutes. It has risen again when they are over.
- Comics (cbz), with manga read from the right, and pages that are brought closer with two fingers.
- “Your notes” gathers what you have underlined in all your books, with single words as a list of their own.
- Put a book down for a month and pick it up as if it were yesterday: it opens with the last you read, who was there and what you underlined, and offers you the last scene again.
- The books you have finished become one long strip of folded paper, an orihon, with your own closing line on each.
- A book you don't feel like now can be put back on the shelf. It keeps its place, and nobody reminds you of it.
- One of your own lines greets you on the shelf, another each day.
- A red ring shows how far you are. Turn it to go somewhere else in the book. Closed, an iPhone Duo keeps it at its side, in line with the buttons.
- Focus, on iPhone Duo: the book takes the side with the buttons too, and nothing else is left on the screen.
- Apple's own bars, sheets, forms and search, in Liquid Glass.
- Share a page from Safari, and it is on your shelf as a small book, without what surrounds it. Needs a Bogreol server.
- Widgets for the Home Screen and the Lock Screen: your book, and the line of the day.
- Sign in by scanning the code your Bogreol shows on the web, or by hand on any Audiobookshelf-compatible server.
- Search finds titles, and with Bogreol also words inside all your books, a pdf included once it has been opened. A press opens the book there.
- Read aloud with the phone's own voices, also while it is locked. The sentence is followed on the page. A book with sound in it, such as one from [Storyteller](https://gitlab.com/storyteller-platform/storyteller), is read by its narrator.
- A book in another language can have a translation under each paragraph. The phone makes it by itself, with Apple's own translator.
- A guide lights one line, sentence or paragraph at a time. Hands-free, the pages turn or roll by themselves, as fast as you read.
- A map or a drawing opens by itself, to be seen closer. Footnotes open on the page. A word can be looked up in the phone's dictionaries, and a passage translated.
- Send a passage as a picture, or all your notes as text.
- Who was that again? Underline a name, and the note shows where you met it first and last. Never what comes later.
- Add “My Clippings.txt” from a Kindle like a book, and what you underlined there is underlined here.
- Add books from Files or another app, and change their covers and details.
- Two fingers moved up or down the page make the screen lighter or darker.
- What is left of the chapter or the book is told in your own pace.
- Turned past the last page, the next in the series lies ready, or others by the same author, also without a network. A whole collection can be kept on the phone.
- Pages can turn like paper: the leaf follows your finger, and on an open iPhone Duo it goes over the fold.
- Pages turn with a keyboard or a small remote too, and with VoiceOver.
- Your own typeface, from a file.
- A pdf gets the ribbon, underlining with notes, the papers and two pages side by side as well, and its empty margins can be trimmed.
- Siri, Shortcuts and Spotlight know your books, and Control Centre has a button for the one you are reading.
- "Your reading": a dot for each day of the year, larger the longer you read, and the books. The code and looking things up need Bogreol as the server.
- Collections are folders of glass with the books sticking out of them. Hold a cover to put it in one, or drag it there.
- The book from the icon opens when the app does, with a faint rustle that obeys silent mode.
- Books on the phone can be read without a network. The page you reached is sent when there is one again.

Needs iOS 26. It reads epub, pdf, mobi, azw3, fb2 and cbz. With Bogreol, txt and Markdown files become books when they are added.

## Building

Open `Orihon.xcodeproj` in Xcode 27.1 or newer and run. There are no packages to fetch.

The test goes through the whole app against a small server with a few public domain books, and folds the phone if it can be folded, which takes Xcode 27.3 and iOS 27.3 (fetched if it isn't there):

```bash
xcodebuild build-for-testing -project Orihon.xcodeproj -scheme Orihon -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64
```

```bash
tests/run.sh "iPhone Duo" 27.3
```

## A library to subscribe to

A build can have a Bogreol to subscribe to, bought with Apple's own page in the app. Its address isn't here, but given when the app is built: `ORIHON_SERVICE=https://…`. Without it nothing is sold.

## Made with

- [foliate-js](https://github.com/johnfactotum/foliate-js) lays out the books (MIT), with [zip.js](https://github.com/gildas-lormeau/zip.js) (BSD 3-Clause).
- Literata, Schibsted Grotesk and Atkinson Hyperlegible (SIL Open Font License).
- *Alice’s Adventures in Wonderland*, which comes with the app, is in the public domain. Its cover and those in the tests are from [Standard Ebooks](https://standardebooks.org) (CC0).
