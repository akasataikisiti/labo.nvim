local api,fn=vim.api,vim.fn
local S=require("labo.store")
local R=require("labo.sessions")
local AI=require("labo.ai")
local copied
vim.g.clipboard={name="test",copy={["+"]=function(l) copied=l[1] end,["*"]=function() end},
  paste={["+"]=function() return {{},"v"} end,["*"]=function() return {{},"v"} end}}
require("labo").setup({background=false,root=fn.tempname(),prefix="s"})
local path=S.create("テスト","test ' folder").path
local function read() return S.load(path).sessions end
local a="00000000-0000-0000-0000-000000000001"
local b="00000000-0000-0000-0000-000000000002"
local c="00000000-0000-0000-0000-000000000003"
local args,input,done
vim.system=function(cmd,opts,cb)
  assert(opts.cwd==path and vim.tbl_contains(cmd,"read-only") and not vim.tbl_contains(cmd,"--ephemeral"))
  args,input,done=cmd,opts.stdin,cb
  return {}
end
local function answer(id,n)
  done({code=0,stdout=table.concat({
    vim.json.encode({type="thread.started",thread_id=id}),
    vim.json.encode({type="item.completed",item={type="agent_message",text="本文"..n}}),
    vim.json.encode({type="turn.completed",usage={input_tokens=n*100,output_tokens=n,cached_input_tokens=n*50}}),
  },"\n")})
  assert(vim.wait(500,function() return not AI.job end))
end
local function key(k) api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false) end
local function line() return api.nvim_get_current_line() end
local function submit(text)
  api.nvim_buf_set_lines(0,-2,-1,false,{text})
  key("<C-s>")
end
local name
vim.ui.input=function(_,cb) cb(name) end
vim.ui.select=function(items,_,cb) cb(items[1],1) end
assert(read().sessions[1].name=="メイン" and not read().sessions[1].codex_id)
vim.cmd.Labo()
key("<CR>")
api.nvim_buf_set_lines(0,6,7,false,{"最初"})
key("<C-s>")
assert(not vim.tbl_contains(args,"resume") and input:find("最初"))
answer(a,1)
key("3[")
assert(line():find("● メイン"))
key("yi")
assert(copied==a)
key("yc")
assert(copied=="cd "..fn.shellescape(path).." && codex resume -C . --sandbox read-only "..a)
name="分岐"
key("f")
assert(line():find("分岐待ち") and read().active_session==2)
key("4yi")
assert(copied==a)
key("yc")
assert(copied=="cd "..fn.shellescape(path).." && codex resume -C . --sandbox read-only "..a)
key("tb")
submit("違う枝")
assert(vim.tbl_contains(args,"fork") and args[#args-1]==a and not input:find("本文1"))
answer(b,2)
key("yc")
assert(copied:sub(-36)==b)
assert(read().sessions[2].codex_id==b and read().articles["2"]==2)
assert(S.load(path).a[2].usage.cached_input_tokens==50)
key("[3")
assert(line():find("● メイン"))
key("2j<CR>3")
assert(line():find("● 分岐"))
name="音楽"
key("r")
assert(line():find("● 音楽"))
key("4ta")
submit("その続き")
assert(vim.tbl_contains(args,"resume") and args[#args-1]==b)
vim.cmd.Labo()
vim.cmd.Labo()
key("<CR>")
answer(b,3)
key("3[")
assert(line():find("● 音楽"))
name="別件"
key("n")
assert(line():find("● 別件"))
key("4tb")
submit("初対面")
assert(not vim.tbl_contains(args,"resume") and not vim.tbl_contains(args,"fork") and not input:find("本文%d"))
answer(c,1)
key("3gg<CR>")
assert(read().active_session==3)
key("S")
assert(read().active_session==1)
vim.cmd.Labo()
vim.cmd.Labo()
key("<CR>3[")
assert(line():find("● メイン"))
key("4[3")
assert(line():find("● 音楽"))
local p=S.load(path)
assert(not pcall(R.rename,p,3,"音楽"))
assert(not pcall(R.complete,p,{mode="resume",index=1,id=a},b))
local stale=S.load(path)
R.rename(p,2,"更新")
assert(not pcall(R.rename,stale,2,"競合"))
assert(read().sessions[2].name=="更新")
print("sessions PASS")
