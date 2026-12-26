"""A small stand-in for Bogreol, for the tests in the simulator. It answers the calls the app makes, from the files in `books/`.

python3 tests/server.py [port]   (username "reader", password "correct horse")
"""
import copy, datetime, difflib, html, io, json, os, pathlib, random, re, subprocess, sys, time, urllib.parse, zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, unquote, urlsplit

HERE = pathlib.Path(__file__).parent / "books"
DAY = 86_400_000
NOW = int(time.time() * 1000)
FACTS = {
    "alice": ("1865", "Macmillan", ["Fantasy", "Children"]), "frankenstein": ("1818", "Lackington", ["Gothic", "Science fiction"]), "hunger": ("1890", "Philipsen", ["Fiction"]),
    "dracula": ("1897", "Constable", ["Gothic", "Horror"]), "pride": ("1813", "T. Egerton", ["Romance"]), "moby": ("1851", "Harper", ["Adventure"]), "gatsby": ("1925", "Scribner", ["Fiction"]),
    "dalloway": ("1925", "Hogarth Press", ["Fiction"]), "jekyll": ("1886", "Longmans", ["Gothic"]), "time": ("1895", "Heinemann", ["Science fiction"]), "walden": ("1854", "Ticknor and Fields", ["Memoir"]), "dorian": ("1890", "Ward, Lock", ["Gothic"]),
}
BOOKS = json.loads((HERE / "books.json").read_text())
progress = {
    "alice": {"libraryItemId": "alice", "ebookLocation": None, "ebookProgress": 0.37, "isFinished": False, "lastUpdate": NOW - DAY},
    "hunger": {"libraryItemId": "hunger", "ebookLocation": None, "ebookProgress": 1, "isFinished": True, "lastUpdate": NOW - 9 * DAY},
    "dalloway": {"libraryItemId": "dalloway", "ebookLocation": None, "ebookProgress": 1, "isFinished": True, "lastUpdate": NOW - 47 * DAY},
    "time": {"libraryItemId": "time", "ebookLocation": None, "ebookProgress": 1, "isFinished": True, "lastUpdate": NOW - 102 * DAY},
}
ANSWER = {
    "sentences": [{"text": "The Pigeon takes Alice’s long neck for a snake, because she has just eaten from the mushroom.", "sources": [0]}, {"text": "Carroll drew her this way himself in the first handwritten book.", "sources": [1, 0]}],
    "sources": [{"name": "Example", "url": "https://example.com/alice"}, {"name": "Example Library", "url": "https://example.org/carroll"}],
}
# The book has these words here, so the reader can find them.
FOUND = {"books": [{"id": "alice", "more": 13, "places": [
    {"section": 0, "label": "Down the Rabbit-Hole", "before": "The ", "match": "rabbit-hole", "after": " went straight on like a tunnel for some way, and then dipped suddenly down, so suddenly that Alice had not a moment to"},
    {"section": 3, "label": "The Rabbit Sends in a Little Bill", "before": "I almost wish I hadn’t gone down that ", "match": "rabbit-hole", "after": "—and yet—and yet—it’s rather curious, you know, this sort of life! I"}]}], "left": 0}
SERIES = {"alice": "Adventures #1", "moby": "Adventures #2", "dracula": "Gothic #1", "frankenstein": "Gothic #2", "jekyll": "Gothic #3"}
collections = {"gothic": {"name": "Gothic", "books": ["dracula", "frankenstein", "jekyll", "dorian"]}}
# What the app has told of the text in books, which Bogreol can't take out itself.
told = {}
# How it is before a test has changed anything.
START = copy.deepcopy((progress, BOOKS, collections))
# The code in books/code.jpg. A real one only works once; this one works for as many phones as there are tests.
CODE = "only-for-the-test-000001"
sittings = {}
uploads = {}
# Who has bought a library in the app.
subscribed = {}


