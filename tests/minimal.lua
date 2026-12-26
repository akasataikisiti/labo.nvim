local api,fn=vim.api,vim.fn
local S=require("labo.store")
local AI=require("labo.ai")
local copied
vim.g.clipboard={name="test",copy={["+"]=function(l) copied=l[1] end,["*"]=function() end},
  paste={["+"]=function() return {{},"v"} end,["*"]=function() return {{},"v"} end}}
local root=fn.tempname()
local cwd=fn.getcwd()
vim.env.CODEX_HOME=fn.tempname()
fn.mkdir(vim.env.CODEX_HOME)
fn.writefile({'model = "demo"', 'model_reasoning_effort = "persistent"', 'service_tier = "priority"',
  '[profiles.other]', 'model = "ignored"'},vim.env.CODEX_HOME.."/config.toml")
vim.g.maplocalleader=","
require("labo").setup({background=false,root=root,prefix="s",models={{label="Test",id="test-model",effort="low"},{label="Test",id="test-model",effort="medium"}}})
local function key(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false)
end
local function set(i,text) api.nvim_buf_set_lines(0,i-1,i,false,{text}) end
local function lines() return api.nvim_buf_get_lines(0,0,-1,false) end
local result,input,args
local system=vim.system
vim.system=function(cmd,opts,cb)
  if cmd[1]~="codex" then return system(cmd,opts,cb) end
  args,input,result=cmd,opts.stdin,cb
  return {kill=function() result({code=15}) end}
end
local function answer(text)
  assert(AI.job)
  assert(vim.tbl_contains(args,"--json"))
  local n=AI.job.revision and 999 or AI.job.id
  local previous=AI.job.p.sessions.sessions[1].total or {}
  result({code=0,stdout=table.concat({
    vim.json.encode({type="thread.started",thread_id="00000000-0000-0000-0000-000000000001"}),
    vim.json.encode({type="item.completed",item={type="agent_message",text="進捗"}}),
    vim.json.encode({type="item.completed",item={type="agent_message",text=text}}),
    vim.json.encode({type="turn.completed",usage={input_tokens=(previous.input_tokens or 0)+n*100,output_tokens=(previous.output_tokens or 0)+n,cached_input_tokens=(previous.cached_input_tokens or 0)+50}})
  },"\n")})
  assert(vim.wait(500,function() return not AI.job end))
end
local choice=2
vim.ui.select=function(items,_,cb) cb(items[choice],choice) end
local names={"音の研究","sound"}
vim.ui.input=function(_,cb) cb(table.remove(names,1)) end
vim.cmd.Labo()
key("3")
local settings=api.nvim_get_current_buf()
local function panel() return table.concat(api.nvim_buf_get_lines(settings,0,-1,false)," ") end
assert(panel():match("demo.*persistent.*Fast"),panel())
key("1")
key("n")
local p=root.."/labs/sound"
assert(fn.getcwd()==p,fn.getcwd())
assert(fn.maparg("q","n")=="")
assert(vim.g.maplocalleader=="," and fn.maparg(",m","n")=="")
local before=lines()
key("s")
assert(vim.deep_equal(before,lines()) and not vim.bo.modified)
set(4,"実験ディレクトリ: /tmp/work")
set(7,"初回")
key("ys")
assert(fn.getreg('"')=="")
key("<C-s>")
assert(input and input:find("初回") and not input:find("/tmp/work"))
key("3]")
assert(panel()=="記録なし")
answer("周波数とは")
assert(panel():match("入力  100 出力  1 合計  101"),panel())
key("4")
key("ys")
assert(fn.getreg('"')=="/tmp/work" and copied=="/tmp/work")
key("GVtb")
assert(lines()[4]=="> 周波数とは",vim.inspect(lines()))
set(2,"引用テスト")
set(#lines(),"分岐の質問")
assert(#S.load(p).a==1)
key("<C-s>")
assert(input:find("> 周波数とは"))
answer("枝の答え")
assert(panel():match("入力  200 出力  2 合計  202"))
assert(fn.expand("%:t")==S.load(p).a[2].file)
key("[")
assert(panel():find("合計  101"))
key("3[4")
assert(panel():find("persistent"))
key("sm")
key("ta")
set(#lines(),"本線の質問")
key("<C-s>")
assert(not input:find("枝の答え") and vim.tbl_contains(args,"test-model"))
assert(vim.tbl_contains(args,'model_reasoning_effort="low"'))
assert(panel():match("test%-model.*low.*Fast"),panel())
choice=3
key("sm")
assert(panel():match("medium.*処理中.*low"),panel())
answer("本線の答え")
assert(not panel():find("処理中"))
choice=3
key("sm")
choice=2
key("{")
assert(lines()[2]=="引用テスト")
key("}")
key("sr")
set(1,"整形")
key("<CR>")
assert(input:find("整形"))
assert(vim.tbl_contains(args,'model_reasoning_effort="medium"'))
answer("整形済み")
key("<CR>")
assert(S.article(S.load(p),3).answer=="整形済み")
assert(S.load(p).a[3].usage.input_tokens==300)
key("te")
key("n")
set(1,"memo")
key("<Esc>")
key("tb")
assert(lines()[1]=="## タイトル")
key("q")
key("<C-w>w")
if lines()[1]~="memo" then
  for _,w in ipairs(api.nvim_list_wins()) do
    if api.nvim_buf_get_name(api.nvim_win_get_buf(w)):match("memo_1.md$") then api.nvim_set_current_win(w) end
  end
end
assert(lines()[1]=="memo")
vim.cmd("silent write")
key("<BS>")
key("d")
assert(#S.memos(S.load(p))==0)
key("q")
key("ta")
set(#lines(),"中断の質問")
key("<C-s>")
key("sx")
assert(vim.wait(500,function() return not AI.job end))
assert(#S.load(p).a==4 and not S.load(p).a[4].usage)
key("]")
key("<C-s>")
vim.cmd.Labo()
assert(AI.job and not AI.job.cancelled)
assert(fn.getcwd()==cwd)
answer("バックグラウンド")
assert(S.load(p).a[4].usage.output_tokens==4)
assert(S.article(S.load(p),4).answer=="バックグラウンド")
vim.cmd.Labo()
key("X")
assert(#S.list()==0 and #S.list(true)==1)
choice=1
key("U")
assert(#S.list()==1)
key("<CR>")
key("<C-w>2")
key("s")
assert(lines()[3]:find("3 ") and lines()[4]:find("4 "))
key("<CR>")
key("tb")
set(#lines(),"別のプロジェクトを開く")
key("<C-s>")
key("<C-w>1")
names={"別件","another"}
key("n")
assert(fn.getcwd()==root.."/labs/another")
local current=api.nvim_buf_get_name(0)
answer("元のプロジェクトに保存")
assert(S.article(S.load(p),5).answer=="元のプロジェクトに保存")
assert(api.nvim_buf_get_name(0)==current and fn.getcwd()==root.."/labs/another")
set(7,"競合")
key("<C-s>")
set(7,"送信後に変更")
answer("競合保存しない")
assert(S.article(S.load(root.."/labs/another"),1).answer=="")
key("q")
assert(lines()[7]=="送信後に変更")
vim.cmd("silent write")
key("<C-w>1")
key("q")
assert(fn.getcwd()==cwd)
print("PASS")
