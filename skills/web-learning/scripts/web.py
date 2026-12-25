"""Fetch one public study page and keep readable, dated snapshots under web/."""
import argparse
from collections import defaultdict
from datetime import datetime, timezone
from hashlib import sha256
from html.parser import HTMLParser
import http.client
import ipaddress
from pathlib import Path
import re
import socket
import ssl
import tempfile
from urllib.parse import quote, urldefrag, urljoin, urlsplit

LIMIT = 4 * 1024 * 1024
HTML = {"text/html", "application/xhtml+xml"}
PLAIN = {"text/plain", "text/markdown"}


def parse_url(url):
    parts = urlsplit(url)
    if (parts.scheme not in ("http", "https") or not parts.hostname
            or parts.username is not None or "\\" in parts.netloc
            or "%" in parts.netloc or any(c.isspace() or ord(c) < 32 for c in url)):
        raise ValueError("認証情報を含まない公開 HTTP(S) URL を指定してください")
    port = 443 if parts.scheme == "https" else 80
    if parts.port not in (None, port):
        raise ValueError("標準ポートの URL のみ取得できます")
    host = parts.hostname.encode("idna").decode("ascii")
    path = quote(parts.path or "/", safe="/%:@!$&'()*+,;=-._~")
    if parts.query:
        path += "?" + quote(parts.query, safe="/?%:@!$&'()*+,;=-._~")
    return host, port, path


def public_socket(host, port):
    # Connect to the checked numeric address, even if DNS changes after lookup.
    addresses = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    error = None
    for family, kind, proto, _, addr in addresses:
        ip = ipaddress.ip_address(addr[0])
        if not ip.is_global or ip.is_multicast:
            continue
        sock = socket.socket(family, kind, proto)
        try:
            sock.settimeout(15)
            sock.connect(addr)
            return sock
        except OSError as exc:
            error = exc
            sock.close()
    if error:
        raise error
    raise ValueError("公開アドレス以外は取得できません")


def fetch(url):
    for _ in range(6):
        host, port, path = parse_url(url)
        conn = (http.client.HTTPSConnection if port == 443 else http.client.HTTPConnection)(host, port)
        try:
            conn.sock = public_socket(host, port)
            if port == 443:
                conn.sock = ssl.create_default_context().wrap_socket(conn.sock, server_hostname=host)
            conn.request("GET", path, headers={"User-Agent": "labo-web-learning/1.0",
                                               "Accept": "text/html,application/xhtml+xml,text/plain,text/markdown"})
            response = conn.getresponse()
            if response.status in (301, 302, 303, 307, 308) and response.getheader("Location"):
                url = urldefrag(urljoin(url, response.getheader("Location"))).url
                if port == 443 and urlsplit(url).scheme != "https":
                    raise ValueError("HTTPS から安全でない転送先への移動を中止しました")
                continue
            if response.status != 200:
                raise ValueError(f"ページを取得できません (HTTP {response.status})")
            kind = response.headers.get_content_type()
            if (not response.getheader("Content-Type") or kind not in HTML | PLAIN
                    or response.getheader("Content-Encoding", "identity").lower() != "identity"):
                raise ValueError("非圧縮の HTML・テキスト・Markdown のみ対応しています")
            if response.length is not None and response.length > LIMIT:
                raise ValueError("ページが 4 MiB を超えています")
            raw = response.read(LIMIT + 1)
            if len(raw) > LIMIT:
                raise ValueError("ページが 4 MiB を超えています")
            if response.length:
                raise ValueError("本文の取得が途中で終了しました")
            encoding = response.headers.get_content_charset()
            if not encoding and kind in HTML:
                match = re.search(rb"""<meta\b[^>]*?charset\s*=\s*["']?([\w.-]+)""", raw[:4096], re.I)
                if match:
                    encoding = match[1].decode("ascii")
            return url, kind, raw.decode(encoding or "utf-8-sig", errors="replace")
        finally:
            conn.close()
    raise ValueError("リダイレクトが多すぎます")


