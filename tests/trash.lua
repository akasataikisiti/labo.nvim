local fn=vim.fn
local S=require("labo.store")
local T=require("labo.trash")
local root=fn.tempname()
require("labo").setup({root=root})
local work=root.."/work"
fn.mkdir(work,"p")
fn.writefile({"keep"},work.."/code")
local p=S.project(work,"test")
S.update(p,{favorite=true})
local other=S.new("projects","other",{})
local shared=S.new("knowledge","shared",{S.link(p),S.link(other)})
local note=S.new("knowledge","note",{S.link(p)})
local turn=S.record(p,"q","a","test")
local dev=S.record(p,"q","a","test",nil,nil,nil,"development")
local q=S.new("questions","test",{"出典 "..vim.fs.relpath(root,turn)})
fn.mkdir(root.."/videos")
local video=S.new("videos","video",{S.link(p)})
local dir=require("labo.memos").dir(p)
fn.mkdir(dir,"p")
local memo=dir.."/memo_1.md"
fn.writefile({"memo"},memo)
local files={p,note,turn,dev,q,video,memo,S.metadata(p)}
local original={}
for _,f in ipairs(files) do original[f]=fn.readfile(f) end
local ui=require("labo.ui")
ui.open(p)
local function press(key,index)
  vim.ui.select=function(items,opts,cb) cb(items[index],index) end
  vim.api.nvim_feedkeys(key,"mx",false)
end
press("X",1)
assert(#T.list()==0 and fn.filereadable(p)==1)
press("X",2)
for _,f in ipairs(files) do assert(fn.filereadable(f)==0,f) end
assert(fn.filereadable(shared)==1 and fn.filereadable(other)==1)
assert(fn.readfile(work.."/code")[1]=="keep")
press("U",1)
for _,f in ipairs(files) do assert(vim.deep_equal(fn.readfile(f),original[f]),f) end
assert(#T.list()==0)
ui.close()
T.remove(p)
fn.writefile({"keep"},memo)
assert(not pcall(T.restore,T.list()[1]))
assert(fn.readfile(memo)[1]=="keep" and fn.filereadable(p)==0)
local single=fn.tempname()
S.init({root=single})
local last=S.new("projects","last",{})
local old=single.."/conversations/20261222-123456-9446e+14.md"
fn.writefile({"# old"},old)
S.append(last,{S.link(old,"会話 old")})
ui.open(last)
press("X",2)
assert(#S.list("projects")==0 and fn.filereadable(old)==0)
press("U",1)
assert(fn.filereadable(last)==1 and fn.filereadable(old)==1)
ui.close()
