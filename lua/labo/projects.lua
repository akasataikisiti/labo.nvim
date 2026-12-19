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

function M.overview(path,d)
  local m=M.info(path)
  local lines={"# "..S.title(path),m.kind..(m.star and "  ★ お気に入り" or "")
    ..(m.archived and "  アーカイブ" or "")..(#m.tags>0 and "  #"..table.concat(m.tags," #") or ""),
    "作業場所  "..(S.dir(path) or "未設定  ·  d で追加"),""}
  if d.next then vim.list_extend(lines,{"→ 次の一手  "..d.next,""}) end
  table.insert(lines,("会話 %d 件   知識 %d   未解決 %d"):format(#S.thread(path),#d.notes,d.questions))
  vim.list_extend(lines,{"","## 最近の活動"})
  for i=1,math.min(3,#d.activity) do
    local a=d.activity[i]
    table.insert(lines,a.date.."  "..a.title)
  end
  vim.list_extend(lines,{"","## プロジェクトノート"})
  vim.list_extend(lines,vim.list_slice(S.read(path),2))
  return lines
end
return M
