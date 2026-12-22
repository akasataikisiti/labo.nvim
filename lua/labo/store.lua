local M = {}
local fn = vim.fn

function M.init(opts)
  M.root = vim.fs.normalize(opts.root or "~/labo_wiki")
  if fn.filereadable(M.root.."/v2/.labo-projects-v2")==1 then
    M.root=M.root.."/v2"
  end
  M.experiments = vim.fs.normalize(opts.experiments or "~/ai_work/labo-experiments")
  for _, dir in ipairs({".projects","projects","knowledge","conversations","templates","questions"}) do
    fn.mkdir(M.root .. "/" .. dir, "p")
  end
end

function M.read(path)
  local b = fn.bufnr(path)
  if b > 0 and vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified then
    return vim.api.nvim_buf_get_lines(b,0,-1,false)
  end
  return fn.filereadable(path)==1 and fn.readfile(path) or {}
end

function M.new(group,title,lines)
  local id = os.date("%Y%m%d-%H%M%S-") .. string.format("%.0f",vim.uv.hrtime())
  local path = M.root .. "/" .. group .. "/" .. id .. ".md"
  local data = {"# "..title,"","作成 "..os.date("%F %R"),""}
  for _,line in ipairs(lines) do vim.list_extend(data,vim.split(line,"\n",{plain=true})) end
  assert(fn.filereadable(path)==0 and fn.writefile(data,path)==0,"保存失敗: "..path)
  return path
end

function M.title(path)
  return ((M.read(path)[1] or fn.fnamemodify(path,":t:r")):gsub("^#%s*",""))
end

function M.link(path,label)
  return "["..(label or M.title(path)):gsub("[%[%]]","").."](../"..vim.fs.relpath(M.root,path)..")"
end

function M.append(path,lines)
  local b = fn.bufnr(path)
  if b>0 and vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified then
    require("labo.style").notify("編集中のノートに追記しました。:w で保存してください")
    vim.api.nvim_buf_set_lines(b,-1,-1,false,lines)
  else
    assert(fn.writefile(lines,path,"a")==0)
    if b>0 then vim.cmd("checktime "..b) end
  end
end

function M.list(group)
  local paths = fn.globpath(M.root,group.."/*.md",false,true)
  table.sort(paths,function(a,b)
    local x,y=fn.getftime(a),fn.getftime(b)
    return x>y or (x==y and a>b)
  end)
  return paths
end

function M.capture(url,title,name)
  local host=url:match("^https?://([^/]+)") or ""
  local source=host:gsub("^www%.","")
  return M.new("projects",name or (title~="" and title or url),{
    "出典 "..source,"",url,"","## 分かりたいこと",title,"",
    "## 記録"})
end

function M.project(dir,name)
  dir=vim.fs.normalize(dir)
  assert(fn.isdirectory(dir)==1,"ディレクトリがありません")
  for _,p in ipairs(M.list("projects")) do
    if M.dir(p)==dir and (not name or M.title(p)==name) then return p end
  end
  return M.new("projects",name or vim.fs.basename(dir),{"場所 "..dir,"","## 作業記録"})
end

function M.metadata(path)
  return M.root.."/.projects/"..fn.sha256(vim.fs.relpath(M.root,path))..".json"
end

function M.meta(path)
  local file=M.metadata(path)
  if fn.filereadable(file)==0 then return {} end
  return vim.json.decode(table.concat(fn.readfile(file),""))
end

function M.update(path,fields)
  local m=M.meta(path)
  for key,value in pairs(fields) do m[key]=value end
  local file=M.metadata(path)
  local temp=file.."."..vim.uv.hrtime()
  assert(fn.writefile({vim.json.encode(m)},temp)==0)
  assert(vim.uv.fs_rename(temp,file))
end

function M.find_project(file)
  local best,depth=nil,-1
  local last=M.read(M.root.."/.last")[1]
  for _,p in ipairs(M.list("projects")) do
    local dir=M.dir(p)
    if dir and vim.fs.relpath(dir,file) and (#dir>depth or #dir==depth and p==last) then
      best,depth=p,#dir
    end
  end
  return best
end

function M.dir(path)
  local dir=M.meta(path).dir
  if dir~=nil then return dir or nil end
  for _,l in ipairs(M.read(path)) do
    local d=l:match("^場所 (.+)$")
    if d then return d end
  end
end

function M.checkpoint(path,nextstep,source)
  local lines={"","### "..os.date("%F %R"),"次の一手 "..nextstep}
  local dir=M.dir(path)
  if dir and fn.isdirectory(dir)==1 then
    if source and vim.fs.relpath(dir,source) then
      table.insert(lines,"作業場所 "..dir)
      table.insert(lines,"ファイル "..vim.fs.relpath(dir,source))
    end
    if fn.executable("git")==1 then
      local git=vim.system({"git","--no-optional-locks","-C",dir,"status","-sb"},{text=true}):wait(1500)
      if git.code==0 then
        for i,s in ipairs(vim.split(git.stdout,"\n",{trimempty=true})) do
          if i>12 then break end
          table.insert(lines,"    "..s)
        end
      end
    end
  end
  M.append(path,lines)
end

function M.stream(turn)
  if turn then
    for _,line in ipairs(M.read(turn)) do
      if line=="## 質問" then break end
      if line=="Stream: development" then return "development" end
    end
  end
  return "question"
end

function M.thread(path,stream)
  local out={}
  for _,l in ipairs(M.read(path)) do
    local id=l:match("^%[会話.-%]%(%../conversations/([%w%+%-]+%.md)%)")
    if id then
      local t=M.root.."/conversations/"..id
      if not stream or M.stream(t)==stream then table.insert(out,t) end
    end
  end
  return out
end

function M.dialogue(path)
  local text=table.concat(M.read(path),"\n")
  local prompt,answer=text:match("\n## 質問\n(.-)\n\n## 回答\n(.*)")
  if not prompt then return "会話ファイルを確認してください",text end
  return prompt:match("\n# 今回の依頼\n(.*)") or prompt,answer
end

-- Only read the metadata before the prompt. Quoted links in a reply are not parents.
function M.parent(turn)
  for _,line in ipairs(M.read(turn)) do
    if line=="## 質問" then break end
    local id=line:match("^%[親の会話%]%(%.%./conversations/([%w%+%-]+%.md)%)$")
    if id then return M.root.."/conversations/"..id end
  end
end

function M.record(path,prompt,answer,agent,parent,mode,edge,stream)
  local label="会話 "..os.date("%F %R").." · "..agent
  stream=stream or M.stream(parent)
  assert(not parent or M.stream(parent)==stream,"別ストリームには接続できません")
  local data={M.link(path),"Stream: "..stream}
  if mode then table.insert(data,"Labo: "..mode.." "..(edge or "next")) end
  if parent then table.insert(data,M.link(parent,"親の会話")) end
  vim.list_extend(data,{"","## 質問",prompt,"","## 回答",answer})
  local p=M.new("conversations",label,data)
  M.append(path,{"",M.link(p,label)})
  return p
end
return M
