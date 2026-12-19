local api,fn=vim.api,vim.fn
local S=require("labo.store")
local D=require("labo.style")
local P=require("labo.projects")
local Tree=require("labo.tree")
local M={}
local state
local refresh,focus,select_row,edit,workspace,action,open_turn,questions
local tabs={"Resources","Activity","Actions"}
local filters={archive="アーカイブ",star="お気に入り",all="すべて"}
local actions={
  {"a","AI に質問","依頼文を確認してから Ctrl-S で送信"},
  {"V","動画概要","公開情報・字幕・静止画・AI 要約"},
  {"R","Research","会話とプロジェクトノートを並べる"},
  {"m","メモを追加","時刻付きでノート末尾に記録"},
  {"K","知識を切り出す","相互リンク付きの知識ノートを作成"},
  {"Q","疑問を整理","このプロジェクトと関連ノートの疑問"},
  {"d","作業場所","作成・指定・解除。実ファイルは削除しない"},
  {"t","Codex 端末","作業場所で CLI を開く。会話は自動保存されない"},
  {"c","次の一手","次の作業と Git の状態を記録"},
  {"e","ノートを編集","プロジェクトの Markdown を開く"},
  {"u","参考 URL を追加","プロジェクトに資料の URL を追記"},
}
local help={
  "# Labo  /  操作ガイド","",
  "## 1  Projects   プロジェクトを選ぶ",
  "n テーマ  i URL  p 既存ディレクトリから作成",
  "T 種類  # タグ  * お気に入り  A アーカイブ / 復帰",
  "F 絞り込み（通常・お気に入り・アーカイブ・すべて・タグ）",
  "d 作業場所  o 開く  gR 前回のファイル  t Codex 端末",
  "e 編集  m メモ  c 次の一手  K 知識  u 参考 URL",
  "V 動画概要  R 調査  a 質問  P 回答取込  h 履歴",
  "","## 2  Conversations   会話を選ぶ",
  "Enter 調査  a 追加質問  b 分岐  S まとめる  Q 疑問",
  "h 閉じる / 親  l 開く / 子  za 折畳  [ ] ツリー・履歴  / 検索",
  "","## 3  Resources  /  Activity  /  Actions",
  "[ ] 切替  Enter 詳細・実行  Backspace リストに戻る",
  "","## 4  Preview   選択内容を読む",
  "1–4 または Tab 移動  j/k 選択  z 拡大  r 概要  q 閉じる",
  "gp 全プロジェクト  gk 全知識  gq 全疑問  ga 全活動",
  "gf ファイル検索  g/ Wiki 全文検索  ? 操作",
}
local function input(label,default,cb,empty)
  vim.ui.input({prompt=label..": ",default=default},function(v)
    if v and (empty or vim.trim(v)~="") then cb(vim.trim(v)) end
  end)
end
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
    (s.history and "History" or "Conversations").." · "..#s.turns,tabs[s.tab],s.view or "Preview"}
  local hints={"n 新規  i URL  F 絞込","Enter 調査  [ ] 切替","[ ] 切替  Enter 開く","? 操作  q 閉じる"}
  for i,w in ipairs(s.w) do
    local active=api.nvim_get_current_win()==w
    local width=api.nvim_win_get_width(w)
    local title=titles[i]
    if i==3 and width>=38 then
      local all=vim.deepcopy(tabs)
      all[s.tab]="["..all[s.tab].."]"
      title=table.concat(all," ")
    elseif i==4 and s.path then title=title.." › "..S.title(s.path) end
    if i==4 and width>=58 then hints[i]="R 調査  a 質問  d 作業場所  Q 疑問  ? 操作  q 閉じる" end
    D.frame(w,(active and "▸ " or "")..i.." "..title,hints[i],active)
    vim.wo[w].cursorline=i<4 and (i==1 or i==s.active)
  end
