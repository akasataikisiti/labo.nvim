local api,fn=vim.api,vim.fn
local S=require("labo.store")
local D=require("labo.style")
local P=require("labo.projects")
local Tree=require("labo.tree")
local M={}
local state
local refresh,focus,select_row,edit,workspace,action,open_turn,questions
local Streams=require("labo.streams")
local Memo=require("labo.memos")
local tabs={"Info","Question","Development"}
M.defaults={zoom="+",continue="tr",branch="tb",memo="te"}
M.keys=M.defaults
local filters={archive="アーカイブ",star="お気に入り",all="すべて"}
local Panels=require("labo.panels")
local function input(label,default,cb,empty)
  vim.ui.input({prompt=label..": ",default=default},function(v)
    if v and (empty or vim.trim(v)~="") then cb(vim.trim(v)) end
  end)
end
function M.name(cb) input("プロジェクト名","",cb) end
local function pick(items,title,format,cb)
  if #items==0 then return D.notify("まだ項目がありません") end
  vim.ui.select(items,{prompt=title,format_item=format},function(x,i) if x then cb(x,i) end end)
end
local function search_pick(items,title,format,cb)
  local ok,pickers=pcall(require,"telescope.pickers")
  if not ok or #items==0 then return pick(items,title,format,cb) end
  local finders=require("telescope.finders")
  local actions_ui=require("telescope.actions")
  local action_state=require("telescope.actions.state")
  pickers.new({},{
    prompt_title=title,
    finder=finders.new_table({results=items,entry_maker=function(x)
      local label=format(x)
      return {value=x,display=label,ordinal=label}
    end}),
    sorter=require("telescope.config").values.generic_sorter({}),
    attach_mappings=function(buf)
      actions_ui.select_default:replace(function()
        local entry=action_state.get_selected_entry()
        actions_ui.close(buf)
        if entry then vim.schedule(function() cb(entry.value) end) end
      end)
      return true
    end,
  }):find()
