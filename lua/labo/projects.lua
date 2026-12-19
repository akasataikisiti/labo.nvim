local S=require("labo.store")
local D=require("labo.style")
local fn=vim.fn
local M={}
M.kinds={"YouTube","X","GitHub","Zenn","Web","Development","Question","Learning","Experiment","Other"}
local marks={YouTube="",X="𝕏",GitHub="",Zenn="󰓎",Web="",Development="󰘧",
  Question="󰋗",Learning="󰂺",Experiment="",Other="󰈙"}
local hosts={["youtu.be"]="YouTube",["youtube.com"]="YouTube",["youtube-nocookie.com"]="YouTube",
  ["twitter.com"]="X",["x.com"]="X",["github.com"]="GitHub",["zenn.dev"]="Zenn"}

function M.kind(path)
  for _,line in ipairs(S.read(path)) do
    local host=line:match("^https?://([^/]+)")
    if host then
      host=host:lower():gsub("^www%.",""):gsub("^m%.",""):gsub("^mobile%.","")
      return hosts[host] or "Web"
    end
    if line:match("^場所 ") then return "Development" end
  end
  return "Question"
end

function M.info(path)
  local m=S.meta(path)
  m.kind=m.kind or M.kind(path)
  m.tags=m.tags or {}
  return m
end

