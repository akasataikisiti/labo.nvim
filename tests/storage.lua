local S=require("labo.store")
local root=vim.fn.tempname()
S.setup(root)
for _,folder in ipairs({"..",".","/tmp","a/b",""}) do
  assert(not pcall(S.create,"bad",folder))
end
local p=S.create("日本語","example")
assert(not pcall(S.create,"duplicate","example"))
local stale=S.load(p.path)
local lines={"## タイトル","","## 引用","> ## 回答","## 質問","なぜ？","## 回答","first","## 回答","second"}
S.add(p,1,true,lines)
assert(not pcall(S.add,stale,1,false,lines))
assert(not pcall(S.add,p,1,true,lines))
S.add(p,1,false,lines)
assert(S.article(p,2).answer=="first\n## 回答\nsecond")
local file=S.file(p,1)
local init=vim.deepcopy(S.init)
init[4]="実験ディレクトリ: "..p.path.."/articles"
vim.fn.writefile(init,file)
assert(not pcall(S.move,p,false))
init[4]="実験ディレクトリ: "..p.path
vim.fn.writefile(init,file)
assert(not pcall(S.move,p,false))
local outside=root.."/work"
vim.fn.mkdir(outside)
vim.fn.writefile({"keep"},outside.."/source")
init[4]="実験ディレクトリ: "..outside
vim.fn.writefile(init,file)
local old=S.move(p,false)
local another=S.create("別","example")
assert(not pcall(S.move,S.load(old),true))
assert(S.load(another.path).name=="別")
assert(vim.fn.readfile(outside.."/source")[1]=="keep")
print("storage PASS")
