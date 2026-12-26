"""Per-user job registry and supervisor. Only workers own Codex connections."""
import asyncio
import contextlib
import fcntl
import json
import os
from pathlib import Path
import secrets
import shutil
import sqlite3
import stat
import sys
import time

LIMIT = 32 * 1024 * 1024
WORKER = Path(__file__).resolve().with_name("worker.lua")


def line(obj):
    return (json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n").encode()


def overlaps(a, b):
    return os.path.commonpath((a, b)) in (a, b)


class Server:
    def __init__(self, home, nvim):
        self.nvim = nvim
        self.active = {}
        self.pending = {}
        self.lock = asyncio.Lock()
        self.changed()
        self.db = sqlite3.connect(home / "jobs.sqlite3")
        self.db.execute("""CREATE TABLE IF NOT EXISTS jobs (
            id TEXT PRIMARY KEY, root TEXT, state TEXT, seen INTEGER,
            data TEXT, answer TEXT)""")
        for key, data in self.db.execute("SELECT id,data FROM jobs WHERE state='running'").fetchall():
            job = json.loads(data)
            job.update(error="管理サービスとの接続が失われました。記事と作業先を確認してください", waiting=False,
                       ended=int(time.time()))
            self.db.execute("UPDATE jobs SET state='interrupted',data=? WHERE id=?",
                            (json.dumps(job, ensure_ascii=False), key))
        self.db.commit()

    def changed(self):
        self.version = secrets.token_hex(12)

    def record(self, job, state="running", answer=None):
        data = {k: v for k, v in job.items() if k != "queue"}
        self.db.execute("INSERT OR REPLACE INTO jobs VALUES (?,?,?,0,?,?)",
                        (job["key"], job["root"], state, json.dumps(data, ensure_ascii=False), answer))
        self.db.commit()
        self.changed()

    def history(self, root, full):
        query = "SELECT id,state,seen,data FROM jobs WHERE root=? AND state!='running'"
        if not full:
            query += " AND seen=0"
        for key, state, seen, data in self.db.execute(query + " ORDER BY rowid DESC", (root,)):
            j = json.loads(data)
            if not full:
                j.pop("log", None)
            yield dict(j, state=state, seen=bool(seen))

    def check(self, args):
        cwd = args.get("cwd")
        if cwd and (not os.path.isabs(cwd) or not os.path.isdir(cwd) or os.path.realpath(cwd) != cwd):
            raise ValueError("開発先を確認してください")
        for j, _ in self.active.values():
            same_project = j["path"] == args["path"]
            same_target = j["id"] == args.get("id") or j["index"] == args.get("index")
            same_thread = args.get("thread") and args["thread"] == j.get("thread")
            both_questions = args.get("question") and j.get("question")
            if ((same_project and (args.get("move") or same_target)) or same_thread
                    or (cwd and not both_questions and overlaps(cwd, j["cwd"]))):
                raise ValueError(f'実行中の作業と重なります · {j["name"]} #{j["id"]} · {j["cwd"]}')

    def dispatch(self, root):
        # Reserve a slot before yielding to asyncio. Pending prompts stay in memory.
        active = [j for j, _ in self.active.values() if j["root"] == root and not j["waiting"]]
        # Source skills share a writable sources/ directory. Read-only questions
        # in that project and independent work elsewhere can still proceed.
        writers = {j["cwd"] for j in active if j["question"] and j["skill"]}
        for key in list(self.pending):
            job, _ = self.active[key]
            if job["root"] != root:
                continue
            args = self.pending[key]
            if len(active) >= args.get("limit", 3):
                break
            if job["question"] and job["skill"]:
                if job["cwd"] in writers:
                    continue
                writers.add(job["cwd"])
            self.pending.pop(key)
            job.update(waiting=False, status="起動中")
            self.record(job)
            asyncio.create_task(self.supervise(job, args))
            active.append(job)

    async def notify(self, j, message):
        if not j["notify"] or not shutil.which("notify-send"):
            return
        with contextlib.suppress(OSError):
            p = await asyncio.create_subprocess_exec(
                "notify-send", "-a", "Labo", "--", f'Labo · {j["name"]} #{j["id"]}', message)
            await p.wait()

    async def supervise(self, job, args):
        key = job["key"]
        state, answer, proc = "failed", None, None
        saving = False
        try:
            proc = await asyncio.create_subprocess_exec(
                self.nvim, "--clean", "--headless", "-n", "-i", "NONE", "-l", str(WORKER),
                stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL, limit=LIMIT)
            self.active[key] = job, proc
            proc.stdin.write(line(args))
            if job.get("stopping"):
                proc.stdin.write(line({"op": "stop"}))
            while True:
                raw = await proc.stdout.readline()
                if not raw:
                    raise RuntimeError("ワーカーの接続が終了しました")
                msg = json.loads(raw)
                if "finish" in msg:
                    answer = msg.get("answer")
                    job.update(status="保存中", queue=[], error=msg.get("error"),
                               thread=msg.get("thread") or job.get("thread"))
                    self.record(job, answer=answer)
                    await self.lock.acquire()
                    saving = True
                    proc.stdin.write(line({"op": "save"}))
                elif "saved" in msg:
                    state = msg["saved"]
                    job["error"] = msg.get("error")
                    break
                else:
                    old = job["queue"]
                    job.update(msg)
                    if job["queue"] and (not old or old[0]["token"] != job["queue"][0]["token"]):
                        asyncio.create_task(self.notify(job, job["queue"][0]["title"]))
                    self.record(job)
        except Exception as exc:
            job["error"] = str(exc)
        finally:
            if saving:
                self.lock.release()
            if proc:
                proc.stdin.close()
                try:
                    await asyncio.wait_for(proc.wait(), 4)
                except asyncio.TimeoutError:
                    proc.kill()
                    await proc.wait()
            job.update(ended=int(time.time()), queue=[])
            if state == "interrupted":
                job["error"] = "中断しました"
            self.record(job, state, answer if state != "completed" else None)
            self.active.pop(key)
            self.dispatch(job["root"])
            message = "要確認 · :LaboJobs" if job.get("error") else "完了"
            await self.notify(job, "中断" if state == "interrupted" else message)

    def handle(self, a):
        self.last_request = time.monotonic()
        op, root = a["op"], a["root"]
        if op == "list":
            if a.get("version") == self.version:
                return {}
            jobs = [j for j, _ in self.active.values() if j["root"] == root]
            return dict(version=self.version, jobs=jobs + list(self.history(root, False)))
        if op == "history":
            return dict(jobs=[j for j, _ in self.active.values() if j["root"] == root]
                        + list(self.history(root, True)))
        if op == "detail":
            row = self.db.execute("SELECT answer FROM jobs WHERE root=? AND id=?", (root, a["key"])).fetchone()
            return dict(answer=row[0] if row else None)
        if op == "seen":
            self.db.execute("UPDATE jobs SET seen=1 WHERE root=? AND id=? AND state!='running'", (root, a["key"]))
            self.db.commit()
            self.changed()
            return {}
        if op in ("start", "question", "check"):
            if op != "check":
                a["question"] = op == "question"
                if type(a.get("limit", 3)) is not int or a.get("limit", 3) < 1:
                    raise ValueError("同時実行数を確認してください")
            self.check(a)
            if op == "check":
                return dict(questions=True)
            key = secrets.token_hex(16)
            job = {k: a[k] for k in ("root", "path", "name", "id", "index", "cwd", "notify", "file")}
            job.update(key=key, started=int(time.time()), status="順番待ち", state="running",
                       question=a["question"], skill=a.get("skill"), waiting=True,
                       queue=[], log=[], thread=a.get("thread"))
            for old in self.history(root, False):
                if old["path"] == job["path"] and old["id"] == job["id"]:
                    self.db.execute("UPDATE jobs SET seen=1 WHERE id=?", (old["key"],))
            self.record(job)
            self.active[key] = job, None
            self.pending[key] = a
            self.dispatch(root)
            return dict(job=job)
        job, proc = self.active.get(a["key"], (None, None))
        if not job or job["root"] != root or job["status"] == "保存中":
            raise ValueError("ジョブは起動中または終了済みです")
        if op == "stop" and job["waiting"]:
            self.pending.pop(job["key"])
            self.active.pop(job["key"])
            job.update(waiting=False, ended=int(time.time()), error="待機中に中断しました")
            self.record(job, "interrupted")
            asyncio.create_task(self.notify(job, "中断"))
            self.dispatch(root)
            return {}
        if op == "stop" and not proc:
            job["stopping"] = True
            return {}
        if not proc or (job["question"] and op != "stop"):
            raise ValueError("このジョブには追加指示を送れません")
        if op not in ("respond", "stop", "steer"):
            raise ValueError("不明な操作です")
        if op == "respond":
            if not any(q["token"] == a["token"] for q in job["queue"]):
                raise ValueError("依頼が更新されました。開き直してください")
            job["queue"] = [q for q in job["queue"] if q["token"] != a["token"]]
            self.changed()
        proc.stdin.write(line(a))
        return {}

    async def client(self, reader, writer):
        try:
            raw = await asyncio.wait_for(reader.readline(), 5)
            result = self.handle(json.loads(raw))
            writer.write(line(result))
        except Exception as exc:
            writer.write(line(dict(failure=str(exc))))
        finally:
            with contextlib.suppress(ConnectionError):
                await writer.drain()
            writer.close()


async def main(home, nvim):
    os.umask(0o077)
    home.mkdir(parents=True, exist_ok=True, mode=0o700)
    st = home.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o077:
        raise RuntimeError("Labo の状態ディレクトリには所有者専用の権限が必要です")
    with (home / "lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        sock = home / "jobs.sock"
        if sock.is_socket():
            sock.unlink()
        server = Server(home, nvim)
        server.last_request = time.monotonic()
        async with await asyncio.start_unix_server(server.client, path=str(sock), limit=LIMIT):
            while True:
                await asyncio.sleep(60)
                if not server.active and time.monotonic() - server.last_request >= 60:
                    return


if __name__ == "__main__":
    asyncio.run(main(Path(sys.argv[1]), sys.argv[2]))
