local api,fn=vim.api,vim.fn
local S=require("labo.store")
local R=require("labo.sessions")
require("labo").setup({root=fn.tempname(),prefix="s",default_model={id="demo-model",effort="high"}})
local p=S.create("実験","demo")
local work=fn.tempname().." 開発"
fn.mkdir(work)
local lines=vim.deepcopy(S.init)
lines[4]="実験ディレクトリ: "..work
lines[7]="起点の質問"
lines[9]="完了"
fn.writefile(lines,S.file(p,1))
R.prepare(p,1,1)
R.create(p,"開発",nil,"experiment",nil,"auto_review")
for i=2,32 do
  local id=S.add(p,1,false,{"## タイトル","実装計画 "..i,"## 質問","テスト","## 回答","完了"})
  R.prepare(p,id,2)
end
R.create(p,"未送信",nil,"custom",work)
local function key(k) api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false) end
local function info()
  for _,w in ipairs(api.nvim_list_wins()) do
    if vim.inspect(api.nvim_win_get_config(w).title):find("セッション詳細") then
      local b=api.nvim_win_get_buf(w)
      assert(not vim.bo[b].modifiable)
      return table.concat(api.nvim_buf_get_lines(b,0,-1,false),"\n"),w
    end
  end
end
vim.cmd.Labo()
key("<CR>")
local article=api.nvim_get_current_buf()
api.nvim_buf_set_lines(article,1,2,false,{"編集中"})
api.nvim_win_set_cursor(0,{2,0})
key("3[gg<CR>")
local text=assert(info())
assert(text:find("demo%-model") and text:find("high") and text:find("速度"))
assert(text:find(p.path,1,true) and text:find("対象外"))
assert(text:find("#01  起点の質問") and not text:find("実装計画"))
key("j<CR>")
local w
text,w=info()
assert(text:find(work,1,true) and text:find("AI 自動審査"))
assert(text:find("関連記事  31 件") and text:find("#32  実装計画 32") and not text:find("起点の質問"))
assert(S.load(p.path).sessions.active_session==2)
key("<C-d>")
assert(api.nvim_win_get_cursor(w)[1]>1)
key("<C-u>j<CR>")
text=assert(info())
assert(text:find("手動承認") and text:find("まだ記事がありません"))
key("<Esc>")
assert(not info())
key("<CR>4")
assert(not info() and api.nvim_get_current_buf()==article and vim.bo.modified)
assert(api.nvim_get_current_line()=="編集中")
vim.cmd("silent write")
key("tb")
local draft=api.nvim_get_current_buf()
api.nvim_buf_set_lines(draft,-2,-1,false,{"下書き"})
key("3gg<CR>")
assert(info())
key("5")
assert(not info() and api.nvim_get_current_buf()==draft and api.nvim_get_current_line()=="下書き")
print("session info PASS")
