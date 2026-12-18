local api,fn=vim.api,vim.fn
local S=require("labo.store")
local D=require("labo.style")
local M={}
local groups={"inbox","projects","knowledge"}
local names={"調べたいこと","プロジェクト","知識ノート","詳細"}
local short={"調査","作業","知識","詳細"}
local footer={"i URLを登録","p 作業先を登録","K 概念を追加"}
local hints={
  {"気になる投稿や記事を調べる","i で URL と疑問を登録 → a で AI に質問。","例：X で見た音声操作を自分でも試すには？"},
  {"作業の続きを思い出す","p で作業先を登録 → c で次の一手を記録。","コード編集中の :LaboCheckpoint も使えます。"},
  {"学んだことを自分の言葉で残す","K で用語を登録 → e で理解や疑問を書く。","投稿やプロジェクトを選んで K を押すと相互リンクします。"},
}
local icons={"󰇮","","󰂺","󰈙"}
local function source(lines)
  local host=""
  for _,line in ipairs(lines) do
    if line:match("^出典 ") then host=line:sub(#"出典 "+1):lower(); break end
  end
  if host:find("youtu",1,true) then return "" end
  if host=="x.com" or host=="twitter.com" then return "𝕏" end
  if host=="github.com" then return "" end
  if host=="zenn.dev" then return "󰓎" end
  return ""
end
local function decorate(s)
  local index=s.active or 1
  local title=s.path and S.title(s.path) or names[index]
  local action=({"a 質問  K 概念へ","c 次の一手  o 開く","e 理解を書く  a 質問"})[index]
  if s.view=="会話" then action="r 元のノート  e 元のノートを編集"
  elseif s.view=="ヘルプ" then action="r 戻る"
  elseif not s.path then action=footer[index] end
  for j,w in ipairs(s.w) do
    local width=api.nvim_win_get_width(w)
    local label=width<24 and short[j] or names[j]
    if j<4 then label=label.." · "..#(s.paths[j] or {}) end
    local foot=footer[j]
    if j==4 then
      label=s.view.." › "..title
      local shortcuts=(s.video and "V 動画  " or "")..(s.path and "R 調査  " or "")
      foot=shortcuts..action.."  Q 疑問  ? 操作  q 閉じる"
      if fn.strdisplaywidth(foot)>width-2 then foot=shortcuts.."? 操作  q 閉じる" end
      if s.view=="ヘルプ" then foot="r ノートへ  q 閉じる" end
    end
    local active=w==api.nvim_get_current_win()
    D.frame(w,(active and "▸ " or "")..j.." "..(width>=20 and D.icon(icons[j]) or "")..label,foot,active)
    vim.wo[w].cursorline=j==s.active
  end
end
local state
local help={
  "# Labo  /  操作ガイド","",
  "## 動画と疑問","V    動画概要。s 要約  t 字幕  F 映像分析  l 手元の動画  w 保存",
  "Q    疑問と理解度の一覧。Tab で未解決・候補・解決済み・知識を切替",
  "","## 一覧と詳細","左は3つの一覧。右には選択した項目の内容が出ます。",
  "1 調べたいこと ｜ 投稿や記事から始める",
  "2 プロジェクト ｜ 作業の続きを記録する",
  "3 知識ノート   ｜ 概念を自分の言葉で説明する",
  "4 詳細         ｜ ノートや会話を読む。e は元ノートの編集。","",
  "例：1 → i で動画を登録 → a で質問 → K で用語を切り出す。",
  "BS で切り出す前の項目に戻れます。","",
  "1–4  パネル移動    Tab / Shift-Tab  巡回",
  "j k  選択・スクロール    z  拡大 / 戻す",
  "","## 調査と会話","i    URL と疑問を登録    p  プロジェクト登録",
  "R    調査画面で回答とノートを並べる。選択して m で引用、a で質問",
  "     調査画面では b で分岐、H で親へ、gt で会話ツリー、za で折りたたみ",
  "     S で会話を要約し、編集してから知識ノートに保存",
  "a    質問 → 送信内容を確認 → Ctrl-S で調査",
  "     y で ChatGPT 用にコピー、P で回答を取込",
  "h    会話を選ぶ    r  ノートに戻る",
  "e    ノートを編集（:w 保存、:q で戻る）",
  "m    一行メモ    K で概念を記録",
  "","## 作業と検索","c    次の一手を保存    Enter  最新の記録を表示",
  "o    プロジェクトを別タブで開く    gR  記録したファイルに戻る",
  "/    Wiki 全文検索    f  ファイル検索",
  "t    Codex CLI    ?  ヘルプ    q  閉じる","",
  "Vimwiki のリンクは e で編集画面を開いて移動。",
  "回答を読みながら e で元ノートに書き込めます。"}
local function set(b,lines)
  vim.bo[b].modifiable=true
  api.nvim_buf_set_lines(b,0,-1,false,lines)
  vim.bo[b].modifiable=false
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
      zindex=big and 60 or 45,title=" "..i.." "..names[i].." ",
      footer=right and " i URL  a AI  e 編集  c 次へ  ? Help  q 閉じる " or nil}
    api.nvim_win_set_config(w,cfg)
    vim.wo[w].wrap=right
    vim.wo[w].cursorline=not right
    D.window(w,false)
  end
  if s.view then decorate(s) end
