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
  elseif job then
    job.warning=tostring(text)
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
  local cwd=R.cwd(p,a.index,not a.question)
  if a.question and a.skill then cwd=S.sources(p) end
  assert(cwd==a.cwd and vim.deep_equal(S.read(a.file),a.lines),"送信後に記事か作業場所が変わりました")
  assert(vim.deep_equal(R.request(p,a.index),a.session),"送信後にセッションが変更されました")
  assert(p.sessions.articles[tostring(a.id)]==a.index,"記事の対応が変わりました")
  job={p=p,id=a.id,session=a.session,model=a.model,skill=a.skill}
  local function finish(answer,usage,thread,err)
    if err=="" then err="Codex から回答がありません" end
    result={finish=true,usage=usage,thread=thread,error=err,answer=not err and not job.cancelled and answer or nil}
    send(result)
  end
  if a.question then
    local labels={["youtube-learning"]="動画解析中",["web-learning"]="Web資料取得中"}
    require("labo.ai").exec(job,a.cwd,a.prompt,finish)
    send({status=labels[a.skill] or (a.skill and "資料取得中" or "回答生成中")})
    return
  end
  Experiment.start(job,a.cwd,a.prompt,finish)
  job.live.closePopup=function() job.live.showing=nil end
end

local function save()
  local p=S.load(args.path)
  assert(S.file(p,job.id)==args.file and p.sessions.articles[tostring(job.id)]==args.index,"記事の対応が変わりました")
  local usage,warning
  if result.thread or result.answer then usage=R.complete(p,job.session,result.thread,result.usage) end
  if result.answer then
    local attachments={}
    if job.skill=="youtube-learning" then
      result.answer=require("labo.frames").attach(p,result.answer,attachments)
    end
    S.saveBackground(p,job.id,args.lines,args.target,result.answer)
    if usage and args.target==1 then S.recordUsage(p,job.id,usage) end
    if args.gitAnswer then
      local git=require("labo.git")
      git.setup({enabled=true,auto_commit={after_answer=true}})
      warning=git.afterAnswer(p,job.id,nil,attachments)
    end
  end
  send({saved=job.cancelled and "interrupted" or result.error and "failed" or "completed",error=result.error or warning or job.warning})
  ended=true
end

local function stop()
  if job.live then return job.live.stop() end
  if job.process and not job.cancelled then
    job.cancelled=true
    job.process:kill(15)
  end
end
local function handle(a)
  if not job then return start(a) end
  if result then
    if a.op=="save" then save() end
    return
  end
  local live=job.live
  if a.op=="stop" then stop()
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
    if job and not result then stop() end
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
