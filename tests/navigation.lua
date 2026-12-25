local api=vim.api
local function key(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false)
end
local function help(label,close,expected)
  local w=api.nvim_get_current_win()
  local pos=api.nvim_win_get_cursor(w)
  key("H")
  assert(api.nvim_get_current_win()~=w and not vim.bo.modifiable)
  local body=table.concat(api.nvim_buf_get_lines(0,0,-1,false),"\n")
  assert(body:find(label,1,true),body)
  if expected then
    local groups={}
    for group in ("\n"..body):gmatch("\n(%S+)") do
      if group~=groups[#groups] then table.insert(groups,group) end
    end
    assert(table.concat(groups," ")==expected,body)
  end
  key(close or "H")
  assert(api.nvim_get_current_win()==w and vim.deep_equal(api.nvim_win_get_cursor(w),pos))
end
require("labo").setup({root=vim.fn.tempname(),prefix="s"})
require("labo.store").create("移動テスト","navigation")
local origin=api.nvim_get_current_win()
local count=#api.nvim_list_wins()
vim.cmd.Labo()
key("H")
vim.cmd.Labo()
assert(api.nvim_get_current_win()==origin and #api.nvim_list_wins()==count)
vim.cmd.Labo()
local wins={}
local order={
  "Project Trash Search View Panels",
  "Tree Search View Panels",
  "Jobs AI Search View Panels",
  "Ask Draft AI Navigate Copy Search View Panels",
}
for i=1,4 do
  key(tostring(i))
  help(({"Move project to trash","Toggle sort","Show sessions","Select AI model"})[i],nil,order[i])
  wins[i]=api.nvim_get_current_win()
  assert(vim.inspect(api.nvim_win_get_config(wins[i]).title):find(i.." "))
end
local function jump(k,i)
  key(k)
  assert(api.nvim_get_current_win()==wins[i],k.." → "..i)
end
jump("<Tab>",1)
jump("<S-Tab>",4)
jump("1",1)
jump("<CR>",4)
key("3[")
help("Set session as next send target",nil,"Details Session Copy Jobs AI Search View Panels")
key("4")
key("i12345<Esc>")
vim.cmd.Labo()
assert(api.nvim_get_current_win()==wins[4] and vim.bo.modified)
help("Start a branch draft","q")
local text=api.nvim_get_current_line()
assert(text:find("12345"))
for i=1,4 do jump("<Tab>",i) end
assert(api.nvim_get_current_line()==text and vim.bo.modified)
vim.cmd("silent write")
key("5")
help("Delete memo permanently",nil,"Memo View Panels")
wins[5]=api.nvim_get_current_win()
for i=1,5 do jump("<Tab>",i) end
key("n")
key("i123<Esc>")
help("Save memo","<Esc>","Memo View Panels")
for i=4,1,-1 do jump("<S-Tab>",i) end
jump("<S-Tab>",5)
assert(api.nvim_get_current_line()=="123")
key("H<CR>")
assert(not vim.bo.modified and vim.fn.readfile(api.nvim_buf_get_name(0))[1]=="123")
key("te")
jump("<Tab>",1)
jump("4",4)
key("tb")
wins[5]=api.nvim_get_current_win()
key("i質問123<Esc>")
vim.cmd.Labo()
assert(api.nvim_get_current_win()==wins[5])
help("Create child article",nil,"Draft Panels")
jump("3",3)
jump("5",5)
assert(api.nvim_get_current_line()=="質問123")
vim.ui.select=function(items,_,cb) cb(items[2],2) end
key("q")
jump("1",1)
key("q")
print("navigation PASS")
