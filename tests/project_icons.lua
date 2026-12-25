local api,fn=vim.api,vim.fn
local S=require("labo.store")
local root=fn.tempname()
local function setup(nerd)
  require("labo").setup({root=root,nerd_font=nerd})
end
local function key(k) api.nvim_feedkeys(k,"mx",false) end
local function line() return api.nvim_get_current_line() end
local choice,input
vim.ui.select=function(items,opts,cb)
  if not choice then return cb(nil) end
  for i,item in ipairs(items) do
    if item[1]==choice then
      assert(opts.format_item(item):find(item[2],1,true))
      return cb(item,i)
    end
  end
  error("missing choice")
end
vim.ui.input=function(_,cb) cb(input) end
setup()
local p=S.create("Demo","demo")
local other=S.create("Other","other")
vim.cmd.Labo()
key("1G")
assert(line()=="🧪 Demo",line())
key("m")
assert(S.load(p.path).icon==nil)
choice="game"
key("m")
assert(line()=="🎮 Demo",line())
assert(S.load(other.path).icon==nil)
vim.cmd.Labo()
p=S.load(p.path)
S.add(p,1,false,{"## 質問","test","## 回答",""})
S.recordUsage(p,1,{input_tokens=1})
assert(S.load(p.path).icon=="game")
assert(vim.deep_equal(S.load(p.path).sessionRaw,p.sessionRaw))
vim.g.have_nerd_font=true
setup()
vim.cmd.Labo()
key("1G")
assert(line()==" Demo",line())
choice="custom"
key("m")
assert(line()==" Demo")
input="◆"
key("m")
assert(line()=="◆ Demo")
vim.cmd.Labo()
setup(false)
vim.cmd.Labo()
key("1G")
assert(line()=="◆ Demo",line())
choice="lab"
key("m")
assert(line()=="🧪 Demo")
assert(not require("labo.style").validIcon("bad"))
assert(not require("labo.style").validIcon("x\n"))
print("project icons PASS")
