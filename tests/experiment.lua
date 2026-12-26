local api,fn,uv=vim.api,vim.fn,vim.uv
local S=require("labo.store")
local R=require("labo.sessions")
local AI=require("labo.ai")
local copied
vim.g.clipboard={name="test",copy={["+"]=function(lines) copied=lines[1] end,["*"]=function() end},
  paste={["+"]=function() return {{},"v"} end,["*"]=function() return {{},"v"} end}}
require("labo").setup({root=fn.tempname(),prefix="s",background=false,response={math=true,instructions="要点を先に"}})
local p=S.create("実験","test")
local work,other=fn.tempname().." ' 開発",fn.tempname()
fn.mkdir(work)
fn.mkdir(other)
local function read() return S.load(p.path).sessions end
local file=S.file(p,1)
assert(not pcall(R.create,p,"未設定",nil,"experiment"))
local lines=vim.deepcopy(S.init)
lines[4]="実験ディレクトリ: "..work
lines[7]="仕様"
lines[9]="親回答"
fn.writefile(lines,file)
local link=fn.tempname()
assert(uv.fs_symlink(p.path,link))
for _,path in ipairs({"","relative",work.."/missing",file,p.path,S.root,link}) do
  assert(not pcall(R.create,p,"不正",nil,"custom",path),path)
