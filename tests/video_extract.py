"""Offline fixtures for the X metadata path and WebVTT caption parsing."""
import importlib.util
import json
import tempfile
from pathlib import Path
from unittest.mock import patch
from subprocess import CompletedProcess

spec = importlib.util.spec_from_file_location("video", Path(__file__).resolve().parents[1]/"scripts/video.py")
video = importlib.util.module_from_spec(spec)
spec.loader.exec_module(video)


def fixture(args, cwd, **kwargs):
    assert "--skip-download" in args and "--ignore-config" in args
    assert args[-1] == "https://x.com/example/status/123"
    (Path(cwd)/"source.info.json").write_text(json.dumps(
        {"title":"デモ","uploader":"投稿者","description":"映像の説明","duration":12}))
    return CompletedProcess(args,0)


with patch.object(video.subprocess,"run",fixture):
    data=video.quick("https://x.com/example/status/123")
    assert data["site"]=="X" and not data["captions"] and data["author"]=="投稿者"

with tempfile.TemporaryDirectory() as tmp:
    file=Path(tmp)/"source.ja.vtt"
    file.write_text("WEBVTT\n\n00:01:02.000 --> 00:01:04.000\n最初の行\n\n00:01:04.000 --> 00:01:05.000\n最初の行\n次の行\n")
    assert list(video.subtitles(file))==[[62,"最初の行"],[64,"次の行"]]
print("VIDEO EXTRACT PASS")