function M.label(path,m)
  m=m or M.info(path)
  local glyph=D.icons and (marks[m.kind] or marks.Other) or "["..m.kind.."]"
  return (m.archived and "◇ " or m.star and "★ " or " ")..glyph.." "..S.title(path)
    ..(#m.tags>0 and "  #"..table.concat(m.tags," #") or "")
end

function M.list(filter)
  local stars,rest={},{}
  for _,p in ipairs(S.list("projects")) do
    local m=M.info(p)
    if (filter=="archive" and m.archived) or filter=="all" or
        (not m.archived and (not filter or filter=="star" and m.star or
        filter:sub(1,1)=="#" and vim.tbl_contains(m.tags,filter:sub(2)))) then
      table.insert(m.star and stars or rest,p)
    end
  end
  return vim.list_extend(stars,rest)
end

function M.setdir(p,dir,create)
  if not dir then S.update(p,{dir=false}); return true end
  dir=vim.fs.normalize(fn.fnamemodify(vim.fs.normalize(dir),":p"))
  if create and fn.isdirectory(dir)==0 then
    local ok=pcall(fn.mkdir,dir,"p")
    if not ok then return false end
  end
  if fn.isdirectory(dir)==0 then return false end
  S.update(p,{dir=dir})
  return true
end

local function mentions(lines,path)
  local needle="](../"..vim.fs.relpath(S.root,path)..")"
  for _,l in ipairs(lines) do if l:find(needle,1,true) then return true end end
end

function M.related(path)
  local files={[path]=true}
  local notes,links={},{}
  local lines=S.read(path)
  for _,t in ipairs(S.thread(path)) do files[t]=true end
  for _,p in ipairs(S.list("knowledge")) do
    if p==path or mentions(lines,p) or mentions(S.read(p),path) then
      files[p]=true
      table.insert(notes,p)
      for _,t in ipairs(S.thread(p)) do files[t]=true end
    end
  end
  for _,p in ipairs(S.list("videos")) do
    if mentions(lines,p) or mentions(S.read(p),path) then table.insert(links,p) end
  end
  return files,notes,links
end

function M.resources(path,skip_questions)
  local files,notes,refs=M.related(path)
  local data={notes=notes,refs=refs,files=files,memos={},history={},activity={},urls={}}
  local function event(date,title,file,body)
    table.insert(data.activity,{date=date or "",title=title,path=file,body=body,seq=#data.activity+1})
  end
  local function stamp(file)
    return (S.read(file)[3] or ""):match("^作成 (.+)") or os.date("%F %R",fn.getftime(file))
  end
  local lines=S.read(path)
  event(stamp(path),"登録 · "..S.title(path),path)
  for _,p in ipairs(S.thread(path)) do
    local q=S.dialogue(p)
    event(stamp(p),"会話 · "..q:match("^[^\n]*"),p)
  end
  for _,p in ipairs(notes) do event(stamp(p),"知識 · "..S.title(p),p) end
  for _,p in ipairs(refs) do event(stamp(p),"資料 · "..S.title(p),p) end
  for i,l in ipairs(lines) do
    local date,memo=l:match("^%- (%d%d%d%d%-%d%d%-%d%d %d%d:%d%d) (.+)")
    if memo then
      table.insert(data.memos,l:sub(3))
      event(date,"メモ · "..memo,nil,{memo})
    end
    if l:match("^https?://") then table.insert(data.urls,l) end
    local step=l:match("^次の一手 (.+)")
    if step then
      local when=(lines[i-1] or ""):match("^### (.+)") or ""
      local block={when,l}
      for j=i+1,#lines do
        if lines[j]=="" or lines[j]:match("^### ") then break end
        table.insert(block,lines[j])
      end
      data.next=step
      table.insert(data.history,{title=when.."  "..step,body=block})
      event(when,"次の一手 · "..step,nil,block)
    elseif l=="## 次の一手" then data.next=lines[i+1] end
  end
  table.sort(data.activity,function(a,b) return a.date>b.date or a.date==b.date and a.seq>b.seq end)
  data.questions=0
  data.pending={}
  if skip_questions then return data end
  for _,x in ipairs(require("labo.progress").scan(files,true)[1]) do
    if files[x.source] then data.questions=data.questions+1; table.insert(data.pending,x.title) end
  end
  return data
end

function M.remote(dir)
  if not dir or fn.isdirectory(dir)==0 or fn.executable("git")==0 then return end
  local r=vim.system({"git","-C",dir,"config","--local","--get-regexp","^remote\\..*\\.url$"},{text=true}):wait(1200)
  if r.code~=0 then return end
  local fallback
  for line in r.stdout:gmatch("[^\n]+") do
    local name,url=line:match("^remote%.(.-)%.url%s+(%S+)")
    if url then
      url=url:gsub("[?#].*$","")
      local protocol,host,path=url:match("^(%a+)://([^/]+)/(.+)$")
      if not host then host,path=url:match("^[^@]+@([^:]+):(.+)$") end
      if host and (not protocol or vim.tbl_contains({"ssh","git","http","https"},protocol)) then
        host=host:gsub("^.*@","")
        if protocol=="ssh" then host=host:gsub(":%d+$","") end
        local web=(protocol=="http" and "http" or "https").."://"..host.."/"..path:gsub("%.git$","")
        if name=="origin" then return web end
        fallback=fallback or web
      end
    end
  end
  return fallback
end

function M.documents(path,d)
  d=d or M.resources(path,true)
  local files=vim.deepcopy(d.files)
  for _,f in ipairs(d.refs) do files[f]=true end
  for _,f in ipairs(S.list("questions")) do
    for _,line in ipairs(S.read(f)) do
      local src=line:match("^出典 (.+)$")
      if src and files[S.root.."/"..src] then files[f]=true; break end
    end
  end
  for _,f in ipairs(require("labo.memos").list(path)) do files[f]=true end
  local paths={}
  for f in pairs(files) do
    if fn.filereadable(f)==1 then table.insert(paths,f) end
  end
  return paths
end

function M.overview(path,d)
  local m=M.info(path)
  local first=S.thread(path)[1]
  local question=first and S.dialogue(first) or ""
  if question=="" then
    local doc=S.read(path)
    for i,line in ipairs(doc) do
      if line=="## 分かりたいこと" then question=doc[i+1] or ""; break end
    end
  end
  local summary=m.summary or (question~="" and "「"..fn.strcharpart(question:match("^[^\n]*"),0,180).."」を起点に調査・検証する。" or "")
  local lines={"# "..S.title(path),"","## プロジェクト概要",summary,"",
    "作業場所    "..(S.dir(path) or ""),"サブディレクトリ    "..(m.reference or ""),
    "参考 URL    "..(M.remote(m.reference) or "")}
  for _,url in ipairs(d.urls) do table.insert(lines,"出典    "..url) end
  if d.next then table.insert(lines,"次の一手    "..d.next) end
  vim.list_extend(lines,{"","## Markdown · 作成順"})
  local paths,links=M.documents(path,d),{}
  local function created(f)
    local stat=vim.uv.fs_stat(f)
    if not stat then return "" end
    local t=stat.birthtime
    if not t or t.sec==0 then t=stat.mtime end
    return ("%012d%09d"):format(t.sec,t.nsec)
  end
  local times={}
  for _,f in ipairs(paths) do times[f]=created(f) end
  table.sort(paths,function(a,b)
    if a==path or b==path then return a==path and b~=path end
    return times[a]<times[b] or (times[a]==times[b] and a<b)
  end)
  for i,f in ipairs(paths) do
    local title=vim.fs.dirname(f)==require("labo.memos").dir(path) and vim.fs.basename(f) or S.title(f)
    if vim.fs.dirname(f)==S.root.."/conversations" then
      title=(S.stream(f)=="development" and "D" or "Q").." · "..S.dialogue(f):match("^[^\n]*")
    end
    table.insert(lines,i..". "..S.link(f,title))
    links[#lines]=f
  end
  return lines,links
end
return M
