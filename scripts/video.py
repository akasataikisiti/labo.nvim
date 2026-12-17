"""Fetch public video text. Only the explicit frames action requests video data."""
import html
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

BASE = ["yt-dlp", "--ignore-config", "--no-cache-dir", "--no-playlist", "-I", "1",
        "--socket-timeout", "10", "--retries", "1", "--fragment-retries", "1",
        "--no-progress", "--no-warnings", "--no-live-from-start"]


def provider(url):
    u = urlsplit(url)
    host = (u.hostname or "").lower()
    if u.scheme not in ("http", "https") or u.username or u.password or u.port:
        raise ValueError("公開 URL を指定してください")
    if host in ("x.com", "twitter.com", "www.x.com", "www.twitter.com", "mobile.twitter.com"):
        if re.match(r"/(?:[\w]+|i/web)/status/\d+", u.path):
            return "X"
    if host in ("youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
                "youtu.be", "www.youtube-nocookie.com"):
        if host == "youtu.be" or u.path == "/watch" or u.path.startswith(("/shorts/", "/live/", "/embed/")):
            return "YouTube"
    raise ValueError("YouTube 動画または X の投稿 URL が必要です")


def clean(s):
    return " ".join(html.unescape(re.sub(r"<[^>]{1,120}>", "", s or "")).split())


def subtitles(path):
    text = path.read_text(encoding="utf-8-sig")
    if path.suffix == ".json3":
        for e in json.loads(text).get("events", []):
            line = clean("".join(s.get("utf8", "") for s in e.get("segs", [])))
            if line:
                yield [int(e.get("tStartMs", 0) / 1000), line]
    else:
        prev = ""
        for block in re.split(r"\n\s*\n", text):
            match = re.search(r"(?m)^(?:(\d+):)?(\d+):(\d+)[.,]\d+ --> [^\n]+\n", block)
            if not match:
                continue
            h, m, s = (int(part or 0) for part in match.groups())
            lines = [clean(line) for line in block[match.end():].splitlines()]
            new = " ".join(line for line in lines if line and line != prev)
            if new:
                yield [3600*h+60*m+s, new]
            if lines:
                prev = lines[-1]


def quick(url):
    site = provider(url)
    with tempfile.TemporaryDirectory() as tmp:
        cmd = BASE + ["--skip-download", "--write-info-json", "--write-subs",
                      "--write-auto-subs", "--sub-langs", "ja-orig,ja,en-orig,en",
                      "--sub-format", "json3/vtt", "-o", "source.%(ext)s", "--", url]
        result = subprocess.run(cmd, cwd=tmp, capture_output=True, timeout=100)
        info = Path(tmp, "source.info.json")
        if not info.exists():
            # Some sites reject captions even though their metadata is public.
            result = subprocess.run(BASE+["-J", "--", url], cwd=tmp, capture_output=True, timeout=55)
            if result.returncode:
                raise ValueError("公開情報を取得できません。URL、公開範囲、接続を確認してください。ローカル動画は l で指定できます")
            data = json.loads(result.stdout)
            if data.get("entries"):
                data = data["entries"][0]
        else:
            data = json.loads(info.read_text())
        captions, language = [], ""
        for code in ("ja-orig", "ja", "en-orig", "en"):
            for ext in ("json3", "vtt"):
                file = Path(tmp, f"source.{code}.{ext}")
                if file.is_file():
                    try:
                        captions = list(subtitles(file))
                    except (ValueError, TypeError):
                        continue
                    if captions:
                        language = code
                        break
            if captions:
                break
        return dict(site=site, url=url, title=clean(data.get("title")) or site,
                    author=clean(data.get("channel") or data.get("uploader")),
                    duration=int(data.get("duration") or 0), description=(data.get("description") or "")[:6000],
                    chapters=[[int(c.get("start_time") or 0), clean(c.get("title"))]
                              for c in data.get("chapters") or []], captions=captions, language=language)


def frames(source, dest, local=False):
    with tempfile.TemporaryDirectory() as tmp:
        if local:
            video = Path(source).resolve(strict=True)
            if not video.is_file():
                raise ValueError("動画ファイルを指定してください")
        else:
            provider(source)
            cmd = BASE + ["--match-filter", "!is_live & duration < 3601",
                          "--max-filesize", "150M", "-f",
                          "bv*[height<=480][filesize<150M]/b[height<=480]/b[height<=720]",
                          "-o", "clip.%(ext)s", "--", source]
            result = subprocess.run(cmd, cwd=tmp, capture_output=True, timeout=150)
            files = [p for p in Path(tmp).glob("clip.*") if p.suffix not in (".part", ".ytdl")]
            if result.returncode or not files:
                raise ValueError("映像を取得できません。l で手元の動画ファイルを指定できます")
            video = files[0]
        probe = subprocess.run(["ffprobe", "-v", "error", "-protocol_whitelist", "file",
                                "-show_entries", "format=duration", "-of", "csv=p=0", str(video)],
                               capture_output=True, timeout=15, check=True)
        duration = float(probe.stdout)
        images = []
        for i in range(8):
            t = duration*(i+0.5)/8
            target = Path(dest, f"{i+1:02d}.jpg")
            subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-n", "-ss", str(t),
                            "-protocol_whitelist", "file", "-i", str(video), "-frames:v", "1",
                            "-vf", "scale=1024:640:force_original_aspect_ratio=decrease", "-q:v", "3",
                            str(target)], timeout=25, capture_output=True, check=True)
            if target.is_file():
                images.append([int(t), str(target)])
        if not images:
            raise ValueError("フレームを抽出できませんでした")
        return images


if __name__ == "__main__":
    try:
        mode, source = sys.argv[1:3]
        print(json.dumps(quick(source) if mode == "quick" else frames(source, sys.argv[3], mode == "local"),
                         ensure_ascii=False))
    except FileNotFoundError as e:
        sys.exit("見つかりません: " + str(e.filename))
    except subprocess.TimeoutExpired:
        sys.exit("取得がタイムアウトしました。時間を置いて再試行してください")
    except subprocess.CalledProcessError:
        sys.exit("映像を読み取れません。ffmpeg と動画の形式を確認してください")
    except (ValueError, OSError) as e:
        sys.exit(str(e))
