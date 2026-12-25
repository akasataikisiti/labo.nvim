local api,fn,uv=vim.api,vim.fn,vim.uv
local S=require("labo.store")
local R=require("labo.sessions")
local AI=require("labo.ai")
require("labo").setup({root=fn.tempname(),prefix="s"})
local p=S.create("実験","test")
local work,other=fn.tempname().." ' 開発",fn.tempname()
fn.mkdir(work)
fn.mkdir(other)
local function read() return S.load(p.path).sessions end
local file=S.file(p,1)
assert(not pcall(R.create,p,"未設定",nil,"experiment"))
local lines=vim.deepcopy(S.init)
lines[4]="実験ディレクトリ: "..work
lines[7]="仕様"
lines[9]="親回答"
fn.writefile(lines,file)
local link=fn.tempname()
assert(uv.fs_symlink(p.path,link))
for _,path in ipairs({"","relative",work.."/missing",file,p.path,S.root,link}) do
  assert(not pcall(R.create,p,"不正",nil,"custom",path),path)
end
assert(#read().sessions==1)
local choice,name,custom=nil,"実装",work.."/missing"
vim.ui.input=function(opts,cb) cb(opts.completion=="dir" and custom or name) end
vim.ui.select=function(items,_,cb)
  assert(#items==3 and items[2]:find(work,1,true))
  cb(items[choice],choice)
end
local cmd,opts,done
vim.system=function(args,options,cb)
  cmd,opts,done=args,options,cb
  return {}
end
local function key(k) api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false) end
local function check(path,mode)
  assert(AI.job and opts.cwd==path and cmd[4]==path and cmd[6]==mode)
  if mode=="workspace-write" then
    assert(vim.tbl_contains(cmd,"sandbox_workspace_write.network_access=false"))
    assert(opts.stdin:find(path,1,true))
  end
end
local a="00000000-0000-0000-0000-000000000001"
local function answer(id)
  done({code=0,stdout=vim.json.encode({type="thread.started",thread_id=id}).."\n"..
    vim.json.encode({type="item.completed",item={type="agent_message",text="完了"}})})
  assert(vim.wait(500,function() return not AI.job end))
end
local function question()
  api.nvim_buf_set_lines(0,-2,-1,false,{"$experiment 実装してください"})
  key("<C-s>")
end
vim.cmd.Labo()
key("<CR>tb")
local draft=api.nvim_get_current_buf()
question()
assert(not cmd and api.nvim_get_current_buf()==draft and not S.load(p.path).a[2])
key("3[n")
assert(#read().sessions==1)
choice=3
key("n")
assert(#read().sessions==1 and not uv.fs_stat(custom))
choice=2
key("n5")
assert(api.nvim_get_current_buf()==draft and read().sessions[2].cwd==work)
key("<C-s>")
check(work,"workspace-write")
assert(opts.stdin:find(file,1,true) and not vim.tbl_contains(cmd,"resume"))
answer(a)
assert(R.command(S.load(p.path),2):find(fn.shellescape(work),1,true))
assert(vim.deep_equal(lines,fn.readfile(file)))
vim.cmd.Labo()
vim.cmd.Labo()
key("<CR>sa")
api.nvim_buf_set_lines(0,0,-1,false,{"進捗は？"})
key("<CR>")
check(work,"read-only")
assert(vim.tbl_contains(cmd,"resume") and cmd[#cmd-1]==a)
answer(a)
choice,name,custom=3,"別の実装",other
key("3[f4tb")
question()
check(other,"workspace-write")
assert(vim.tbl_contains(cmd,"fork") and cmd[#cmd-1]==a)
assert(opts.stdin:find(S.file(S.load(p.path),2),1,true))
answer("00000000-0000-0000-0000-000000000002")
assert(uv.fs_rename(other,other.."-moved"))
key("tb")
draft=api.nvim_get_current_buf()
question()
assert(not AI.job and api.nvim_get_current_buf()==draft and not S.load(p.path).a[4])
assert(uv.fs_symlink(work,other))
assert(not pcall(R.cwd,S.load(p.path),3,true))
print("experiment PASS")