end
local function preview(s,path,bottom,show_help)
  s.turn=path~=s.path and path or nil
  s.view=show_help and "ヘルプ" or not path and "使い方" or path==s.path and "ノート" or "会話"
  local lines=path and S.read(path) or help
  if not path and not show_help then
    local hint=hints[s.active]
    lines={"# "..hint[1],"",hint[2],"",hint[3],"","1 調査  2 作業  3 知識  4 詳細  ? 操作一覧"}
  end
  s.video=s.active==1 and require("labo.video").url(s.path)~=nil
  decorate(s)
  if path and not bottom then
    for i=#lines,1,-1 do
      if lines[i]:match("^次の一手 ") then
        table.insert(lines,2,"→ "..lines[i])
        break
      end
    end
  end
  if path and path==s.path and not bottom then
    local turns=S.thread(path)
    local info={}
    for _,line in ipairs(lines) do
      if line:match("^%[.-%]%(%.%./knowledge/") then table.insert(info,line:match("^%[(.-)%]")) end
    end
    local pos=lines[2] and lines[2]:find("^→") and 3 or 2
    if #info>0 then table.insert(lines,pos,"関連ノート  "..table.concat(info," · ")) end
    if #turns>0 then
      local q=S.dialogue(turns[#turns])
      table.insert(lines,pos,"会話 "..#turns.." 件  ·  最新  "..D.fit(q:match("^[^\n]*"),60))
    end
  end
  set(s.b[4],lines)
  D.paint(s.b[4],lines)
  api.nvim_win_set_cursor(s.w[4],{bottom and math.max(1,#lines) or 1,0})
end
local function remember(path)
  if path then fn.writefile({path},S.root.."/.last") end
end
local function choose(s,i)
  if s.busy or s~=state then return end
  local path=s.paths[i][api.nvim_win_get_cursor(s.w[i])[1]]
  s.active=i
  s.path=path
  remember(path)
  preview(s,path)
end
local function focus(s,i)
  if s.zoom and s.zoom~=i then s.zoom=nil; layout(s) end
  api.nvim_set_current_win(s.w[i])
  if i<4 then choose(s,i) else decorate(s) end
end
local function refresh(s,target)
  if s~=state then return end
  s.busy=true
  local pick
  for i,group in ipairs(groups) do
    local paths=S.list(group)
    s.paths[i]=paths
    local labels={}
    local note_icon=i==3 and D.note_icon()
    for j,p in ipairs(paths) do
      local lines=S.read(p)
      local title=(lines[1] or fn.fnamemodify(p,":t:r")):gsub("^#%s*","")
      local glyph=i==1 and source(lines) or icons[i]
      table.insert(labels," "..(note_icon or D.icon(glyph))..title)
      if p==target then pick=i; s.pos=j end
    end
    set(s.b[i],#labels>0 and labels or {" "..footer[i]})
    api.nvim_buf_clear_namespace(s.b[i],D.ns,0,-1)
    if D.icons then
      for row,label in ipairs(labels) do
        local stop=label:find(" ",2,true)
        if stop then D.mark(s.b[i],row,"Key",1,stop-1) end
      end
    end
  end
  if pick then api.nvim_win_set_cursor(s.w[pick],{s.pos,0}) end
  s.busy=false
  focus(s,pick or s.active or 1)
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

local function input(label,default,cb)
  vim.ui.input({prompt=label,default=default},function(v)
    if v and vim.trim(v)~="" then cb(vim.trim(v)) end
  end)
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

local function edit(s,path)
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
    vim.schedule(function() if state==s then refresh(s,path) end end)
  end})
end

local function bind(s,i)
  local function map(key,action,need)
    vim.keymap.set("n",key,function()
      if need and not s.path then return D.notify("項目を選択してください") end
      action(s.path)
    end,{buffer=s.b[i],silent=true,nowait=true})
  end
  for j=1,4 do map(tostring(j),function() focus(s,j) end) end
  map("<Tab>",function() focus(s,i%4+1) end)
  map("<S-Tab>",function() focus(s,(i+2)%4+1) end)
  map("q",M.close)
  map("Q",function(p) require("labo.questions").open(p,s.turn) end)
  map("<Esc>",M.close)
  map("?",function() preview(s,nil,false,true); focus(s,4) end)
  map("z",function() if s.zoom then s.zoom=nil else s.zoom=i end; layout(s) end)
  map("i",M.capture)
  map("V",function(p) require("labo.video").open(p) end,true)
  map("p",function()
    input("プロジェクト: ",s.cwd,function(dir)
      if fn.isdirectory(fn.expand(dir))==0 then return D.notify("ディレクトリがありません") end
      refresh(s,S.project(fn.fnamemodify(fn.expand(dir),":p")))
    end)
  end)
  map("e",function(p) edit(s,p) end,true)
  map("R",function(p)
    local research=require("labo.research")
    M.close()
    research.open(p,s.turn)
  end,true)
  map("r",function(p) preview(s,p) end)
  map("<CR>",function(p) preview(s,p,true); focus(s,4) end,true)
  map("m",function(p)
    input("メモ: ","",function(v)
      S.append(p,{"","- "..os.date("%F %R").." "..v}); preview(s,p,true)
    end)
  end,true)
  map("c",function(p)
    input("次の一手: ","",function(v)
      S.checkpoint(p,v,s.source); preview(s,p,true)
    end)
  end,true)
  map("K",function(p)
    input("調べたい概念: ","",function(v)
      local note=S.new("knowledge",v,{"状態 未理解","",p and S.link(p) or "","",
        "## 自分の理解","","## 疑問",""})
      if p then
        S.append(p,{"",S.link(note)})
        s.parents[note]=p
      end
      refresh(s,note)
    end)
  end)
  map("<BS>",function(p)
    local parent=s.parents[p]
    if parent and fn.filereadable(parent)==1 then refresh(s,parent)
    else D.notify("この画面で K を押して作ったノートから戻れます") end
  end,true)
  map("a",function(p)
    input("AI への質問: ","",function(v)
      require("labo.ai").ask(p,v,function(turn)
        if state==s and s.path==p then preview(s,turn,true); focus(s,4) end
      end)
    end)
  end,true)
  map("P",function(p)
    local answer=fn.getreg("+")
    if answer=="" then return D.notify("クリップボードが空です") end
    input("取り込む回答の質問・見出し: ","",function(q)
      preview(s,S.record(p,q,answer,"ChatGPT"),true)
    end)
  end,true)
  map("h",function(p)
    local list=S.thread(p)
    if #list==0 then return D.notify("会話はまだありません") end
    vim.ui.select(list,{prompt="会話履歴",format_item=S.title},function(turn)
      if turn and s==state then preview(s,turn,true); focus(s,4) end
    end)
  end,true)
  map("o",function(p)
    local dir=S.dir(p)
    if not dir or fn.isdirectory(dir)==0 then return D.notify("プロジェクトを選択してください") end
    M.close(); vim.cmd.tabnew(); vim.cmd.tcd(fn.fnameescape(dir))
    vim.cmd.edit(fn.fnameescape(dir))
  end,true)
  map("gR",function(p)
    local dir=S.dir(p)
    local lines=S.read(p)
    if dir then
      for j=#lines,1,-1 do
        local file=lines[j]:match("^ファイル (.+)$")
        if file then
          local path=vim.fs.normalize(dir.."/"..file)
          if vim.fs.relpath(dir,path) and fn.filereadable(path)==1 then
            M.close()
            vim.cmd.tabedit(fn.fnameescape(path))
            vim.cmd.tcd(fn.fnameescape(dir))
            return
          end
        end
      end
    end
    D.notify("再開できるファイルがありません")
  end,true)
  map("t",function(p)
    local dir=p and S.dir(p) or S.experiments
    M.close(); vim.cmd.tabnew()
    fn.jobstart({"codex"},{term=true,cwd=dir}); vim.cmd.startinsert()
  end)
  for key,method in pairs({["/"]="live_grep",f="find_files"}) do
    map(key,function()
      local ok,t=pcall(require,"telescope.builtin")
      if not ok then return D.notify("Telescope が必要です") end
      M.close(); t[method]({cwd=S.root})
    end)
  end
end

function M.open(target,group)
  if vim.o.lines<16 or vim.o.columns<52 then return D.notify("52列 × 16行以上に広げてください") end
  if state then M.close() end
  local s={origin=api.nvim_get_current_win(),cwd=fn.getcwd(),source=api.nvim_buf_get_name(0),
    w={},b={},paths={},parents={},busy=true}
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
        if state==s and not s.busy and api.nvim_get_current_win()==s.w[i] then choose(s,i) end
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
  layout(s)
  refresh(s,target or S.read(S.root.."/.last")[1] or S.list("projects")[1])
  if group then focus(s,group) end
end
return M
