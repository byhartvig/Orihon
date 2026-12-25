"""Asks Apple whether the keys in the secrets are right, and prints the team they belong to. What is wrong is told on stderr, without the values.

APP_STORE_KEY_ID=… APP_STORE_ISSUER_ID=… python3 tests/apple.py key.p8
"""
import base64, json, os, re, subprocess, sys, time, urllib.error, urllib.request


def plain(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def token(path, key, issuer):
    now = int(time.time())
    parts = [{"alg": "ES256", "kid": key, "typ": "JWT"}, {"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}]
    text = ".".join(plain(json.dumps(part).encode()) for part in parts)
    signed = subprocess.run(["openssl", "dgst", "-sha256", "-sign", path], input=text.encode(), capture_output=True, check=True).stdout
    # Two numbers, each with its length before it. Apple wants them side by side, 32 bytes each.
    first = signed[4:4 + signed[3]]
    second = signed[6 + signed[3]:]
    return text + "." + plain(b"".join(number.lstrip(b"\0").rjust(32, b"\0") for number in (first, second)))


def main():
    key, issuer = os.environ["APP_STORE_KEY_ID"], os.environ["APP_STORE_ISSUER_ID"]
    if not re.fullmatch(r"[A-Z0-9]{10}", key):
        sys.exit("::error::APP_STORE_KEY_ID doesn't look like a Key ID, which is 10 letters and digits")
    if not re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", issuer):
        sys.exit("::error::APP_STORE_ISSUER_ID doesn't look like an Issuer ID, which is a long code with four hyphens")
    ask = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/bundleIds?limit=200", headers={"Authorization": "Bearer " + token(sys.argv[1], key, issuer)})
    try:
        with urllib.request.urlopen(ask, timeout=60) as answer:
            ids = json.load(answer)["data"]
    except urllib.error.HTTPError as error:
        sys.exit(f"::error::Apple says {error.code}: " + {401: "the key, the Key ID and the Issuer ID don't belong together", 403: "the key isn't allowed to do this. It needs the role Admin"}.get(error.code, "something is wrong with the key"))
    print({one["attributes"]["identifier"]: one["attributes"]["seedId"] for one in ids}.get("dk.byhartvig.orihon") or sys.exit("::error::The key belongs to a team that doesn't have the app"))


if __name__ == "__main__":
    main()
