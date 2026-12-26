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

-- Simulate a checkout containing only the tracked files.
local copy=S.labs.."/checkout"
vim.fn.mkdir(copy.."/articles","p")
for _,file in ipairs({"project.json","sessions.json","articles/init.md"}) do
  assert(vim.uv.fs_copyfile(another.path.."/"..file,copy.."/"..file))
end
assert(#S.list()==2)
for _,sub in ipairs({"/memo","/articles/assets"}) do
  assert(vim.uv.fs_lstat(copy..sub).type=="directory")
end
local restored=S.load(copy)
assert(vim.deep_equal(restored.raw,another.raw) and vim.deep_equal(restored.sessionRaw,another.sessionRaw))
assert(#S.memos(restored)==0 and not vim.uv.fs_stat(copy.."/sources"))
local memo=S.memos(restored,true)
vim.fn.writefile({"keep"},memo)
assert(S.memos(S.load(copy))[1]==memo and S.read(memo)[1]=="keep")

-- Missing article storage or a link in place of a directory is not an empty checkout.
local bad=S.labs.."/invalid"
vim.fn.mkdir(bad)
assert(vim.uv.fs_copyfile(another.path.."/project.json",bad.."/project.json"))
assert(not pcall(S.load,bad) and not vim.uv.fs_stat(bad.."/articles"))
vim.fn.mkdir(bad.."/articles")
assert(vim.uv.fs_symlink(outside,bad.."/memo"))
assert(not pcall(S.load,bad))
print("storage PASS")