end
local function cursor(s,i) return api.nvim_win_get_cursor(s.w[i])[1] end
local function set(s,i,lines,pos)
  local b=s.b[i]
  vim.bo[b].modifiable=true
  api.nvim_buf_clear_namespace(b,D.ns,0,-1)
  api.nvim_buf_set_lines(b,0,-1,false,lines)
  vim.bo[b].modifiable=false
  api.nvim_win_set_cursor(s.w[i],{math.max(1,math.min(pos or 1,#lines)),0})
end
local function decorate(s)
  local titles={"Projects · "..#s.paths..(s.filter and "  "..(filters[s.filter] or s.filter) or ""),
    tabs[s.tab],Streams.names[s.stream].." · "..#s.turns,s.view or "Preview"}
  local hints={"n 新規  d 作業場所  D 参考","[ ] モード  Enter 開く","[ ] 切替  Enter 本文",""}
  for i=1,4 do
    local w=s.w[i]
    local active=api.nvim_get_current_win()==w
    local width=api.nvim_win_get_width(w)
    local title=titles[i]
    if i==4 and s.path then title=title.." › "..S.title(s.path) end
    if i==4 then hints[i]=Panels.footer(s,width) end
    D.frame(w,(active and "▸ " or "")..i.." "..title,hints[i],active)
    vim.wo[w].cursorline=i<4 and (i==1 or i==s.active)
  end
end
local function preview(s,name,lines,bottom)
  s.result=nil
  s.view=name
  set(s,4,lines,bottom and #lines or 1)
  D.paint(s.b[4],lines)
  decorate(s)
end
local function overview(s)
  s.turn=nil
  s.note=nil
  s.links={}
  if s.path then
    local lines,links=P.overview(s.path,s.data)
    s.links=links
    preview(s,"Overview",lines)
  else preview(s,"Overview",{"# プロジェクトを始める","","n  新規    i  URL    gn  質問から作成"}) end
end
local function show_turn(s,t)
  s.turn=t
  s.note=nil
  if not t then return preview(s,"会話",{"# 最初の質問","a で質問するか、P で回答を取り込めます。"}) end
  local q,a=S.dialogue(t)
  local meta=require("labo.route").meta(t)
  local mode=require("labo.route").labels[meta.mode] or "会話"
  preview(s,mode..(meta.edge=="aside" and " · 寄り道" or ""),vim.split("## 質問\n"..q.."\n\n## 回答\n"..a,"\n",{plain=true}))
end
local function conversations(s,target)
  local rows,ids=Streams.graph(s.tree,s.fold)
  s.ids=ids
  set(s,3,#rows>0 and rows or {" "..s.keys.continue.." 最初の質問"},fn.index(ids,target or -1)+1)
end

local function resources(s,pos)
  local rows,items={},{}
  if s.tab==1 then
    for _,stream in ipairs({"question","development"}) do
      local label=Streams.names[stream]..": "..#s.groups[stream]
      table.insert(rows,label)
      table.insert(items,{label=label,stream=stream})
    end
  else
    for _,id in ipairs(Streams.main(s.tree)) do
      local label="● "..s.tree.titles[id]
      table.insert(rows,label)
      table.insert(items,{label=label,turn=s.turns[id],id=id})
    end
  end
  s.items=items
  set(s,2,#rows>0 and rows or {" まだ質問がありません"},pos)
end

local function mode(s,tab,target)
  s.tab=tab
  local stream=tab==1 and s.stream or (tab==2 and "question" or "development")
  if stream~=s.stream or not s.tree then
    s.stream=stream
    s.turns=s.groups[stream]
    s.tree=Tree.build(s.turns)
    s.fold={}
    conversations(s,#s.turns)
  end
  if target then
    s.fold={}
    conversations(s,fn.index(s.turns,target)+1)
  end
  resources(s)
end

local function load_project(s,p)
  if s.path~=p then
    Memo.close(s)
    s.tab,s.stream=1,"question"
  end
  s.path=p
  s.groups=p and Streams.index(p) or {question={},development={}}
  s.tree=nil
  mode(s,s.tab)
  s.data=p and P.resources(p) or {}
  if p then fn.writefile({p},S.root.."/.last") end
  overview(s)
end
select_row=function(s,i)
  if s.busy or s~=state then return end
  s.active=i
  if i==1 then
    local p=s.paths[cursor(s,1)]
    if s.path~=p or not s.view then load_project(s,p); s.layout(s) else overview(s) end
  elseif i==3 then show_turn(s,s.turns[s.ids[cursor(s,3)]])
  elseif i==2 then
    local x=s.items[cursor(s,2)]
    if s.tab==1 then
      s.turn,s.note=nil,nil
      local stream=x and x.stream or "question"
      preview(s,"Info",{"# "..Streams.names[stream],"",
        stream=="question" and "調査・学習の質問と回答" or "自分で作った成果物の分析・改善相談（読み取り専用）",
        "", "Enter  このストリームを開く", "現在のツリー  "..Streams.names[s.stream]})
    else
      if x then
        local ancestor=s.tree.parent[x.id]
        while ancestor do s.fold[ancestor]=nil; ancestor=s.tree.parent[ancestor] end
        conversations(s,x.id)
      end
      show_turn(s,x and x.turn)
    end
  end
end
local function layout(s)
  local width,height=vim.o.columns,vim.o.lines-2
  local left=math.max(19,math.min(50,math.floor(width*(width<100 and .36 or .31))))
  local unit=math.floor(height/3)
  local memo=s.w[5] and math.floor((width-left)*.38) or 0
  for i,w in ipairs(s.w) do
    local right=i>=4
    local big=i==s.zoom
    local cfg={relative="editor",style="minimal",border="rounded",
      row=(big or right) and 0 or (i-1)*unit,col=(big or not right) and 0 or i==5 and width-memo or left,
      width=(big and width or i==5 and memo or right and width-left-memo or left)-2,
      height=(big and height or right and height or i==3 and height-2*unit or unit)-2,
      zindex=big and 60 or 45}
    api.nvim_win_set_config(w,cfg)
    vim.wo[w].wrap=right
    vim.wo[w].cursorline=not right
    if i~=5 then D.window(w,false) end
  end
  if s.view then decorate(s) end
end
function M.close()
  local s=state
  state=nil
  if not s then return end
  Memo.close(s)
  for _,w in ipairs(s.w) do
    if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
  end
  if api.nvim_win_is_valid(s.origin) then api.nvim_set_current_win(s.origin) end
end

function M.capture()
  M.name(function(name)
    local clip=fn.getreg("+"):match("^https?://%S+") or ""
    input("URL: ",clip,function(url)
      if not url:match("^https?://%S+$") then return D.notify("http(s) の URL を入力してください") end
      vim.ui.input({prompt="何を知りたい？ "},function(title)
        if not title then return end
        local path=S.capture(url,title,name)
        M.open(path)
        local video=require("labo.video")
        if video.url(path) then video.open(path) end
      end)
    end)
  end)
end

local function show_file(s,path,line,col)
  s.note=path
  s.turn=nil
  if s.path and vim.tbl_contains(S.thread(s.path),path) then
    mode(s,S.stream(path)=="development" and 3 or 2,path)
    s.active=3
    s.turn=path
    s.note=nil
  end
  preview(s,vim.fs.relpath(S.root,path),S.read(path))
  s.result=path
  focus(s,4)
  require("labo.search").move(s.w[4],line,col)
end

edit=function(s,path)
  local b=fn.bufadd(path)
  fn.bufload(b)
  vim.bo[b].buflisted=true
  local origin=api.nvim_get_current_win()
  local source=s.active
  local pos=cursor(s,2)
  local old_tab,old_turn=s.tab,s.turn
  local old_project=s.path
  local loc=s.result==path and api.nvim_win_get_cursor(s.w[4])
  local h=math.floor(vim.o.lines*.43)
  local w=api.nvim_open_win(b,true,{relative="editor",row=vim.o.lines-h-4,col=1,
    width=vim.o.columns-4,height=h,border="rounded",zindex=70,
    title=" 編集 "})
  require("labo.search").bind(b,w)
  D.frame(w,D.icon("")..S.title(path),":w 保存  :q 戻る")
  if loc then require("labo.search").move(w,loc[1],loc[2]+1)
  else api.nvim_win_set_cursor(w,{api.nvim_buf_line_count(b),0}) end
  api.nvim_create_autocmd("WinClosed",{pattern=tostring(w),once=true,callback=function()
    vim.schedule(function()
      if state~=s or s.path~=old_project then return end
      if loc then return show_file(s,path,loc[1],loc[2]+1) end
      refresh(s,old_project)
      if source==2 then
        s.tab=old_tab
        resources(s,pos)
        for row,item in ipairs(s.items) do
          if old_turn and item.turn==old_turn then
            api.nvim_win_set_cursor(s.w[2],{row,0}); break
          end
        end
        focus(s,2)
      elseif source==3 then
        conversations(s,fn.index(s.turns,old_turn)+1)
        focus(s,3)
      end
      if origin==s.w[4] then focus(s,4) end
    end)
  end})
end

focus=function(s,i)
  if s.zoom and s.zoom~=i then s.zoom=nil; layout(s) end
  s.busy=true
  api.nvim_set_current_win(s.w[i])
  s.busy=false
  if i<4 then select_row(s,i) else decorate(s) end
end
refresh=function(s,target)
  if s~=state then return end
  s.busy=true
  s.paths=P.list(s.filter)
  if target and not vim.tbl_contains(s.paths,target) and fn.filereadable(target)==1 and
      vim.fs.dirname(target)==S.root.."/projects" then
    s.filter=P.info(target).archived and "all" or nil
    s.paths=P.list(s.filter)
  end
  local labels=vim.tbl_map(function(p) return P.label(p) end,s.paths)
  local pos=target and fn.index(s.paths,target)+1 or 1
  set(s,1,#labels>0 and labels or {" n 新規  F 絞込"},pos)
  for row,label in ipairs(labels) do
    local stop=label:find(" ",label:find(" ",1,true)+1,true)
    if stop then D.mark(s.b[1],row,"Key",0,stop-1) end
  end
  s.busy=false
  load_project(s,s.paths[cursor(s,1)])
  layout(s)
  focus(s,1)
end
local function reveal(s,turn)
  if s~=state then return end
  refresh(s,s.path)
  mode(s,S.stream(turn)=="development" and 3 or 2,turn)
  focus(s,3)
end

function M.knowledge()
  search_pick(S.list("knowledge"),"すべての知識ノート",S.title,function(p)
    if state then edit(state,p) else vim.cmd.tabedit(fn.fnameescape(p)) end
  end)
end

questions=function(s)
  if not s.path then return end
  require("labo.questions").open(s.path,s.turn,s.data.files)
end
open_turn=function(s,turn)
  if not s.path then return end
  M.close()
  require("labo.research").open(s.path,turn,s.stream)
end
local function directory(s,create)
  local p=s.path
  local proposed=S.experiments.."/"..fn.fnamemodify(p,":t:r")
  vim.ui.input({prompt=create and "新規ディレクトリ: " or "既存ディレクトリ: ",
    default=create and proposed or s.cwd,completion="dir"},function(dir)
    if not dir or vim.trim(dir)=="" then return end
    if create and fn.isdirectory(vim.fs.normalize(dir))==1 then return D.notify("既存の場所は「指定」を選んでください") end
    if not P.setdir(p,dir,create) then return D.notify("作業場所を設定できません") end
    refresh(s,p)
  end)
end
workspace=function(s)
  if not s.path then return end
  pick({"n  新規作成","s  既存の場所を指定","o  開く","r  前回のファイル","u  関連付けを解除"},
    "作業場所 · "..(S.dir(s.path) or "未設定"),nil,function(_,i)
      if i<=2 then directory(s,i==1)
      elseif i==5 then P.setdir(s.path,nil); refresh(s,s.path)
      else action(s,i==3 and "o" or "gR") end
    end)
end
local function reference(s)
  local p=s.path
  if not p then return end
  vim.ui.input({prompt="参考コードのディレクトリ（空欄で解除）: ",default=S.meta(p).reference or "",completion="dir"},function(v)
    if not v then return end
    local dir=vim.trim(v)~="" and vim.fs.normalize(fn.fnamemodify(vim.fs.normalize(v),":p")) or false
    if dir and fn.isdirectory(dir)==0 then return D.notify("ディレクトリがありません") end
    S.update(p,{reference=dir})
    refresh(s,p)
  end)
end
local function work(s,key)
  local dir=S.dir(s.path)
  if not dir or fn.isdirectory(dir)==0 then return D.notify("d で作業場所を設定してください") end
  if key=="gR" then
    local lines=S.read(s.path)
    for i=#lines,1,-1 do
      local file=lines[i]:match("^ファイル (.+)$")
      local base=(lines[i-1] or ""):match("^作業場所 (.+)$")
      if file and (not base or base==dir) then
        local path=vim.fs.normalize(dir.."/"..file)
        if vim.fs.relpath(dir,path) and fn.filereadable(path)==1 then
          M.close(); vim.cmd.tabedit(fn.fnameescape(path)); vim.cmd.tcd(fn.fnameescape(dir))
          return
        end
      end
    end
    return D.notify("再開できるファイルがありません")
  end
  M.close(); vim.cmd.tabnew(); vim.cmd.tcd(fn.fnameescape(dir))
  vim.cmd.edit(fn.fnameescape(dir))
end

function M.ask_new(question)
  M.name(function(name)
    local function start(q)
      if not q or vim.trim(q)=="" then return end
      local url=q:match("https?://%S+")
      local path=url and S.capture(url,q,name) or S.new("projects",name,{"## 記録"})
      M.open(path)
      local s=state
      local video=require("labo.video")
      local function ask()
        if not s or state~=s or s.path~=path then return end
        require("labo.ai").ask(path,q,function(t)
          if s==state and s.path==path then reveal(s,t) end
        end)
      end
      if video.url(path) then
        D.notify("動画の説明・字幕を取得中。中断は :LaboStop")
        video.fetch(url,function(result,err)
          if not result then D.notify(err or "動画資料なし。V → u で再取得できます"); return end
          ask()
        end)
      else ask() end
    end
    if question and question~="" then start(question) else input("新規の質問（URL は空白で区切る）","",start) end
  end)
end

action=function(s,key)
  local p,turn=s.path,s.turn
  if not p and (key=="a" or key=="continue") then return M.ask_new() end
  if not p then return D.notify("1 でプロジェクトを選択してください") end
  local function done(t) if s==state and s.path==p then reveal(s,t) end end
  if key=="d" then workspace(s)
  elseif key=="D" then reference(s)
  elseif key=="o" or key=="gR" then work(s,key)
  elseif key=="R" then
    if s.note then M.close(); require("labo.research").open(s.note) else open_turn(s,turn) end
  elseif key=="Q" then questions(s)
  elseif key=="e" then edit(s,s.result or s.note or p)
  elseif key=="V" then require("labo.video").open(p,function() s.dirty=true end)
  elseif key=="c" or key=="u" then
    input(({c="次の一手",u="参考 URL"})[key],"",function(v)
      if key=="c" then S.checkpoint(p,v,s.source)
      elseif key=="u" then
        if not v:match("^https?://%S+$") then return D.notify("http(s) の URL が必要です") end
        S.append(p,{"",v})
      end
      refresh(s,p)
    end)
  elseif key=="K" then
    input("調べたい概念","",function(v)
      local note=S.new("knowledge",v,{"状態 未理解","",S.link(p),"","## 自分の理解","","## 疑問",""})
      S.append(p,{"",S.link(note)})
      refresh(s,p)
      preview(s,"Knowledge",S.read(note))
      s.note=note
      focus(s,4)
    end)
  elseif key=="a" or key=="b" or key=="N" or key=="continue" then
    if key=="b" and not turn then return D.notify("先に会話を選択してください") end
    input(key=="N" and "新しい話題" or key=="b" and "分岐先の質問" or "質問（自動判定）",key=="a" and #s.turns==0 and S.title(p) or "",function(v)
      local stream=s.active==2 and s.tab==1 and s.items[cursor(s,2)].stream or s.stream
      local opts={branch=key=="b",root=key=="N",continue=key=="continue",stream=stream}
      if key=="a" and s.note and s.note~=p then
        opts.excerpt="参考ノート「"..S.title(s.note).."」\n"..fn.strcharpart(table.concat(S.read(s.note),"\n"),0,3000)
      end
      require("labo.ai").ask(p,v,done,turn,opts)
    end)
  elseif key=="P" then
    local answer=fn.getreg("+")
    if answer=="" then return D.notify("クリップボードが空です") end
    input("取り込む回答の質問","",function(v) done(S.record(p,v,answer,"ChatGPT",turn,nil,nil,s.stream)) end)
  elseif key=="S" and turn then
    require("labo.study").open(p,s.turns,s.tree,fn.index(s.turns,turn)+1)
  end
end

local function filter(s)
  local options={"通常","★ お気に入り","◇ アーカイブ","すべて"}
  for _,p in ipairs(S.list("projects")) do
    for _,tag in ipairs(P.info(p).tags) do
      if not vim.tbl_contains(options,"#"..tag) then table.insert(options,"#"..tag) end
    end
  end
  pick(options,"絞り込み",nil,function(value,i)
    s.filter=({[2]="star",[3]="archive",[4]="all"})[i] or (i>4 and value or nil)
    refresh(s)
  end)
end
local function organize(s,key)
  local p=s.path
  if not p then return end
  local m=P.info(p)
  if key=="T" then
    pick(P.kinds,"種類を変更",nil,function(kind) S.update(p,{kind=kind}); refresh(s,p) end)
  elseif key=="#" then
    input("タグ（空白またはカンマ区切り）",table.concat(m.tags," "),function(v)
      local tags={}
      for tag in v:gmatch("[^#,%s]+") do if not vim.tbl_contains(tags,tag) then table.insert(tags,tag) end end
      S.update(p,{tags=tags}); refresh(s,p)
    end,true)
  elseif key=="*" then
    S.update(p,{star=not m.star})
    if s.filter=="star" and m.star then refresh(s) else refresh(s,p) end
  else
    S.update(p,{archived=not m.archived}); refresh(s)
    D.notify(m.archived and "通常の一覧に戻しました" or "アーカイブしました。F で表示できます")
  end
end

local function fold(s,key)
  local id=s.ids[cursor(s,3)]
  if not id then return end
  local kids=s.tree.children[id]
  if key=="h" and (#kids==0 or s.fold[id]) then id=s.tree.parent[id] or id
  elseif key=="l" and not s.fold[id] then id=kids[1] or id
  elseif #kids>0 then s.fold[id]=not s.fold[id] end
  conversations(s,id); select_row(s,3)
end

local function search(method,project)
  local s=state
  local p=s.path
  require("labo.search").open(method,project,function(file,line,col)
    if s==state and s.path==p then show_file(s,file,line,col) end
  end)
end
local function zoom(s,i)
  if s.zoom==i then s.zoom=nil else s.zoom=i end
  layout(s)
end
local function memo(s,file)
  local function redraw()
    layout(s)
    if s.view=="Overview" then
      local pos=cursor(s,4)
      overview(s)
      api.nvim_win_set_cursor(s.w[4],{math.min(pos,api.nvim_buf_line_count(s.b[4])),0})
    end
  end
  if s.w[5] then
    Memo.close(s)
    redraw()
    if not file then return focus(s,4) end
  end
  Memo.open(s,redraw,focus,function() zoom(s,5) end,search,file)
end
local function bind(s,i)
  local function map(key,cb,desc)
    vim.keymap.set("n",key,cb,{buffer=s.b[i],silent=true,nowait=key~="<Space>",desc="Labo · "..(desc or key)})
  end
  for j=1,4 do map(tostring(j),function() focus(s,j) end) end
  map("<Tab>",function() focus(s,i%4+1) end)
  map("<S-Tab>",function() focus(s,(i+2)%4+1) end)
  map("q",M.close)
  map("<Esc>",function() if i==4 then focus(s,s.active) else M.close() end end)
  map("?",function() Panels.help(s,i) end,"このパネルの操作")
  map(s.keys.zoom,function() zoom(s,i) end,"全画面を切り替え")
  map("5",function() if s.w[5] then focus(s,5) end end)
  map("<leader>ff",function() search("find_files") end,"Labo ファイル検索")
  map("<leader>fr",function() search("live_grep") end,"Labo 全文検索")
  map("gn",M.ask_new,"質問から新規作成")
  if i==1 then
    local trash=require("labo.trash")
    local function move(operation,item)
      if state~=s then return end
      local ok,target=pcall(operation,item)
      if not ok then return D.notify(tostring(target),vim.log.levels.ERROR) end
      refresh(s,target)
      D.notify(target and "復元しました" or "ゴミ箱に移動しました。U で復元")
    end
    map("X",function()
      local p=s.paths[cursor(s,1)]
      if not p then return end
      vim.ui.select({"キャンセル","ゴミ箱へ移動"},{
        prompt="「"..S.title(p).."」と専用の記事・会話・メモを移動しますか？ 作業場所は残ります。",
      },function(_,idx) if idx==2 then move(trash.remove,p) end end)
    end,"プロジェクトをゴミ箱へ")
    map("U",function()
      local ok,items=pcall(trash.list)
      if not ok then return D.notify(tostring(items),vim.log.levels.ERROR) end
      if #items==0 then return D.notify("ゴミ箱は空です") end
      vim.ui.select(items,{prompt="復元するプロジェクト",format_item=function(item)
        return item.title.." · "..vim.fs.basename(item.dir):sub(1,15)
      end},function(item) if item then move(trash.restore,item) end end)
    end,"プロジェクトを復元")
    map("i",M.capture)
    map("n",function()
      M.name(function(v)
        refresh(s,S.new("projects",v,{"## 記録"}))
      end)
    end)
    map("p",function()
      M.name(function(name)
        input("既存の作業場所",s.cwd,function(dir)
          dir=vim.fs.normalize(fn.fnamemodify(vim.fs.normalize(dir),":p"))
          if fn.isdirectory(dir)==0 then return D.notify("ディレクトリがありません") end
          refresh(s,S.project(dir,name))
        end)
      end)
    end)
    for _,key in ipairs({"T","#","*","A"}) do map(key,function() organize(s,key) end) end
    map("F",function() filter(s) end)
  end
  local keys={"a","R","Q","P","K","e"}
  if i~=4 then vim.list_extend(keys,{"V","N"}) end
  if i~=3 then vim.list_extend(keys,{"c","d","D","o","gR","u"}) end
  for _,key in ipairs(keys) do
    map(key,function() action(s,key) end)
  end
  if i==1 then
    local function search_documents(method)
      if not s.path then return D.notify("プロジェクトを選択してください") end
      search(method,s.path)
    end
    map("f",function() search_documents("find_files") end,"プロジェクト内のファイル検索")
    map("r",function() search_documents("live_grep") end,"プロジェクト内の全文検索")
  else
    map("r",function() focus(s,1) end)
  end
  local function back()
    if i==4 then focus(s,s.active)
    else focus(s,1) end
  end
  map("<BS>",back,"一つ戻る")
  local function enter()
    if i==4 and s.result then return edit(s,s.result) end
    if i==4 and s.view=="Overview" then
      local f=s.links[cursor(s,4)]
      if not f then return action(s,"e") end
      if vim.fs.dirname(f)==Memo.dir(s.path) then return memo(s,f) end
      if vim.tbl_contains(S.thread(s.path),f) then
        reveal(s,f)
        return focus(s,4)
      end
      return edit(s,f)
    end
    if (i==2 or (i==4 and s.active==2)) and s.tab==1 then
      mode(s,cursor(s,2)==1 and 2 or 3)
      return focus(s,2)
    end
    if i==4 then
      if s.turn then return open_turn(s,s.turn) end
      if s.note then return edit(s,s.note) end
      return action(s,"continue")
    end
    select_row(s,i)
    focus(s,4)
  end
  map("<CR>",enter,"選択項目を開く")
  if i==2 then
    map("h",back,"プロジェクトに戻る")
    map("l",enter,"開く・実行")
  elseif i==1 then
    map("l",function() focus(s,4) end,"概要を読む")
  end
  if i<4 then
    map("<Space>",function() focus(s,4) end,"プレビューへ")
    for _,k in ipairs({"<C-d>","<C-u>"}) do
      map(k,function()
        api.nvim_win_call(s.w[4],function()
          vim.cmd("normal! "..api.nvim_replace_termcodes(k,true,false,true))
        end)
      end,"プレビューを半ページ移動")
    end
  end
  local function history()
    search_pick(s.turns,"会話履歴",function(t) return S.dialogue(t):match("^[^\n]*") end,function(t) reveal(s,t) end)
  end
  if i==3 then
    for _,k in ipairs({"h","l","za"}) do map(k,function() fold(s,k) end) end
    map("/",history,"会話を検索")
  elseif i==1 then map("h",history,"会話履歴") end
  if i==3 or i==4 then
    map("Y",function() Panels.copy(s) end,"回答・本文をコピー")
    for _,key in ipairs({"b","S"}) do
      map(key,function()
        if not s.turn then return D.notify("会話を選択してください") end
        action(s,key)
      end,key=="b" and "ここから分岐" or "学習ノート")
    end
    for _,key in ipairs({"H","L"}) do
      map(key,function()
        if not s.turn then return D.notify("会話を選択してください") end
        local id=fn.index(s.turns,s.turn)+1
        local target=s.tree.parent[id]
        if key=="L" then target=s.tree.children[id][1] end
        if not target then return D.notify(key=="H" and "親がありません" or "子がありません") end
        local ancestor=s.tree.parent[target]
        while ancestor do
          s.fold[ancestor]=nil
          ancestor=s.tree.parent[ancestor]
        end
        conversations(s,target)
        select_row(s,3)
      end,key=="H" and "親の会話" or "最初の子の会話")
    end
  end
  if i==4 then
    map(s.keys.memo,function() memo(s) end,"メモを切り替え")
    map(s.keys.continue,function() action(s,"continue") end,"本流に続ける")
    map(s.keys.branch,function() action(s,"b") end,"ここから分岐")
    map("gV",function() action(s,"V") end,"動画資料")
    map("gN",function() action(s,"N") end,"独立した質問")
    map("gx",function()
      local url=api.nvim_get_current_line():match([[https?://[^%s<>"']+]])
      if not url then return D.notify("この行に URL がありません") end
      url=url:gsub("[%]%.,;]+$","")
      if url:sub(-1)==")" and not url:find("(",1,true) then url=url:sub(1,-2) end
      vim.ui.open(url)
    end,"行の URL を開く")
    for _,key in ipairs({"[","]"}) do
      map(key,function()
        local panel=s.active
        local row=cursor(s,panel)+(key=="]" and 1 or -1)
        local count=({#s.paths,#s.items,#s.ids})[panel]
        if row<1 or row>count then return end
        api.nvim_win_set_cursor(s.w[panel],{row,0})
        select_row(s,panel)
      end,key=="]" and "次の項目" or "前の項目")
    end
    local visual={a="a",b="b",m="m",Q="Q",[s.keys.continue]="continue",[s.keys.branch]="b"}
    for lhs,key in pairs(visual) do
      vim.keymap.set("x",lhs,function()
        local p=s.path
        Panels.selection(s,key,function(t)
          if state==s and s.path==p then reveal(s,t) end
        end)
      end,{buffer=s.b[4],silent=true,nowait=true,desc="Labo · "..({a="抜粋に質問",continue="抜粋に続ける",b="抜粋から分岐",m="引用",Q="疑問を記録"})[key]})
    end
  end
  if i==3 or i==2 then
    for _,key in ipairs({"[","]"}) do map(key,function()
      local tab=(s.tab-1+(key=="]" and 1 or -1))%3+1
      if i==3 then tab=s.stream=="question" and 3 or 2 end
      mode(s,tab)
      select_row(s,i)
    end) end
  end
  local function project_search()
    search_pick(P.list("all"),"全プロジェクト",function(p) return P.label(p) end,function(p) refresh(s,p) end)
  end
  map("gp",project_search,"全プロジェクトを検索")
  if i==1 then map("/",project_search,"プロジェクトを検索") end
  if i==2 then
    map("/",function()
      local items=s.items
      search_pick(items,tabs[s.tab],function(x) return x.label end,function(x)
        if state~=s then return end
        for row,item in ipairs(s.items) do
          if item==x or (item.label==x.label and item.note==x.note and item.turn==x.turn) then
            api.nvim_win_set_cursor(s.w[2],{row,0}); focus(s,2); break
          end
        end
      end)
    end,"このリストを検索")
  end
  map("gk",M.knowledge)
  map("gq",function() require("labo.questions").open() end)
  map("ga",function()
    local all={}
    for _,p in ipairs(S.list("projects")) do
      for _,event in ipairs(P.resources(p,true).activity) do event.project=p; table.insert(all,event) end
    end
    table.sort(all,function(a,b) return a.date>b.date end)
    search_pick(all,"全活動",function(x) return x.date.."  "..S.title(x.project).." › "..x.title end,function(x)
      refresh(s,x.project)
      if x.path and vim.tbl_contains(S.thread(x.project),x.path) then reveal(s,x.path)
      else preview(s,"活動",x.body or S.read(x.path)); focus(s,4) end
    end)
  end)
  map("gf",function() search("find_files") end)
  if i==2 or i==3 then map("f",function() search("find_files") end) end
  map("g/",function() search("live_grep") end)

end
function M.open(target,selected)
  if vim.o.lines<16 or vim.o.columns<52 then return D.notify("52列 × 16行以上に広げてください") end
  if state then M.close() end
  local s={origin=api.nvim_get_current_win(),cwd=fn.getcwd(),source=api.nvim_buf_get_name(0),
    w={},b={},paths={},turns={},tab=1,stream="question",layout=layout,keys=M.keys,busy=true}
  state=s
  for i=1,4 do
    local b=api.nvim_create_buf(false,true)
    s.b[i]=b
    vim.bo[b].bufhidden="wipe"
    s.w[i]=api.nvim_open_win(b,false,{relative="editor",row=0,col=0,width=5,height=2,style="minimal"})
    bind(s,i)
    if i==4 then
      D.markdown(b)
      api.nvim_create_autocmd("WinEnter",{buffer=b,callback=function()
        if state==s and s.view then decorate(s) end
      end})
    end
    if i<4 then
      api.nvim_create_autocmd({"CursorMoved","BufEnter"},{buffer=b,callback=function()
        if state==s and not s.busy and api.nvim_get_current_win()==s.w[i] then select_row(s,i) end
      end})
    end
    api.nvim_create_autocmd("WinClosed",{pattern=tostring(s.w[i]),once=true,callback=function()
      if state==s then vim.schedule(function() if state==s then M.close() end end) end
    end})
  end
  api.nvim_create_autocmd("VimResized",{group=api.nvim_create_augroup("LaboLayout",{clear=true}),callback=function()
    if state==s then
      if vim.o.lines<16 or vim.o.columns<52 then M.close() else layout(s) end
    end
  end})
  api.nvim_create_autocmd("WinEnter",{group="LaboLayout",callback=function()
    if state~=s or s.busy or not s.path or not vim.tbl_contains(s.w,api.nvim_get_current_win()) then return end
    local path=s.path
    vim.schedule(function()
      if s~=state or s.path~=path or not vim.tbl_contains(s.w,api.nvim_get_current_win()) then return end
      if s.dirty or #S.thread(path)~=#s.groups.question+#s.groups.development then
        s.dirty=false; refresh(s,path)
      else
        s.data=P.resources(path)
        resources(s,cursor(s,2))
        if api.nvim_get_current_win()==s.w[2] and s.active==2 then select_row(s,2)
        elseif api.nvim_get_current_win()==s.w[1] and s.active==1 and s.view=="Overview" then overview(s) end
      end
    end)
  end})
  layout(s)
  local last=S.read(S.root.."/.last")[1]
  if last and (fn.filereadable(last)~=1 or vim.fs.dirname(last)~=S.root.."/projects" or S.meta(last).archived) then last=nil end
  refresh(s,target or last)
  if selected and s.path and vim.tbl_contains(S.thread(s.path),selected) then reveal(s,selected) end
  if target and vim.fs.dirname(target)==S.root.."/knowledge" then
    local function linked(p)
      local _,notes=P.related(p)
      return vim.tbl_contains(notes,target)
    end
    if not s.path or not linked(s.path) then
      for _,p in ipairs(P.list("all")) do
        if linked(p) then refresh(s,p); break end
      end
    end
    if s.path and linked(s.path) then
      s.note=target
      preview(s,"Knowledge",S.read(target))
      focus(s,4)
    else
      load_project(s,target)
    end
  end
end
return M