end
local function preview(s,name,lines,bottom)
  s.view=name
  set(s,4,lines,bottom and #lines or 1)
  D.paint(s.b[4],lines)
  decorate(s)
end
local function overview(s)
  s.turn=nil
  s.note=nil
  preview(s,"Overview",s.path and P.overview(s.path,s.data) or {
    "# プロジェクトを始める","","n  疑問やテーマから","i  動画・記事の URL から",
    "p  既存のディレクトリから","","F  絞り込みを変更   gp  全件検索"})
end
local function show_turn(s,t)
  s.turn=t
  s.note=nil
  if not t then return preview(s,"会話",{"# 最初の質問","a で質問するか、P で回答を取り込めます。"}) end
  local q,a=S.dialogue(t)
  preview(s,"会話",vim.split("## 質問\n"..q.."\n\n## 回答\n"..a,"\n",{plain=true}))
end
local function conversations(s,target)
  local rows,ids={},{}
  local function add(id,prefix)
    local children=s.tree.children[id]
    local icon=#children==0 and "· " or s.fold[id] and "▸ " or "▾ "
    table.insert(ids,id)
    table.insert(rows,prefix..(s.history and "#"..id.." " or icon)..s.tree.titles[id])
    if not s.history and not s.fold[id] then
      for j,k in ipairs(children) do add(k,prefix:gsub("├─","│ "):gsub("└─","  ")..(j==#children and "└─" or "├─")) end
    end
  end
  if s.history then for id=#s.turns,1,-1 do add(id,"") end
  else for _,id in ipairs(s.tree.roots) do add(id,"") end end
  s.ids=ids
  set(s,2,#rows>0 and rows or {" a 最初の質問"},fn.index(ids,target or -1)+1)
end

local function resources(s,pos)
  local rows,items={},{}
  local function add(label,body,run,note,turn)
    table.insert(rows," "..label)
    table.insert(items,{label=label,body=body,run=run,note=note,turn=turn})
  end
  local d,p=s.data,s.path
  if p and s.tab==1 then
    local function category(key,label,count,lines,run)
      add(label.."  ·  "..count,lines,run or function()
        if count>0 then s.sub=key; resources(s); select_row(s,3) end
      end)
    end
    if not s.sub then
      category("notes","知識ノート",#d.notes,vim.tbl_map(S.title,d.notes))
      category("questions","未解決の疑問",d.questions,d.pending,function() questions(s) end)
      local refs=vim.deepcopy(d.urls)
      vim.list_extend(refs,vim.tbl_map(S.title,d.refs))
      category("refs","参考資料",#refs,refs)
      local dir=S.dir(p)
      local info={dir or "d で作成または指定できます"}
      if dir then
        local seen={}
        for j=#d.history,1,-1 do
          for _,line in ipairs(d.history[j].body) do
            if line:match("^ファイル ") and not seen[line] then
              seen[line]=true
              table.insert(info,line)
            elseif j==#d.history and line:match("^    ") then
              table.insert(info,line)
            end
          end
        end
      end
      category("dir","作業場所",dir and 1 or 0,info,function() workspace(s) end)
      category("history","作業履歴",#d.history,vim.tbl_map(function(x) return x.title end,d.history))
      category("memos","メモ",#d.memos,d.memos)
    elseif s.sub=="notes" then
      for _,note in ipairs(d.notes) do
        add(S.title(note),function() return S.read(note) end,function() edit(s,note) end,note)
      end
    elseif s.sub=="refs" then
      for _,url in ipairs(d.urls) do add(url,{url},function() vim.ui.open(url) end) end
      for _,ref in ipairs(d.refs) do add(S.title(ref),function() return S.read(ref) end,function() edit(s,ref) end) end
    elseif s.sub=="history" then
      for _,x in ipairs(d.history) do add(x.title,x.body) end
    else for _,memo in ipairs(d.memos) do add(memo,{memo}) end end
  elseif p and s.tab==2 then
    for _,x in ipairs(d.activity) do
      local t=vim.tbl_contains(s.turns,x.path) and x.path or nil
      add(x.date.."  "..x.title,function() return x.body or S.read(x.path) end,
        t and function() open_turn(s,t) end or nil,nil,t)
    end
  elseif p then
    for _,x in ipairs(actions) do
      if x[1]~="V" or require("labo.video").url(p) then
        add(x[1].."  "..x[2],{x[3]},function() action(s,x[1]) end)
      end
    end
  end
  s.items=items
  set(s,3,#rows>0 and rows or {" まだ項目がありません"},pos)
end
local function load_project(s,p)
  s.path=p
  s.sub=nil
  s.fold={}
  s.turns=p and S.thread(p) or {}
  s.tree=Tree.build(s.turns)
  s.data=p and P.resources(p) or {}
  conversations(s)
  resources(s)
  if p then fn.writefile({p},S.root.."/.last") end
  overview(s)
end
select_row=function(s,i)
  if s.busy or s~=state then return end
  s.active=i
  if i==1 then
    local p=s.paths[cursor(s,1)]
    if s.path~=p or not s.view then load_project(s,p) else overview(s) end
  elseif i==2 then show_turn(s,s.turns[s.ids[cursor(s,2)]])
  elseif i==3 then
    local x=s.items[cursor(s,3)]
    s.note=x and x.note
    s.turn=x and x.turn
    if not x then return preview(s,tabs[s.tab],{s.path and "まだ記録がありません" or "プロジェクトを選択してください"}) end
    if x.turn then return show_turn(s,x.turn) end
    local body=type(x.body)=="function" and x.body() or x.body
    local lines={"# "..x.label,""}
    vim.list_extend(lines,#body>0 and body or {"まだ記録がありません"})
    preview(s,tabs[s.tab],lines)
  end
end
local function layout(s)
  local width,height=vim.o.columns,vim.o.lines-2
  local left=math.max(19,math.min(50,math.floor(width*(width<100 and .36 or .31))))
  local unit=math.floor(height/3)
  for i,w in ipairs(s.w) do
    local right=i==4
    local big=i==s.zoom
    local cfg={relative="editor",style="minimal",border="rounded",
      row=(big or right) and 0 or (i-1)*unit,col=(big or not right) and 0 or left,
      width=(big and width or right and width-left or left)-2,
      height=(big and height or right and height or i==3 and height-2*unit or unit)-2,
      zindex=big and 60 or 45}
    api.nvim_win_set_config(w,cfg)
    vim.wo[w].wrap=right
    vim.wo[w].cursorline=not right
    D.window(w,false)
  end
  if s.view then decorate(s) end
end
function M.close()
  local s=state
  state=nil
  if not s then return end
  for _,w in ipairs(s.w) do
    if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
  end
  if api.nvim_win_is_valid(s.origin) then api.nvim_set_current_win(s.origin) end
end

function M.capture()
  local clip=fn.getreg("+"):match("^https?://%S+") or ""
  input("URL: ",clip,function(url)
    if not url:match("^https?://%S+$") then return D.notify("http(s) の URL を入力してください") end
    vim.ui.input({prompt="何を知りたい？ "},function(title)
      if not title then return end
      local path=S.capture(url,title)
      M.open(path)
      local video=require("labo.video")
      if video.url(path) then video.open(path) end
    end)
  end)
end

edit=function(s,path)
  local b=fn.bufadd(path)
  fn.bufload(b)
  vim.bo[b].buflisted=true
  local h=math.floor(vim.o.lines*.43)
  local w=api.nvim_open_win(b,true,{relative="editor",row=vim.o.lines-h-4,col=1,
    width=vim.o.columns-4,height=h,border="rounded",zindex=70,
    title=" 編集 "})
  D.frame(w,D.icon("")..S.title(path),":w 保存  :q 戻る")
  api.nvim_win_set_cursor(w,{api.nvim_buf_line_count(b),0})
  api.nvim_create_autocmd("WinClosed",{pattern=tostring(w),once=true,callback=function()
    vim.schedule(function() if state==s then refresh(s,s.path) end end)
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
  focus(s,1)
end
local function reveal(s,turn)
  if s~=state then return end
  refresh(s,s.path)
  conversations(s,fn.index(s.turns,turn)+1)
  focus(s,2)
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
  require("labo.research").open(s.path,turn)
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
  pick({"n  新規作成","s  既存の場所を指定","o  開く","t  Codex 端末","r  前回のファイル","u  関連付けを解除"},
    "作業場所 · "..(S.dir(s.path) or "未設定"),nil,function(_,i)
      if i<=2 then directory(s,i==1)
      elseif i==6 then P.setdir(s.path,nil); refresh(s,s.path)
      else action(s,({"","","o","t","gR"})[i]) end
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
  if key=="t" and fn.executable("codex")==0 then return D.notify("codex が見つかりません") end
  M.close(); vim.cmd.tabnew(); vim.cmd.tcd(fn.fnameescape(dir))
  if key=="o" then vim.cmd.edit(fn.fnameescape(dir))
  else fn.jobstart({"codex"},{term=true,cwd=dir}); vim.cmd.startinsert() end
end

action=function(s,key)
  local p,turn=s.path,s.turn
  if not p then return D.notify("1 でプロジェクトを選択してください") end
  local function done(t) if s==state and s.path==p then reveal(s,t) end end
  if key=="d" then workspace(s)
  elseif key=="o" or key=="t" or key=="gR" then work(s,key)
  elseif key=="R" then
    if s.note then M.close(); require("labo.research").open(s.note) else open_turn(s,turn) end
  elseif key=="Q" then questions(s)
  elseif key=="e" then edit(s,s.note or p)
  elseif key=="V" then require("labo.video").open(p,function() s.dirty=true end)
  elseif key=="m" or key=="c" or key=="u" then
    input(({m="メモ",c="次の一手",u="参考 URL"})[key],"",function(v)
      if key=="c" then S.checkpoint(p,v,s.source)
      elseif key=="u" then
        if not v:match("^https?://%S+$") then return D.notify("http(s) の URL が必要です") end
        S.append(p,{"",v})
      else S.append(p,{"","- "..os.date("%F %R").." "..v}) end
      refresh(s,p)
    end)
  elseif key=="K" then
    input("調べたい概念","",function(v)
      local note=S.new("knowledge",v,{"状態 未理解","",S.link(p),"","## 自分の理解","","## 疑問",""})
      S.append(p,{"",S.link(note)})
      refresh(s,p)
      s.tab=1; s.sub="notes"
      resources(s,fn.index(s.data.notes,note)+1)
      focus(s,3)
    end)
  elseif key=="a" or key=="b" then
    if key=="b" and not turn then return D.notify("先に会話を選択してください") end
    input(key=="a" and "AI への質問" or "分岐先の質問","",function(v)
      require("labo.ai").ask(p,v,done,turn)
    end)
  elseif key=="P" then
    local answer=fn.getreg("+")
    if answer=="" then return D.notify("クリップボードが空です") end
    input("取り込む回答の質問","",function(v) done(S.record(p,v,answer,"ChatGPT",turn)) end)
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
  if s.history then return end
  local id=s.ids[cursor(s,2)]
  if not id then return end
  local kids=s.tree.children[id]
  if key=="h" and (#kids==0 or s.fold[id]) then id=s.tree.parent[id] or id
  elseif key=="l" and not s.fold[id] then id=kids[1] or id
  elseif #kids>0 then s.fold[id]=not s.fold[id] end
  conversations(s,id); select_row(s,2)
end

local function bind(s,i)
  local function map(key,cb)
    vim.keymap.set("n",key,cb,{buffer=s.b[i],silent=true,nowait=not (i==2 and key=="z")})
  end
  for j=1,4 do map(tostring(j),function() focus(s,j) end) end
  map("<Tab>",function() focus(s,i%4+1) end)
  map("<S-Tab>",function() focus(s,(i+2)%4+1) end)
  map("q",M.close)
  map("<Esc>",M.close)
  map("?",function() preview(s,"操作",help); focus(s,4) end)
  map("z",function() if s.zoom then s.zoom=nil else s.zoom=i end; layout(s) end)
  map("i",M.capture)
  map("n",function()
    input("プロジェクト名・質問","",function(v)
      refresh(s,S.new("projects",v,{"## 自分のメモ","","## 記録"}))
    end)
  end)
  map("p",function()
    input("既存の作業場所",s.cwd,function(dir)
      dir=vim.fs.normalize(fn.fnamemodify(vim.fs.normalize(dir),":p"))
      if fn.isdirectory(dir)==0 then return D.notify("ディレクトリがありません") end
      refresh(s,S.project(dir))
    end)
  end)
  for _,key in ipairs({"T","#","*","A"}) do map(key,function() organize(s,key) end) end
  map("F",function() filter(s) end)
  for _,key in ipairs({"R","a","P","m","c","V","u","K","d","o","gR","t","Q","e"}) do
    map(key,function() action(s,key) end)
  end
  map("r",function() focus(s,1) end)
  map("<BS>",function()
    if i==3 and s.sub then s.sub=nil; resources(s); select_row(s,3) else focus(s,1) end
  end)
  map("<CR>",function()
    if i==2 then open_turn(s,s.turn)
    elseif i==3 then
      local item=s.items[cursor(s,3)]
      if item and item.run then item.run() else focus(s,4) end
    elseif i==1 and s.path then preview(s,"ノート",S.read(s.path),true); focus(s,4)
    else focus(s,4) end
  end)
  local function history()
    search_pick(s.turns,"会話履歴",function(t) return S.dialogue(t):match("^[^\n]*") end,function(t) reveal(s,t) end)
  end
  if i==2 then
    for _,k in ipairs({"h","l","za"}) do map(k,function() fold(s,k) end) end
    map("b",function() action(s,"b") end)
    map("S",function() action(s,"S") end)
    map("/",history)
  else map("h",history) end
  if i==2 or i==3 then
    for _,key in ipairs({"[","]"}) do map(key,function()
      if i==2 then
        local id=s.ids[cursor(s,2)]
        s.history=not s.history; s.fold={}; conversations(s,id)
      else
        s.tab=(s.tab-1+(key=="]" and 1 or -1))%3+1
        s.sub=nil; resources(s)
      end
      select_row(s,i)
    end) end
  end
  map("gp",function() search_pick(P.list("all"),"全プロジェクト",function(p) return P.label(p) end,function(p) refresh(s,p) end) end)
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
      if vim.tbl_contains(s.turns,x.path) then reveal(s,x.path)
      else preview(s,"活動",x.body or S.read(x.path)); focus(s,4) end
    end)
  end)
  local function search(method)
    local ok,t=pcall(require,"telescope.builtin")
    if not ok then return D.notify("Telescope が必要です") end
    M.close(); t[method]({cwd=S.root})
  end
  map("gf",function() search("find_files") end)
  map("f",function() search("find_files") end)
  map("g/",function() search("live_grep") end)
  if i~=2 then map("/",function() search("live_grep") end) end
end
function M.open(target)
  if vim.o.lines<16 or vim.o.columns<52 then return D.notify("52列 × 16行以上に広げてください") end
  if state then M.close() end
  local s={origin=api.nvim_get_current_win(),cwd=fn.getcwd(),source=api.nvim_buf_get_name(0),
    w={},b={},paths={},turns={},tab=1,busy=true}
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
      if s.dirty or #S.thread(path)~=#s.turns then
        s.dirty=false; refresh(s,path)
      else
        s.data=P.resources(path)
        resources(s,cursor(s,3))
        if s.active==3 then select_row(s,3) elseif s.active==1 and s.view=="Overview" then overview(s) end
      end
    end)
  end})
  layout(s)
  local last=S.read(S.root.."/.last")[1]
  if last and (fn.filereadable(last)~=1 or vim.fs.dirname(last)~=S.root.."/projects" or S.meta(last).archived) then last=nil end
  refresh(s,target or last)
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
      s.tab=1; s.sub="notes"
      resources(s,fn.index(s.data.notes,target)+1)
      focus(s,3)
    else
      load_project(s,target)
    end
  end
end
return M