def year(wanted):
    """Made-up reading for the pictures, with what the app has sent on top of it."""
    today = datetime.date.today()
    wanted, days, books = wanted or today.year, {}, {}
    chance = random.Random(7)
    day = datetime.date(wanted, 1, 1)
    while day.year == wanted and day <= today:
        if chance.random() > 0.42 or (today - day).days < 6:
            days[day.isoformat()] = 300 + int(chance.random() * chance.random() * 5400)
            name = BOOKS[min(6, day.timetuple().tm_yday // 55)]["id"]
            books[name] = books.get(name, 0) + days[day.isoformat()]
        day += datetime.timedelta(1)
    if wanted == today.year:
        for s in sittings.values():
            days[today.isoformat()] = days.get(today.isoformat(), 0) + s["seconds"]
            books[s["book"]] = books.get(s["book"], 0) + s["seconds"]
    of = {b["id"]: b for b in BOOKS}
    read = [{"id": id, "title": of[id]["title"], "author": of[id]["author"], "seconds": seconds, "pages": seconds // 60, "finishedAt": NOW if id in ("hunger", "frankenstein") else None, "isHere": True} for id, seconds in sorted(books.items(), key=lambda b: -b[1])]
    return {"year": wanted, "years": [today.year, today.year - 1], "today": today.isoformat(), "seconds": sum(days.values()), "pages": 0, "finished": 2, "days": days, "hours": [0] * 24, "streak": {"now": 6, "longest": 9}, "books": read}




def collection(id):
    kept = collections[id]
    return {"id": id, "libraryId": "lib", "name": kept["name"], "books": [item(i, b) for name in kept["books"] for i, b in enumerate(BOOKS) if b["id"] == name]}


# The first access token has already run out, so signing in also tests that it is renewed.
valid = {"access-2"}


DANISH = {
    "Down the Rabbit-Hole": "Ned gennem kaninhullet",
    "Alice was beginning to g": "Alice var ved at blive meget træt af at sidde ved siden af sin søster på skrænten uden at have noget at lave. Et par gange havde hun kigget i den bog, søsteren læste, men der var hverken billeder eller samtaler i den, “og hvad skal man med en bog,” tænkte Alice, “uden billeder eller samtaler?”",
    "So she was considering i": "Så hun overvejede med sig selv (så godt hun nu kunne, for den varme dag gjorde hende meget søvnig og sløv), om glæden ved at lave en krans af tusindfryd var besværet værd med at rejse sig og plukke blomsterne, da en hvid kanin med lyserøde øjne pludselig løb tæt forbi hende.",
    "There was nothing so ver": "Det var der ikke noget videre mærkeligt i, og Alice syntes heller ikke, det var så underligt at høre kaninen sige til sig selv: “Åh nej! Åh nej! Jeg kommer for sent!” Men da kaninen tog et ur op af vestelommen, så på det og skyndte sig videre, sprang Alice op og løb efter den.",
    "In another moment down w": "Et øjeblik efter var Alice på vej ned efter den uden en eneste gang at tænke på, hvordan i alverden hun skulle komme op igen.",
    "The rabbit-hole went str": "Kaninhullet gik lige ud som en tunnel et stykke og dykkede så brat nedad, så brat, at Alice ikke nåede at tænke på at standse, før hun mærkede, at hun faldt ned i en meget dyb brønd.",
}

# Told before the book is opened. The others are only known once they have been.
PAGES = {"hunger": 254, "dracula": 602, "frankenstein": 313, "moby": 847, "dorian": 301}

def item(i, book):
    year, publisher, genres = FACTS.get(book["id"], (None, None, []))
    file = HERE / f"{book['id']}.epub"
    metadata = {"title": book["title"], "subtitle": None, "authorName": book["author"], "seriesName": SERIES.get(book["id"], ""), "publisher": publisher, "publishedYear": year, "language": "en", "description": book["description"] if book["id"] in FACTS else None, "genres": genres}
    metadata |= {"lookedUpAt": NOW, "firstPublished": year} | ({"originalTitle": {"hunger": "Sult", "dracula": "The Un-Dead"}[book["id"]]} if book["id"] in ("hunger", "dracula") else {})
    # The one without a cover shows how the app sets a title by itself.
    cover = None if book["id"] in ("time", "island", "told") else "/cover.jpg"
    added = NOW - i * DAY if book["id"] in FACTS else NOW + DAY
    return {"id": book["id"], "addedAt": added, "updatedAt": added, "mediaType": "book", "media": {"metadata": metadata, "coverPath": cover, "coverAt": added, "pages": PAGES.get(book["id"]), "ebookFormat": {"walden": "pdf", "rabbit": "cbz"}.get(book["id"], "epub"), "size": len(uploads[file.name]) if file.name in uploads else file.stat().st_size if file.exists() else 412_000}}


def words(epub):
    """All the words of a book, in order."""
    with zipfile.ZipFile(io.BytesIO(epub)) as book:
        pages = [name for name in book.namelist() if name.endswith("html") and "nav" not in name and "toc" not in name]
        return re.findall(r"\w+", " ".join(html.unescape(re.sub(r"<[^>]+>", " ", re.sub(r"(?s)<head.*?</head>", "", book.read(page).decode()))) for page in pages).lower())

def saying(phrase):
    """Where words in a row are in Alice, as Bogreol tells of it. Only letters and numbers count."""
    wanted, places = re.findall(r"\w+", phrase.lower()), []
    with zipfile.ZipFile(HERE / "alice.epub") as book:
        for section in range(12):
            page = book.read(f"book/chapter-{section + 1}.xhtml").decode()
            text = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", re.sub(r"(?s)<head.*?</head>", "", page))))
            for found in re.finditer(r"\W+".join(wanted), text, re.I) if wanted else []:
                places.append({"section": section, "label": "", "before": text[max(0, found.start() - 60):found.start()], "match": found[0], "after": text[found.end():][:120]})
    return {"books": [{"id": "alice", "more": max(0, len(places) - 4), "places": places[:4]}] if places else [], "left": 0}


def rightness(scanned):
    """From 0 to 1: the scanned pages against the same chapter of the real book."""
    book, read = words((HERE / "alice.epub").read_bytes()), words(scanned)
    text = " ".join(book)
    # The eight pages in the pictures. The poem isn't in them.
    start, poem, after, end = [text.index(words) for words in ("the caterpillar and alice looked at each other", "you are old father william the young man said", "that is not said right", "how is that to be done i wonder")]
    return round(difflib.SequenceMatcher(None, (text[start:poem] + text[after:end]).split(), read, autojunk=False).ratio(), 3)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    down = False

    def answer(self, body, status=200, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        return json.loads(self.rfile.read(int(self.headers.get("content-length") or 0)) or b"{}")

    def user(self, n, name="reader"):
        return {"user": {"username": name, "accessToken": f"access-{n}", "refreshToken": f"refresh-{n}"}}

    def handle_call(self):
        path = urlsplit(self.path).path
        if path.startswith("/test/picture/"):
            folder = pathlib.Path(os.environ.get("PICTURES", "pictures"))
            folder.mkdir(parents=True, exist_ok=True)
            (folder / pathlib.PurePath(unquote(path)).name).write_bytes(self.rfile.read(int(self.headers["content-length"])))
            return self.answer({})
        # What the app says it did, between the calls.
        if path == "/test/note":
            print("   app:", self.rfile.read(int(self.headers["content-length"])).decode(), file=sys.stderr, flush=True)
            return self.answer({})
        # The front of a book on paper and some of its pages, since the simulator has no camera. The third is turned to too soon.
        if path.startswith("/test/pages/"):
            file = HERE / "scan" / (pathlib.PurePath(path).name + ".jpg")
            return self.answer(file.read_bytes(), kind="image/jpeg") if file.exists() else self.answer({}, 404)
        # A translator, which the simulator hasn't got. It only knows how Alice begins.
        if path == "/test/translate":
            return self.answer([DANISH.get(text[:24], "") for text in self.body()["texts"]])
        # The page on the web with a code to sign in by, photographed.
        if path == "/test/code":
            return self.answer((HERE / "code.jpg").read_bytes(), kind="image/jpeg")
        # The scanned book. Its cover is read out of it, as Bogreol does.
        if path == "/api/bogreol/upload":
            data, name = self.rfile.read(int(self.headers["content-length"])), dict(parse_qsl(urlsplit(self.path).query))["filename"].removesuffix(".epub")
            title, _, author = name.partition(" - ")
            with zipfile.ZipFile(io.BytesIO(data)) as book:
                assert book.testzip() is None and book.namelist()[0] == "mimetype"
                scanned = "cover.jpg" in book.namelist()
                cover = next((n for n in book.namelist() if n.endswith("cover.jpg")), None)
                if cover:
                    uploads["scanned.jpg"] = book.read(cover)
            uploads["scanned.epub"] = data
            BOOKS.append({**BOOKS[0], "id": "scanned", "title": title, "author": author})
            pictures = pathlib.Path(os.environ.get("PICTURES", "pictures"))
            pictures.mkdir(parents=True, exist_ok=True)
            (pictures / "scanned.epub").write_bytes(data)
            # One sent from the phone, and not scanned, is the whole of Alice.
            if scanned:
                uploads["right"] = rightness(data)
            return self.answer({})
        body = self.body()
        parts = path.strip("/").split("/")
        # What only the tests use: the state here and playing dead.
        if path == "/test/progress":
            return self.answer(progress)
        # How much of the scanned pages was read as it is printed.
        if path == "/test/scanned":
            return self.answer({"right": uploads.get("right", 0)})
        if path == "/test/subscribed":
            return self.answer(subscribed)
        if path == "/test/reading":
            return self.answer(list(sittings.values()))
        if path == "/test/forget":
            uploads.clear()
            subscribed.clear()
            told.clear()
            sittings.clear()
            progress.clear()
            progress.update(copy.deepcopy(START[0]))
            BOOKS[:] = copy.deepcopy(START[1])
            collections.clear()
            collections.update(copy.deepcopy(START[2]))
            return self.answer({})
        # Alice was put down three weeks ago, where a chapter begins.
        if path == "/test/longago":
            progress["alice"] |= {"ebookLocation": "epubcfi(/6/12!/4/2[chapter-6])", "ebookProgress": 0.41, "lastUpdate": NOW - 21 * DAY}
            return self.answer({})
        # A comic, a book with a map and one with sound, which only their own test has on the shelf.
        if path == "/test/comic":
            BOOKS.append({**BOOKS[0], "id": "rabbit", "title": "The Rabbit and the Moon", "author": "Nobody"})
            BOOKS.append({**BOOKS[0], "id": "island", "title": "The Island", "author": "Nobody"})
            BOOKS.append({**BOOKS[0], "id": "told", "title": "Told aloud", "author": "Nobody"})
            return self.answer({})
        if path in ("/test/dark", "/test/light"):
            subprocess.run(["xcrun", "simctl", "ui", os.environ["SIMULATOR"], "appearance", path.rsplit("/", 1)[1]], timeout=60, check=True)
            return self.answer({})
        # How many seconds the app and its pages have worked since they began.
        if path == "/test/work":
            busy = 0
            for line in subprocess.run(["ps", "-Ao", "time=,comm="], capture_output=True, text=True, timeout=30).stdout.splitlines():
                spent, _, name = line.strip().partition(" ")
                if name.endswith("/Orihon.app/Orihon") or "WebKit.WebContent" in name or "WebKit.GPU" in name:
                    busy += sum(float(part) * 60 ** at for at, part in enumerate(reversed(spent.split(":"))))
            return self.answer({"seconds": busy})
        if path in ("/test/down", "/test/up"):
            Handler.down = path == "/test/down"
            return self.answer({})
        if self.down:
            return self.answer(b"Service Unavailable", 503, "text/plain")
        # Buying: Apple's own signature is only looked at by Bogreol.
        if path == "/bogreol/apple":
            if "password" in body:
                subscribed.update(email=body.get("email", subscribed.get("email")), password=body["password"], finds=None)
            return self.answer({"email": subscribed.get("email")})
        if path == "/login":
            right = (body.get("username"), body.get("password")) in (("reader", "correct horse"), (subscribed.get("email"), subscribed.get("password")))
            return self.answer(self.user(1, body["username"]), 200) if right else self.answer(b"Unauthorized", 401, "text/plain")
        if path == "/auth/link":
            # Slow enough for a picture of it.
            time.sleep(3)
            return self.answer(self.user(1)) if body.get("code") == CODE else self.answer(b"The code has expired", 401, "text/plain")
        if path == "/auth/refresh":
            return self.answer(self.user(2)) if self.headers.get("x-refresh-token", "").startswith("refresh-") else self.answer({}, 401)
        if path == "/logout":
            return self.answer({})
        # Safari isn't signed in.
        if path == "/test/article":
            return self.answer(("<!DOCTYPE html><html lang=en><head><title>How books were bound</title><meta name=viewport content='width=device-width'></head><body><article><h1>How books were bound</h1>" + "<p>The folded sheets were sewn onto cords, and the cords were laced into the boards.</p>" * 9 + "</article></body></html>").encode(), kind="text/html; charset=utf-8")
        if self.headers.get("authorization", "").removeprefix("Bearer ") not in valid:
            return self.answer(b"Unauthorized", 401, "text/plain")
        if path == "/api/me":
            return self.answer({"mediaProgress": list(progress.values())})
        if path in ("/api/bogreol/plan", "/api/bogreol/apple", "/api/bogreol/finds", "/api/bogreol/ai"):
            if path.endswith("ai") and self.command == "DELETE":
                subscribed.pop("ai", None)
            elif path.endswith("ai"):
                # Slow enough for a picture of it, and wrong the first time.
                time.sleep(3)
                subscribed["tries"] = subscribed.get("tries", 0) + 1
                if subscribed["tries"] == 1:
                    return self.answer(b"OpenAI doesn't accept the key", 400, "text/plain")
                subscribed["ai"] = {"provider": body["provider"], "name": "OpenAI", "isOwn": True, "ending": body["key"][-4:], "problem": None, "takesKey": True}
            if path.endswith("finds"):
                subscribed["finds"] = body["isOn"]
            finds = subscribed.get("finds")
            return self.answer({"used": 1_240_000_000, "room": 50_000_000_000, "seller": "apple", "canFind": True, "finds": bool(finds), "asksToFind": finds is None, "ai": subscribed.get("ai", {"provider": "deepseek", "name": "DeepSeek", "isOwn": False, "ending": None, "problem": None, "takesKey": True}), "plans": []})
        if path == "/api/bogreol/leave":
            if body.get("password") != subscribed.get("password"):
                # Made up for the test, so they can be told.
                print("   leave:", repr(body.get("password")), "isn't", repr(subscribed.get("password")), file=sys.stderr, flush=True)
                return self.answer(b"The password is wrong", 400, "text/plain")
            subscribed.clear()
            return self.answer(b"OK", kind="text/plain")
        if path == "/api/libraries":
            return self.answer({"libraries": [{"id": "lib", "mediaType": "book"}, {"id": "pods", "mediaType": "podcast"}]})
        if path == "/api/libraries/lib/items":
            return self.answer({"results": [item(i, b) for i, b in enumerate(BOOKS)]})
        if path == "/api/bogreol/reading":
            if self.command == "GET":
                asked = dict(parse_qsl(urlsplit(self.path).query)).get("year")
                return self.answer(year(int(asked) if asked else None))
            sittings.update({s["id"]: s for s in body["sittings"]})
            return self.answer(b"OK", kind="text/plain")
        # The times a book was read.
        if parts[:3] == ["api", "bogreol", "reading"]:
            return self.answer({"times": [{"beganAt": NOW - 16 * DAY, "finishedAt": NOW if progress.get(parts[3], {}).get("isFinished") else None, "days": 9, "seconds": 18_720}]})
        if parts[:2] == ["api", "collections"]:
            if len(parts) == 2 and self.command == "GET":
                return self.answer({"collections": [collection(id) for id in collections]})
            id = parts[2] if len(parts) > 2 else f"new-{len(collections)}"
            if len(parts) == 2:
                collections[id] = {"name": body["name"], "books": body["books"]}
            elif self.command == "DELETE":
                del collections[id]
                return self.answer(b"OK", kind="text/plain")
            elif self.command == "PATCH":
                collections[id]["name"] = body["name"]
            elif parts[-1] == "add":
                collections[id]["books"] += body["books"]
            else:
                collections[id]["books"] = [b for b in collections[id]["books"] if b not in body["books"]]
            return self.answer(collection(id))
        # A page on the web becomes a small book.
        if path == "/api/bogreol/page":
            print("   page:", body["url"], len(body.get("html") or ""), file=sys.stderr, flush=True)
            if any(b["id"] == "article" for b in BOOKS):
                return self.answer(b"The page is already here", 409, "text/plain")
            BOOKS.append({**BOOKS[0], "id": "article", "title": "How books were bound", "author": "Anna Holm"})
            collections["articles"] = {"name": "Articles", "books": ["article"]}
            return self.answer({"id": "article"})
        if path == "/api/bogreol/look-up":
            time.sleep(1)
            return self.answer(ANSWER)
        if path.startswith("/api/me/progress/") and self.command == "PATCH":
            progress[parts[3]] = {"libraryItemId": parts[3], **progress.get(parts[3], {}), **body}
            return self.answer(b"OK", kind="text/plain")
        # The app tells what is in a pdf.
        if path.startswith("/api/bogreol/text/"):
            if self.command == "POST":
                told[parts[3]] = body["parts"]
            return self.answer({"isWanted": parts[3] == "walden" and "walden" not in told})
        if path == "/api/bogreol/search" and told:
            words = urllib.parse.parse_qs(self.path.partition("?")[2]).get("q", [""])[0].lower()
            places = [{"section": p["section"], "label": p["label"], "before": p["text"][max(0, at - 60):at], "match": p["text"][at:at + len(words)], "after": p["text"][at + len(words):][:120]}
                      for p in told["walden"] for at in [p["text"].lower().find(words)] if at >= 0]
            if places:
                return self.answer({"books": [{"id": "walden", "more": 0, "places": places}], "left": 0})
        if path == "/api/bogreol/search":
            words = dict(parse_qsl(urlsplit(self.path).query)).get("q", "")
            if words.startswith('"'):
                print("   looked for:", words, file=sys.stderr, flush=True)
                return self.answer(saying(words))
            return self.answer(FOUND if "rabbit" in self.path.lower() else {"books": [], "left": 0})
        if path.startswith("/api/items/") and self.command == "PATCH":
            book, new = next(b for b in BOOKS if b["id"] == parts[2]), body["metadata"]
            print("   changed:", json.dumps(new), file=sys.stderr, flush=True)
            book |= ({"title": new["title"]} if "title" in new else {}) | ({"author": ", ".join(a["name"] for a in new["authors"])} if "authors" in new else {})
            return self.answer(b"OK", kind="text/plain")
        if path.startswith("/api/items/") and len(parts) == 3:
            return self.answer({"id": parts[2], "libraryId": "lib"})
        if path.startswith("/api/items/") and len(parts) == 4:
            name = f"{parts[2]}.{'jpg' if parts[3] == 'cover' else 'epub'}"
            if name in uploads:
                return self.answer(uploads[name], kind="image/jpeg" if parts[3] == "cover" else "application/epub+zip")
            # Only a few have a file. This one is opened beside another.
            file = HERE / ("island.epub" if name == "dracula.epub" else name)
            if name == "rabbit.epub":
                return self.answer((HERE / "rabbit.cbz").read_bytes(), kind="application/vnd.comicbook+zip")
            if parts[3] != "cover" and (HERE / f"{parts[2]}.pdf").exists():
                return self.answer((HERE / f"{parts[2]}.pdf").read_bytes(), kind="application/pdf")
            if file.exists():
                return self.answer(file.read_bytes(), kind="image/jpeg" if parts[3] == "cover" else "application/epub+zip")
        self.answer(b"Not Found", 404, "text/plain")

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_call


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8377), Handler).serve_forever()
