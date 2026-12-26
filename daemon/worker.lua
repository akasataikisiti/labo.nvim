-- Private stdin/stdout JSONL connection to the supervisor, never to a UI.
local uv=vim.uv
vim.opt.rtp:prepend(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1,"S").source:sub(2))))
local S=require("labo.store")
local R=require("labo.sessions")
local Experiment=require("labo.experiment")
local job,args,result,ended
local sequence=0
local function send(value)
  io.stdout:write(vim.json.encode(value).."\n")
  io.stdout:flush()
end
vim.notify=function(text)
  if job and job.live then
    job.live.notice=text
    job.live.dirty=true
  end
end
local function snapshot()
  if not job or result then return end
  local live=job.live
  if not live or not live.dirty then return end
  live.dirty=false
  for _,q in ipairs(live.queue) do
    if not q.token then
      sequence=sequence+1
      q.token=sequence
    end
  end
  send({status=live.status,queue=live.queue,log=live.log,thread=live.thread,notice=live.notice})
end

local function start(a)
  args=a
  S.setup(a.root)
  local p=S.load(a.path)
  assert(vim.fs.dirname(p.path)==S.labs and S.file(p,a.id)==a.file)
  assert(R.cwd(p,a.index,true)==a.cwd and vim.deep_equal(S.read(a.file),a.lines),"送信後に記事か作業場所が変わりました")
  local entry=p.sessions.sessions[a.index]
  assert((entry.reviewer or "user")== (a.session.reviewer or "user"),"承認方式が変更されました")
  assert(entry.codex_id==(a.session.mode=="resume" and a.session.id or nil),"セッションが変更されました")
  job={p=p,id=a.id,session=a.session,model=a.model}
  Experiment.start(job,a.cwd,a.prompt,function(answer,usage,thread,err)
    result={finish=true,usage=usage,thread=thread,error=err,answer=not err and not job.cancelled and answer or nil}
    send(result)
  end)
  job.live.closePopup=function() job.live.showing=nil end
end

local function save()
  local p=S.load(args.path)
  assert(S.file(p,job.id)==args.file and p.sessions.articles[tostring(job.id)]==args.index,"記事の対応が変わりました")
  local usage,warning
  if result.thread then usage=R.complete(p,job.session,result.thread,result.usage) end
  if result.answer then
    S.saveBackground(p,job.id,args.lines,args.target,result.answer)
    if usage and args.target==1 then S.recordUsage(p,job.id,usage) end
    if args.gitAnswer then
      local git=require("labo.git")
      git.setup({enabled=true,auto_commit={after_answer=true}})
      warning=git.afterAnswer(p,job.id)
    end
  end
  send({saved=job.cancelled and "interrupted" or result.error and "failed" or "completed",error=result.error or warning})
  ended=true
end

local function handle(a)
  if not job then return start(a) end
  if result then
    if a.op=="save" then save() end
    return
  end
  local live=job.live
  if a.op=="stop" then live.stop()
  elseif a.op=="steer" then live.steer(a.text)
  elseif a.op=="respond" then
    for _,q in ipairs(live.queue) do
      if q.token==a.token then
        live.showing=q
        live.respond(q,a.result)
        return
      end
    end
    vim.notify("依頼が更新されました。開き直してください")
  end
end
local pipe=uv.new_pipe(false)
pipe:open(0)
local rest=""
pipe:read_start(vim.schedule_wrap(function(err,data)
  if err or not data then
    if job and job.live and not result then job.live.stop() end
    ended=true
    return
  end
  local lines=vim.split(rest..data,"\n",{plain=true})
  rest=table.remove(lines)
  for _,line in ipairs(lines) do
    local ok,msg=pcall(function() handle(vim.json.decode(line,{luanil={object=true}})) end)
    if not ok then
      if not job or not job.live or result then
        send({saved="failed",error=tostring(msg)})
        ended=true
      else vim.notify(tostring(msg)) end
    end
  end
end))
while not ended do
  vim.wait(1000,function() snapshot(); return ended end,60)
end
pipe:close()
