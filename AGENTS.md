# Orihon

- `Orihon/App` is the shelf and the book page, `Orihon/Reader` the reader, `Orihon/Library` the server, the phone's own copy and the keychain. `web/` is the page the book is shown in, without a build step.
- The folder is `web/` and not `reader/`, because a Mac doesn't tell `Reader` and `reader` apart.
- The app speaks Audiobookshelf's API. Audiobookshelf is GPL-3.0: follow the format of its answers, but don't copy its code.
- Books are foreign content. The CSP in `ReaderPage.swift` is what stops scripts in them; never allow more than `'self'` as a script source.
- What needs iOS 27.1 (the fold) is behind `#available`, in `Fold.swift`. The app runs from iOS 26 and on ordinary iPhones.
- The place in a book and its bookmarks are CFIs, and begin at a page's first word, not the space before it. Otherwise the book opens a page too early.
- `kept` in `web/reader.js` is the place the reader came to. Only turning a page or jumping changes it, never a new look or a press; otherwise the book slips back a little with each look.
- Whether a bookmark is on the page shown is measured on the page, not by comparing CFIs. Otherwise it also shows on the page next to it.
- The page is a thing that can be put down: read, it fills the screen; pressed, it lies on a table as a card with the controls around it (`ReaderView`); and beside it lie its other looks, with one wheel for every setting (`LookView`). A new setting is a new word on the wheel, not a new panel. What there is to choose on the shelf is behind its heading.
- `PageLook` needs its own `==`. It is kept as text, and Swift would otherwise compare the texts, which made the reader set the book again and again.
- A closure given to UIKit or SwiftUI that may run off the main thread (a `UIColor` for light and dark, a `Shape`'s path) must be made in `nonisolated` code. Everything else here belongs to the main thread, and Swift stops the app when that is broken.
- Colours are white, greys and near-black, in `Look.swift`. The red is only for how far you have read and for marked places, never for errors.
- As little text as possible, no borders, rounded corners. Texts are in `Localizable.xcstrings`, in English and Danish; Danish is short and in sentence case.
- `Cloth.swift` is the ribbon's fall, with fixed steps, so it falls alike on all screens. With Reduce Motion it doesn't swing.
- `web/foliate` is foliate-js 1.0.1 from npm, only the files epub needs. The one change is that `fixed-layout.js` no longer imports a stylesheet polyfill. Put own code in `web/reader.js`.
- The test in `OrihonUITests` runs on GitHub, on both phones, against `tests/server.py`. Look at its pictures after a change; it only notices what it asks about.
- This repository is public. No addresses, logins or names of real servers or people.
