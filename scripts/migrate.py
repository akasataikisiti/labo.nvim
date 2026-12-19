"""Copy a v1 Wiki to a validated project-based v2 tree. Originals are never moved."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import tempfile

MARK = ".labo-projects-v2"


def migrate(root, publish=False):
    root = Path(root).expanduser().resolve(strict=True)
    dest = root / "v2"
    if (dest / MARK).is_file():
        print("Already migrated", dest)
        return
    if dest.exists() or (root / MARK).exists():
        raise ValueError("Refusing to overwrite an existing directory")
    files = {}
    for entry in root.iterdir():
        if entry.name.startswith(".") and entry.name != ".last":
            continue
        for f in [entry, *entry.rglob("*")]:
            if f.is_symlink():
                raise ValueError(f"Review symlink before migration: {f}")
            if f.is_file():
                files[f.relative_to(root)] = f
    if not files:
        raise ValueError("No Wiki files")
    mapping = {}
    used = set(files)
    for rel in files:
        if rel.parent == Path("inbox") and rel.suffix == ".md":
            target = Path("projects") / rel.name
            while target in used:
                target = target.with_name("url-" + target.name)
            used.add(target)
            mapping[rel.as_posix()] = target.as_posix()

    def convert(text, rel):
        def link(match):
            return match[1] + mapping.get(match[2], match[2]) + match[3]
        text = re.sub(r"(\]\((?:\.\./|\./)?)(inbox/[^)#\n]+\.md)([#)])", link, text)
        if rel.parent == Path("questions"):
            source = re.search(r"^出典 (inbox/.*\.md)$", text, re.M)
            if source and source[1] in mapping:
                new = mapping[source[1]]
                text = text.replace("出典 " + source[1], "出典 " + new, 1)
                title = text.splitlines()[0].removeprefix("# ").strip()
                uid = hashlib.sha256((new + "\nq:" + " ".join(title.split())).encode()).hexdigest()
                text = re.sub(r"^ID [a-f0-9]+$", "ID " + uid, text, count=1, flags=re.M)
        if rel.name == ".last":
            old = Path(text.strip())
            if old.is_relative_to(root):
                name = old.relative_to(root).as_posix()
                return str(dest / mapping.get(name, name)) + "\n"
        return text

    print(f"{len(files)} files, {len(mapping)} inbox entries → projects")
    if not publish:
        return
    stage = Path(tempfile.mkdtemp(prefix=".labo-stage-", dir=root))
    for rel, original in files.items():
        out = stage / mapping.get(rel.as_posix(), rel)
        out.parent.mkdir(parents=True, exist_ok=True)
        raw = original.read_bytes()
        if rel.suffix == ".md" or rel.name == ".last":
            raw = convert(raw.decode(), rel).encode()
        with out.open("xb") as handle:
            handle.write(raw)
        shutil.copystat(original, out)
        if out.read_bytes() != raw:
            raise IOError(out)
    for rel in mapping.values():
        assert (stage / rel).is_file()
    for note in stage.rglob("*.md"):
        for link in re.findall(r"\]\((\.\./(?:projects|knowledge|conversations|videos)/[^)#\n]+\.md)", note.read_text()):
            if not (note.parent / link).is_file():
                raise ValueError(f"Unresolved reference: {note.name} {link}")
    (stage / MARK).write_text("2\n")
    if dest.exists():
        raise FileExistsError(dest)
    os.rename(stage, dest)
    print("Verified and activated", dest)


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("root")
    cli.add_argument("--apply", action="store_true")
    args = cli.parse_args()
    migrate(args.root, args.apply)