class Article(HTMLParser):
    skip = {"script", "style", "template", "noscript", "svg", "nav", "aside", "footer", "form", "iframe", "hidden"}
    void = {"area", "base", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}
    roles = {"main": "main", "article": "article", "navigation": "nav", "complementary": "aside",
             "contentinfo": "footer", "search": "form"}
    blocks = {"p", "div", "section", "header", "blockquote", "br", "ul", "ol", "dl", "dt", "dd",
              "table", "tr", "li", "pre", "main", "article", "body"}
    headings = {"h1", "h2", "h3", "h4", "h5", "h6"}

    def __init__(self):
        super().__init__()
        self.parts = []
        self.title = []
        self.tags = defaultdict(list)
        self.skipped = []
        self.in_title = self.pre = False
        self.starts = {}
        self.sections = {}

    def handle_starttag(self, tag, attrs):
        if tag in self.void:
            return
        if tag != "br":
            # Documentation sites often use nested divs with ARIA landmarks.
            attrs = dict(attrs)
            name = self.roles.get(attrs.get("role"), tag)
            if "hidden" in attrs or attrs.get("aria-hidden") == "true":
                name = "hidden"
            self.tags[tag].append(name)
            tag = name
        if tag in self.skip:
            self.skipped.append(tag)
        if self.skipped:
            return
        if tag == "title":
            self.in_title = True
        if tag in ("main", "article", "body"):
            self.starts[tag] = len(self.parts)
        if tag in self.blocks or tag in self.headings:
            self.parts.append("\n")
        if tag in self.headings:
            self.parts.append("#" * int(tag[1]) + " ")
        elif tag == "li":
            self.parts.append("- ")
        elif tag == "pre":
            self.pre = True
        elif tag in ("th", "td"):
            self.parts.append(" | ")

    def handle_endtag(self, tag):
        if self.tags.get(tag):
            tag = self.tags[tag].pop()
        if self.skipped:
            if tag == self.skipped[-1]:
                self.skipped.pop()
            return
        if tag == "title":
            self.in_title = False
        if tag == "pre":
            self.pre = False
        if tag in self.blocks or tag in self.headings:
            self.parts.append("\n")
        if tag in self.starts:
            self.sections.setdefault(tag, []).extend(self.parts[self.starts.pop(tag):])

    def handle_data(self, data):
        if self.skipped:
            return
        if self.in_title:
            self.title.append(data)
        else:
            self.parts.append(data if self.pre else re.sub(r"\s+", " ", data))

    def text(self):
        for tag in ("main", "article", "body", None):
            parts = self.sections.get(tag, []) if tag else self.parts
            body = re.sub(r"\n(?:[ \t]*\n)+", "\n\n", "".join(parts)).strip()
            if body:
                return body
        return ""


def snapshot(url, refresh=False):
    url = urldefrag(url).url
    parse_url(url)
    folder = Path("web") / sha256(url.encode()).hexdigest()
    for path in (folder.parent, folder):
        if path.is_symlink():
            raise ValueError("資料の保存先にシンボリックリンクは使えません")
        path.mkdir(exist_ok=True)
    if not refresh:
        for saved in sorted(folder.glob("*.txt"), reverse=True):
            if not saved.is_symlink() and saved.is_file():
                return saved

    final, kind, text = fetch(url)
    title = ""
    if kind in HTML:
        page = Article()
        page.feed(text)
        page.close()
        title = " ".join("".join(page.title).split())
        text = page.text()
    if not text.strip() or "\x00" in text:
        raise ValueError("読み取れる本文がありません")
    now = datetime.now(timezone.utc)
    dest = folder / now.strftime("%Y%m%dT%H%M%S.%fZ.txt")
    header = f"Title: {title}\nURL: {url}\nFinal URL: {final}\nFetched: {now.isoformat()}\n\n"
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        output = Path(tmp) / "page.txt"
        output.write_text(header + text + "\n", encoding="utf-8")
        output.rename(dest)
    return dest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url")
    parser.add_argument("--refresh", action="store_true", help="保存済み資料を残して再取得する")
    args = parser.parse_args()
    try:
        print(snapshot(args.url, args.refresh))
    except (ValueError, OSError, LookupError, http.client.HTTPException) as error:
        raise SystemExit(str(error))
