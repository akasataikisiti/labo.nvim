from pathlib import Path
import subprocess
import tempfile
import sys

with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    for name in ["projects", "knowledge", "inbox", "conversations", "questions"]:
        (root / name).mkdir()
    (root / "projects/a.md").write_text("# Development")
    (root / "inbox/a.md").write_text("# YouTube\n[会話](../conversations/b.md)")
    (root / "conversations/b.md").write_text("[元](../inbox/a.md)")
    (root / "knowledge/n.md").write_text("[元](../inbox/a.md)")
    (root / "questions/q.md").write_text("# 問い\nID abcd\n出典 inbox/a.md\n[元](../inbox/a.md)")
    (root / ".last").write_text(str(root / "inbox/a.md") + "\n")
    before = {p:p.read_bytes() for p in root.rglob("*") if p.is_file()}
    cmd = [sys.executable, "scripts/migrate.py", folder]
    subprocess.run(cmd,check=True)
    dest = root / "v2"
    assert not dest.exists()
    for _ in range(2):
        subprocess.run(cmd + ["--apply"],check=True)
    assert (dest / "projects/a.md").read_text() == "# Development"
    assert (dest / "projects/url-a.md").read_text().startswith("# YouTube")
    assert (dest / ".last").read_text().strip()==str(dest/"projects/url-a.md")
    for name in ("conversations/b.md","knowledge/n.md","questions/q.md"):
        assert "[元](../projects/url-a.md)" in (dest/name).read_text()
    assert "出典 projects/url-a.md" in (dest/"questions/q.md").read_text()
    assert all(p.read_bytes()==s for p,s in before.items())
    print("MIGRATION PASS")
