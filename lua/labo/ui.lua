local api,fn=vim.api,vim.fn
local S=require("labo.store")
local Git=require("labo.git")
local Sessions=require("labo.sessions")
local Search=require("labo.search")
local V=require("labo.view")
local AI=require("labo.ai")
local Daemon=require("labo.daemon")
local Interaction=require("labo.interaction")
local Style=require("labo.style")
local notify=Style.notify
local M={}
local state
local show,bind,projects,send,memos
local function row(w) return api.nvim_win_get_cursor(w)[1] end
local function focus(s,i)
  if i~=3 then V.hideSession(s) end
  if s.zoom and s.zoom~=i then s.zoom=nil end
  api.nvim_set_current_win(s.w[i])
  V.layout(s)
end
local function clean(w)
  if w and api.nvim_win_is_valid(w) then assert(not vim.bo[api.nvim_win_get_buf(w)].modified,"先に :w で保存してください") end
end
local function safe(s)
  assert(not s.draft,"下書きを送信するか q で閉じてください")
  clean(s.w[4]); clean(s.w[5])
end
local function restoreMemo(s)
  local w=s.hiddenMemo
  s.hiddenMemo=nil
  if w and api.nvim_win_is_valid(w) then
    s.w[5],s.side=w,"5 メモ"
    api.nvim_win_set_config(w,{hide=false})
  end
end
local function closeSide(s)
  local w=s.w[5]
  if not w then return end
  s.w[5],s.draft,s.zoom,s.side=nil,nil,nil,nil
  if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
  restoreMemo(s)
  focus(s,4)
end
local function dispose(s)
  state=nil
  if s.promptWindow and api.nvim_win_is_valid(s.promptWindow) then api.nvim_win_close(s.promptWindow,true) end
  if s.unmapShared then s.unmapShared(); s.unmapShared=nil end
  s.shared=nil
  V.hideSession(s)
  if s.poll then s.poll:close() end
  local live=AI.job and AI.job.live
  if live and live.closePopup then live.closePopup() end
  if AI.job and AI.job.key then AI.job=nil end
  if s.closeHelp then s.closeHelp() end
  if s.hiddenMemo and api.nvim_win_is_valid(s.hiddenMemo) then api.nvim_win_close(s.hiddenMemo,true) end
  if s.timer then s.timer:close(); s.timer=nil end
  api.nvim_del_augroup_by_id(s.group)
  for _,w in ipairs(s.w) do if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end end
  if api.nvim_win_is_valid(s.origin) then api.nvim_set_current_win(s.origin) end
end
function M.close()
  if not state then return end
  safe(state)
  dispose(state)
end

local function openInOrigin(s)
  if not s.p then return notify("記事を開いてください") end
  local origin=s.origin
  if not api.nvim_win_is_valid(origin) then return notify("元のウィンドウが閉じられています") end
  local b=api.nvim_win_get_buf(s.w[4])
  assert(api.nvim_buf_get_name(b)==S.file(s.p,s.id),"現在の記事を確認してください")
  safe(s)
  local pos=api.nvim_win_get_cursor(s.w[4])
  local old=api.nvim_win_get_buf(origin)
  dispose(s)
  if old~=b and (vim.bo[old].modified or vim.bo[old].buftype~="" or vim.wo[origin].winfixbuf) then
    vim.cmd("belowright split")
    origin=api.nvim_get_current_win()
  end
  vim.bo[b].buflisted=true
  if old~=b then api.nvim_win_set_buf(origin,b) end
  api.nvim_win_set_cursor(origin,pos)
end

local function tree(s,selected)
  local p=s.p
  local labels={}
  s.ids,s.titles={},{}
  if p then
    local children={}
    for i,v in ipairs(p.a) do
      children[i]={}
      if i>1 then table.insert(children[v.parent],i) end
    end
    local function draw(i,depth)
      local v=p.a[i]
      local title=S.title(S.article(p,i),i)
      s.titles[i]=title
      local prefix=s.depth and string.rep("  ",math.min(6,depth)) or ""
      if i>1 then
        prefix=prefix..(s.depth and "└" or "←"..v.parent)..(p.a[v.parent].main_child==i and "★ " or "  ")
      end
      table.insert(labels,(s.id==i and "● " or "  ")..i..Daemon.badge(p,i).." "..prefix..title)
      table.insert(s.ids,i)
      if s.depth then for _,child in ipairs(children[i]) do draw(child,depth+1) end end
    end
    if s.depth then draw(1,0) else for i in ipairs(p.a) do draw(i,0) end end
  end
  V.list(s.w[2],labels,fn.index(s.ids,selected or s.id or 0)+1)
end

-- Restore pre-existing local mappings when an article leaves its Labo window.
local function installMaps(s,i,b)
  local saved={}
  local function map(key,cb,mode)
    mode=mode or "n"
    local prev=fn.maparg(key,mode,false,true)
    if cb=="<Nop>" then
      vim.keymap.set(mode,key,cb,{buffer=b,silent=true})
    else
      V.map(b,key,cb,mode)
    end
    table.insert(saved,{key,mode,prev})
  end
  api.nvim_buf_call(b,function() bind(s,i,map) end)
  return function()
    if not api.nvim_buf_is_valid(b) then return end
    api.nvim_buf_call(b,function()
      for _,v in ipairs(saved) do
        pcall(vim.keymap.del,v[2],v[1],{buffer=b})
        if v[3].buffer==1 then fn.mapset(v[2],false,v[3]) end
      end
    end)
  end
end
local function attach(s,i,b)
  api.nvim_create_autocmd("BufWinLeave",{buffer=b,once=true,callback=installMaps(s,i,b)})
end