end
assert(#read().sessions==1)
local choice,name,custom=nil,"実装",work.."/missing"
local approval
vim.ui.input=function(opts,cb) cb(opts.completion=="dir" and custom or name) end
vim.ui.select=function(items,_,cb)
  if #items==2 then
    assert(items[1]:find("手動承認") and items[2]:find("AI 自動審査"))
    return cb(items[approval],approval)
  end
  assert(#items==3 and items[2]:find(work,1,true))
  cb(items[choice],choice)
end
local cmd,opts,done,sent
vim.system=function(args,options,cb)
  cmd,opts,done=args,options,cb
  sent={}
  return {write=function(_,data)
    if data then table.insert(sent,vim.json.decode(data)) end
  end,is_closing=function() return true end}
end
local function key(k) api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false) end
local a="00000000-0000-0000-0000-000000000001"
local b="00000000-0000-0000-0000-000000000002"
local thread
local function emit(msg)
  local line=vim.json.encode(msg)
  opts.stdout(nil,line:sub(1,8))
  opts.stdout(nil,line:sub(9).."\n")
  local flushed=false
  vim.schedule(function() flushed=true end)
  assert(vim.wait(500,function() return flushed end))
end
local function event(method,params,id)
  params.threadId=thread
  params.turnId="turn"
  emit({method=method,params=params,id=id})
end
local function start(path,mode,id,reviewer)
  reviewer=reviewer or "user"
  assert(AI.job and opts.cwd==path and cmd[2]=="app-server" and opts.stdin==true)
  assert(vim.tbl_contains(cmd,"sandbox_workspace_write.network_access=false"))
  assert(sent[1].method=="initialize")
  emit({id=1,result={}})
  local call=sent[3]
  assert(sent[2].method=="initialized" and call.method=="thread/"..mode)
  assert(call.params.cwd==path and call.params.sandbox=="workspace-write")
  assert(call.params.approvalsReviewer==reviewer and call.params.approvalPolicy=="on-request")
  if mode~="start" then assert(call.params.threadId==a) end
  thread=id
  emit({id=2,result={thread={id=id},cwd=path,approvalsReviewer=reviewer,approvalPolicy="on-request",
    sandbox={type="workspaceWrite",networkAccess=false,writableRoots={}}}})
  assert(sent[4].method=="turn/start" and sent[4].params.threadId==id)
  local input=sent[4].params.input[1].text
  assert(input:find("最終報告のみに適用") and input:find("KaTeX") and input:find("要点を先に"))
  assert(input:find(path,1,true))
  emit({id=3,result={turn={id="turn"}}})
  return input
end
local function complete()
  event("item/completed",{item={id="final",type="agentMessage",phase="final_answer",text="実装完了"}})
  event("thread/tokenUsage/updated",{tokenUsage={total={inputTokens=100,outputTokens=25,cachedInputTokens=4}}})
  event("turn/completed",{turn={id="turn",status="completed"}})
  assert(not AI.job)
end
local function answer(id)
  done({code=0,stdout=vim.json.encode({type="thread.started",thread_id=id}).."\n"..
    vim.json.encode({type="item.completed",item={type="agent_message",text="完了"}})})
  assert(vim.wait(500,function() return not AI.job end))
end
local function question()
  api.nvim_buf_set_lines(0,-2,-1,false,{"$experiment 実装してください"})
  key("<C-s>")
end
vim.cmd.Labo()
key("<CR>tb")
local draft=api.nvim_get_current_buf()
question()
assert(not cmd and api.nvim_get_current_buf()==draft and not S.load(p.path).a[2])
key("3[n")
assert(#read().sessions==1)
choice=3
key("n")
assert(#read().sessions==1 and not uv.fs_stat(custom))
choice=2
key("n")
assert(#read().sessions==1)
approval=1
key("n")
assert(read().sessions[2].reviewer=="user")
approval=2
key("A")
assert(read().sessions[2].reviewer=="auto_review" and api.nvim_get_current_line():find("AI 自動審査"))
approval=1
key("A5")
assert(read().sessions[2].reviewer=="user")
assert(api.nvim_get_current_buf()==draft and read().sessions[2].cwd==work)
key("sv")
local preview=table.concat(api.nvim_buf_get_lines(0,0,-1,false),"\n")
assert(not cmd and not S.load(p.path).a[2] and preview:find(file,1,true))
key("<Esc>")
assert(api.nvim_get_current_buf()==draft)
key("sv")
key("ggdd")
preview=table.concat(api.nvim_buf_get_lines(0,0,-1,false),"\n")
key("<C-s>")
assert(start(work,"start",a)==preview)
event("item/completed",{item={id="msg",type="agentMessage",phase="commentary",text="確認中"}})
assert(AI.job.live.log[1]=="確認中")
event("item/commandExecution/requestApproval",{command="echo test",cwd=work,reason="確認"},10)
event("item/permissions/requestApproval",{permissions={network={enabled=true}}},11)
key("3<CR>")
assert(table.concat(api.nvim_buf_get_lines(0,0,-1,false)):find("echo test"))
key("q")
assert(#sent==4)
key("<CR>y")
assert(sent[5].id==10 and sent[5].result.decision=="accept")
key("<CR>n")
assert(sent[6].id==11 and sent[6].result.scope=="turn" and vim.tbl_isempty(sent[6].result.permissions))
event("item/fileChange/requestApproval",{grantRoot=work},12)
key("<CR>")
event("serverRequest/resolved",{requestId=12})
assert(#sent==6 and #AI.job.live.queue==0)
event("item/tool/requestUserInput",{questions={
  {id="a",header="選択",question="色は？",options={{label="青",description="blue"}}},
  {id="b",header="入力",question="名前は？"}}},13)
key("<CR>1<CR>")
api.nvim_buf_set_lines(0,0,-1,false,{"テスト"})
key("<CR>")
assert(sent[7].id==13 and sent[7].result.answers.a.answers[1]=="青" and sent[7].result.answers.b.answers[1]=="テスト")
key("a")
api.nvim_buf_set_lines(0,0,-1,false,{"追加の指示"})
key("<CR>")
assert(sent[8].method=="turn/steer" and sent[8].params.expectedTurnId=="turn")
emit({id=sent[8].id,result={turnId="turn"}})
key("4")
complete()
assert(S.article(S.load(p.path),2).answer=="実装完了")
assert(read().sessions[2].total.input_tokens==100)
key("yc")
assert(copied=="cd "..fn.shellescape(work).." && codex resume -C . --sandbox workspace-write "..a)
assert(vim.deep_equal(lines,fn.readfile(file)))
vim.cmd.Labo()
vim.cmd.Labo()
key("<CR>sa")
api.nvim_buf_set_lines(0,0,-1,false,{"進捗は？"})
key("<CR>")
assert(opts.cwd==work and cmd[6]=="read-only")
assert(vim.tbl_contains(cmd,"resume") and cmd[#cmd-1]==a)
answer(a)
key("sa")
api.nvim_buf_set_lines(0,0,-1,false,{"$experiment 続き"})
key("<CR>")
start(work,"resume",a)
event("item/completed",{item={id="async",type="agentMessage",delivery="async",text="確認",
  questions={{title="色は？",options={"青","赤"}}}}})
event("item/started",{item={type="fileChange",id="patch",changes={{path="test.lua",kind={type="add"},diff="+text"}}}})
event("item/fileChange/requestApproval",{itemId="patch"},20)
key("sp")
assert(table.concat(api.nvim_buf_get_lines(0,0,-1,false)):find("test.lua",1,true))
event("item/fileChange/patchUpdated",{itemId="patch",changes={{path="test.lua",kind={type="add"},diff="+updated"}}})
assert(not AI.job.live.showing and #sent==4)
key("sp")
assert(table.concat(api.nvim_buf_get_lines(0,0,-1,false)):find("+updated",1,true))
key("y")
assert(sent[5].id==20 and sent[5].result.decision=="accept")
key("sp2")
assert(sent[6].method=="turn/steer" and sent[6].params.input[1].text:find("赤"))
event("item/permissions/requestApproval",{permissions={network={enabled=true}}},21)
key("spy")
assert(sent[7].result.scope=="turn" and sent[7].result.permissions.network.enabled)
event("item/commandExecution/requestApproval",{command="echo test",availableDecisions={"decline"}},22)
key("sp")
assert(fn.maparg("y","n")=="")
key("n")
assert(sent[8].result.decision=="decline")
event("item/tool/requestUserInput",{questions={{id="secret",isSecret=true}}},23)
assert(sent[9].error and #AI.job.live.queue==0)
event("item/commandExecution/requestApproval",{command="echo test",availableDecisions={"accept","cancel"}},24)
key("sp")
assert(api.nvim_get_current_line():find("中断"))
key("y")
assert(sent[10].result.decision=="accept")
complete()
choice,name,custom=3,"別の実装",other
approval=2
key("3[f4tb")
question()
assert(start(other,"fork",b,"auto_review"):find(S.file(S.load(p.path),2),1,true))
event("item/autoApprovalReview/completed",{review={status="approved"}})
assert(AI.job.live.log[1]=="AI 自動審査 · 許可")
copied=nil
key("yc")
assert(not copied)
event("item/commandExecution/requestApproval",{command="echo test"},14)
key("spn")
assert(sent[5].result.decision=="decline")
key("sx")
assert(sent[6].method=="turn/interrupt")
event("turn/completed",{turn={id="turn",status="interrupted"}})
assert(not AI.job and S.article(S.load(p.path),3).answer=="")
key("3[yc4")
assert(copied=="cd "..fn.shellescape(other).." && codex resume -C . --sandbox workspace-write "..b)
local latest=S.load(p.path)
assert(latest.sessions.sessions[3].reviewer=="auto_review")
assert(not pcall(R.setReviewer,latest,3,"invalid"))
assert(not pcall(R.setReviewer,latest,1,"auto_review"))
local failed
AI.run(latest,3,nil,nil,function(_,_,err) failed=err end)
emit({id=1,result={}})
assert(sent[3].params.approvalsReviewer=="auto_review")
emit({id=2,result={approvalsReviewer="user",approvalPolicy="on-request"}})
assert(not AI.job and failed:find("AI 自動審査") and #sent==3)
AI.run(latest,2,nil,nil,function(_,_,err) failed=err end,nil,2)
emit({id=1,result={}})
emit({id=2,result={approvalsReviewer="auto_review",approvalPolicy="on-request"}})
assert(not AI.job and failed:find("手動承認") and #sent==3)
assert(uv.fs_rename(other,other.."-moved"))
key("tb")
draft=api.nvim_get_current_buf()
question()
assert(not AI.job and api.nvim_get_current_buf()==draft and not S.load(p.path).a[4])
assert(uv.fs_symlink(work,other))
assert(not pcall(R.cwd,S.load(p.path),3,true))
assert(not pcall(R.command,S.load(p.path),3))
print("experiment PASS")
