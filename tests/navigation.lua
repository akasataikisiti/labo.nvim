local api=vim.api
local function key(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false)
end
require("labo").setup({root=vim.fn.tempname()})
require("labo.store").create("移動テスト","navigation")
vim.cmd.Labo()
local wins={}
for i=1,4 do
  key(tostring(i))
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
key("i12345<Esc>")
local text=api.nvim_get_current_line()
assert(text:find("12345"))
for i=1,4 do jump("<Tab>",i) end
assert(api.nvim_get_current_line()==text and vim.bo.modified)
vim.cmd("silent write")
key("5")
wins[5]=api.nvim_get_current_win()
for i=1,5 do jump("<Tab>",i) end
key("n")
key("i123<Esc>")
for i=4,1,-1 do jump("<S-Tab>",i) end
jump("<S-Tab>",5)
assert(api.nvim_get_current_line()=="123")
vim.cmd("silent write")
key("te")
jump("<Tab>",1)
jump("4",4)
key("tb")
wins[5]=api.nvim_get_current_win()
key("i質問123<Esc>")
jump("3",3)
jump("5",5)
assert(api.nvim_get_current_line()=="質問123")
vim.ui.select=function(items,_,cb) cb(items[2],2) end
key("q")
jump("1",1)
key("q")
print("navigation PASS")
