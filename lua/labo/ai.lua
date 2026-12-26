local Prompt=require("labo.prompt")
local S=require("labo.store")
local Sessions=require("labo.sessions")
local Experiment=require("labo.experiment")
local Daemon=require("labo.daemon")
local M={source_skills={}}

local function requestedSkill(question)
  local name=question:match("^%$([%w_-]+)%s")
  if name and (name=="experiment" or vim.tbl_contains(M.source_skills,name)) then return name end
end

function M.skills(s)
  local skills=vim.list_slice(M.source_skills)
  local session=s.p and s.p.sessions.sessions[s.session]
  if session and session.cwd then
    table.insert(skills,"experiment")
  end
  return skills
end

-- Pure planning: a preview must not link an article, start a daemon or create sources/.
function M.plan(p,id,lines,revision,target,session,parent)
  local current=S.parse(lines)
  target=target or #current.turns
  assert(not current.invalid and current.turns[target],"会話の区切りを確認してください")
  local question=current.turns[target].question
  if not revision then assert(question~="$experiment","$experiment の後に作業内容を入力してください") end
  local skill=not revision and requestedSkill(question)
  local cwd=Sessions.cwd(p,session,skill=="experiment")
  parent=parent or p.a[id].parent
  if skill=="experiment" and id>1 then S.read(S.file(p,parent)) end
  local plan={lines=lines,skill=skill,cwd=cwd,parent=parent,target=target,request=Sessions.request(p,session)}
  plan.input=Prompt.build(p,id,plan,current,revision,requestedSkill)
  return plan
end

function M.check(p,id,plan)
  -- Check the actual working directory before saving a draft. Source skills
  -- run inside the project, where external experiments cannot be configured.
  local source=plan.skill and plan.skill~="experiment"
  Daemon.check(p,id,plan.request.index,source and p.path or plan.cwd,nil,plan.skill~="experiment")
end

function M.stop()
  if M.job then
    if M.job.live then return M.job.live.stop() end
    M.job.cancelled=true
    M.job.process:kill(15)
  end
end
-- Keep only the final agent message and the turn's reported counts.
local function decode(stdout)
  local answer,usage,thread=""
  for line in stdout:gmatch("[^\r\n]+") do
    local ok,e=pcall(vim.json.decode,line)
    if ok and type(e)=="table" then
      if e.type=="thread.started" then thread=e.thread_id
      elseif e.type=="item.completed" and type(e.item)=="table" and e.item.type=="agent_message"
          and type(e.item.text)=="string" then
        answer=vim.trim(e.item.text)
      elseif e.type=="turn.completed" and type(e.usage)=="table" then
        local u=e.usage
        if type(u.input_tokens)=="number" and type(u.output_tokens)=="number" then
          usage={input_tokens=u.input_tokens,output_tokens=u.output_tokens}
          if type(u.cached_input_tokens)=="number" then usage.cached_input_tokens=u.cached_input_tokens end
        end
      end
    end
  end
  return answer,usage,thread
end
-- Use the same CLI permissions and JSONL decoding in the UI and headless workers.
function M.exec(job,cwd,input,finish)
  local skill,model,request=job.skill,job.model,job.session
  local args={"codex","exec","-C",cwd,"--sandbox",skill and "workspace-write" or "read-only"}
  if skill then
    vim.list_extend(args,{"-c","sandbox_workspace_write.network_access=true"})
  end
  if request.mode~="new" then table.insert(args,request.mode) end
  vim.list_extend(args,{"--json","--skip-git-repo-check"})
  if model then
    vim.list_extend(args,{"--model",model.id})
    if model.effort then
      vim.list_extend(args,{"-c","model_reasoning_effort="..vim.json.encode(model.effort)})
    end
  end
  if request.id then table.insert(args,request.id) end
  table.insert(args,"-")
  local proc=vim.system(args,{stdin=input,text=true,cwd=cwd},vim.schedule_wrap(function(r)
    local answer,usage,thread=decode(r.stdout or "")
    local err=(r.code~=0 or answer=="") and (r.stderr or ""):sub(-500) or nil
    finish(answer,usage,thread,err)
  end))
  job.process=proc
end
function M.run(p,id,model,revision,done,target,session,plan)
  assert(not M.job or (M.job.key and not revision and M.job.p.path==p.path and M.job.id~=id),"処理中です")
  local lines=S.read(S.file(p,id))
  S.check(p)
  -- A BufWritePre hook may have changed the article since the preflight check.
  if not plan or not vim.deep_equal(lines,plan.lines) then
    assert(not (plan and plan.edited),"保存時に記事が変更されました。プレビューを開き直してください")
    plan=M.plan(p,id,lines,revision,target,session)
    M.check(p,id,plan)
  end
  local skill,cwd,input=plan.skill,plan.cwd,plan.input
  target=plan.target
  local source=skill and skill~="experiment"
  if source then cwd=S.sources(p) end
  local request=Sessions.prepare(p,id,session)
  local job={p=p,id=id,model=model,revision=revision,lines=lines,target=target,session=request,skill=skill}
  local function finish(answer,usage,thread,err)
    if job~=M.job then return end
    M.job=nil
    if thread or (not err and not job.cancelled) then
      local saved,delta=pcall(Sessions.complete,p,request,thread,usage)
      if saved then job.usage=delta
      else
        job.sessionError=tostring(delta)..(thread and (" · ID "..tostring(thread)) or "")
      end
    end
    if job.cancelled then done(job,nil,"中断しました")
    elseif err then done(job,nil,"失敗 ("..(model and model.id or "Codex")..") "..err)
    else done(job,answer) end
  end
  if Daemon.enabled and not revision then
    M.job=Daemon.start(job,cwd,input)
    return
  end
  if skill=="experiment" then
    Experiment.start(job,cwd,input,finish)
    M.job=job
    return
  end
  M.exec(job,cwd,input,finish)
  M.job=job
end
return M
