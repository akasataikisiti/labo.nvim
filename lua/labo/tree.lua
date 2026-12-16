local api = vim.api
local store = require("labo.store")
local M = {}

-- Older files are roots. Only accept earlier parents in this same notebook.
function M.build(turns)
  local tree = {roots={}, children={}, parent={}, titles={}}
  local seen = {}
  for i,turn in ipairs(turns) do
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

function M.pick(tree,current,roots,choose)
  if #roots==0 then return vim.notify("この先の会話はありません。b で分岐できます") end
  local rows,ids,pos = {},{},1
  local function visit(group,prefix)
    for j,id in ipairs(group) do
      local last = j==#group
      local here = id==current
      local label = (here and "● " or "  ")..prefix..(last and "└─ " or "├─ ")
      table.insert(rows,label.."#"..id.."  "..tree.titles[id])
      table.insert(ids,id)
      if here then pos=#rows end
      visit(tree.children[id],prefix..(last and "   " or "│  "))
    end
  end
  visit(roots,"")
  local b = api.nvim_create_buf(false,true)
  local width = math.min(vim.o.columns-6,94)
  local height = math.min(#rows,vim.o.lines-6)
  local w = api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    width=width,height=height,row=math.floor((vim.o.lines-height)/2)-1,
    col=math.floor((vim.o.columns-width)/2)-1,title=" 会話ツリー  ● 現在地 ",
    footer=" j/k 移動  Enter 開く  q 戻る ",zindex=85})
  vim.bo[b].bufhidden="wipe"
  api.nvim_buf_set_lines(b,0,-1,false,rows)
  vim.bo[b].modifiable=false
  vim.wo[w].wrap=false
  vim.wo[w].cursorline=true
  api.nvim_win_set_cursor(w,{pos,0})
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
