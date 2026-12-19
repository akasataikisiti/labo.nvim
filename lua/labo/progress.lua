local S = require("labo.store")
local M = {levels={"未理解","説明を読んだ","説明できる","応用できる","再現できる"}}
local fn = vim.fn

local function key(source,title,concept)
  local id = source and vim.fs.relpath(S.root,source) or "-"
  return fn.sha256(id.."\n"..(concept and "concept" or "q:"..vim.trim(title):gsub("%s+"," ")))
end

-- Keep the original Markdown intact, even when it has unsaved edits.
function M.update(x,level,done,memo)
  if not x.file then
    local data={"ID "..x.id, x.concept and "種別 知識" or "種別 疑問"}
    if x.source then
      table.insert(data,"出典 "..vim.fs.relpath(S.root,x.source))
      table.insert(data,S.link(x.source))
    end
    x.file=S.new("questions",x.title,data)
  end
  x.level=level or x.level
  if done~=nil then x.done=done end
  local state=x.concept and "知識" or (x.done and "解決済み" or "未解決")
  local record={"","### "..os.date("%F %T"),"理解度 "..x.level.." · "..M.levels[x.level+1],"状態 "..state}
  if memo then table.insert(record,"メモ "..memo) end
  S.append(x.file,record)
  x.candidate=false
end

local function logs()
  local records={}
  for _,p in ipairs(S.list("questions")) do
    local x={file=p,title=S.title(p),level=0,done=false}
    for _,line in ipairs(S.read(p)) do
      x.id=line:match("^ID (%x+)$") or x.id
      local rel=line:match("^出典 ([%w_-]+/[^/]+%.md)$")
      if rel then x.source=S.root.."/"..rel end
      if line=="種別 知識" then x.concept=true end
      if line=="状態 解決済み" then x.done=true end
      if line=="状態 未解決" then x.done=false end
      x.level=tonumber(line:match("^理解度 ([0-4]) ")) or x.level
      x.memo=line:match("^メモ (.+)") or x.memo
    end
    if x.id then records[x.id]=x end
  end
  return records
end

local function extract(lines,add)
  local section, fence=false,nil
  for n,line in ipairs(lines) do
    local mark=line:match("^%s*([~\096][~\096][~\096])")
    if mark then
      if not fence then fence=mark elseif fence==mark then fence=nil end
    elseif not fence then
      local heading=line:match("^#+%s+(.+)")
      if heading then
        section=heading:find("疑問",1,true) or heading:find("未解決",1,true)
          or heading:find("分からないこと",1,true) or heading:find("わからないこと",1,true)
      elseif section then
        local text=line:match("^%s*[-*+]%s+(.+)") or line:match("^%s*%d+[.)]%s+(.+)") or vim.trim(line)
        if not text:match("^%[[xX]%]") and not text:match("^>") and not text:match("^%[.-%]%(") then
          text=vim.trim((text:gsub("^%[ %]%s*","")))
          if text~="" and text~="なし" then add(text,n) end
        end
      end
    end
  end
end

function M.scan(scope,skip_conversations)
  local records,seen,out=logs(),{},{ {},{},{},{} }
  local function put(x)
    if scope and not scope[x.source] then return end
    if seen[x.id] then return end
    seen[x.id]=true
    local i=x.concept and 4 or x.candidate and 2 or x.done and 3 or 1
    table.insert(out[i],x)
  end
  local function add(path,title,candidate,concept,row)
    local id=key(path,title,concept)
    local x=records[id] or {id=id,level=0,done=false,candidate=candidate,concept=concept}
    x.source,x.title,x.row=path,title,row
    put(x)
  end
  for _,group in ipairs({"knowledge","projects"}) do
    for _,p in ipairs(S.list(group)) do
      if not scope or scope[p] then
        if group=="knowledge" then add(p,S.title(p),false,true,1) end
        extract(S.read(p),function(q,n) add(p,q,false,false,n) end)
      end
    end
  end
  for _,p in ipairs(skip_conversations and {} or S.list("conversations")) do
    if not scope or scope[p] then
      local q,answer=S.dialogue(p)
      local title=vim.trim(q:match("[^\n]+") or "")
      if title~="" and title~="会話ファイルを確認してください" then add(p,title,true,false) end
      extract(vim.split(answer,"\n",{plain=true}),function(t) add(p,t,true,false) end)
    end
  end
  for _,x in pairs(records) do put(x) end
  for _,list in ipairs(out) do
    table.sort(list,function(a,b)
      if a.level~=b.level then return a.level<b.level end
      if a.title~=b.title then return a.title<b.title end
      return a.id<b.id
    end)
  end
  return out
end

function M.create(source,title)
  local id=key(source,title,false)
  local existing=logs()[id]
  if existing then return existing end
  local x={id=id,title=title,source=source,level=0,done=false}
  M.update(x)
  return x
end

return M
