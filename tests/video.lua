local api=vim.api
local fn=vim.fn
local S=require("labo.store")
local ui=require("labo.ui")
local video=require("labo.video")
local ai=require("labo.ai")
S.init({root=fn.tempname()})
local function press(k) api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false) end
local function text() return table.concat(api.nvim_buf_get_lines(0,0,-1,false),"\n") end
local url="https://youtu.be/test"..vim.uv.hrtime()
local item=S.capture(url,"音楽")
assert(video.url(item)==url)
assert(not video.url(S.capture("https://example.org/sample","別の資料")))
local system=vim.system
local opened
vim.ui.open=function(value) opened=value end
local called=0
local function mock(args,opts,cb)
  if args[1]=="python3" then
    local result
    if args[3]=="quick" then
      called=called+1
      result={url=args[4],title="デモ",author="投稿者",site="YouTube",duration=180,
        language="ja",captions={{7,"音の強さ"}},description="資料",chapters={{65,"音の章"}}}
    else
      result={{5,"/tmp/test.jpg"},{8,"/tmp/test2.jpg"}}
    end
    cb({code=0,stdout=vim.json.encode(result)})
  else
    assert(args[1]=="codex" and opts.stdin:find("音の強さ"))
    if opts.stdin:find("静止画") then
      assert(vim.tbl_contains(args,"/tmp/test2.jpg") and vim.tbl_contains(args,"/tmp/test.jpg"))
    end
    cb({code=0,stdout="要約の本文"})
  end
  return {}
end
vim.system=mock
ui.open(item)
press("V")
assert(vim.wait(1200,function() return text():find("音の章") end))
press("t")
assert(text():find("00:07  音の強さ"))
press("o")
assert(opened==url.."?t=7s")
press("r")
press("w")
assert(#S.list("videos")==1)
press("s")
assert(text():find("音の強さ"))
press("q")
assert(#S.thread(item)==0)
press("s")
press("<C-s>")
assert(vim.wait(1000,function() return text():find("要約の本文") end))
press("q")
press("V")
assert(text():find("保存済み") and called==1,vim.inspect({text(),called,S.thread(item),fn.maparg("V","n"),api.nvim_list_wins()}))
vim.ui.input=function(_,cb) cb("/tmp/test.mp4") end
press("l")
assert(vim.wait(1000,function() return text():find("画像を確認") end))
press("g")
assert(text():find("静止画"))
press("<C-s>")
assert(vim.wait(1000,function() return #S.thread(item)==2 end))
press("q")
assert(ai.prompt(item,"質問"):find("音の強さ"))
ui.close()
local x="https://x.com/example/status/"..vim.uv.hrtime()
local values={"Xの分析",x,"X 投稿"}
vim.ui.input=function(_,cb) cb(table.remove(values,1)) end
fn.getreg=function() return "" end
ui.capture()
assert(vim.wait(1000,function() return text():find("音の章") end))
press("q")
ui.close()
vim.system=system
print("VIDEO PASS")
