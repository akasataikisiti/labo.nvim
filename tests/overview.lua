local api,fn=vim.api,vim.fn
local root=fn.tempname()
local S=require("labo.store")
local P=require("labo.projects")
local ui=require("labo.ui")
vim.g.mapleader=" "
require("labo").setup({root=root,keys={zoom="=",continue="xr",branch="xb",memo="xe"}})
local function press(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false)
end
local function body() return table.concat(api.nvim_buf_get_lines(0,0,-1,false),"\n") end
local ref=root.."/ref"
fn.mkdir(ref,"p")
assert(vim.system({"git","init","-q",ref}):wait().code==0)
local function remote(value)
  assert(vim.system({"git","-C",ref,"config","remote.origin.url",value}):wait().code==0)
  assert(P.remote(ref)=="https://example.org/a/b",P.remote(ref))
end
remote("git@example.org:a/b.git")
remote("https://example-user@example.org/a/b.git?foo=bar")
local p=S.new("projects","試験",{"## 記録"})
vim.ui.input=function(opts,done)
  done(opts.completion=="dir" and ref or "最初の問い")
end
ui.open(p)
press("D4")
assert(body():find(ref,1,true) and body():find("https://example.org/a/b",1,true))
local w=api.nvim_win_get_width(0)
press("=")
assert(api.nvim_win_get_width(0)>w)
press("=")
require("labo.ai").run=function(prompt,cb)
  assert(prompt:find("LABO_SUMMARY"))
  cb("LABO learn next\nLABO_SUMMARY 例を検証する。\n回答本文")
end
press("xr<C-s>")
assert(S.meta(p).summary=="例を検証する。")
assert(select(2,S.dialogue(S.thread(p)[1]))=="回答本文")
press("14")
assert(body():find("例を検証する。"))
press("xe")
assert(body():find("最初のメモ"))
press("xe")
local called
package.loaded["telescope.builtin"]={
  find_files=function(opts) called="ff"; assert(opts.cwd==root) end,
  live_grep=function(opts) called="fr"; assert(opts.cwd==root) end,
}
press("<Space>ff")
assert(called=="ff" and body():find("例を検証する。"))
press("<Space>fr")
assert(called=="fr" and body():find("例を検証する。"))
ui.close()
assert(fn.maparg("<leader>fr","n")=="")
print("OVERVIEW PASS")
