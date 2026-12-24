"""Prepare public YouTube study material under the current sources directory."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile
from urllib.parse import parse_qs, urlsplit

BASE = ["yt-dlp", "--ignore-config", "--no-playlist", "--no-cache-dir",
        "--no-progress", "--socket-timeout", "15", "--retries", "1"]


def video_id(value):
    u = urlsplit(value)
    if u.scheme == "https" and u.hostname == "youtu.be":
        value = u.path[1:]
    elif u.scheme == "https" and u.hostname in ("youtube.com", "www.youtube.com", "m.youtube.com"):
        if u.path == "/watch":
            value = parse_qs(u.query).get("v", [""])[0]
        elif u.path.startswith(("/shorts/", "/live/", "/embed/")):
            value = u.path.split("/")[2]
    if not re.fullmatch(r"[A-Za-z0-9_-]{11}", value):
        raise ValueError("YouTube の動画 URL または動画 ID を指定してください")
    return value


def seconds(value):
    if not re.fullmatch(r"(?:\d+:)?\d+:[0-5]\d", value):
        raise ValueError("時刻は MM:SS または HH:MM:SS で指定してください")
    total = 0
    for part in value.split(":"):
        total = total * 60 + int(part)
    return total


def timestamp(n):
    return f"{n // 3600:02d}:{n // 60 % 60:02d}:{n % 60:02d}"


def directory(path):
    if path.is_symlink():
        raise ValueError(f"リンクを保存先に指定できません: {path}")
    path.mkdir(exist_ok=True)
    return path


def run(cmd, tmp):
    # ffmpeg may log a signed URL containing the viewer's IP.
    result = subprocess.run(cmd, cwd=tmp, timeout=180, stdout=subprocess.DEVNULL,
                            stderr=subprocess.PIPE)
    if result.returncode:
        reason = "リクエスト制限 (429)" if b"429" in result.stderr else "取得・変換エラー"
        raise ValueError(f"{cmd[0]}: {reason}。動画の公開範囲・通信・時刻を確認してください")


def transcript(raw):
    for event in json.loads(raw.read_text(encoding="utf-8-sig")).get("events", []):
        text = "".join(s.get("utf8", "") for s in event.get("segs", []))
        text = " ".join(text.split())
        if text:
            yield f"[{timestamp(event['tStartMs'] // 1000)}] {text}"


def captions(base, url, tmp, lang):
    if lang:
        if not re.fullmatch(r"[a-zA-Z0-9-]{2,20}", lang):
            raise ValueError("Invalid language")
        base = directory(base / lang)
    dest = base / "transcript.md"
    if dest.is_symlink():
        raise ValueError("Invalid transcript path")
    if not dest.exists():
        codes = [lang] if lang else ["ja-orig", "ja", "en-orig", "en"]
        run(BASE + ["--skip-download", "--write-info-json", "-o", "source.%(ext)s", "--", url], tmp)
        info = json.loads((tmp / "source.info.json").read_text())
        manual = info.get("subtitles") or {}
        auto = info.get("automatic_captions") or {}
        code = next((c for c in codes if c in manual or c in auto), None)
        if not code:
            raise ValueError("指定言語の字幕を取得できません")
        mode = "--write-subs" if code in manual else "--write-auto-subs"
        run(BASE + ["--load-info-json", "source.info.json", "--skip-download", mode,
                    "--sub-langs", code, "--sub-format", "json3", "-o", "source.%(ext)s"], tmp)
        raw = tmp / f"source.{code}.json3"
        lines = list(transcript(raw))
        if not lines:
            raise ValueError("字幕が空です")
        metadata = {k: info.get(k) for k in ("id", "title", "channel", "duration")}
        metadata.update(url=url, language=code, automatic=code not in manual)
        (tmp / "metadata.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2))
        (tmp / dest.name).write_text("\n".join(lines) + "\n", encoding="utf-8")
        # Publish only complete results. Keep temporary signed media URLs out of metadata.
        for f in (raw, tmp / "metadata.json", tmp / dest.name):
            f.replace(base / f.name)
    print(dest)


def frames(base, url, tmp, start, end, fps):
    length = end - start
    if not 1 <= length <= 60 or length * fps > 60:
        raise ValueError("1回60枚以内で、終了時刻を開始時刻より後にしてください")
    metadata = base / "metadata.json"
    if metadata.is_file() and not metadata.is_symlink():
        duration = json.loads(metadata.read_text()).get("duration")
        if duration and end > duration:
            raise ValueError(f"動画の長さは {timestamp(int(duration))} です")
    dest = directory(base / "frames") / f"{start}-{end}-{fps}fps"
    if dest.is_symlink():
        raise ValueError("Invalid frame path")
    if not dest.exists():
        run(BASE + ["--download-sections", f"*{start}-{end}",
                    "-f", "bv[ext=mp4][height<=1080][protocol=https]",
                    "-o", "sample.%(ext)s", "--", url], tmp)
        images = directory(tmp / "images")
        run(["ffmpeg", "-nostdin", "-v", "error", "-protocol_whitelist", "file",
             "-i", "sample.mp4", "-vf", f"fps={fps}", "-frames:v", str(length * fps),
             "-q:v", "2", "images/%03d.jpg"], tmp)
        if not list(images.glob("*.jpg")):
            raise ValueError("静止画を取得できません")
        images.rename(dest)
    for path in sorted(dest.glob("*.jpg")):
        if not path.is_symlink():
            print(path)


def main():
    parser = argparse.ArgumentParser()
    modes = parser.add_subparsers(required=True, dest="mode")
    cap = modes.add_parser("captions")
    cap.add_argument("video")
    cap.add_argument("--lang")
    frame = modes.add_parser("frames")
    frame.add_argument("video")
    frame.add_argument("start", type=seconds)
    frame.add_argument("end", type=seconds)
    frame.add_argument("--fps", type=int, choices=[1, 2, 4], default=1)
    args = parser.parse_args()
    vid = video_id(args.video)
    url = "https://www.youtube.com/watch?v=" + vid
    base = directory(directory(Path("youtube")) / vid)
    with tempfile.TemporaryDirectory(dir=base) as folder:
        tmp = Path(folder)
        if args.mode == "captions":
            captions(base, url, tmp, args.lang)
        else:
            frames(base, url, tmp, args.start, args.end, args.fps)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error))
