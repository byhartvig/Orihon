"""A small stand-in for Bogreol, for the tests in the simulator. It answers the calls the app makes, from the files in `books/`.

python3 tests/server.py [port]   (username "reader", password "correct horse")
"""
import json, os, pathlib, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlsplit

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
}
# The books whose facts have been asked for.
known = set()
ANSWER = {
    "sentences": [{"text": "The Pigeon takes Alice’s long neck for a snake, because she has just eaten from the mushroom.", "sources": [0]}, {"text": "Carroll drew her this way himself in the first handwritten book.", "sources": [1, 0]}],
    "sources": [{"name": "Example", "url": "https://example.com/alice"}, {"name": "Example Library", "url": "https://example.org/carroll"}],
}
collections = {"gothic": {"name": "Gothic", "books": ["dracula", "frankenstein", "jekyll", "dorian"]}}
helpers = {"chosen": None, "saved": []}


def collection(id):
    kept = collections[id]
    return {"id": id, "libraryId": "lib", "name": kept["name"], "books": [item(i, b) for name in kept["books"] for i, b in enumerate(BOOKS) if b["id"] == name]}


# The first access token has already run out, so signing in also tests that it is renewed.
valid = {"access-2"}


def item(i, book):
    year, publisher, genres = FACTS[book["id"]]
    file = HERE / f"{book['id']}.epub"
    metadata = {"title": book["title"], "subtitle": None, "authorName": book["author"], "seriesName": "Alice #1" if book["id"] == "alice" else "", "publisher": publisher, "publishedYear": year, "language": "en", "description": book["description"], "genres": genres}
    if book["id"] in known:
        metadata |= {"lookedUpAt": NOW, "firstPublished": year} | ({"originalTitle": {"hunger": "Sult", "dracula": "The Un-Dead"}[book["id"]]} if book["id"] in ("hunger", "dracula") else {})
    # The one without a cover shows how the app sets a title by itself.
    cover = None if book["id"] == "time" else "/cover.jpg"
    return {"id": book["id"], "addedAt": NOW - i * DAY, "updatedAt": NOW - i * DAY, "mediaType": "book", "media": {"metadata": metadata, "coverPath": cover, "ebookFormat": "pdf" if book["id"] == "walden" else "epub", "size": file.stat().st_size if file.exists() else 412_000}}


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

    def user(self, n):
        return {"user": {"username": "reader", "accessToken": f"access-{n}", "refreshToken": f"refresh-{n}"}}

    def handle_call(self):
        path = urlsplit(self.path).path
        if path.startswith("/test/picture/"):
            folder = pathlib.Path(os.environ.get("PICTURES", "pictures"))
            folder.mkdir(parents=True, exist_ok=True)
            (folder / pathlib.PurePath(unquote(path)).name).write_bytes(self.rfile.read(int(self.headers["content-length"])))
            return self.answer({})
        # A page of a book on paper, since the simulator has no camera.
        if path == "/test/page":
            return self.answer((HERE / "page.jpg").read_bytes(), kind="image/jpeg")
        body = self.body()
        parts = path.strip("/").split("/")
        # What only the tests use: the state here and playing dead.
        if path == "/test/progress":
            return self.answer(progress)
        if path in ("/test/down", "/test/up"):
            Handler.down = path == "/test/down"
            return self.answer({})
        if self.down:
            return self.answer(b"Service Unavailable", 503, "text/plain")
        if path == "/login":
            right = body.get("username") == "reader" and body.get("password") == "correct horse"
            return self.answer(self.user(1), 200) if right else self.answer(b"Unauthorized", 401, "text/plain")
        if path == "/auth/refresh":
            return self.answer(self.user(2)) if self.headers.get("x-refresh-token", "").startswith("refresh-") else self.answer({}, 401)
        if path == "/logout":
            return self.answer({})
        if self.headers.get("authorization", "").removeprefix("Bearer ") not in valid:
            return self.answer(b"Unauthorized", 401, "text/plain")
        if path == "/api/me":
            return self.answer({"mediaProgress": list(progress.values())})
        if path == "/api/libraries":
            return self.answer({"libraries": [{"id": "lib", "mediaType": "book"}, {"id": "pods", "mediaType": "podcast"}]})
        if path == "/api/libraries/lib/items":
            return self.answer({"results": [item(i, b) for i, b in enumerate(BOOKS)]})
        if path == "/api/bogreol/ai":
            who = body.get("provider") or urlsplit(self.path).query.removeprefix("provider=")
            if self.command == "PUT":
                if body.get("key") and not body["key"].startswith("sk-"):
                    return self.answer(b"No", 400, "text/plain")
                helpers.update(chosen=who, saved=sorted({*helpers["saved"], who}))
            if self.command == "DELETE":
                helpers.update(chosen=None if helpers["chosen"] == who else helpers["chosen"], saved=[s for s in helpers["saved"] if s != who])
            return self.answer(helpers)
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
        if path in ("/api/bogreol/find-facts", "/api/bogreol/look-up") and not helpers["chosen"]:
            return self.answer(b"No key", 412, "text/plain")
        if path == "/api/bogreol/find-facts":
            time.sleep(1)
            known.add(body["id"])
            return self.answer({"found": True})
        if path in ("/api/bogreol/find-description", "/api/bogreol/find-cover"):
            return self.answer({"found": False})
        if path == "/api/bogreol/look-up":
            time.sleep(1)
            return self.answer(ANSWER)
        if path.startswith("/api/me/progress/") and self.command == "PATCH":
            progress[parts[3]] = {"libraryItemId": parts[3], **progress.get(parts[3], {}), **body}
            return self.answer(b"OK", kind="text/plain")
        if path.startswith("/api/items/") and len(parts) == 3:
            return self.answer({"id": parts[2], "libraryId": "lib"})
        if path.startswith("/api/items/") and len(parts) == 4:
            file = HERE / f"{parts[2]}.{'jpg' if parts[3] == 'cover' else 'epub'}"
            if file.exists():
                return self.answer(file.read_bytes(), kind="image/jpeg" if parts[3] == "cover" else "application/epub+zip")
        self.answer(b"Not Found", 404, "text/plain")

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_call


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8377), Handler).serve_forever()
