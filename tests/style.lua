local api,fn=vim.api,vim.fn
local S=require("labo.store")
local D=require("labo.style")
local ui=require("labo.ui")
local function press(k)
  api.nvim_feedkeys(api.nvim_replace_termcodes(k,true,false,true),"mx",false)
end
local root=fn.tempname()
require("labo").setup({root=root,experiments=root.."/experiments"})
local title=string.rep("動画の自動生成と音声合成",8)
local path=S.capture("https://youtu.be/example",title)
local parent=S.record(path,"Remotionの仕組み","最初の回答","Test")
local child=S.record(path,"50% の速度","## 回答\n**速度** と `fps`","Test",parent)
S.record(path,"音声","音声の回答","Test",parent)
local original=S.read(path)
for _,width in ipairs({52,80,100,150}) do
  vim.o.columns=width
  vim.o.lines=width==52 and 16 or 34
  ui.open(path)
  assert(fn.strdisplaywidth(D.fit(title,width))<=width)
  for _,w in ipairs(api.nvim_list_wins()) do
    local cfg=api.nvim_win_get_config(w)
    if cfg.relative~="" then
      for _,key in ipairs({"title","footer"}) do
        assert(fn.strdisplaywidth(cfg[key][1][1])<=cfg.width,vim.inspect(cfg))
      end
    end
  end
  press("R")
  press("[")
  local bar=api.nvim_eval_statusline(vim.wo.winbar,{winid=api.nvim_get_current_win(),use_winbar=true}).str
  assert(bar:find("50%%") and bar:find("q 戻る"),bar)
  assert(#api.nvim_buf_get_extmarks(0,D.ns,0,-1,{})>=5)
  local count=#api.nvim_list_wins()
  press("gt")
  assert(#api.nvim_list_wins()==count+(width==52 and 1 or 2))
  press("ggza")
  assert(fn.foldclosedend(1)==3)
  press("za")
  assert(fn.foldclosed(1)==-1)
  press("q")
  assert(#api.nvim_list_wins()==count)
  press("q")
  ui.close()
  assert(#api.nvim_list_wins()==1)
end
assert(vim.deep_equal(original,S.read(path)))
assert(S.dialogue(child)=="50% の速度")
D.icons=false
ui.open(path)
assert(api.nvim_get_current_line()==" [YouTube] "..title)
ui.close()
vim.cmd("colorscheme default")
assert(fn.hlexists("LaboFocus")==1)
print("STYLE PASS")
