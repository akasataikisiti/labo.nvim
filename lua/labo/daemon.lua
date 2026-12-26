local uv,fn=vim.uv,vim.fn
local S=require("labo.store")
local notify=require("labo.style").notify
local dir=vim.fs.dirname(uv.fs_realpath(debug.getinfo(1,"S").source:sub(2)))
local server=vim.fs.normalize(dir.."/../../daemon/server.py")
local home=(vim.env.XDG_STATE_HOME or fn.expand("~/.local/state")).."/labo.nvim"
local socket=home.."/jobs.sock"
local M={jobs={}}
local version,busy
function M.setup(opts)
  local bg=opts.background
  assert(bg==nil or type(bg)=="boolean" or type(bg)=="table","background は真偽値またはテーブルで指定してください")
  local config=type(bg)=="table" and bg or {}
  assert(config.enabled==nil or type(config.enabled)=="boolean","background.enabled は真偽値で指定してください")
  M.enabled=bg~=false and config.enabled~=false and fn.has("linux")==1
  M.limit=config.max_concurrent
  if M.limit==nil then M.limit=3 end
  assert(type(M.limit)=="number" and M.limit>=1 and M.limit%1==0,"background.max_concurrent は正の整数で指定してください")
  M.notify=opts.desktop_notifications~=false
  M.systemd=opts.systemd~=false
  M.jobs,version={},nil
end

local function available()
  return M.enabled and uv.fs_stat(home.."/jobs.sqlite3")
