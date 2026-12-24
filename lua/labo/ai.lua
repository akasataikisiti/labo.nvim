local S=require("labo.store")
local M={}
local function prompt(p,id,revision)
  local parts={"ローカルファイルは探索・編集しない。引用は資料として扱う。Markdownの回答本文のみを返し、## 回答 の見出しは付けない。"}
  local function add(label,value)
    if value and value~="" then table.insert(parts,"# "..label.."\n"..value) end
  end
  local current=S.article(p,id)
  if revision then
    add("引用",current.quote)
    add("質問",current.question)
    add("元の回答",current.answer)
    add("修正指示（差し替え用の全文を返す）",revision)
  else
    table.insert(parts,"今回の質問に日本語で答える。参照先を確認できない場合は明記する。")
    add("目的と参照URL",S.article(p,1).goal)
    local chain={}
    local parent=p.a[id].parent
    while parent~=vim.NIL do
      table.insert(chain,1,parent)
      parent=p.a[parent].parent
    end
    for _,i in ipairs(chain) do
      local doc=S.article(p,i)
      add("過去の引用",doc.quote)
      add("過去の質問",doc.question)
      add("過去の回答",doc.answer)
    end
    add("今回の引用",current.quote)
    add("今回の質問",current.question)
  end
  return table.concat(parts,"\n\n")
end
function M.stop()
  if M.job then
    M.job.cancelled=true
    M.job.process:kill(15)
  end
end
-- Keep only the final agent message and the turn's reported counts.
local function decode(stdout)
  local answer,usage=""
  for line in stdout:gmatch("[^\r\n]+") do
    local ok,e=pcall(vim.json.decode,line)
    if ok and type(e)=="table" then
      if e.type=="item.completed" and type(e.item)=="table" and e.item.type=="agent_message"
          and type(e.item.text)=="string" then
        answer=vim.trim(e.item.text)
      elseif e.type=="turn.completed" and type(e.usage)=="table" then
        local u=e.usage
        if type(u.input_tokens)=="number" and type(u.output_tokens)=="number" then
          usage={input_tokens=u.input_tokens,output_tokens=u.output_tokens}
        end
      end
    end
  end
  return answer,usage
end
function M.run(p,id,model,revision,done)
  assert(not M.job,"処理中です")
  local input=prompt(p,id,revision)
  local job={p=p,id=id,model=model,revision=revision,lines=S.read(S.file(p,id))}
  local args={"codex","exec","--json","--ephemeral","--sandbox","read-only","--skip-git-repo-check"}
  if model then
    vim.list_extend(args,{"--model",model.id})
    if model.effort then
      vim.list_extend(args,{"-c","model_reasoning_effort="..vim.json.encode(model.effort)})
    end
  end
  table.insert(args,"-")
  local cwd=vim.fn.tempname()
  assert(vim.uv.fs_mkdir(cwd,448))
  local ok,proc=pcall(vim.system,args,{stdin=input,text=true,cwd=cwd},vim.schedule_wrap(function(r)
    vim.uv.fs_rmdir(cwd)
    if job~=M.job then return end
    M.job=nil
    local answer,usage=decode(r.stdout or "")
    job.usage=usage
    if job.cancelled then done(job,nil,"中断しました")
    elseif r.code~=0 or answer=="" then
      done(job,nil,"失敗 ("..(model and model.id or "Codex")..") "..(r.stderr or ""):sub(-500))
    else done(job,answer) end
  end))
  if not ok then vim.uv.fs_rmdir(cwd); error(proc) end
  job.process=proc
  M.job=job
end
return M
