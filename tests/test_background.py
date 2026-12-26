"""Real Neovim clients, service, and workers with fake Codex and notifications."""
import os
from pathlib import Path
import subprocess
import tempfile
import time
import sqlite3
import atexit
import json
import socket
import runpy
from textwrap import dedent

def test_background():
    root = Path(tempfile.mkdtemp(prefix="labo-bg-"))
    env = dict(os.environ, HOME=str(root), PATH=str(root)+":"+os.environ["PATH"],
               NVIM_LOG_FILE=str(root/"log"), LABO_TEST=str(root))
    for name in ("STATE_HOME", "CONFIG_HOME", "CACHE_HOME", "DATA_HOME", "RUNTIME_DIR"):
        env["XDG_"+name] = str(root)
    env.update(GIT_AUTHOR_NAME="Labo", GIT_AUTHOR_EMAIL="labo@example.org",
               GIT_COMMITTER_NAME="Labo", GIT_COMMITTER_EMAIL="labo@example.org",
               GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1")
    subprocess.run(["git", "init", "-q", str(root/"wiki")], env=env, check=True)
    fake = root/"codex"
    fake.write_text("#!/usr/bin/env python3\n" + dedent('''
    import json,sys,os,uuid
    cwd=os.getcwd()
    thread=str(uuid.uuid4())
    def send(**kw):print(json.dumps(kw),flush=True)
    def event(method,**kw):send(method=method,params=dict(threadId=thread,turnId="t",**kw))
    for line in sys.stdin:
     m=json.loads(line)
     op=m.get("method")
     if op=="initialize": send(id=m["id"],result={})
     elif op and op.startswith("thread/"):
      if op=="thread/resume":thread=m["params"]["threadId"]
      reviewer="auto_review" if cwd.endswith("/alternate") else "user"
      assert m["params"]["approvalsReviewer"]==reviewer
      send(id=m["id"],result=dict(thread=dict(id=thread),cwd=cwd,approvalPolicy="on-request",approvalsReviewer=reviewer,sandbox=dict(type="workspaceWrite",networkAccess=False,writableRoots=[])))
     elif op=="turn/start":
      send(id=m["id"],result=dict(turn=dict(id="t")))
      send(id=50,method="item/commandExecution/requestApproval",params=dict(command="echo mock",threadId=thread,turnId="t"))
     elif op=="turn/interrupt":
      event("turn/completed",turn=dict(id="t",status="interrupted"))
     elif m.get("id")==50:
      assert m["result"]["decision"]=="accept"
      import time
      time.sleep(0.8)
      event("item/completed",item=dict(id="answer",type="agentMessage",phase="final_answer",text="DONE "+cwd))
      event("turn/completed",turn=dict(id="t",status="completed"))
    '''))
    fake.chmod(0o700)
    notify = root/"notify-send"
    notify.write_text("#!/usr/bin/env python3\n" + dedent("""
    import os,sys
    with open(os.path.join(os.environ["HOME"],"notifications"),"a") as f:
     print(sys.argv[-1],file=f)
    """))
    notify.chmod(0o700)

    def stop_pending():
        def call(**params):
            with socket.socket(socket.AF_UNIX) as client:
                client.settimeout(3)
                client.connect(str(root/"labo.nvim/jobs.sock"))
                client.sendall((json.dumps(dict(root=str(root/"wiki"), **params))+"\n").encode())
                return json.loads(client.makefile("rb").readline())
        if (root/"labo.nvim/jobs.sock").exists():
            for job in call(op="list")["jobs"]:
                if job["state"]=="running":
                    call(op="stop",key=job["key"])

    atexit.register(stop_pending)

    def run(script):
        path = root/"client.lua"
        path.write_text('''
    local root=vim.env.LABO_TEST
    local fn,api=vim.fn,vim.api
    require("labo").setup({root=root.."/wiki",prefix="s",systemd=false,git={enabled=true,auto_commit={after_answer=true}}})
    local S=require("labo.store")
    local R=require("labo.sessions")
    local AI=require("labo.ai")
    local D=require("labo.daemon")
    local function key(k) api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false) end
    local function wait(f) assert(vim.wait(6000,f,50),vim.inspect(D.jobs)) end
    local function project(name)
     local p=S.create(name,name)
     local cwd=root.."/"..name
     fn.mkdir(cwd)
     R.create(p,name,nil,"custom",cwd)
     local lines=vim.deepcopy(S.init)
     lines[7]="$experiment test"
     fn.writefile(lines,S.file(p,1))
     return p
    end
    ''' + script)
        subprocess.run(["nvim","--clean","--headless","-n","--cmd","set rtp^=.","-l",str(path)],
                       env=env,check=True,timeout=20)

    run('''
    local a,b=project("A"),project("B")
    vim.cmd.Labo()
    key("<CR><C-s>")
    assert(AI.job and AI.job.key, vim.inspect(AI.job))
    key("1j<CR><C-s>")
    wait(function() return #D.jobs==2 and D.jobs[1].queue[1] and D.jobs[2].queue[1] end)
    assert(not pcall(D.check,b,nil,1,root.."/A"))
    assert(not pcall(D.check,a,1,1,nil))
    ''')
    run('''
    vim.cmd.Labo()
    key("<CR>")
    assert(AI.job and AI.job.live.queue[1].title=="コマンド承認")
    key("spy")
    key("1j<CR>")
    assert(AI.job and AI.job.live.queue[1])
    key("sx")
    ''')
    # No frontend is running when the answer is saved.
    for _ in range(100):
        if "DONE " in (root/"wiki/labs/B/articles/init.md").read_text():
            break
        time.sleep(0.05)
    else:
        raise AssertionError("background answer missing")
    run('''
    vim.cmd.Labo()
    wait(function() return #D.jobs==2 and D.jobs[1].state~="running" and D.jobs[2].state~="running" end)
    local p=S.load(S.labs.."/B")
    assert(S.article(p,1).answer=="DONE "..root.."/B")
    assert(p.sessions.sessions[2].codex_id)
    local saved=vim.system({"git","-C",S.root,"show","HEAD:labs/B/articles/init.md"}):wait()
    assert(saved.code==0 and saved.stdout:find("DONE",1,true))
    assert(S.article(S.load(S.labs.."/A"),1).answer=="")
    vim.cmd.LaboJobs()
    assert(api.nvim_buf_line_count(0)==2)
    key("q")
    key("<CR>sa")
    api.nvim_buf_set_lines(0,0,-1,false,{"$experiment next"})
    key("<CR>")
    wait(function() return AI.job and AI.job.live.queue[1] end)
    fn.writefile({"edited"},S.file(p,1),"a")
    key("spy")
    wait(function() return not AI.job end)
    local j=D.call({op="history"}).jobs[1]
    assert(j.state=="failed" and D.call({op="detail",key=j.key}).answer:find("DONE"))
    assert(fn.readfile(S.file(p,1))[#fn.readfile(S.file(p,1))]=="edited")
    ''')
    run('''
    local p=project("C")
    local dir=root.."/alternate"
    fn.mkdir(dir)
    R.create(p,"other",nil,"custom",dir,"auto_review")
    R.select(p,2)
    vim.cmd.Labo()
    key("<CR>tb")
    local function submit()
     api.nvim_buf_set_lines(0,-2,-1,false,{"$experiment branch"})
     key("<C-s>")
    end
    submit()
    assert(AI.job and AI.job.id==2)
    key("[")
    assert(not AI.job,api.nvim_buf_get_name(0))
    key("tb")
    local buf=api.nvim_get_current_buf()
    submit()
    assert(api.nvim_get_current_buf()==buf and not S.load(p.path).a[3])
    key("3[GS5")
    submit()
    assert(AI.job and AI.job.id==3)
    p=S.load(p.path)
    wait(function() return D.find(p,2).queue[1] and D.find(p,3).queue[1] end)
    key("spy")
    key("2ggj<CR>")
    assert(AI.job and AI.job.id==2)
    key("spy")
    wait(function() return D.find(p,2).state=="completed" and D.find(p,3).state=="completed" end)
    local current=S.load(p.path)
    assert(S.article(current,2).answer=="DONE "..root.."/C")
    assert(S.article(current,3).answer=="DONE "..dir)
    assert(current.sessions.sessions[2].codex_id~=current.sessions.sessions[3].codex_id)
    assert(table.concat(api.nvim_buf_get_lines(0,0,-1,false)):find("DONE",1,true))
    ''')
    with sqlite3.connect(root/"labo.nvim/jobs.sqlite3") as db:
        assert db.execute("SELECT count(*) FROM jobs WHERE state='running'").fetchone()[0]==0
    notices=(root/"notifications").read_text()
    assert "コマンド承認" in notices and "完了" in notices and "中断" in notices

    # Simulate a restart with a saved result still awaiting the article write.
    Server=runpy.run_path("daemon/server.py")["Server"]
    recovery=root/"restart"
    recovery.mkdir()
    server=Server(recovery,"nvim")
    server.record(dict(key="test",root="demo",state="running",queue=[{"token":123}]),answer="recovered")
    server.db.close()
    server=Server(recovery,"nvim")
    job=server.handle(dict(op="history",root="demo"))["jobs"][0]
    assert job["state"]=="interrupted" and "queue" not in job
    assert server.handle(dict(op="detail",root="demo",key="test"))["answer"]=="recovered"
    server.db.close()
    atexit.unregister(stop_pending)
    print("background PASS")


if __name__ == "__main__":
    test_background()
