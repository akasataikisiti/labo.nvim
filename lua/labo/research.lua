local api, fn = vim.api, vim.fn
local store = require("labo.store")
local Tree = require("labo.tree")
local D=require("labo.style")
local M = {}

local function selected()
  local lines = fn.getregion(fn.getpos("v"), fn.getpos("."), {type=fn.mode()})
  vim.cmd("normal! \27")
  return lines
end

function M.open(path, initial, stream)
  stream=stream or store.stream(initial)
  vim.cmd.tabnew()
  local tab = api.nvim_get_current_tabpage()
  local left, chat = api.nvim_get_current_win(), api.nvim_get_current_buf()
  vim.bo[chat].buftype = "nofile"
  vim.bo[chat].bufhidden = "wipe"
  vim.bo[chat].buflisted = false
  vim.bo[chat].swapfile = false
  D.markdown(chat)
  require("labo.search").bind(chat)
  vim.wo[left].wrap = true
  vim.wo[left].linebreak = true
  vim.wo[left].number = false
  vim.wo[left].relativenumber = false

  local note = fn.bufadd(path)
  fn.bufload(note)
  vim.bo[note].buflisted = true
  local right
  local function edit()
    if not api.nvim_win_is_valid(right or -1) or api.nvim_win_get_buf(right) ~= note then
      vim.cmd(vim.o.columns >= 100 and "botright vsplit" or "botright split")
      right = api.nvim_get_current_win()
      api.nvim_win_set_buf(right,note)
      require("labo.search").bind(note,right)
      vim.wo[right].wrap = true
      vim.wo[right].winbar = " %#LaboHeading#"..D.icon("").."自分のノート%* %m  :w 保存  Ctrl-W p 会話へ"
      api.nvim_win_set_cursor(right,{api.nvim_buf_line_count(note),0})
    else
      api.nvim_set_current_win(right)
    end
  end
  edit()
  api.nvim_set_current_win(left)

  local turns, index, first, current = {}, 0, 0, nil
  local tree, positions = nil, {}
  local function update_bar()
    if not api.nvim_win_is_valid(left) then return end
    local width=api.nvim_win_get_width(left)
    local keys=width>=88 and "  a 質問  b 分岐  gt ツリー  S まとめ  ? 操作  q 戻る"
      or width>=44 and "  gt ツリー  ? 操作  q 戻る" or "  ?  q 戻る"
    local count=current and (index.."/"..#turns.."  ") or ""
    local space=width-fn.strdisplaywidth(keys..count)-2
    local trail=current and Tree.breadcrumb(tree,index,space) or "新しい調査"
    vim.wo[left].winbar=" %#LaboFocus#"..count.."%#LaboHeading#"..trail:gsub("%%","%%%%").."%*%="..keys
  end
  api.nvim_create_autocmd({"WinResized","VimResized"},{buffer=chat,callback=update_bar})
  local function show(n)
    if not api.nvim_win_is_valid(left) or api.nvim_win_get_buf(left) ~= chat then return end
    if current then positions[current] = api.nvim_win_get_cursor(left) end
    index = math.min(#turns,math.max(n,1))
    current = turns[index]
    local lines = {"a で質問  ·  P で ChatGPT の回答を取り込む", "",
      "回答の一部を選んで m で引用、a で深掘りできます。",
      "e でノートへ移動。Ctrl-W p でこちらに戻ります。", "",
      "質問例：この仕組みを手元で試す最小の実験は？"}
    first = 0
    if current then
      local question, answer = store.dialogue(current)
      lines = vim.split(question,"\n",{plain=true})
      table.insert(lines,1,"質問")
      vim.list_extend(lines,{"","回答"})
      first = #lines+1
      vim.list_extend(lines,vim.split(answer,"\n",{plain=true}))
    end
    vim.bo[chat].modifiable = true
    api.nvim_buf_set_lines(chat,0,-1,false,lines)
    vim.bo[chat].modifiable = false
    D.paint(chat,lines)
    if current then
      for _,label in ipairs({{1,"Focus",""},{first-1,"AI","󰚩"}}) do
        local row,group,icon=unpack(label)
        D.mark(chat,row,group)
        api.nvim_buf_set_extmark(chat,D.ns,row-1,0,{
          virt_text={{D.icon(icon),"Labo"..group}},virt_text_pos="inline"})
      end
    end
    update_bar()
    local pos = positions[current]
    api.nvim_win_set_cursor(left,pos and pos[1]<=#lines and pos or {1,0})
  end
  local function reload(turn)
    stream=turn and store.stream(turn) or stream
    turns = store.thread(path,stream)
    tree = Tree.build(turns)
    local pos = fn.index(turns,turn or "")
    show(pos>=0 and pos+1 or #turns)
  end
  reload(initial)

  local function map(mode,key,cb)
    vim.keymap.set(mode,key,cb,{buffer=chat,silent=true,nowait=true})
  end
  map("n","[",function() show(index-1) end)
  map("n","]",function() show(index+1) end)
  map("n","gt",function()
    if not current then return D.notify("a で最初の質問を作成してください") end
    Tree.pick(tree,index,tree.roots,show)
  end)
  map("n","H",function()
    if tree.parent[index] then show(tree.parent[index])
    else D.notify("ここが話題の起点です") end
  end)
  map("n","L",function()
    local children=tree.children[index] or {}
    if #children==1 then show(children[1])
    else Tree.pick(tree,index,children,show) end
  end)
  map("n","e",edit)
  map("n","gV",function()
    require("labo.video").open(path,function(turn) reload(turn) end)
  end)
  map("n","Q",function() require("labo.questions").open(path,current,(require("labo.projects").related(path))) end)
  map("x","Q",function()
    require("labo.questions").capture(current or path,table.concat(selected()," "))
  end)
  map("n","S",function()
    require("labo.study").open(path,turns,tree,index)
  end)
  map("n","?",function()
    D.notify("調査  ·  "..store.title(path).."\ngV 動画概要  S 学習ノートを作成  [ ] 時系列  a 追加質問  P 回答取込\nb 用語で分岐  H 親  L 子  gt ツリー（za 折りたたみ）\n選択して m 引用 / a 質問 / b 分岐\ne ノートへ  :w 保存  Ctrl-W p 会話へ  q 一覧に戻る")
  end)
  local function quote(visual)
    local row = api.nvim_win_get_cursor(left)[1]
    local start = visual and math.min(fn.line("v"),row) or row
    local lines = visual and selected() or {api.nvim_get_current_line()}
    if not current or start < first or vim.trim(table.concat(lines))=="" then
      return D.notify("回答の本文を選択してください")
    end
    local block = {"",store.link(current,"引用元 · "..index)}
    for _,line in ipairs(lines) do table.insert(block,"> "..line) end
    edit()
    api.nvim_buf_set_lines(note,-1,-1,false,block)
    api.nvim_win_set_cursor(right,{api.nvim_buf_line_count(note),0})
    D.notify("ノート末尾に引用しました。:w で保存、u で取り消し")
  end
  map("n","m",function() quote(false) end)
  map("x","m",function() quote(true) end)
  local function ask(excerpt)
    local turn = current
    vim.ui.input({prompt=excerpt and "選択部分への質問: " or "質問: "},function(question)
      if not question or vim.trim(question)=="" then return end
      if excerpt then question=question.."\n\n抜粋：\n"..excerpt end
      require("labo.ai").ask(path,question,reload,turn,{continue=true,stream=stream})
    end)
  end
  map("n","a",function() ask() end)
  map("x","a",function() ask(table.concat(selected(),"\n")) end)
  local function branch(visual)
    local turn=current
    local row=api.nvim_win_get_cursor(left)[1]
    local start=visual and math.min(row,fn.line("v")) or row
    local topic=visual and table.concat(selected(),"\n") or fn.expand("<cword>")
    if not turn or start<first or vim.trim(topic)=="" then
      return D.notify("回答の本文で用語を選択してください")
    end
    local label=fn.strcharpart(vim.trim(topic):gsub("%s+"," "),0,40)
    vim.ui.input({prompt="分岐先の質問: ",default=label.."とは？"},function(q)
      if not q or vim.trim(q)=="" then return end
      local question=q.."\n\n親の回答から選んだ箇所：\n"..topic
      require("labo.ai").ask(path,question,reload,turn,{branch=true,stream=stream})
    end)
  end
  map("n","b",function() branch(false) end)
  map("x","b",function() branch(true) end)
  map("n","P",function()
    local parent=current
    local answer=fn.getreg("+")
    if vim.trim(answer)=="" then return D.notify("クリップボードが空です") end
    vim.ui.input({prompt="ChatGPT に送った質問: "},function(q)
      if q and vim.trim(q)~="" then reload(store.record(path,q,answer,"ChatGPT",parent,nil,nil,stream)) end
    end)
  end)
  map("n","q",function()
    if vim.api.nvim_buf_is_valid(note) and vim.bo[note].modified then
      return D.notify("ノートが未保存です。e で移動し :w で保存してください")
    end
    for _,w in ipairs(api.nvim_tabpage_list_wins(tab)) do
      if w~=left and (w~=right or api.nvim_win_get_buf(w)~=note) then
        return D.notify("追加のウィンドウを閉じてから戻ってください")
      end
    end
    if #api.nvim_list_tabpages()>1 then vim.cmd.tabclose() else vim.cmd.enew() end
    require("labo.ui").open(path,current)
  end)
end

return M
