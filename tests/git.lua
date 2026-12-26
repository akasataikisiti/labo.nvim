local api,fn=vim.api,vim.fn
local S=require("labo.store")
local Git=require("labo.git")
local AI=require("labo.ai")
local root=fn.tempname().." wiki [test]"
local opts={enabled=true,auto_commit={before_revision=true,after_answer=true,before_delete=true}}
require("labo").setup({root=root,prefix="s",background=false,git=opts})
assert(not Git.available())
vim.env.GIT_CONFIG_GLOBAL="/dev/null"
vim.env.GIT_CONFIG_NOSYSTEM="1"
vim.env.GIT_AUTHOR_NAME="Test"
vim.env.GIT_COMMITTER_NAME="Test"
vim.env.GIT_AUTHOR_EMAIL="test@example.org"
vim.env.GIT_COMMITTER_EMAIL="test@example.org"
local function git(...)
  local r=vim.system({"git","-C",root,...}):wait()
  assert(r.code==0,r.stderr)
  return vim.trim(r.stdout)
end
fn.mkdir(root,"p")
git("init","-q")
Git.setup()
assert(not Git.available())
Git.setup(opts)
fn.writefile({"sessions.json"},root.."/.gitignore")
git("add",".gitignore")
local p=S.create("test","demo")
local file=S.file(p,1)
fn.writefile({"# やりたいこと","## 最初の質問","質問","## 回答","旧回答"},file)
assert(Git.dirty()[p.path])
local moved=false
vim.keymap.set("n","sh",function() moved=true end)
local system=vim.system
local result
vim.system=function(cmd,o,cb)
  if cmd[1]~="codex" then return system(cmd,o,cb) end
  result=cb
  return {}
end
local function key(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false)
end
vim.cmd.Labo()
assert(api.nvim_get_current_line():find(" *",1,true))
key("<CR>")
key("4")
key("sh")
assert(moved and fn.maparg("sd","n")=="")
key("sr")
api.nvim_buf_set_lines(0,0,-1,false,{"詳しく"})
key("<CR>")
result({code=0,stdout='{"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000001"}\n{"type":"item.completed","item":{"type":"agent_message","text":"新回答"}}'})
assert(vim.wait(1000,function() return not AI.job end))
key("d")
assert(vim.bo.filetype=="diff")
key("q")
assert(git("ls-files")==".gitignore")
key("<CR>")
assert(git("show","HEAD~:labs/demo/articles/init.md"):find("旧回答",1,true))
assert(git("show","HEAD:labs/demo/articles/init.md"):find("新回答",1,true))
assert(not Git.dirty()[p.path])
assert(not Git.afterAnswer(p,1))
assert(git("rev-list","--count","HEAD")=="2")
assert(git("diff","--cached","--name-only")==".gitignore")
api.nvim_buf_set_lines(0,-2,-1,false,{"手動編集"})
vim.cmd.write()
git("add",file)
assert(not pcall(Git.beforeRevision,p,1))
assert(Git.afterAnswer(p,1))
assert(git("rev-list","--count","HEAD")=="2")
local memo=p.path.."/memo/test [1].md"
fn.writefile({"memo"},memo)
Git.beforeDelete(p,memo)
assert(git("show","HEAD:labs/demo/memo/test [1].md")=="memo")
assert(git("diff","--cached","--name-only")==".gitignore\nlabs/demo/articles/init.md")
print("git OK")
