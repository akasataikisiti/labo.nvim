local uv,fn=vim.uv,vim.fn
local M={}
local Sessions=require("labo.sessions")
M.init={"# やりたいこと","","参照URL:","実験ディレクトリ:","","## 最初の質問","","## 回答",""}
local function dir(path)
  local st=uv.fs_lstat(path)
  if not st then
    local ok,err,code=uv.fs_mkdir(path,448)
    if ok then return path end
    -- Another Neovim instance may have restored the same directory.
    assert(code=="EEXIST",err)
    st=uv.fs_lstat(path)
  end
  assert(st and st.type=="directory","通常のディレクトリが必要です: "..path)
  return path
end
function M.setup(root)
  root=vim.fs.normalize(fn.fnamemodify(vim.fs.normalize(root or "~/labo_wiki"),":p"))
  fn.mkdir(root,"p")
  M.root=assert(uv.fs_realpath(root))
  M.labs=dir(M.root.."/labs")
end

local function name(value)
  assert(type(value)=="string" and vim.trim(value)~="" and not value:find("%c"),"名前が不正です")
  return value
end
local function component(value)
  assert(not name(value):find("[/\\]") and value~="." and value~="..","名前は1階層で指定してください")
  return value
end
local function fresh(path,lines)
  local fd=assert(uv.fs_open(path,"wx",384))
  local data=table.concat(lines,"\n").."\n"
  local n,err=uv.fs_write(fd,data,0)
  uv.fs_close(fd)
  assert(n==#data,err or "書き込みに失敗しました")
end
function M.read(file)
  assert((uv.fs_lstat(file) or {}).type=="file","ファイルを確認してください: "..file)
  return fn.readfile(file)
end
local function validate(data)
  assert(data.version==1 and name(data.name) and vim.islist(data.articles))
  local a,files=data.articles,{}
  assert(a[1] and a[1].file=="init.md" and a[1].parent==vim.NIL)
  for i,v in ipairs(a) do
    assert(v.id==i and component(v.file):match("%.md$") and not files[v.file])
    files[v.file]=true
    if i>1 then assert(a[v.parent] and v.parent<i,"親記事が不正です") end
    if v.main_child~=vim.NIL then assert(a[v.main_child] and a[v.main_child].parent==i) end
  end
end
function M.load(path)
  for _,d in ipairs({"","/articles"}) do
    assert((uv.fs_lstat(path..d) or {}).type=="directory","保存先が不正です")
  end
  local raw=M.read(path.."/project.json")
  local data=vim.json.decode(table.concat(raw,"\n"))
  validate(data)
  local file=path.."/sessions.json"
  local saved=uv.fs_lstat(file) and M.read(file) or nil
  local sessions=saved and Sessions.validate(vim.json.decode(table.concat(saved,"\n"))) or Sessions.initial()
  -- Git omits empty directories. Restore only the optional containers.
  dir(path.."/memo")
  dir(path.."/articles/assets")
  return {path=path,name=data.name,icon=data.icon,a=data.articles,raw=raw,sessions=sessions,sessionRaw=saved}
end
function M.list(trash)
  local base=trash and M.root.."/.trash/projects" or M.labs
  local out={}
  if not uv.fs_stat(base) then return out end
  if trash then dir(M.root.."/.trash") end
  for d,t in vim.fs.dir(dir(base),{depth=trash and 2 or 1}) do
    local path=base.."/"..d
    if t=="directory" and (not trash or d:find("/")) and uv.fs_lstat(path.."/project.json") then
      local ok,p=pcall(M.load,path)
      if ok then table.insert(out,p) else vim.notify("読み込めません: "..path,vim.log.levels.WARN) end
    end
  end
  table.sort(out,function(a,b) return a.path>b.path end)
  return out
end
function M.create(title,folder)
  local path=dir(M.labs).."/"..component(folder)
  local data={name=name(title),version=1,articles={{id=1,file="init.md",parent=vim.NIL,main_child=vim.NIL}}}
  assert(uv.fs_mkdir(path,448))
  dir(path.."/articles")
  fresh(path.."/articles/init.md",M.init)
  fresh(path.."/sessions.json",{vim.json.encode(Sessions.initial())})
  fresh(path.."/project.json",{vim.json.encode(data)})
  return M.load(path)
end
function M.file(p,id)
  return p.path.."/articles/"..p.a[id].file
end
function M.check(p)
  local current=M.load(p.path)
  assert(vim.deep_equal(p.sessionRaw,current.sessionRaw),"セッションが変更されました。開き直してください")
  assert(vim.deep_equal(p.raw,current.raw),"プロジェクトが変更されました。開き直してください")
end
function M.saveSessions(p,d)
  M.check(p)
  local raw={vim.json.encode(d)}
  local file=p.path.."/sessions.json"
  local tmp=file.."."..uv.hrtime()
  fresh(tmp,raw)
  assert(uv.fs_rename(tmp,file))
  p.sessions,p.sessionRaw=d,raw
end
function M.sources(p)
  M.check(p)
  return dir(p.path.."/sources")
end
local function saveProject(p,data)
  local raw={vim.json.encode(data)}
  local path=p.path.."/project.json"
  local tmp=path.."."..uv.hrtime()
  fresh(tmp,raw)
  assert(uv.fs_rename(tmp,path))
  p.a,p.raw,p.icon=data.articles,raw,data.icon
end
function M.setIcon(p,icon)
  M.check(p)
  local data=vim.json.decode(table.concat(p.raw,"\n"))
  data.icon=icon
  saveProject(p,data)
end
function M.recordUsage(p,id,usage)
  if p.a[id].usage then return end
  M.check(p)
  local data=vim.json.decode(table.concat(p.raw,"\n"))
  data.articles[id].usage=usage
  saveProject(p,data)
end
function M.add(p,parent,main,lines)
  M.check(p)
  local a=vim.deepcopy(p.a)
  local id=#a+1
  local file=os.date("%Y%m%d_%H%M%S_")..string.format("%04d.md",id)
  if main then
    assert(a[parent].main_child==vim.NIL,"本線の続きがあります。移動は ]、分岐は tb")
    a[parent].main_child=id
  end
  a[id]={id=id,parent=parent,file=file,main_child=vim.NIL}
  local data=vim.json.decode(table.concat(p.raw,"\n"))
  data.articles=a
  validate(data)
  local raw={vim.json.encode(data)}
  local json=p.path.."/project.json"
  local tmp=json.."."..uv.hrtime()
  fresh(tmp,raw)
  local path=p.path.."/articles/"..file
  fresh(path,lines)
  local ok,err=uv.fs_rename(tmp,json)
  assert(ok,"未登録の記事: "..path.." "..tostring(err))
  p.a,p.raw=a,raw
  return id
end

-- Ordinary Markdown headings in an answer do not delimit turns.
local fields={["# やりたいこと"]="goal",["## 質問"]="question",["## 最初の質問"]="question",
  ["## タイトル"]="title",["## 引用"]="quote",["## 回答"]="answer",["## 回答 1"]="answer"}
local marker=" <!-- labo:turn -->"
function M.heading(role,n)
  return "## "..role.." "..n..(n>1 and marker or "")
end

function M.body(text)
  local lines=vim.split(text,"\n",{plain=true})
  for i,line in ipairs(lines) do
    if vim.endswith(line,marker) then lines[i]=" "..line end
  end
  return lines
end

function M.parse(lines)
  local parts={goal={},question={},title={},quote={}}
  local key="goal"
  local result={turns={},answer=""}
  for i,l in ipairs(lines) do
    if fields[l] and (key~="question" or fields[l]=="answer") then
      key=fields[l]
      if key=="answer" then result.start=i; break end
    elseif key=="goal" and l:match("^実験ディレクトリ:") then
      result.work=vim.trim(l:match(":(.*)"))
    else table.insert(parts[key],l) end
  end
  for k,v in pairs(parts) do result[k]=vim.trim(table.concat(v,"\n")) end
  if not result.start then return result end

  local turns=result.turns
  local turn={question=result.question,start=result.start}
  turns[1]=turn
  local function finish(last)
    turn.stop=last
    turn.answer=vim.trim(table.concat(lines,"\n",turn.start+1,last))
  end
  local reply
  for i=result.start+1,#lines do
    local line=lines[i]
    if vim.startswith(line,"## ") and vim.endswith(line,marker) then
      local n=#turns+1
      if not reply and line==M.heading("返信",n) then
        finish(i-1)
        reply=i
      elseif reply and line==M.heading("回答",n) then
        turn={question=vim.trim(table.concat(lines,"\n",reply+1,i-1)),start=i}
        turns[n]=turn
        reply=nil
      else
        result.invalid=true
      end
    end
  end
  if reply then result.invalid=true end
  finish(#lines)
  result.answer=turn.answer
  return result
end
-- Both foreground and detached writers use the same conversation markers.
function M.answerLines(lines,target,answer)
  local turn=assert(M.parse(lines).turns[target])
  local replacement=vim.list_extend({M.heading("回答",target),""},M.body(answer))
  if turn.stop<#lines then table.insert(replacement,"") end
  return turn,replacement
end

function M.saveBackground(p,id,lines,target,answer)
  local file=M.file(p,id)
  local turn,replacement=M.answerLines(lines,target,answer)
  assert(turn.answer=="" and turn.stop==#lines,"既存の回答があります")
  local result=vim.list_slice(lines,1,turn.start-1)
  vim.list_extend(result,replacement)
  assert(vim.deep_equal(lines,M.read(file)),"記事が変更されました")
  local tmp=file.."."..uv.hrtime()
  fresh(tmp,result)
  assert(vim.deep_equal(lines,M.read(file)),"保存中に記事が変更されました")
  assert(uv.fs_rename(tmp,file))
end
function M.title(doc,id)
  local title=doc.title~="" and doc.title or doc.question
  return title:match("^[^\n]+") or (id==1 and "最初の質問" or "無題")
end
function M.article(p,id)
  return M.parse(M.read(M.file(p,id)))
end

function M.move(p,restore)
  M.check(p)
  local dest=dir(M.labs)
  if not restore then
    local work=M.article(p,1).work
    if work and work~="" then
      local path=vim.fs.normalize(work)
      assert(not vim.fs.relpath(p.path,path) and not vim.fs.relpath(p.path,uv.fs_realpath(path) or path),
        "実験ディレクトリをプロジェクトの外に移してください")
    end
    dest=dir(dir(M.root.."/.trash").."/projects")..os.date("/%Y%m%d-%H%M%S-")..uv.hrtime()
    assert(uv.fs_mkdir(dest,448))
  end
  dest=dest.."/"..vim.fs.basename(p.path)
  assert(not uv.fs_lstat(dest),"移動先が既にあります")
  assert(uv.fs_rename(p.path,dest))
  return dest
end

function M.memos(p,create)
  M.check(p)
  local base=p.path.."/memo/"
  local ids={}
  for f,t in vim.fs.dir(base) do
    local n=f:match("^memo_(%d+)%.md$")
    if n and t=="file" then table.insert(ids,tonumber(n)) end
  end
  table.sort(ids)
  local function path(n) return base.."memo_"..n..".md" end
  if not create then return vim.tbl_map(path,ids) end
  local file=path((ids[#ids] or 0)+1)
  fresh(file,{""})
  return file
end
return M
