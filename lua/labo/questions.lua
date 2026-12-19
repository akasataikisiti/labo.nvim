local api, fn = vim.api, vim.fn
local S = require("labo.store")
local progress = require("labo.progress")
local D=require("labo.style")
local M = {}
local names={"未解決","候補","解決済み","知識"}
local empty={"n で疑問を追加  ·  Tab で会話の候補を見る","会話から質問が見つかるとここに表示されます",
  "解決した疑問はここから再開できます","一覧の K または調査画面の S で知識ノートを作れます"}

function M.capture(source,default,after)
  if default then default=vim.trim((default:gsub("^%s*[-*+]%s+",""):gsub("^%[ %]%s*",""))) end
  vim.ui.input({prompt="残したい疑問: ",default=default or ""},function(title)
    if not title or vim.trim(title)=="" then return end
    local x=progress.create(source,vim.trim(title))
    if after then after(x) else D.notify("疑問を記録しました · "..x.title) end
  end)
end

local function write(buf,lines)
  api.nvim_buf_clear_namespace(buf,D.ns,0,-1)
  vim.bo[buf].modifiable=true
  api.nvim_buf_set_lines(buf,0,-1,false,lines)
  vim.bo[buf].modifiable=false
end

function M.open(path,turn,scope)
  local function scan()
    return progress.scan(scope)
  end
  if vim.o.lines<16 or vim.o.columns<52 then return D.notify("52列 × 16行以上に広げてください") end
  local function panel(enter)
    local b=api.nvim_create_buf(false,true)
    require("labo.search").bind(b)
    vim.bo[b].bufhidden="wipe"
    local w=api.nvim_open_win(b,enter,{relative="editor",row=1,col=1,width=20,height=3,
      border="rounded",style="minimal",zindex=78,focusable=enter})
    vim.wo[w].wrap=not enter
    vim.wo[w].cursorline=enter
    return b,w
  end
  local detail,preview=panel(false)
  local buf,win=panel(true)
  local page,filter,items,groups=1,"",{},scan()
  local function close()
    for _,w in ipairs({preview,win}) do
      if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
    end
  end
  api.nvim_create_autocmd("WinClosed",{pattern=tostring(win),once=true,callback=function()
    if api.nvim_win_is_valid(preview) then api.nvim_win_close(preview,true) end
  end})
  local function layout()
    if vim.o.lines<16 or vim.o.columns<52 then close(); return end
    local width=math.min(vim.o.columns-6,112)
    local col=math.floor((vim.o.columns-width)/2)-1
    local h=math.max(3,math.floor((vim.o.lines-7)*0.56))
    api.nvim_win_set_config(win,{relative="editor",row=1,col=col,width=width,height=h})
    api.nvim_win_set_config(preview,{relative="editor",row=h+3,col=col,width=width,height=vim.o.lines-h-7,
      title=" 詳細 ",footer=" 0–4 理解度   m メモ   Enter 出典   ? 操作   q 戻る "})
  end
  layout()
  api.nvim_create_autocmd("VimResized",{buffer=buf,callback=layout})
  local function selected()
    return items[api.nvim_win_get_cursor(win)[1]]
  end
  local function describe()
    local x=selected()
    if not x then write(detail,{filter~="" and "Esc で絞り込みを解除" or empty[page]}); return end
    local lines={x.title,"理解度 "..x.level.." / 4  "..progress.levels[x.level+1]}
    if x.memo then table.insert(lines,"メモ  "..x.memo) end
    if x.source then
      table.insert(lines,"出典  "..S.title(x.source))
      if vim.fs.dirname(x.source)==S.root.."/conversations" then
        local _,answer=S.dialogue(x.source)
        table.insert(lines,"回答  "..fn.strcharpart(answer:gsub("\n"," "),0,300))
      end
    end
    write(detail,lines)
    D.mark(detail,1,"Heading")
    D.mark(detail,2,x.level==4 and "Done" or "Pending")
    api.nvim_win_set_cursor(preview,{1,0})
  end
  local function render(target)
    local labels,rows,pos={},{},1
    items={}
    for i,name in ipairs(names) do
      local label=name.." "..#groups[i]
      table.insert(labels,i==page and "["..label.."]" or label)
    end
    for _,x in ipairs(groups[page]) do
      if fn.tolower(x.title):find(fn.tolower(filter),1,true) then
        table.insert(items,x)
        table.insert(rows,(" %d  %s"):format(x.level,x.title))
        if target==x.id then pos=#rows end
      end
    end
    local action=({"x 解決","s 未解決に登録","x 再開","0–4 理解度"})[page]
    local title=table.concat(labels,"  ")
    if fn.strdisplaywidth(title)>api.nvim_win_get_width(win)-2 then title=page.."/4  "..labels[page] end
    D.frame(win,title,"Tab 切替  "..action.."  n 新規  / 検索 "..filter)
    D.frame(preview,D.icon("").."詳細","0–4 理解度  m メモ  Enter 出典  ? 操作  q 戻る",false)
    write(buf,#rows>0 and rows or {"  — 0 件 —"})
    for row,x in ipairs(items) do
      local group=x.done and "Done" or x.candidate and "Muted" or "Focus"
      D.mark(buf,row,group,1,2)
      local glyph=({"○","◔","◐","◕","●"})[x.level+1]
      api.nvim_buf_set_extmark(buf,D.ns,row-1,0,{virt_text={{D.icon(glyph),"Labo"..group}},virt_text_pos="inline"})
    end
    api.nvim_win_set_cursor(win,{pos,0})
    describe()
  end
  local function refresh(x)
    if not api.nvim_win_is_valid(win) then return end
    groups=scan()
    page=x.concept and 4 or x.done and 3 or 1
    filter=""
    render(x.id)
  end
  local function map(key,action,need)
    vim.keymap.set("n",key,function()
      local x=selected()
      if not need or x then action(x) end
    end,{buffer=buf,nowait=true,silent=true})
  end
  api.nvim_create_autocmd("CursorMoved",{buffer=buf,callback=describe})
  map("q",close)
  map("<Esc>",function() if filter~="" then filter=""; render() else close() end end)
  map("<Tab>",function() page=page%4+1; filter=""; render() end)
  map("<S-Tab>",function() page=(page+2)%4+1; filter=""; render() end)
  map("n",function() M.capture(turn or path,nil,refresh) end)
  map("/",function()
    vim.ui.input({prompt="タイトル検索: ",default=filter},function(q)
      if q and api.nvim_win_is_valid(win) then filter=q; render() end
    end)
  end)
  map("s",function(x)
    if x.candidate then progress.update(x); refresh(x) end
  end,true)
  map("x",function(x)
    if x.concept then return D.notify("知識は 0〜4 で評価してください") end
    progress.update(x,nil,not x.done)
    refresh(x)
  end,true)
  for level=0,4 do
    map(tostring(level),function(x)
      progress.update(x,level)
      refresh(x)
    end,true)
  end
  map("m",function(x)
    vim.ui.input({prompt="自分の説明・解決方法: "},function(text)
      if text and vim.trim(text)~="" then progress.update(x,nil,nil,text); refresh(x) end
    end)
  end,true)
  local function open(file,row)
    if not file or fn.filereadable(file)==0 then return D.notify("参照先がありません") end
    close()
    require("labo.ui").close()
    vim.cmd.tabedit(fn.fnameescape(file))
    if row then api.nvim_win_set_cursor(0,{math.min(row,api.nvim_buf_line_count(0)),0}) end
  end
  map("<CR>",function(x) open(x.source or x.file,x.row) end,true)
  map("h",function(x) open(x.file) end,true)
  map("?",function()
    write(detail,{"Tab / Shift-Tab  切替   n  新規   /  絞り込み   Esc  解除",
      "s  候補を登録   x  解決・再開   m  自分の説明を追記",
      "0 未理解   1 説明を読んだ   2 説明できる   3 応用できる   4 再現できる",
      "候補に理解度やメモを付けると未解決に登録します。",
      "Enter  出典を開く   h  保存した履歴を開く   q  閉じる"})
  end)
  render()
end
return M
