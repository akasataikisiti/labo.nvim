local api,fn=vim.api,vim.fn
local S=require("labo.store")
local AI=require("labo.ai")
local frames=require("labo.frames")
require("labo").setup({root=fn.tempname(),source_skills={"youtube-learning"},background=false})
local p=S.create("掲載テスト","video")
local dir="youtube/PVturGHt_4Y/frames/30-38-1fps/"
local src=p.path.."/sources/"..dir
local assets=p.path.."/articles/assets/"
fn.mkdir(src,"p")
local jpeg={"\255\216\255test","\255\217"}
for _,name in ipairs({"001.jpg","002.jpg","overview-002-007.jpg"}) do fn.writefile(jpeg,src..name,"b") end
local image="![確認]("..dir.."001.jpg)"
local example="~~~md\n![例]("..dir.."002.jpg)\n~~~"
local answer=table.concat({image,example,"![比較]("..dir.."overview-002-007.jpg)",image},"\n\n")
local lines=vim.deepcopy(S.init)
lines[7]="$youtube-learning 00:30の画面を確認してください"
fn.writefile(lines,S.file(p,1))
vim.system=function(_,opts,cb)
  assert(opts.cwd==p.path.."/sources")
  cb({code=0,stdout='{"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000001"}\n'..
    vim.json.encode({type="item.completed",item={type="agent_message",text=answer}})})
  return {}
end
vim.cmd.Labo()
api.nvim_feedkeys(api.nvim_replace_termcodes("<CR><C-s>",true,false,true),"mx",false)
assert(vim.wait(1000,function() return not AI.job end))
local saved=S.article(p,1).answer
local prefix="youtube-PVturGHt_4Y-30-38-1fps-"
assert(saved:find(example,1,true) and saved:find("![比較](assets/"..prefix.."overview-002-007.jpg)",1,true),saved)
assert(#fn.readdir(assets)==2)
assert(vim.deep_equal(fn.readfile(assets..prefix.."001.jpg","b"),jpeg))
assert(#fn.readdir(src)==3 and frames.attach(p,answer)==saved and frames.attach(p,saved)==saved)
local function unchanged(link)
  local img="![例]("..link..")"
  assert(frames.attach(p,img)==img)
end
unchanged(dir.."../001.jpg")
unchanged(dir.."missing.jpg")
unchanged("https://example.org/"..dir.."001.jpg")
fn.writefile({"keep"},assets..prefix.."001.jpg")
unchanged(dir.."001.jpg")
assert(fn.readfile(assets..prefix.."001.jpg")[1]=="keep")
assert(vim.uv.fs_symlink(src.."002.jpg",src.."003.jpg"))
unchanged(dir.."003.jpg")
assert(#fn.readdir(assets)==2)
print("frames PASS")
