local api = vim.api
local store = require("labo.store")
local D=require("labo.style")
local M = {}

-- Older files are roots. Only accept earlier parents in this same notebook.
function M.build(turns)
  local tree = {roots={}, children={}, parent={}, titles={},meta={}}
  tree.turns=turns
  local seen = {}
  for i,turn in ipairs(turns) do
    tree.meta[i]=require("labo.route").meta(turn)
    local parent = seen[store.parent(turn)]
    local group = parent and tree.children[parent] or tree.roots
    table.insert(group,i)
    tree.children[i] = {}
    tree.parent[i] = parent
    local question = store.dialogue(turn)
    local label = vim.trim(question:match("[^\n]+") or "")
    tree.titles[i] = label ~= "" and label or "質問 "..i
    seen[turn] = i
  end
  return tree
end

function M.trail(tree,i)
  local parts = {}
  while i do
    table.insert(parts,1,"#"..i)
    i = tree.parent[i]
  end
  return table.concat(parts," › ")
end

function M.breadcrumb(tree,id,width)
  local title=D.fit(tree.titles[id],width)
  while tree.parent[id] do
    id=tree.parent[id]
    local room=width-vim.fn.strdisplaywidth(title.." › ")
    if room<5 then break end
    title=D.fit(tree.titles[id],room).." › "..title
  end
  return title
end

function M.pick(tree,current,roots,choose)
  if #roots==0 then return D.notify("この先の会話はありません。b で分岐できます") end
  local rows,ids,pos = {},{},1
  local function visit(group,prefix)
    for j,id in ipairs(group) do
      local last = j==#group
      local here = id==current
      local label = (here and "● " or "  ")..prefix..(last and "└─ " or "├─ ")
      table.insert(rows,label..(tree.meta[id].edge=="aside" and "↳ " or "").."#"..id.."  "..tree.titles[id])
      table.insert(ids,id)
      if here then pos=#rows end
      visit(tree.children[id],prefix..(last and "   " or "│  "))
    end
  end
  visit(roots,"")
  local b = api.nvim_create_buf(false,true)
  require("labo.search").bind(b)
  local width = math.min(vim.o.columns-6,94)
  local preview=vim.o.lines>=20 and tree.turns
  local height = math.min(#rows,vim.o.lines-(preview and 11 or 6))
  local top=math.floor((vim.o.lines-height-(preview and 5 or 0))/2)-1
  local col=math.floor((vim.o.columns-width)/2)-1
  local w = api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    width=width,height=height,row=top,
    col=col,zindex=85})
  vim.bo[b].bufhidden="wipe"
  api.nvim_buf_set_lines(b,0,-1,false,rows)
  vim.bo[b].modifiable=false
  D.frame(w,D.icon("").."会話ツリー   ● 現在地","j/k 移動  za 折畳  Enter 開く  q 戻る")
  local ancestors={}
  local parent=tree.parent[current]
  while parent do ancestors[parent]=true; parent=tree.parent[parent] end
  for row,id in ipairs(ids) do
    if id==current then D.mark(b,row,"Focus")
    elseif ancestors[id] then D.mark(b,row,"Heading")
    else D.mark(b,row,"Muted",0,rows[row]:find("#",1,true)-1) end
  end
  vim.wo[w].wrap=false
  vim.wo[w].cursorline=true
  -- Fold subtrees without changing the row-to-conversation mapping.
  vim.wo[w].foldmethod="manual"
  vim.wo[w].foldenable=true
  vim.wo[w].foldtext="getline(v:foldstart).'  … +'.(v:foldend-v:foldstart)"
  local ends={}
  api.nvim_win_call(w,function()
    for row=#ids,1,-1 do
      local id=ids[row]
      local kids=tree.children[id]
      ends[id]=ends[kids[#kids]] or row
      if ends[id]>row then vim.cmd(row..","..ends[id].."fold") end
    end
    vim.cmd("normal! zR")
  end)
  vim.keymap.set("n","za",function()
    local row=api.nvim_win_get_cursor(w)[1]
    if ends[ids[row]]>row then vim.cmd("normal! za") end
  end,{buffer=b})
  api.nvim_win_set_cursor(w,{pos,0})
  if preview then
    local out=api.nvim_create_buf(false,true)
    require("labo.search").bind(out)
    vim.bo[out].bufhidden="wipe"
    local pane=api.nvim_open_win(out,false,{relative="editor",style="minimal",border="rounded",
      width=width,height=3,row=top+height+2,col=col,zindex=85,focusable=false})
    D.frame(pane,D.icon("󰚩").."回答の冒頭","",false)
    vim.wo[pane].wrap=true
    local function describe()
      if not api.nvim_win_is_valid(pane) or not api.nvim_win_is_valid(w) then return end
      local id=ids[api.nvim_win_get_cursor(w)[1]]
      local _,answer=store.dialogue(tree.turns[id])
      local text=vim.fn.strcharpart(vim.trim(answer),0,360)
      vim.bo[out].modifiable=true
      api.nvim_buf_set_lines(out,0,-1,false,vim.split(text,"\n",{plain=true}))
      vim.bo[out].modifiable=false
      api.nvim_win_set_cursor(pane,{1,0})
    end
    api.nvim_create_autocmd("CursorMoved",{buffer=b,callback=describe})
    api.nvim_create_autocmd("WinClosed",{pattern=tostring(w),once=true,callback=function()
      if api.nvim_win_is_valid(pane) then api.nvim_win_close(pane,true) end
    end})
    describe()
  end
  local function close()
    if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
  end
  for _,key in ipairs({"q","<Esc>"}) do vim.keymap.set("n",key,close,{buffer=b}) end
  vim.keymap.set("n","<CR>",function()
    local id=ids[api.nvim_win_get_cursor(w)[1]]
    close()
    choose(id)
  end,{buffer=b})
end

return M
