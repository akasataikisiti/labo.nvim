local S=require("labo.store")
local AI=require("labo.ai")
local root=vim.fn.tempname()
require("labo").setup({root=root,source_skill="youtube-learning"})
local p=S.create("動画","video")
local src=p.path.."/sources"
local question="$youtube-learning 参照URLの動画を要約して"
S.add(p,1,true,{"## 質問",question,"## 回答",""})
local args,input,cwd
vim.system=function(cmd,opts,cb)
  args,input,cwd=cmd,opts.stdin,opts.cwd
  cb({code=0,stdout='{"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000001"}\n'..vim.json.encode({type="item.completed",item={type="agent_message",text="ok"}})})
  return {}
end
local function run(id,revision)
  AI.run(p,id,nil,revision,function(_,answer) assert(answer=="ok") end)
  assert(vim.wait(500,function() return not AI.job end))
end
run(2)
assert(cwd==src and vim.fn.isdirectory(src)==1)
assert(vim.tbl_contains(args,"workspace-write") and vim.tbl_contains(args,"sandbox_workspace_write.network_access=true"))
S.add(p,2,true,{"## 質問","続きを説明して","## 回答",""})
run(3)
assert(cwd==p.path and vim.tbl_contains(args,"resume") and vim.tbl_contains(args,"read-only") and not input:find("$youtube-learning",1,true))
run(2,"整形")
assert(cwd==p.path and vim.tbl_contains(args,"resume") and vim.tbl_contains(args,"read-only"))
AI.source_skill=nil
run(2)
assert(cwd==p.path and vim.tbl_contains(args,"resume") and vim.tbl_contains(args,"read-only"))
print("sources PASS")
