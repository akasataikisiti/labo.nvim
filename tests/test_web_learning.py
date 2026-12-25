"""Exercise the bundled web-learning helper without external requests."""
import io
from pathlib import Path
import os
import socket
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "skills/web-learning/scripts"))
import web

URL = "https://example.org/guide"


class WebLearning(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(tmp.name)

    def test_extract_cache_and_refresh(self):
        html = """<title>資料 &amp; 実例</title><body>
        <div role="navigation">menu</div><div role="main"><div><h1>入門</h1></div>
        <script>script</script><aside>sidebar</aside><nav>nav</nav>
        <div hidden><div>secret</div></div><p>これは<strong>本文</strong>です。</p>
        <pre><code>if a &lt; b:
    print(a)</code></pre><ol><li>準備</li><li>実行</li></ol></div>footer</body>"""
        with patch.object(web, "fetch", return_value=(URL, "text/html", html)) as fetch:
            first = web.snapshot(URL + "#part1")
            self.assertEqual(first, web.snapshot(URL + "#part2"))
            fetch.assert_called_once_with(URL)
            body = first.read_text(encoding="utf-8")
            for term in ("資料 & 実例", "# 入門", "これは本文です。", "if a < b:\n    print(a)", "- 実行"):
                self.assertIn(term, body)
            for term in ("menu", "script", "sidebar", "nav", "secret", "footer"):
                self.assertNotIn(term, body)
            fetch.return_value = (URL, "text/plain", "updated")
            latest = web.snapshot(URL, refresh=True)
            self.assertNotEqual(first, latest)
            self.assertEqual(first.read_text(encoding="utf-8"), body)
            self.assertEqual(web.snapshot(URL), latest)
            self.assertIn("updated", latest.read_text(encoding="utf-8"))
            self.assertNotEqual(latest, web.snapshot(URL + "?lang=ja"))

    def test_no_empty_or_partial_snapshot(self):
        with patch.object(web, "fetch", return_value=(URL, "text/html", "<script>app()</script>")):
            with self.assertRaises(ValueError):
                web.snapshot(URL)
        self.assertFalse(list(Path("web").rglob("*.txt")))

    def test_unsafe_url_and_output(self):
        for url in ("file:///tmp/note", "https://user:pass@example.org/", "http://example.org:8080/"):
            with self.assertRaises(ValueError):
                web.snapshot(url)
        Path("web").symlink_to(Path.cwd(), target_is_directory=True)
        with self.assertRaises(ValueError):
            web.snapshot(URL)

    def test_nonpublic_address(self):
        for host in ("127.0.0.1", "10.0.0.1", "169.254.169.254", "::1", "ff02::1"):
            with patch.object(socket, "socket") as sock, self.assertRaises(ValueError):
                web.public_socket(host, 80)
            sock.assert_not_called()

    def response(self, headers, body=b""):
        sock = Mock()
        sock.makefile.return_value = io.BytesIO(b"HTTP/1.1 " + headers + b"\r\n\r\n" + body)
        return sock

    def test_redirect_and_charset(self):
        first = self.response(b"301 Moved\r\nLocation: /ja")
        second = self.response(b"200 OK\r\nContent-Type: text/html",
                               '<meta charset="shift_jis">入門'.encode("shift_jis"))
        with patch.object(web, "public_socket", side_effect=[first, second]) as connect:
            url, kind, text = web.fetch("http://example.org/guide")
            self.assertEqual(connect.call_count, 2)
            self.assertEqual(url, "http://example.org/ja")
            self.assertEqual(kind, "text/html")
            self.assertIn("入門", text)

    def test_redirect_to_localhost_blocked(self):
        first = self.response(b"302 Found\r\nLocation: http://127.0.0.1/")
        with patch.object(socket, "getaddrinfo", side_effect=[
            [(socket.AF_INET, socket.SOCK_STREAM, 6, "", (ip, 80))] for ip in ("8.8.8.8", "127.0.0.1")
        ]), patch.object(socket, "socket", return_value=first) as sock:
            with self.assertRaises(ValueError):
                web.fetch("http://example.org/")
            sock.assert_called_once()
            first.connect.assert_called_once_with(("8.8.8.8", 80))

    def test_download_errors(self):
        for headers in (b"403 Forbidden", b"200 OK\r\nContent-Type: application/pdf",
                        b"200 OK\r\nContent-Type: text/plain\r\nContent-Length: 5000000",
                        b"200 OK\r\nContent-Type: text/plain\r\nContent-Length: 10"):
            with patch.object(web, "public_socket", return_value=self.response(headers, b"test")):
                with self.assertRaises(ValueError):
                    web.snapshot("http://example.org")
        self.assertFalse(list(Path("web").rglob("*.txt")))


if __name__ == "__main__":
    unittest.main()
