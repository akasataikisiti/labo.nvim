local api=vim.api
local opts={
  prefix="s",
  default_model={id="gpt-6.3-astra",effort="low"},
  models={{label="要約",id="gpt-6.3-astra",effort="low"},
          {label="解説",id="gpt-6.3-astra",effort="medium"}},
}
if arg[1] then opts=dofile(arg[1])[1].opts end
opts.root=vim.fn.tempname()
opts.background=false
require("labo").setup(opts)
local S=require("labo.store")
S.create("A","a")
S.create("B","b")
local function key(k) api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false) end
local function expect(label)
  local title=vim.inspect(api.nvim_win_get_config(0).title)
  assert(title:find(label,1,true),title)
end
local choice=3
vim.ui.select=function(items,_,cb)
  assert(#items==4 and items[2]:find("Labo の既定"))
  cb(items[choice])
end
vim.cmd.Labo()
key("<CR>")
expect("gpt-6.3-astra · low")
key("sm")
expect("medium")
key("1j<CR>")
expect("low")
choice=1
key("sm")
expect("Codex の既定")
vim.cmd.Labo()
vim.cmd.Labo()
key("<CR>")
expect("low")
local args
vim.system=function(cmd,_,cb)
  args=cmd
  cb({code=0,stdout='{"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000001"}\n'..vim.json.encode({type="item.completed",item={type="agent_message",text="テスト"}})})
  return {}
end
api.nvim_buf_set_lines(0,6,7,false,{"テスト"})
key("<C-s>")
assert(vim.tbl_contains(args,"gpt-6.3-astra"))
assert(vim.tbl_contains(args,'model_reasoning_effort="low"'))
assert(vim.wait(500,function() return not require("labo.ai").job end))
key("3]")
assert(api.nvim_get_current_line()=="記録なし")
print("default_model PASS")
