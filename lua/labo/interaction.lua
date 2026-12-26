local api=vim.api
local AI=require("labo.ai")
local V=require("labo.view")
local D=require("labo.style")
local M={}

local function popup(live,q,title,lines,accept)
  if live.closePopup then live.closePopup() end
  local b=V.popup(title,lines,accept)
  local w=api.nvim_get_current_win()
  vim.wo[w].wrap=true
  local function close()
    if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
  end
  live.showing,live.closePopup=q,close
  api.nvim_create_autocmd("WinClosed",{pattern=tostring(w),once=true,callback=function()
    if live.closePopup==close then live.showing,live.closePopup=nil,nil end
  end})
  return b,w
end

function M.steer()
  local live=AI.job and AI.job.live
  if not live or not live.steer then return end
  popup(live,nil,"追加指示 · "..AI.job.p.name.." #"..AI.job.id,nil,function(text)
    live.steer(text)
  end)
end

local function add(lines,label,value)
  if value==nil then return end
  table.insert(lines,"")
  table.insert(lines,label)
  if type(value)~="string" then value=vim.json.encode(value) end
  vim.list_extend(lines,vim.split(value,"\n",{plain=true}))
end

local function question(live,q)
  local questions=q.params.questions
  q.answers=q.answers or {}
  q.index=q.index or 1
  local current=questions[q.index]
  local lines={live.cwd}
  add(lines,current.header,current.question)
  for i,option in ipairs(current.options or {}) do
    add(lines,i..". "..option.label,option.description)
  end
  local b,w=popup(live,q,("Codex の質問 %d / %d"):format(q.index,#questions),lines)
  local function answer(text)
    assert(live.showing==q,"質問は終了しました")
    q.answers[current.id]={answers={text}}
    if q.index==#questions then
      live.respond(q,{answers=q.answers})
    else
      q.index=q.index+1
      question(live,q)
    end
  end
  for i,option in ipairs(current.options or {}) do
    if i<=9 then V.map(b,tostring(i),function() answer(option.label) end) end
  end
  V.map(b,"<CR>",function()
    popup(live,q,"回答 · "..current.question:gsub("%s+"," "),nil,function(text)
      answer(text)
      return false -- Replaced by the next question or closed by respond().
    end)
  end)
  D.frame(w,"Codex の質問 "..q.index.."/"..#questions,"番号 選択  Enter 自由回答  q 保留")
end

local function approval(live,q)
  local p=q.params
  local lines={"開発先  "..live.cwd}
  local permission=q.method=="item/permissions/requestApproval"
  local enabled=true
  add(lines,"実行場所",p.cwd)
  add(lines,"理由",p.reason)
  if permission then
    add(lines,"要求された権限（今回のターン終了まで有効）",p.permissions)
  elseif q.method=="item/fileChange/requestApproval" then
    add(lines,"対象ルート",p.grantRoot)
    local changes=q.item and q.item.changes or {}
    for _,change in ipairs(changes) do
      add(lines,change.kind.type.."  "..change.path,change.diff)
    end
    enabled=#changes>0 or p.grantRoot~=nil
  else
    add(lines,"コマンド",p.command)
    add(lines,"ネットワーク",p.networkApprovalContext)
    add(lines,"追加権限",p.additionalPermissions)
    enabled=(p.command~=nil or p.networkApprovalContext~=nil)
      and (not p.availableDecisions or vim.tbl_contains(p.availableDecisions,"accept"))
  end
  local cancel=p.availableDecisions and not vim.tbl_contains(p.availableDecisions,"decline")
  if not enabled then table.insert(lines,"今回のみの許可は選択できません") end
  if cancel then
    table.insert(lines,1,"この操作を拒否すると、今回の作業も中断します。")
  end
  local b,w=popup(live,q,q.title,lines)
  local function decide(yes)
    if permission then
      local grant=vim.empty_dict()
      if yes then
        grant.network=p.permissions.network
        grant.fileSystem=p.permissions.fileSystem
      end
      live.respond(q,{permissions=grant,scope="turn"})
    else
      live.respond(q,{decision=yes and "accept" or cancel and "cancel" or "decline"})
    end
  end
  if enabled then V.map(b,"y",function() decide(true) end) end
  V.map(b,"n",function() decide(false) end)
  local yes=permission and "y ターン中許可  " or "y 今回のみ許可  "
  local no=cancel and "n 拒否・中断" or "n 拒否"
  D.frame(w,q.title.." · "..AI.job.p.name.." #"..AI.job.id,(enabled and yes or "")..no.."  q 保留")
end

function M.open()
  local live=AI.job and AI.job.live
  if not live then return end
  local q=live.queue[1]
  if not q then
    local lines={live.cwd,"",live.status}
    vim.list_extend(lines,live.log)
    local title=AI.job.question and "質問の進捗" or "実験の進捗"
    local b,w=popup(live,nil,title,lines)
    api.nvim_win_set_cursor(w,{#lines,0})
    if live.steer then V.map(b,"a",M.steer) end
    D.frame(w,title,live.steer and "a 追加指示  q 戻る" or "q 戻る")
  elseif q.async or q.method=="item/tool/requestUserInput" then
    question(live,q)
  else
    approval(live,q)
  end
end
return M
