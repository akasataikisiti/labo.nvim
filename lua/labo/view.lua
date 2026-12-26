local api=vim.api
local D=require("labo.style")
local AI=require("labo.ai")
local Sessions=require("labo.sessions")
local Daemon=require("labo.daemon")
local V={}
function V.guard(f)
  return function(...)
    local ok,err=pcall(f,...)
    if not ok then D.notify(tostring(err),vim.log.levels.ERROR) end
  end
end

function V.buffer(lines)
  local b=api.nvim_create_buf(false,true)
  vim.bo[b].bufhidden="wipe"
  if lines then api.nvim_buf_set_lines(b,0,-1,false,lines) end
  return b
end
function V.window(b)
  return api.nvim_open_win(b,false,{relative="editor",row=0,col=0,width=5,height=2,style="minimal",border="rounded"})
end
function V.map(b,key,f,mode)
  vim.keymap.set(mode or "n",key,V.guard(f),{buffer=b,silent=true,nowait=key~="s"})
end
function V.list(w,lines,row)
  local b=api.nvim_win_get_buf(w)
  vim.bo[b].modifiable=true
  api.nvim_buf_set_lines(b,0,-1,false,lines)
  vim.bo[b].modifiable=false
  api.nvim_win_set_cursor(w,{math.max(1,math.min(row or 1,#lines)),0})
end
local frames={"⠋","⠙","⠹","⠸","⠼","⠴","⠦","⠧","⠇","⠏"}
local function modelName(model)
  if not model then return "Codex の既定" end
  return model.id..(model.effort and " · "..model.effort or "")
end
-- Only display simple top-level settings. Profiles and server-side choices
-- may differ from these local defaults.
local function defaults()
  local path=(vim.env.CODEX_HOME or vim.fn.expand("~/.codex")).."/config.toml"
  local f=io.open(path,"r")
  local out={}
  if not f then return out end
  for line in f:lines() do
    if line:match("^%s*%[") then break end
    local key,value=line:match([=[^%s*([%w_]+)%s*=%s*["']([%w%._%-]+)["']]=])
    if key=="model" or key=="model_reasoning_effort" or key=="service_tier" then out[key]=value end
  end
  f:close()
  return out
end
local function modelSettings(s)
  s.defaults=s.defaults or defaults()
  local d,m=s.defaults,s.model or {}
  local tier=d.service_tier
  if tier=="priority" or tier=="fast" then tier="Fast" end
  return m.id or d.model or "Codex の既定",m.effort or d.model_reasoning_effort or "既定",tier or "既定"
end

-- Cover panel 4 without replacing its article buffer or moving its cursor.
function V.hideSession(s)
  local w=s.info
  s.info,s.infoSession=nil,nil
  if w and api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
end

local function resumeCommand(p,n)
  local session=p.sessions.sessions[n]
  for _,j in ipairs(Daemon.jobs) do
    if j.state=="running" and ((j.path==p.path and j.index==n)
      or (session.codex_id and j.thread==session.codex_id)) then
      return "実行中です。終了後に再開できます"
    end
  end
  if not session.codex_id then return "初回の送信完了後に表示されます" end
  local ok,command=pcall(Sessions.command,p,n)
  return ok and command or "再開できません。作業場所と権限を確認してください"
end

function V.sessionInfo(s,n)
  local p=s.p
  s.infoSession=n
  local session=p.sessions.sessions[n]
  local model,effort,tier=modelSettings(s)
  local approval=session.cwd and Sessions.reviewerLabel(session) or "対象外（Labo プロジェクト）"
  local lines,headings={"  "..session.name..(n==s.session and "  ● 送信先" or "  （閲覧のみ）")},{1}
  local function section(title,body)
    table.insert(lines,"")
    table.insert(lines,"  "..title)
    table.insert(headings,#lines)
    vim.list_extend(lines,body)
  end
  section("次回の送信設定",{"  モデル    "..model,"  推論      "..effort,"  速度      "..tier})
  section("作業ディレクトリ",{"  "..(session.cwd or p.path)})
  section("実験の承認方式",{"  "..approval})
  section("ターミナルで再開（一覧の対象行で yc）",{"  "..resumeCommand(p,n)})
  local articles={}
  for id in ipairs(p.a) do
    if p.sessions.articles[tostring(id)]==n then
      table.insert(articles,("  #%02d  %s"):format(id,s.titles[id]))
    end
  end
  section("関連記事  "..#articles.." 件",#articles>0 and articles or {"  まだ記事がありません"})
  local a=s.w[4]
  local pos=api.nvim_win_get_config(a)
  local config={relative="editor",row=pos.row,col=pos.col,width=api.nvim_win_get_width(a),
    height=api.nvim_win_get_height(a),style="minimal",border="rounded",focusable=false,zindex=47}
  if not s.info or not api.nvim_win_is_valid(s.info) then
    s.info=api.nvim_open_win(V.buffer(),false,config)
  else
    api.nvim_win_set_config(s.info,config)
  end
  local b=api.nvim_win_get_buf(s.info)
  vim.wo[s.info].wrap=true
  V.list(s.info,lines)
  api.nvim_buf_clear_namespace(b,D.ns,0,-1)
  for _,i in ipairs(headings) do
    api.nvim_buf_set_extmark(b,D.ns,i-1,0,{end_col=#lines[i],hl_group=i==1 and "LaboFocus" or "LaboHeading"})
  end
  D.frame(s.info,"4 セッション詳細","4 記事  Esc 閉じる  Ctrl-d/u スクロール",false)
end

local function articleFrame(s)
  local w=s.w[4]
  if not api.nvim_win_is_valid(w) then return end
  local title="4 記事 · "..modelName(s.model)
  local j=AI.job
  if j then
    local label=j.revision and " 回答修正中 " or " 回答生成中 "
    if j.live then label=" "..(j.waiting and "順番待ち" or j.question and j.live.status or "開発中").." " end
    if j.live and j.live.queue[1] then label=" "..j.live.queue[1].title.." · 3 Enter " end
    title=frames[math.floor(vim.uv.now()/140)%10+1]..label..j.p.name.." #"..j.id
  end
  D.frame(w,title,"ta 続き  tb 分岐  Ctrl-s 送信",api.nvim_get_current_win()==w)
end
function V.status(s)
  articleFrame(s)
  if not api.nvim_win_is_valid(s.w[3]) then return end
  local sessions=s.p and s.p.sessions.sessions
  local w=s.w[3]
  vim.wo[w].cursorline=s.page==2
  local job=AI.job
  local live=job and job.live
  if live and (s.page or 0)==0 then
    local request=live.queue[1]
    local session=job.p.sessions.sessions[job.session.index]
    local lines={request and ("◆ "..request.title.." ("..#live.queue..")") or live.status,
      (job.question and "" or Sessions.reviewerLabel(session).." · ")..session.name.." · #"..job.id}
    if job.started then
      local seconds=math.max(0,os.time()-job.started)
      lines[1]=lines[1]..("  %02d:%02d"):format(math.floor(seconds/60),seconds%60)
    end
    if request then table.insert(lines,"Enter  内容を確認") end
    for i=#live.log,1,-1 do table.insert(lines,live.log[i]) end
    D.frame(w,(job.question and "3 質問 · " or "3 実験 · ")..job.p.name,live.steer and "Enter 詳細  a 指示  x 中断" or "Enter 詳細  x 中断",api.nvim_get_current_win()==w)
    return V.list(w,lines)
  end
  if s.page==2 then
    local lines={}
    for n,v in ipairs(sessions or {}) do
      local pending=not v.codex_id and (v.parent and " (分岐待ち)" or " (未送信)") or ""
      local running=Daemon.sessionJob(s.p,n)
      if running then pending=(running.waiting and " … #" or " ⟳ #")..running.id end
      local location=v.location=="experiment" and "実験" or v.location=="custom" and "指定" or "Labo"
      if v.cwd then location=location.." · "..Sessions.reviewerLabel(v) end
      lines[n]=(n==s.session and "● " or "  ")..v.name.." ["..location.."]"..pending..(v.cwd and " "..v.cwd or "")
    end
    D.frame(w,"3 セッション","Enter 詳細  S 送信先  H 操作",api.nvim_get_current_win()==w)
    local pos=s.sessionRow or api.nvim_win_get_cursor(w)[1]
    s.sessionRow=nil
    if s.info then V.sessionInfo(s,s.infoSession) end
    return V.list(w,sessions and lines or {"プロジェクト未選択"},pos)
  end
  if s.page==1 then
    local a=s.p and s.p.a[s.id]
    local u=a and a.usage
    local lines={a and "記録なし" or "記事未選択"}
    if type(u)=="table" and type(u.input_tokens)=="number" and type(u.output_tokens)=="number" then
      lines={"入力  "..u.input_tokens,"出力  "..u.output_tokens,"合計  "..(u.input_tokens+u.output_tokens)}
      if u.cached_input_tokens then
        table.insert(lines,"キャッシュ  "..u.cached_input_tokens)
        table.insert(lines,"未キャッシュ  "..(u.input_tokens-u.cached_input_tokens))
      end
    end
    local total=sessions and sessions[s.session].total
    if total then
      table.insert(lines,"会話累計 (CLI)")
      table.insert(lines,"入力  "..total.input_tokens)
      table.insert(lines,"出力  "..total.output_tokens)
      if total.cached_input_tokens then table.insert(lines,"キャッシュ  "..total.cached_input_tokens) end
    end
    D.frame(s.w[3],"3 初回推定"..(a and " #"..s.id or ""),"[ ] 切替",api.nvim_get_current_win()==s.w[3])
    return V.list(s.w[3],lines)
  end
  local model,effort,tier=modelSettings(s)
  local lines={model,"推論  "..effort,"速度  "..tier}
  if sessions then
    local session=sessions[s.session]
    table.insert(lines,"会話  "..session.name)
    if session.cwd then table.insert(lines,"実験  "..Sessions.reviewerLabel(session)) end
    table.insert(lines,"作業  "..(session.cwd or s.p.path))
  end
  local j=AI.job
  if j and j.model~=s.model then
    table.insert(lines,"処理中の設定")
    table.insert(lines,modelName(j.model))
  end
  D.frame(s.w[3],"3 AI 設定","[ ] 切替",api.nvim_get_current_win()==s.w[3])
  V.list(s.w[3],lines)
end
function V.timer(s)
  if s.timer then s.timer:close(); s.timer=nil end
  V.status(s)
  if AI.job then
    local t=vim.uv.new_timer()
    s.timer=t
    t:start(140,140,vim.schedule_wrap(function()
      if s.timer~=t then return end
      local live=AI.job and AI.job.live
      if live and AI.job.started and s.tick~=os.time() and (s.page or 0)==0 then
        s.tick=os.time()
        return V.status(s)
      end
      if live and live.dirty then
        live.dirty=false
        if live.queue[1] then s.page=0 end
        if (s.page or 0)==0 then return V.status(s) end
      end
      articleFrame(s)
    end))
  end
end
function V.layout(s)
  local width,height=vim.o.columns,vim.o.lines-2
  local left=math.max(19,math.min(50,math.floor(width*(width<100 and .36 or .31))))
  local unit=math.floor(height/3)
  local memo=s.w[5] and math.floor((width-left)*.38) or 0
  local names={"1 Projects","2 "..(s.depth and "親子順" or "作成順"),"3 AI 設定","4 記事",s.side}
  local hints={"n 新規  X 削除  U 復元","s 表示順  Enter 開く","","",s.draft and "Ctrl-s 送信  q 戻る" or "n 新規  d 削除  BS 戻る"}
  for i,w in ipairs(s.w) do
    local right,big=i>=4,i==s.zoom
    api.nvim_win_set_config(w,{relative="editor",style="minimal",border="rounded",
      row=(big or right) and 0 or (i-1)*unit,col=(big or not right) and 0 or i==5 and width-memo or left,
      width=math.max(1,(big and width or i==5 and memo or right and width-left-memo or left)-2),
      height=math.max(1,(big and height or right and height or i==3 and height-2*unit or unit)-2),
      zindex=big and 46 or 45})
    vim.wo[w].wrap=right
    vim.wo[w].cursorline=i<=2
    D.frame(w,names[i],hints[i],api.nvim_get_current_win()==w)
  end
  V.status(s)
end

local keyNames={
  ["<CR>"]="Enter",["<Esc>"]="Esc",["<BS>"]="BS",["<Tab>"]="Tab",["<S-Tab>"]="Shift+Tab",
  ["<C-s>"]="Ctrl+s",["<C-w>1"]="Ctrl+w 1",["<C-w>2"]="Ctrl+w 2",
}
local function keyName(key)
  return keyNames[key] or vim.fn.keytrans(api.nvim_replace_termcodes(key,true,true,true))
end

-- :Labo can also be invoked while help has focus.
local function trackHelp(s,b,close)
  s.closeHelp=close
  api.nvim_create_autocmd("BufWipeout",{group=s.group,buffer=b,once=true,callback=function()
    s.closeHelp=nil
  end})
end

local function helpList(s,title,entries,choose)
  local lines=vim.tbl_map(function(e) return e.display end,entries)
  local b=V.buffer(lines)
  vim.bo[b].modifiable=false
  local width=math.min(80,math.max(1,vim.o.columns-6))
  local height=math.min(#lines,math.max(1,vim.o.lines-6))
  local w=api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    width=width,height=height,row=math.floor((vim.o.lines-height-2)/2),
    col=math.floor((vim.o.columns-width-2)/2),zindex=90})
  vim.wo[w].cursorline=true
  D.frame(w,title,"Enter run  H / q / Esc close")
  local function close() api.nvim_win_close(w,true) end
  trackHelp(s,b,close)
  for _,key in ipairs({"H","q","<Esc>"}) do V.map(b,key,close) end
  V.map(b,"<CR>",function()
    local entry=entries[api.nvim_win_get_cursor(w)[1]]
    close()
    choose(entry)
  end)
end

function V.help(s,i,items)
  local origin,buf=api.nvim_get_current_win(),api.nvim_get_current_buf()
  local names={"1 Projects","2 Article tree","3 AI settings","4 Article","5 Memos"}
  if i==3 and s.page==1 then names[i]="3 Token usage"
  elseif i==3 and s.page==2 then names[i]="3 Sessions"
  elseif i==3 and AI.job and AI.job.live then names[i]=AI.job.question and "3 Question" or "3 Experiment"
  elseif i==5 and s.draft then names[i]="5 Draft"
  elseif i==5 and vim.bo.buftype=="" then names[i]="5 Edit memo" end
  local title="Labo Help · "..names[i]
  local entries={}
  for _,item in ipairs(items) do
    if not item.visible or item.visible() then
      local keys=vim.tbl_map(keyName,item.keys)
      local desc=type(item.desc)=="function" and item.desc() or item.desc
      local group=type(item.group)=="function" and item.group() or item.group
      local text=("%-8s  %-12s  %s"):format(group,table.concat(keys," / "),desc)
      table.insert(entries,{display=text,ordinal=text,keys=keys,value=item})
    end
  end
  local function choose(entry)
    if api.nvim_get_current_win()~=origin or api.nvim_get_current_buf()~=buf then return end
    V.guard(entry.value.run)()
  end
  local ok,pickers=pcall(require,"telescope.pickers")
  if not ok then return helpList(s,title,entries,choose) end
  local actions=require("telescope.actions")
  local opts=require("telescope.themes").get_dropdown({
    previewer=false,initial_mode="insert",cache_picker=false,results_title="Enter to run · Esc to cancel",
    layout_config={height=function(_,_,lines) return math.min(lines-2,#entries+4,28) end},
  })
  local sorter=require("telescope.config").values.generic_sorter(opts)
  local score=sorter.scoring_function
  function sorter:scoring_function(prompt,line,entry,...)
    -- Exact shortcuts win even with a case-insensitive sorter (sg vs sG).
    if vim.tbl_contains(entry.keys,prompt) then return 0 end
    return score(self,prompt,line,entry,...)
  end
  pickers.new(opts,{
    prompt_title=title,
    finder=require("telescope.finders").new_table({results=entries,entry_maker=function(e) return e end}),
    sorter=sorter,
    attach_mappings=function(b,map)
      local state=require("telescope.actions.state")
      local picker=state.get_current_picker(b)
      trackHelp(s,b,function() actions.close(b) end)
      local function accept()
        local entry=picker:get_selection()
        if not entry then return end
        actions.close(b)
        -- Let Telescope leave insert mode before opening another picker or prompt.
        vim.schedule(function() choose(entry) end)
      end
      -- Enter can arrive before Telescope has filtered the last keystroke.
      local shown,pending
      picker:register_completion_callback(function()
        shown=state.get_current_line()
        if pending==shown and picker:_get_prompt()==shown then accept() end
        pending=nil
      end)
      local function select()
        local query=picker:_get_prompt()
        if query==shown then accept() else pending=query end
      end
      for _,action in ipairs({actions.select_default,actions.select_horizontal,actions.select_vertical,actions.select_tab}) do
        action:replace(select)
      end
      map({"i","n"},"<Esc>",actions.close)
      map("n","H",actions.close)
      map("n","q",actions.close)
      return true
    end,
  }):find()
end

function V.popup(title,lines,accept,previewKey)
  local origin=api.nvim_get_current_win()
  local b=V.buffer(lines)
  local w=api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    row=2,col=3,width=vim.o.columns-8,height=math.min(vim.o.lines-7,lines and 30 or 6),zindex=90})
  vim.bo[b].modifiable=not lines
  local hint=accept and (lines and "Enter 採用  q 戻る" or "Enter 送信  q 戻る") or "q 閉じる"
  if previewKey then hint=keyName(previewKey).." プレビュー  "..hint end
  D.frame(w,title,hint)
  local function close()
    local restore=(previewKey or lines) and api.nvim_get_current_win()==w
    api.nvim_win_close(w,true)
    if restore and api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
  end
  V.map(b,"q",close)
  V.map(b,"<Esc>",close)
  if accept then
    local function submit(preview)
      local text=vim.trim(table.concat(api.nvim_buf_get_lines(b,0,-1,false),"\n"))
      if text=="" then return end
      if accept(text,preview,close)==false or preview then return end
      close()
    end
    V.map(b,"<CR>",function() submit(false) end)
    if previewKey then V.map(b,previewKey,function() submit(true) end) end
  end
  if not lines then vim.cmd.startinsert() end
  return b
end

function V.prompt(s,input,accept,closeInput)
  local origin=api.nvim_get_current_win()
  local b=V.popup("送信プロンプト",vim.split(input,"\n",{plain=true}))
  local w=api.nvim_get_current_win()
  s.promptWindow=w
  vim.bo[b].modifiable=true
  vim.wo[w].wrap=true
  local function text()
    return table.concat(api.nvim_buf_get_lines(b,0,-1,false),"\n")
  end
  local function frame()
    if api.nvim_win_is_valid(w) then
      D.frame(w,"送信プロンプト · "..vim.fn.strchars(text()).." 文字","Ctrl+s 今回だけ送信  q / Esc 破棄して戻る")
    end
  end
  frame()
  api.nvim_create_autocmd({"TextChanged","TextChangedI"},{buffer=b,callback=frame})
  local function close()
    api.nvim_win_close(w,true)
    if api.nvim_win_is_valid(origin) then api.nvim_set_current_win(origin) end
  end
  V.map(b,"q",close)
  V.map(b,"<Esc>",close)
  V.map(b,"<C-s>",function()
    local edited=text()
    assert(vim.trim(edited)~="","空のプロンプトは送信できません")
    if not accept(edited) then return end
    close()
    if closeInput then closeInput() end
  end)
end

function V.diff(old,new,title)
  local diff=vim.text and vim.text.diff or vim.diff
  local text=diff(table.concat(old,"\n").."\n",table.concat(new,"\n").."\n",{ctxlen=3})
  if text=="" then return D.notify("差分はありません") end
  local b=V.popup(title,vim.split(text,"\n",{plain=true}))
  vim.bo[b].filetype="diff"
  vim.wo.wrap=true
end

function V.models(s)
  local items={"Codex の既定"}
  local choices={false}
  local found=false
  for _,m in ipairs(s.models) do
    local isDefault=s.default_model and m.id==s.default_model.id and m.effort==s.default_model.effort
    table.insert(items,m.label.." · "..modelName(m)..(isDefault and " (Labo の既定)" or ""))
    table.insert(choices,m)
    found=found or isDefault
  end
  if s.default_model and not found then
    table.insert(items,"Labo の既定 · "..modelName(s.default_model))
    table.insert(choices,s.default_model)
  end
  table.insert(items,"モデル ID を直接入力")
  local function choose(item)
    if not item then return end
    local i=vim.fn.index(items,item)+1
    if i==#items then
      vim.ui.input({prompt="モデル ID: "},function(id)
        if id and vim.trim(id)~="" then s.model={id=vim.trim(id)}; V.status(s) end
      end)
    else s.model=choices[i] or nil; V.status(s) end
  end
  local ok,pickers=pcall(require,"telescope.pickers")
  if not ok then return vim.ui.select(items,{prompt="AI モデル"},choose) end
  local actions=require("telescope.actions")
  pickers.new({},{
    prompt_title="AI · "..modelName(s.model),
    finder=require("telescope.finders").new_table({results=items}),
    sorter=require("telescope.config").values.generic_sorter({}),
    attach_mappings=function(b)
      actions.select_default:replace(function()
        local e=require("telescope.actions.state").get_selected_entry()
        actions.close(b)
        if e then choose(e.value) end
      end)
      return true
    end,
  }):find()
end
return V