-- BufWinLeave does not fire when the same buffer stays visible in another window.
local function sharedMaps(s,active)
  if s.unmapShared then s.unmapShared(); s.unmapShared=nil end
  if active and s.shared and api.nvim_get_current_win()==s.w[4] and api.nvim_get_current_buf()==s.shared then
    s.unmapShared=installMaps(s,4,s.shared)
  end
end
local function edit(s,i,file)
  S.read(file)
  local b=fn.bufadd(file)
  fn.bufload(b)
  local w=s.w[i]
  if api.nvim_win_get_buf(w)~=b then
    local shared=#fn.win_findbuf(b)>0
    assert(i==4 or not shared,"別のウィンドウで開いています")
    if i==4 then
      sharedMaps(s,false)
      s.shared=nil
    end
    api.nvim_win_set_buf(w,b)
    if shared then
      s.shared=b
      sharedMaps(s,true)
    else
      vim.bo[b].filetype="markdown"
      attach(s,i,b)
    end
  end
  vim.cmd("checktime "..b)
  focus(s,i)
end
local function projectLabels(s,pos)
  local labels={}
  for i,p in ipairs(s.projects) do
    local dirty=s.dirty and s.dirty[p.path]
    labels[i]=Style.projectIcon(p.icon).." "..p.name..(dirty and " *" or "")..Daemon.badge(p)
  end
  V.list(s.w[1],#labels>0 and labels or {" n 新規プロジェクト"},pos or row(s.w[1]))
end

local function refreshGit(s,pos)
  if not Git.available() then return projectLabels(s,pos) end
  local ok,dirty=pcall(Git.dirty)
  if ok then s.dirty=dirty else notify(dirty,vim.log.levels.WARN) end
  projectLabels(s,pos)
end

local function reconnect(s)
  local old=AI.job
  if old and not old.key then return end
  local j=Daemon.find(s.p,s.id)
  if j and j.state~="running" then j=nil end
  if old and (not j or old.key~=j.key) and old.live.closePopup then old.live.closePopup() end
  local token=old and old.live.queue[1] and old.live.queue[1].token
  AI.job=j and Daemon.proxy(s.p,j,old) or nil
  if j and (not old or old.key~=j.key or (j.queue[1] and j.queue[1].token~=token)) then
    s.page=0
  end
  if old~=AI.job then V.timer(s) else V.status(s) end
end

local function syncJobs(s,old)
  if state~=s then return end
  local was={}
  for _,j in ipairs(old or {}) do was[j.key]=j end
  local redraw,filesChanged=false,false
  for _,j in ipairs(Daemon.jobs) do
    local prev=was[j.key]
    if not prev or prev.state~=j.state or prev.status~=j.status or not vim.deep_equal(prev.queue,j.queue) then
      redraw=true
      if j.state~="running" or not prev then
        filesChanged=true
        for _,p in ipairs(s.projects) do
          if p.path==j.path then
            local current=S.load(j.path)
            p.sessions,p.sessionRaw,p.a,p.raw,p.icon=current.sessions,current.sessionRaw,current.a,current.raw,current.icon
            local b=fn.bufnr(j.file)
            if b>=0 and api.nvim_buf_is_loaded(b) then
              if vim.bo[b].modified then
                notify("未保存の編集があります。ディスク上の回答を確認してください",vim.log.levels.WARN)
              else vim.cmd("silent checktime "..b) end
            end
          end
        end
      end
      if j.state~="running" then notify(j.name.." #"..j.id.." · "..(j.error or "完了").." · :LaboJobs") end
    end
    if j.notice and (not prev or prev.notice~=j.notice) then notify(j.notice) end
    was[j.key]=nil
  end
  if redraw or next(was) then
    if filesChanged then refreshGit(s) else projectLabels(s) end
    tree(s,s.ids[row(s.w[2])])
  end
  reconnect(s)
end

show=function(s,p,id)
  safe(s)
  if s.p and s.p.path~=p.path then s.model=s.default_model end
  if s.w[5] then closeSide(s) end
  S.check(p)
  local d=p.sessions
  local opening=not id
  id=id or (p.a[d.last_article] and d.last_article or 1)
  edit(s,4,S.file(p,id))
  s.session=not opening and d.articles[tostring(id)] or d.active_session
  s.sessionRow=s.session
  s.p,s.id=p,id
  reconnect(s)
  local j=Daemon.find(p,id)
  if j and j.state~="running" then
    if j.error then notify(j.error.." · :LaboJobs",vim.log.levels.WARN) end
    Daemon.call({op="seen",key=j.key})
  end
  api.nvim_win_call(s.w[4],function() vim.cmd.lcd(fn.fnameescape(p.path)) end)
  tree(s)
  V.layout(s)
end
projects=function(s,target)
  s.projects=S.list()
  local pos=1
  for i,p in ipairs(s.projects) do
    if s.p and s.p.path==p.path then s.p=p end
    if target==p.path then pos=i end
  end
  refreshGit(s,pos)
  if target and s.projects[pos] then show(s,s.projects[pos]) end
end
local function move(s,p,restore)
  safe(s)
  assert(not AI.job,"回答を待ってください")
  Daemon.check(p,nil,nil,nil,true)
  for _,b in ipairs(api.nvim_list_bufs()) do
    if vim.bo[b].modified and vim.fs.relpath(p.path,api.nvim_buf_get_name(b)) then error("未保存の編集があります") end
  end
  if not restore then Git.beforeDelete(p) end
  local path=S.move(p,restore)
  if not restore and s.p and s.p.path==p.path then
    closeSide(s)
    sharedMaps(s,false)
    s.shared=nil
    s.p,s.id,s.model=nil,nil,s.default_model
    local b=V.buffer()
    api.nvim_win_set_buf(s.w[4],b)
    attach(s,4,b)
    vim.bo[b].modifiable=false
    api.nvim_win_call(s.w[4],function() vim.cmd.lcd(fn.fnameescape(s.cwd)) end)
    tree(s)
  end
  projects(s,restore and path or nil)
  focus(s,1)
end

-- Keep the picker and the normal-mode mappings on the same callbacks.
local function panelMaps(s,i,set)
  local items={}
  local category
  local function group(label) category=label end
  set("H",function() V.help(s,i,items) end)
  local function add(keys,desc,run,visible)
    table.insert(items,{keys=keys,desc=desc,run=run,visible=visible,group=category})
  end
  local function map(key,desc,run,visible)
    local keys=type(key)=="table" and key or {key}
    for _,k in ipairs(keys) do set(k,run) end
    add(keys,desc,run,visible)
  end
  return map,add,group
end

local function skillHelp(s,add)
  add({"i$"},"Complete skill at question start (Ctrl+n, Ctrl+y)",function()
    require("labo.completion").start(s)
  end,function() return #AI.skills(s)>0 end)
end

local function navigation(s,i,map,group)
  group("Panels")
  local names={"projects","article tree","AI settings and sessions","article"}
  for n=1,4 do
    local key=tostring(n)
    if i==4 and n<=2 then key={key,"<C-w>"..n} end
    map(key,"Go to "..names[n],function() focus(s,n) end)
  end
  map("5",function() return s.draft and "Go to draft" or "Go to memos" end,function()
    if s.w[5] then focus(s,5) else memos(s) end
  end)
  map("<Tab>","Next panel",function() focus(s,i % #s.w + 1) end)
  map("<S-Tab>","Previous panel",function() focus(s,(i-2) % #s.w + 1) end)
end

local function side(s,b,label)
  s.zoom=nil
  s.side=label
  s.w[5]=V.window(b)
  local w=s.w[5]
  api.nvim_create_autocmd("WinClosed",{group=s.group,pattern=tostring(w),once=true,callback=function()
    if s.w[5]~=w then return end
    s.w[5],s.draft,s.zoom,s.side=nil,nil,nil,nil
    vim.schedule(function() if state==s then restoreMemo(s); V.layout(s) end end)
  end})
  focus(s,5)
  return panelMaps(s,5,function(k,f) V.map(b,k,f) end)
end
memos=function(s)
  if not s.p or s.draft then return end
  clean(s.w[5])
  closeSide(s)
  local b=V.buffer()
  local map,_,group=side(s,b,"5 メモ")
  group("Memo")
  local files=S.memos(s.p)
  V.list(s.w[5],#files>0 and vim.tbl_map(vim.fs.basename,files) or {"n 新規"})
  map("n","New memo",function() edit(s,5,S.memos(s.p,true)) end)
  map("<CR>","Edit selected memo",function() local f=files[row(s.w[5])]; if f then edit(s,5,f) end end)
  map("d","Delete memo permanently (confirm)",function()
    local f=files[row(s.w[5])]
    if not f then return end
    vim.ui.select({"キャンセル","完全削除"},{prompt=vim.fs.basename(f).." を削除しますか？"},V.guard(function(_,i)
      if i~=2 or not api.nvim_buf_is_valid(b) then return end
      assert(vim.tbl_contains(S.memos(s.p),f))
      local buf=fn.bufnr(f)
      if buf>0 then
        assert(not vim.bo[buf].modified and #fn.win_findbuf(buf)==0,"使用中のメモです")
      end
      Git.beforeDelete(s.p,f)
      if buf>0 then api.nvim_buf_delete(buf,{}) end
      assert(vim.uv.fs_unlink(f))
      memos(s)
    end))
  end)
  group("View")
  map({"q","te","<BS>"},"Close memos",function() closeSide(s) end)
  map("<Esc>","Return to article",function() focus(s,4) end)
  map("+","Toggle panel zoom",function() s.zoom=s.zoom~=5 and 5 or nil; V.layout(s) end)
  navigation(s,5,map,group)
end

local function draft(s,main,quote)
  if not s.p then return end
  assert(not s.draft,"編集中の下書きがあります")
  clean(s.w[4])
  if main and s.p.a[s.id].main_child~=vim.NIL then return notify("本線の続きがあります。移動は ]、分岐は tb") end
  if s.w[5] then
    local b=api.nvim_win_get_buf(s.w[5])
    if vim.bo[b].modified then
      s.hiddenMemo,s.w[5]=s.w[5],nil
      api.nvim_win_set_config(s.hiddenMemo,{hide=true})
    else closeSide(s) end
  end
  local lines={"## タイトル","","## 引用"}
  for _,l in ipairs(quote or {}) do table.insert(lines,"> "..l) end
  vim.list_extend(lines,{"","## 質問",""})
  local b=V.buffer(lines)
  s.draft={b=b,main=main,parent=s.id}
  local map,add,group=side(s,b,main and "下書き · 本線" or "下書き · 分岐")
  group("Draft")
  vim.bo[b].filetype="markdown"
  api.nvim_win_set_cursor(s.w[5],{#lines,0})
  map(s.prefix.."v","Preview Codex prompt",function() send(s,{draft=s.draft,preview=true}) end)
  map("<C-s>","Create child article and send question",function() send(s,{draft=s.draft}) end)
  skillHelp(s,add)
  map("q","Close draft (confirm if edited)",function()
    if vim.deep_equal(lines,api.nvim_buf_get_lines(b,0,-1,false)) then return closeSide(s) end
    vim.ui.select({"キャンセル","破棄"},{prompt="下書きを破棄しますか？"},function(_,i)
      if i==2 and s.draft and s.draft.b==b then closeSide(s) end
    end)
  end)
  navigation(s,5,map,group)
  vim.cmd.startinsert()
end

local function commitAnswer(j,answer)
  local file=S.file(j.p,j.id)
  local current=S.load(j.p.path)
  assert(current.a[j.id] and S.file(current,j.id)==file,"記事が移動されました")
  assert(vim.deep_equal(j.lines,S.read(file)),"記事が変更されました")
  local b=fn.bufadd(file)
  fn.bufload(b)
  assert(not vim.bo[b].modified and vim.deep_equal(j.lines,api.nvim_buf_get_lines(b,0,-1,false)),"編集中の記事です")
  if j.revision then Git.beforeRevision(current,j.id) end
  if j.skill=="youtube-learning" then
    j.attachments={}
    answer=require("labo.frames").attach(current,answer,j.attachments)
  end
  local turn,replacement=S.answerLines(j.lines,j.target,answer)
  api.nvim_buf_set_lines(b,turn.start-1,turn.stop,false,replacement)
  api.nvim_buf_call(b,function() vim.cmd("silent write") end)
end
local function finish(j,answer,err)
  local s=state
  if s then
    -- A reopened Labo window has fresh project objects, even for the same job.
    for _,p in ipairs(s.projects) do
      if p.path==j.p.path then p.sessions,p.sessionRaw=j.p.sessions,j.p.sessionRaw end
    end
    V.timer(s)
  end
  if j.sessionError then notify(j.sessionError,vim.log.levels.WARN) end
  if err then return notify(err) end
  local lines=vim.split(answer,"\n",{plain=true})
  if j.sessionError then
    return V.popup("セッション未確認 · 未保存の回答をコピーしてください",lines)
  end
  local function save()
    local ok,msg=pcall(commitAnswer,j,answer)
    if not ok then
      if not j.revision then
        V.popup("未保存の回答 · コピーしてください",lines)
        notify("自動保存を中止しました。回答をコピーしてから閉じてください",vim.log.levels.WARN)
        return false
      end
      error(msg)
    end
    return true
  end
  local function recorded()
    local warning=Git.afterAnswer(j.p,j.id,j.revision,j.attachments)
    if s and s==state then refreshGit(s) end
    if warning then notify(warning,vim.log.levels.WARN)
    else notify("完了 · "..j.p.name.." #"..j.id) end
  end
  if j.revision then
    if not s or s.p~=j.p or s.id~=j.id then
      return V.popup("別の記事の修正案 · "..j.p.name.." #"..j.id.." · コピー用",lines)
    end
    local b=V.popup("回答 "..j.target.." の修正案 · d 差分",lines,function()
      if not save() then return false end
      recorded()
    end)
    V.map(b,"d",function()
      local turn=S.parse(j.lines).turns[j.target]
      V.diff(vim.split(turn.answer,"\n",{plain=true}),lines,"現在の回答 → 修正案")
    end)
    return b
  end
  if not save() then return end
  if j.usage and j.target==1 then
    local ok,msg=pcall(S.recordUsage,j.p,j.id,j.usage)
    if not ok then
      notify("回答は保存済みです。トークン数の記録に失敗しました: "..tostring(msg),vim.log.levels.WARN)
    elseif s then
      -- Labo may have been closed and reopened while this job was running.
      for _,p in ipairs(s.projects) do
        if p.path==j.p.path then p.a,p.raw=j.p.a,j.p.raw end
      end
    end
  end
  recorded()
  if s and s.p and s.p.path==j.p.path then
    V.status(s)
    tree(s)
    if s.id==j.source and not s.draft and not s.w[5] and api.nvim_get_current_win()==s.w[4]
      and not vim.bo.modified then
      show(s,s.p,j.id)
      if j.target>1 then api.nvim_win_set_cursor(s.w[4],{S.parse(j.lines).turns[j.target].start,0}) end
    end
  end
end
-- A background proxy follows the displayed article. Its worker keeps running
-- when the user selects a different session for a child article.
local function foregroundBusy()
  return AI.job and not AI.job.key
end

send=function(s,opts)
  opts=opts or {}
  local d,revision,target,reply=opts.draft,opts.revision,opts.target,opts.reply
  local p,id=s.p,s.id
  if not p then return end
  if AI.job and (not d or foregroundBusy()) then
    return notify("処理中 · "..AI.job.p.name.." #"..AI.job.id)
  end
  S.check(p)
  local b=d and d.b or api.nvim_win_get_buf(s.w[4])
  local lines=reply or api.nvim_buf_get_lines(b,0,-1,false)
  local doc=S.parse(lines)
  assert(not doc.invalid,"会話の区切りを確認してください")
  assert(doc.question~="","質問を入力してください")
  if d then
    clean(s.w[4])
    assert(not doc.start,"下書きに回答欄は不要です")
    vim.list_extend(lines,{"","## 回答",""})
    id=#p.a+1
  else
    assert(doc.start,"## 回答 が必要です")
    if revision then
      clean(s.w[4])
      assert(doc.turns[target] and doc.turns[target].answer~="","指定された回答がありません")
    else
      assert(doc.turns[#doc.turns].question~="","返信を入力してください")
      assert(doc.answer=="","回答済みです。返信または修正を使用してください")
    end
  end
  local plan=AI.plan(p,id,lines,revision,target,s.session,d and d.parent)
  if opts.preview then
    local origin,article=api.nvim_get_current_win(),s.id
    local input=api.nvim_win_get_buf(origin)
    local tick=api.nvim_buf_get_changedtick(input)
    local disk=S.read(S.file(p,article))
    V.prompt(s,plan.input,function(edited)
      assert(state==s and s.p==p and s.id==article and (not d or s.draft==d)
        and api.nvim_win_is_valid(origin) and api.nvim_win_get_buf(origin)==input
        and api.nvim_buf_get_changedtick(input)==tick and vim.deep_equal(disk,S.read(S.file(p,article))),
        "記事または入力が変更されました。プレビューを開き直してください")
      if reply or revision then clean(s.w[4]) end
      return send(s,{draft=d,revision=revision,target=target,reply=reply,expected=plan,edited=edited})
    end,opts.closeInput)
    return
  end
  if opts.expected then
    -- Only the outgoing text is editable. Routing and permissions come from the original request.
    assert(vim.deep_equal(plan,opts.expected),"送信内容が変更されました。プレビューを開き直してください")
    plan.input=opts.edited
    plan.edited=true
  end
  if d and AI.job and AI.job.session.index==s.session then
    return notify("送信先が処理中です。パネル3のセッション一覧で n または S を使って別の送信先を選んでください")
  end
  AI.check(p,id,plan)
  if d then
    id=S.add(p,d.parent,d.main,lines)
    closeSide(s)
    tree(s)
  elseif not revision then
    if reply then api.nvim_buf_set_lines(b,0,-1,false,reply) end
    api.nvim_buf_call(b,function() vim.cmd("silent write") end)
  end
  AI.run(p,id,s.model,revision,V.guard(finish),target,s.session,plan)
  AI.job.source=s.id
  if AI.job.live then s.page=0 end
  if AI.job.key then
    projectLabels(s)
    if d then show(s,p,id) else tree(s) end
  end
  V.timer(s)
  return true
end

local function revisionTarget(text,last)
  local prefix=text:match("^回答%s*") or text:match("^解答%s*")
  if not prefix then return last,text end
  local body=text:sub(#prefix+1)
  local digits=fn.matchstr(body,[[^[0-9０-９]\+]])
  if digits=="" then return last,text end
  local rest=vim.trim(body:sub(#digits+1)):gsub("^について","")
  rest=vim.trim(rest):gsub("^：",""):gsub("^、",""):gsub("^[:, ]+","")
  return tonumber(fn.tr(digits,"０１２３４５６７８９","0123456789")),vim.trim(rest)
end

local function conversation(s,revise)
  if not s.p then return end
  if AI.job then return notify("処理中 · "..AI.job.p.name.." #"..AI.job.id) end
  local p,id,b=s.p,s.id,api.nvim_win_get_buf(s.w[4])
  clean(s.w[4])
  local original=api.nvim_buf_get_lines(b,0,-1,false)
  local doc=S.parse(original)
  assert(not doc.invalid,"会話の区切りを確認してください")
  assert(doc.answer~="","回答待ちです。Ctrl+s で送信してください")
  local n=#doc.turns
  local title=revise and ("回答 "..n.." を修正 · 指定例「回答1について …」") or ("回答 "..n.." に返信")
  local function submit(text,preview,closeInput)
    assert(state==s and p==s.p and id==s.id and not AI.job,"記事または処理状況が変わりました")
    clean(s.w[4])
    S.check(p)
    assert(api.nvim_win_get_buf(s.w[4])==b and vim.deep_equal(original,S.read(S.file(p,id)))
      and vim.deep_equal(original,api.nvim_buf_get_lines(b,0,-1,false)),"記事が変更されました")
    if revise then
      local target,instruction=revisionTarget(text,n)
      if not doc.turns[target] or instruction=="" then
        notify("回答1〜"..n.." の番号と修正内容を確認してください",vim.log.levels.WARN)
        return false
      end
      send(s,{revision=instruction,target=target,preview=preview,closeInput=closeInput})
    else
      local lines=vim.list_slice(original)
      local tail=vim.list_extend({"",S.heading("返信",n+1),""},S.body(text))
      vim.list_extend(tail,{"",S.heading("回答",n+1),""})
      if n==1 then lines[doc.start]=S.heading("回答",1) end
      send(s,{reply=vim.list_extend(lines,tail),preview=preview,closeInput=closeInput})
    end
  end
  local key=s.prefix.."v"
  local popup=V.popup(title,nil,submit,key)
  if not revise then s.reply=popup end
end

local copyLabels={yi="Copy session ID",yc="Copy CLI resume command"}
local function copySession(p,n,key)
  assert(p and n,"プロジェクトを開いてください")
  assert(not foregroundBusy(),"回答を待ってください")
  S.check(p)
  Daemon.check(p,nil,n)
  local text=key=="yc" and Sessions.command(p,n) or Sessions.id(p,n)
  fn.setreg('"',text)
  if fn.has("clipboard")==1 then fn.setreg("+",text) end
  notify(key=="yc" and "再開コマンドをコピーしました" or "セッション ID をコピーしました")
end

local function search(s,i,key)
  safe(s)
  local all=key==key:upper()
  local p=i==1 and s.projects[row(s.w[1])] or s.p
  if not all and not p then return notify("プロジェクトを選択してください") end
  if #s.projects==0 then return notify("プロジェクトがありません") end
  Search.open(all and s.projects or {p},all and "全プロジェクト" or p.name,
    key:lower()=="g",V.guard(function(article,line,col)
      if state~=s then return end
      for pos,project in ipairs(s.projects) do
        if project==article.project then
          show(s,project,article.id)
          api.nvim_win_set_cursor(s.w[1],{pos,0})
          api.nvim_win_set_cursor(s.w[4],{line,col-1})
          return
        end
      end
    end))
end

local function previewSession(s,n)
  s.sessionRow=n
  V.hideSession(s)
  if s.zoom then s.zoom=nil; V.layout(s) else V.status(s) end
  V.sessionInfo(s,n)
end

local function chooseReviewer(s,p,name,cwd,accept)
  local choices={"手動承認（推奨）","AI 自動審査（本人の確認なしで許可される場合があります）"}
  vim.ui.select(choices,{prompt="$experiment の承認方式 · "..name.." · "..cwd},V.guard(function(choice)
    if not choice or state~=s or s.p~=p or foregroundBusy() then return end
    S.check(p)
    if choice==choices[1] then accept("user")
    elseif choice==choices[2] then accept("auto_review") end
  end))
end

local function chooseDirectory(s,p,name,parent)
  local work=S.article(p,1).work
  local options={"Labo プロジェクト · "..p.path,
    "実験ディレクトリ · "..(work and work~="" and work or "未設定"),"自由入力"}
  local function active() return state==s and s.p==p and not foregroundBusy() end
  local function create(location,path)
    if not active() then return end
    S.check(p)
    local cwd=Sessions.directory(p,location,path)
    local function save(reviewer)
      Sessions.create(p,name,parent,location,path,reviewer,cwd)
      s.session=p.sessions.active_session
      previewSession(s,s.session)
    end
    if cwd then chooseReviewer(s,p,name,cwd,save) else save() end
  end
  vim.ui.select(options,{prompt="Codex の作業場所を選択"},V.guard(function(choice,index)
    if not active() or not choice then return end
    index=index or fn.index(options,choice)+1
    if index==1 then
      create("project")
    elseif index==2 then
      local b=fn.bufnr(S.file(p,1))
      assert(b<0 or not vim.bo[b].modified,"起点記事を :w で保存してください")
      assert(S.article(p,1).work==work,"実験ディレクトリが変更されました。選択し直してください")
      create("experiment")
    elseif index==3 then
      vim.ui.input({prompt="作業ディレクトリ（絶対パスまたは ~/）: ",completion="dir"},V.guard(function(path)
        if path~=nil then create("custom",path) end
      end))
    end
  end))
end

bind=function(s,i,set)
  local map,add,group=panelMaps(s,i,set)
  if i==1 then
    group("Project")
    local function selected() return s.projects[row(s.w[1])] end
    map("<CR>","Open selected project",function() if selected() then show(s,selected()) end end,selected)
    if Git.available() then
      map("R","Refresh Git status",function() refreshGit(s) end,Git.available)
    end
    map("n","New project",function()
      safe(s)
      vim.ui.input({prompt="プロジェクト名: "},function(title)
        if not title or vim.trim(title)=="" then return end
        vim.ui.input({prompt="ディレクトリ名: "},V.guard(function(folder)
          if state==s and folder then projects(s,S.create(vim.trim(title),vim.trim(folder)).path) end
        end))
      end)
    end)
    map("m","Change project icon",function()
      local p=selected()
      if not p then return end
      local function save(icon)
        if state~=s or not vim.tbl_contains(s.projects,p) then return end
        local job=AI.job
        assert(not job or job.p.path~=p.path or job.p==p or job.key,"回答を待ってください")
        S.setIcon(p,icon)
        projectLabels(s)
      end
      vim.ui.select(Style.projectIcons,{prompt=p.name.." · マークを選択",format_item=function(item)
        return Style.projectIcon(item[1]).."  "..item[2]
      end},V.guard(function(item)
        if state~=s or not item then return end
        if item[1]=="custom" then
          vim.ui.input({prompt="マークを入力（幅2まで）: "},V.guard(function(value)
            if not value then return end
            value=vim.trim(value)
            assert(Style.validIcon(value),"幅1〜2のマークを入力してください")
            save(value)
          end))
        else
          save(item[1])
        end
      end))
    end,selected)
    group("Trash")
    map("X","Move project to trash (confirm)",function()
      local p=selected()
      if p then vim.ui.select({"キャンセル","ゴミ箱へ"},{prompt=p.name.." · "..p.path},V.guard(function(_,n)
        if state==s and n==2 then move(s,p,false) end
      end)) end
    end,selected)
    map("U","Restore project from trash",function()
      local list=S.list(true)
      if #list==0 then return notify("ゴミ箱は空です") end
      vim.ui.select(list,{prompt="復元",format_item=function(p)
        return p.name.." · "..vim.fs.relpath(S.root.."/.trash/projects",p.path)
      end},V.guard(function(p) if p and state==s then move(s,p,true) end end))
    end)
  elseif i==2 then
    group("Tree")
    map("<CR>","Open selected article",function()
      local id=s.ids[row(s.w[2])]
      if id then show(s,s.p,id) end
    end)
    map("s","Toggle sort by creation order or hierarchy",function()
      s.depth=not s.depth; tree(s,s.ids[row(s.w[2])]); V.layout(s)
    end)
  elseif i==3 then
    local function interactive() return (s.page or 0)==0 and AI.job and AI.job.live end
    local function sessions() return s.page==2 and s.p end
    local function details() return s.info~=nil end
    group(function() return interactive() and "Jobs" or "Details" end)
    map("<CR>",function() return interactive() and "Review pending request or progress" or "Preview session without changing send target" end,function()
      if interactive() then return Interaction.open() end
      if not sessions() then return end
      assert(not foregroundBusy(),"回答を待ってください")
      S.check(s.p)
      previewSession(s,row(s.w[3]))
    end,function() return interactive() or sessions() end)
    for _,key in ipairs({"<C-d>","<C-u>"}) do
      map(key,"Scroll session details "..(key=="<C-d>" and "down" or "up"),function()
        api.nvim_win_call(s.info or s.w[3],function()
          vim.cmd.normal({args={api.nvim_replace_termcodes(key,true,false,true)},bang=true})
        end)
      end,details)
    end
    map("<Esc>","Close session details",function() V.hideSession(s) end,details)
    group("Session")
    local function action(key,desc,run)
      map(key,desc,function()
        if not sessions() then return end
        assert(not foregroundBusy(),"回答を待ってください")
        S.check(s.p)
        run(s.p,row(s.w[3]))
      end,sessions)
    end
    action("S","Set session as next send target",function(p,n)
      Sessions.select(p,n)
      s.session=n
      previewSession(s,n)
    end)
    local labels={n="New session",f="Fork session",r="Rename session"}
    for _,key in ipairs({"n","f","r"}) do
      action(key,labels[key],function(p,n)
        local v=p.sessions.sessions[n]
        if key=="f" then assert(v.codex_id,"分岐元に先に質問してください") end
        local label=key=="r" and "名前変更" or key=="f" and (v.name.." から分岐") or "新規セッション"
        vim.ui.input({prompt=label..": ",default=key=="r" and v.name or nil},V.guard(function(name)
          if state~=s or s.p~=p or foregroundBusy() or not name or vim.trim(name)=="" then return end
          if key=="r" then
            Sessions.rename(p,n,name)
            s.sessionRow=n
            V.status(s)
          else
            chooseDirectory(s,p,name,key=="f" and n or nil)
          end
        end))
      end)
    end
    action("A","Change experiment approval mode",function(p,n)
      local v=p.sessions.sessions[n]
      assert(v.cwd,"実験ディレクトリか自由入力のセッションを選んでください")
      Daemon.check(p,nil,n)
      chooseReviewer(s,p,v.name,v.cwd,function(reviewer)
        Daemon.check(p,nil,n)
        Sessions.setReviewer(p,n,reviewer)
        s.sessionRow=n
        V.status(s)
      end)
    end)
    group("Copy")
    for _,key in ipairs({"yi","yc"}) do
      action(key,copyLabels[key],function(p,n) copySession(p,n,key) end)
    end
    group("Jobs")
    map("a","Send instructions to running experiment",Interaction.steer,function() return interactive() and AI.job.live.steer~=nil end)
    map("x","Interrupt current job",function() if interactive() then AI.stop() end end,interactive)
    map("J","Open background jobs and history",function() M.jobs() end,function() return Daemon.enabled end)
    group("AI")
    local pages={"AI settings","token usage","sessions"}
    local function cycle(key,step)
      local function target() return ((s.page or 0)+step)%3 end
      map(key,function()
        if target()==0 and AI.job and AI.job.live then return "Show job progress" end
        return "Show "..pages[target()+1]
      end,function()
        V.hideSession(s)
        s.page=target()
        s.sessionRow=s.session
        V.status(s)
      end)
    end
    cycle("[",-1)
    cycle("]",1)
    add({"4"..s.prefix.."m"},"Select AI model in article panel",function() focus(s,4); V.models(s) end)
  elseif i==4 then
    -- A timed-out s must not replace the character under the cursor.
    if s.prefix=="s" then set("s","<Nop>") end
    group("Ask")
    map(s.prefix.."v","Preview Codex prompt",function() send(s,{preview=true}) end)
    map("<C-s>","Save article and send question",function() send(s) end)
    map(s.prefix.."a","Reply in this article",function() conversation(s,false) end)
    map(s.prefix.."r","Revise an answer",function() conversation(s,true) end)
    skillHelp(s,add)
    group("Draft")
    for _,k in ipairs({"ta","tb"}) do
      local desc=k=="ta" and "New main draft" or "Start a branch draft"
      map(k,desc.." (Visual mode quotes text)",function() draft(s,k=="ta") end)
      set(k,function()
        if k=="ta" and s.p and s.p.a[s.id].main_child~=vim.NIL then
          return notify("本線の続きがあります。移動は ]、分岐は tb")
        end
        local quote=fn.getregion(fn.getpos("v"),fn.getpos("."),{type=fn.mode(),exclusive=vim.o.selection=="exclusive"})
        vim.cmd("normal! \27")
        draft(s,k=="ta",quote)
      end,"x")
    end
    group("AI")
    map(s.prefix.."m","Select AI model",function() V.models(s) end)
    map(s.prefix.."p","Review job request or progress",Interaction.open,function() return AI.job and AI.job.live end)
    map(s.prefix.."x","Stop AI generation",AI.stop)
    group("Navigate")
    local targets={["["]="parent",["]"]="main child",["{"]="previous sibling",["}"]="next sibling"}
    for _,k in ipairs({"[","]","{","}"}) do
      map(k,"Go to "..targets[k].." article",function()
        if not s.p then return end
        local a=s.p.a
        local v=a[s.id]
        local to
        if k=="[" then to=v.parent
        elseif k=="]" then to=v.main_child
        else
          local step=k=="{" and -1 or 1
          local n=s.id+step
          while a[n] and a[n].parent~=v.parent do n=n+step end
          if a[n] then to=n end
        end
        if to and to~=vim.NIL then show(s,s.p,to) end
      end)
    end
    group("Copy")
    for _,key in ipairs({"yi","yc"}) do
      map(key,copyLabels[key],function()
        local linked=s.p and s.p.sessions.articles[tostring(s.id)]
        copySession(s.p,linked or s.session,key)
      end)
    end
    map("ys","Copy experiment directory path",function()
      local work=s.p and S.article(s.p,1).work
      if not work or work=="" then return notify("実験ディレクトリ未設定") end
      fn.setreg('"',work)
      if fn.has("clipboard")==1 then fn.setreg("+",work) end
    end)
  elseif i==5 then
    group("Memo")
    add({":w"},"Save memo",function() vim.cmd.write() end)
    map("<BS>","Back to memo list",function() memos(s) end)
    map("<Esc>","Return to article",function() focus(s,4) end)
  end
  if i<=4 then
    group("Search")
    for _,key in ipairs({"f","F","g","G"}) do
      local target=key:lower()=="g" and "full text" or "article titles"
      local scope=key==key:upper() and "all projects" or "this project"
      map(s.prefix..key,"Search "..target.." in "..scope,function() search(s,i,key) end)
    end
  end
  group("View")
  map("+","Toggle panel zoom",function() V.hideSession(s); s.zoom=s.zoom~=i and i or nil; V.layout(s) end)
  map("te","Toggle memos",function()
    if i~=5 and s.w[5] and vim.bo[api.nvim_win_get_buf(s.w[5])].modified then return focus(s,5) end
    if s.w[5] then safe(s); closeSide(s) else memos(s) end
  end)
  if i==4 then
    map("tc","Close Labo and open article in original tab",function() openInOrigin(s) end)
  end
  if i<=3 then map("q","Close Labo",M.close) end
  navigation(s,i,map,group)
end

function M.jobs(models,prefix,default)
  if not Daemon.enabled then return notify("バックグラウンド実行は無効です") end
  if not state then M.open(models,prefix,default) end
  local s=state
  V.guard(function()
    local jobs=Daemon.call({op="history"}).jobs
    if #jobs==0 then return notify("実行履歴はありません") end
    local labels={completed="完了",interrupted="中断",failed="要確認"}
    local kinds={["youtube-learning"]="YouTube",["web-learning"]="Web"}
    local lines={}
    for i,j in ipairs(jobs) do
      local status=j.state=="completed" and j.error and "要確認" or labels[j.state] or (j.queue[1] and j.queue[1].title or j.status)
      local kind=j.question and (kinds[j.skill] or j.skill or "Question") or "Experiment"
      local elapsed=math.max(0,(j.ended or os.time())-j.started)
      lines[i]=("%s  %s  %s  %s #%d  %02d:%02d  %s"):format(os.date("%m/%d %H:%M",j.started),kind,status,
        j.name,j.id,math.floor(elapsed/60),elapsed%60,j.cwd)
    end
    local b=V.popup("Labo Jobs · Enter 記事  d 詳細  x 中断",lines)
    local w=api.nvim_get_current_win()
    V.map(b,"<CR>",function()
      local j=jobs[row(w)]
      safe(s)
      local old=Daemon.jobs
      Daemon.refresh()
      syncJobs(s,old)
      for _,p in ipairs(s.projects) do
        if p.path==j.path and p.a[j.id] and S.file(p,j.id)==j.file then
          api.nvim_win_close(w,true)
          return show(s,p,j.id)
        end
      end
      notify("記事が見つかりません")
    end)
    V.map(b,"x",function()
      local j=jobs[row(w)]
      if j.state~="running" then return notify("終了済みのジョブです") end
      Daemon.call({op="stop",key=j.key})
      api.nvim_win_close(w,true)
      notify("中断を依頼しました · "..j.name.." #"..j.id)
    end)
    V.map(b,"d",function()
      local j=jobs[row(w)]
      local detail=Daemon.call({op="detail",key=j.key})
      local out={lines[row(w)],"ジョブ "..j.key,"Codex "..(j.thread or "未取得"),""}
      vim.list_extend(out,j.log)
      if j.error then vim.list_extend(out,vim.split(j.error,"\n",{plain=true})) end
      if detail.answer then
        table.insert(out,"## 回答（保存状況を確認してください）")
        vim.list_extend(out,vim.split(detail.answer,"\n",{plain=true}))
      end
      V.popup("ジョブ詳細 · q 戻る",out)
    end)
  end)()
end

function M.toggle(models,prefix,default)
  if not state then return M.open(models,prefix,default) end
  local ok,err=pcall(safe,state)
  if not ok then return notify(tostring(err):gsub("^.-:%d+: ",""),vim.log.levels.WARN) end
  dispose(state)
end

local function openOriginArticle(s)
  local file=api.nvim_buf_get_name(api.nvim_win_get_buf(s.origin))
  local dir=vim.fs.dirname(file)
  for pos,p in ipairs(s.projects) do
    if dir==p.path.."/articles" then
      for id,a in ipairs(p.a) do
        if a.file==vim.fs.basename(file) then
          local cursor=api.nvim_win_get_cursor(s.origin)
          projectLabels(s,pos)
          show(s,p,id)
          api.nvim_win_set_cursor(s.w[4],cursor)
          return
        end
      end
    end
  end
end

function M.open(models,prefix,default)
  if state then return focus(state,1) end
  local s={w={},model=default,default_model=default,prefix=prefix or "<localleader>",models=models,origin=api.nvim_get_current_win(),cwd=fn.getcwd(),
    group=api.nvim_create_augroup("LaboLayout",{clear=true})}
  state=s
  for i=1,4 do
    local b=V.buffer()
    s.w[i]=V.window(b)
    api.nvim_create_autocmd("WinClosed",{group=s.group,pattern=tostring(s.w[i]),once=true,callback=function()
      vim.schedule(function() if state==s then dispose(s) end end)
    end})
    vim.bo[b].modifiable=false
    if i==4 then attach(s,i,b)
    else bind(s,i,function(k,f) V.map(b,k,f) end) end
  end
  api.nvim_create_autocmd("VimResized",{group=s.group,callback=function() V.layout(s) end})
  api.nvim_create_autocmd("WinLeave",{group=s.group,callback=function() sharedMaps(s,false) end})
  api.nvim_create_autocmd("WinEnter",{group=s.group,callback=function()
    sharedMaps(s,true)
    if Git.available() and api.nvim_get_current_win()==s.w[1] then refreshGit(s) end
    if not s.info then return end
    local w=api.nvim_get_current_win()
    if w~=s.w[3] and vim.tbl_contains(s.w,w) then V.hideSession(s) end
  end})
  api.nvim_create_autocmd("BufWritePost",{group=s.group,pattern="*.md",callback=function(e)
    if s.p and vim.fs.dirname(e.file)==s.p.path.."/articles" then tree(s) end
  end})
  require("labo.completion").setup(s)
  if Daemon.enabled then
    V.guard(Daemon.refresh)()
    s.poll=vim.uv.new_timer()
    s.poll:start(500,500,vim.schedule_wrap(V.guard(function()
      if state==s then Daemon.poll(V.guard(function(old) syncJobs(s,old) end)) end
    end)))
  end
  projects(s)
  tree(s)
  focus(s,1)
  V.guard(openOriginArticle)(s)
  V.timer(s)
end
return M