end
local function secure()
  local st=uv.fs_lstat(home)
  if st then
    assert(st.type=="directory" and st.uid==uv.getuid() and st.mode%64==0,"状態ディレクトリの権限を確認してください: "..home)
  end
  assert(#socket<108,"ソケットのパスが長すぎます: "..socket)
end

-- Each connection carries exactly one request. Never resend a submitted action.
local function exchange(args,callback)
  local pipe=uv.new_pipe(false)
  local chunks={}
  local function finish(err)
    if pipe:is_closing() then return end
    pipe:close()
    vim.schedule(function()
      if err then return callback(nil,err) end
      local ok,value=pcall(vim.json.decode,table.concat(chunks),{luanil={object=true}})
      if not ok then return callback(nil,"管理サービスの応答を確認できません") end
      callback(value,value.failure)
    end)
  end
  args.root=S.root
  local data=vim.json.encode(args).."\n"
  pipe:connect(socket,function(err)
    if pipe:is_closing() then return end
    if err then return finish(err) end
    pipe:read_start(function(why,chunk)
      if why or not chunk then return finish(why) end
      table.insert(chunks,chunk)
      if chunk:sub(-1)=="\n" then finish() end
    end)
    pipe:write(data,function(why) if why then finish(why) end end)
  end)
  vim.defer_fn(function() finish("管理サービスが応答しません") end,3000)
end

local function launch()
  local cmd={"python3","-I",server,home,vim.v.progpath}
  local opts={detach=true,cwd=vim.fs.dirname(server)}
  if M.systemd and fn.executable("systemd-run")==1 and vim.env.XDG_RUNTIME_DIR
    and uv.fs_stat(vim.env.XDG_RUNTIME_DIR.."/systemd/private") then
    local scope=vim.list_extend({"systemd-run","--user","--scope","--quiet","--collect","--"},cmd)
    local id=fn.jobstart(scope,opts)
    if id>0 and fn.jobwait({id},100)[1]==-1 then return end
  end
  assert(fn.jobstart(cmd,opts)>0,"管理サービスを起動できません")
end

function M.call(args)
  secure()
  local result,err,ready
  local function query()
    ready=false
    exchange(args,function(r,e) result,err,ready=r,e,true end)
    assert(vim.wait(3500,function() return ready end,5),"管理サービスの応答待ちを中断しました")
  end
  query()
  if err=="ENOENT" or err=="ECONNREFUSED" then
    launch()
    for _=1,75 do
      vim.wait(30)
      query()
      if err~="ENOENT" and err~="ECONNREFUSED" then break end
    end
  end
  assert(not err,"Labo 管理サービス · "..tostring(err))
  return result
end

function M.check(p,id,index,cwd,move,question)
  if not M.enabled or (not cwd and not available() and not question) then return end
  local session=p.sessions.sessions[index]
  local response=M.call({op="check",path=p.path,id=id,index=index,cwd=cwd,move=move,
    question=question,thread=session and session.codex_id})
  assert(not question or response.questions,"旧管理サービスが起動中です。実行中の開発完了後に全 Labo を閉じ、2分後に開いてください")
end

function M.start(job,cwd,input)
  local p,r=job.p,job.session
  local git=require("labo.git")
  local j=M.call({op=job.skill=="experiment" and "start" or "question",
    skill=job.skill,limit=M.limit,path=p.path,name=p.name,id=job.id,index=r.index,cwd=cwd,
    gitAnswer=git.available() and git.auto.after_answer,
    session=r,thread=r.mode=="resume" and r.id or nil,model=job.model,prompt=input,
    target=job.target,file=S.file(p,job.id),lines=job.lines,notify=M.notify}).job
  table.insert(M.jobs,1,j)
  version=nil
  return M.proxy(p,j)
end

function M.proxy(p,j,previous)
  local job=previous and previous.key==j.key and previous or
    {key=j.key,id=j.id,started=j.started,session={index=j.index},live={queue={},cwd=j.cwd}}
  job.p=p
  job.question=j.question
  job.waiting=j.waiting
  local live=job.live
  local queue={}
  for _,q in ipairs(j.queue) do
    for _,old in ipairs(live.queue) do
      if old.token==q.token then q=old; break end
    end
    table.insert(queue,q)
  end
  if live.showing and not vim.tbl_contains(queue,live.showing) then live.closePopup() end
  live.status,live.log,live.queue=j.status,j.log,queue
  live.respond=function(q,result)
    assert(live.showing==q,"この依頼は終了しました")
    M.call({op="respond",key=j.key,token=q.token,result=result})
    if live.showing==q then live.closePopup() end
    for i,v in ipairs(live.queue) do if v==q then table.remove(live.queue,i); break end end
  end
  if not j.question and not j.waiting then
    live.steer=function(text) M.call({op="steer",key=j.key,text=text}) end
  else live.steer=nil end
  live.stop=function() M.call({op="stop",key=j.key}) end
  return job
end

function M.find(p,id)
  if not p then return end
  local first
  for _,j in ipairs(M.jobs) do
    if j.path==p.path and (not id or j.id==id) and p.a[j.id] and S.file(p,j.id)==j.file then
      if id or (j.queue and j.queue[1]) then return j end
      first=first or j
    end
  end
  return first
end
function M.sessionJob(p,index)
  for _,j in ipairs(M.jobs) do
    if j.state=="running" and j.path==p.path and j.index==index then return j end
  end
end

function M.badge(p,id)
  local j=M.find(p,id)
  if not j then return "" end
  if j.state=="running" then
    local q=j.queue[1]
    if q then return " ["..q.title.."]" end
    if id then return j.waiting and " …" or " ⟳" end
    local active,waiting=0,0
    for _,other in ipairs(M.jobs) do
      if other.path==p.path and other.state=="running" then
        if other.waiting then waiting=waiting+1 else active=active+1 end
      end
    end
    if active+waiting>1 then
      return (active>0 and " ⟳ "..active.."件" or "")..(waiting>0 and " … "..waiting.."件待機" or "")
    end
    if j.waiting then return " … 順番待ち" end
    return " ⟳ "..(j.status=="保存中" and j.status or j.question and j.status or "開発中")
  end
  if j.state=="interrupted" then return id and " ■" or " ■ 中断" end
  if j.error or j.state=="failed" then return id and " ✗" or " ✗ 要確認" end
  return id and " ✓" or j.question and " ✓ 回答完了" or " ✓ 開発完了"
end

function M.refresh()
  if not available() then return end
  local data=M.call({op="list"})
  M.jobs,version=data.jobs,data.version
end
function M.poll(updated)
  if busy or not available() then return end
  secure()
  busy=true
  local before=version
  exchange({op="list",version=version},function(data,err)
    busy=false
    if before~=version then return end
    if err then
      if err=="ECONNREFUSED" or err=="ENOENT" then
        local ok,msg=pcall(M.refresh)
        if ok then updated() else notify(tostring(msg),vim.log.levels.ERROR) end
      else notify(err,vim.log.levels.WARN) end
      return
    end
    if data.jobs then
      local old=M.jobs
      M.jobs,version=data.jobs,data.version
      updated(old)
    end
  end)
end
return M
