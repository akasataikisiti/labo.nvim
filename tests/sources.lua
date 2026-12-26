local S=require("labo.store")
local AI=require("labo.ai")
local root=vim.fn.tempname()
require("labo").setup({background=false,root=root,source_skill="youtube-learning"})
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
assert(not input:find("回答スタイル"))
assert(cwd==src and vim.fn.isdirectory(src)==1)
assert(vim.tbl_contains(args,"workspace-write") and vim.tbl_contains(args,"sandbox_workspace_write.network_access=true"))
S.add(p,2,true,{"## 質問","続きを説明して","## 回答",""})
run(3)
assert(cwd==p.path and vim.tbl_contains(args,"resume") and vim.tbl_contains(args,"read-only") and not input:find("$youtube-learning",1,true))
run(2,"整形")
assert(cwd==p.path and vim.tbl_contains(args,"resume") and vim.tbl_contains(args,"read-only"))
require("labo").setup({background=false,root=root})
run(2)
assert(cwd==p.path and vim.tbl_contains(args,"resume") and vim.tbl_contains(args,"read-only"))
local function setup(skills)
  require("labo").setup({background=false,root=root,source_skills=skills,response={math=true}})
end
assert(not pcall(setup,"web-learning"))
assert(not pcall(setup,{"experiment"}))
assert(not pcall(setup,{"web-learning","bad name"}))
setup({"youtube-learning","web-learning","web-learning"})
assert(vim.deep_equal(AI.source_skills,{"youtube-learning","web-learning"}))
run(2)
assert(input:find("KaTeX") and not input:find("mermaid"))
assert(cwd==src and vim.tbl_contains(args,"workspace-write"))
local web=S.create("技術記事","web")
local url="https://example.org/guide"
vim.fn.writefile({"# やりたいこと","参照URL: "..url,"## 最初の質問","$web-learning","記事の要点は？","## 回答",""},S.file(web,1))
p=web
run(1)
assert(input:find("$...$",1,true) and input:find("$$",1,true))
assert(cwd==p.path.."/sources" and input:find(url,1,true) and input:find("$web-learning を使う",1,true))
assert(vim.tbl_contains(args,"workspace-write") and vim.tbl_contains(args,"sandbox_workspace_write.network_access=true"))
run(1,"修正")
assert(cwd==p.path and vim.tbl_contains(args,"read-only"))
for _,text in ipairs({"本文の途中 $web-learning 説明","$web-learning-other 質問","$web-learning","質問"}) do
  local id=S.add(p,1,false,{"## 引用","> $web-learning 引用","## 質問",text,"## 回答",""})
  run(id)
  assert(cwd==p.path and vim.tbl_contains(args,"read-only"))
  assert(not vim.tbl_contains(args,"sandbox_workspace_write.network_access=true"))
end
local function style(response) require("labo").setup({background=false,root=root,response=response}) end
for _,bad in ipairs({"bad",{math="yes"},{mermaid=1},{instructions={}}}) do
  assert(not pcall(style,bad))
end
style({mermaid=true,math=false})
run(1)
assert(input:find("```mermaid",1,true) and not input:find("KaTeX"))
style({instructions="  "})
run(1)
assert(not input:find("回答スタイル"))
style({instructions="要点を先に"})
run(1)
assert(input:find("要点を先に") and not input:find("mermaid"))
style(nil)
run(1)
assert(not input:find("回答スタイル"))
print("sources PASS")
