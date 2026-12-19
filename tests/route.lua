local api,fn=vim.api,vim.fn
local S=require("labo.store")
local R=require("labo.route")
local ui=require("labo.ui")
local root=fn.tempname()
require("labo").setup({root=root,experiments=root.."/dev"})
local function press(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false)
end
local function lines() return table.concat(api.nvim_buf_get_lines(0,0,-1,false),"\n") end
local question,answer,run="動画の実験"
vim.ui.input=function(_,cb) cb(question) end
local url="https://youtu.be/test"..vim.uv.hrtime()
local system=vim.system
vim.system=function(args,opts,cb)
  assert(args[1]=="python3")
  cb({code=0,stdout=vim.json.encode({title="デモ",site="YouTube",author="作者",url=url,
    duration=100,language="ja",captions={{3,"動画の字幕テスト"}},chapters={},description="サンプル"})})
  return {}
end
local ai=require("labo.ai")
ai.run=function(prompt,cb,opts)
  run=opts
  cb(answer)
end
vim.cmd("LaboAsk "..url.." 概要を知りたい")
assert(vim.wait(1000,function() return lines():find("動画の字幕テスト") end))
vim.system=system
local p=S.list("projects")[1]
assert(#S.thread(p)==0)
answer="LABO video next\n字幕の説明"
press("<C-s>")
local first=S.thread(p)[1]
assert(R.meta(first).mode=="video" and run.summary)
assert(select(2,S.dialogue(first))=="字幕の説明")
assert(api.nvim_get_current_line():find("%[映%]"))
local function ask(q,reply,key)
  question=q; answer=reply
  press(key or "a")
  local prompt=lines()
  press("<C-s>")
  local turns=S.thread(p)
  return turns[#turns],prompt
end
local learn=ask("fps とは？","LABO learn next\nフレームの説明")
assert(S.parent(learn)==first)
local aside=ask("ところで、音声は？","LABO learn next\n寄り道だけの回答")
assert(S.parent(aside)==learn and R.meta(aside).edge=="aside")
assert(lines():find("↳"))
local sub=ask("もっと詳しく","LABO learn next\n脇道の続き")
assert(S.parent(sub)==aside)
S.update(p,{dir=root.."/dev"})
fn.mkdir(root.."/dev","p")
local dev,prompt=ask("本題に戻って字幕を実装したい","LABO dev next\nコード例")
assert(S.parent(dev)==learn and run.cwd==root.."/dev")
assert(prompt:find("字幕の説明") and prompt:find("フレームの説明"))
assert(not prompt:find("寄り道だけの回答") and not prompt:find("脇道の続き"))
press("h")
assert(api.nvim_get_current_line():find("fps"))
local other=ask("別の例","ヘッダなしの回答","b")
assert(S.parent(other)==learn and R.meta(other).edge=="aside")
assert(select(2,S.dialogue(other))=="ヘッダなしの回答")
local fresh,context=ask("改めて調査","LABO research next\n別件","N")
assert(not S.parent(fresh) and not context:find("ヘッダなしの回答"))
local auto=ask("この件は？","LABO notes aside\nまとめ")
assert(R.meta(auto).edge=="aside" and R.meta(auto).mode=="notes")
press("<CR>");assert(lines():find("まとめ"))
press("<Esc>");assert(api.nvim_get_current_line():find("この件は"))
press("2");assert(lines():find("概要を知りたい"))
press("3");assert(lines():find("字幕を実装"))
ui.close()
assert(R.plan(p,"by the way, test",dev).edge=="aside")
assert(R.plan(p,"学習ノートにまとめて",dev).mode=="notes")
assert(R.plan(p,"この動画を自分で再現したい",first).mode=="dev")
assert(R.plan(p,"詳しく",dev).mode=="dev")
print("ROUTE PASS")
