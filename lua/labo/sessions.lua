-- Only store references here. Codex owns the conversation logs.
local M={}
local uv=vim.uv
function M.reviewerLabel(v)
  return v.reviewer=="auto_review" and "AI 自動審査" or "手動承認"
end
function M.initial()
  return {version=1,active_session=1,sessions={{name="メイン"}},articles=vim.empty_dict()}
end

local function uuid(value)
  return type(value)=="string" and #value==36 and value:match("^[%x%-]+$")
    and value:gsub("%x","x")=="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
end

function M.validate(d)
  assert(d.version==1 and vim.islist(d.sessions) and d.sessions[d.active_session])
  local names,ids={},{}
  for i,v in ipairs(d.sessions) do
    assert(v.reviewer==nil or (v.cwd and (v.reviewer=="user" or v.reviewer=="auto_review")),
      "実験の承認方式が不正です")
    assert(type(v.name)=="string" and vim.trim(v.name)~="" and not v.name:find("%c"),"セッション名が不正です")
    -- A missing external directory must not prevent opening the wiki.
    if v.location~=nil or v.cwd~=nil then
      assert((v.location=="experiment" or v.location=="custom") and type(v.cwd)=="string"
        and v.cwd~="" and not v.cwd:find("%c"),"セッションの作業場所が不正です")
    end
    assert(not names[v.name],"同じセッション名があります")
    names[v.name]=true
    if v.codex_id then
      assert(uuid(v.codex_id) and not ids[v.codex_id],"Codex ID が不正または重複しています")
      ids[v.codex_id]=true
    end
    if v.total then
      assert(type(v.total.input_tokens)=="number" and type(v.total.output_tokens)=="number")
      assert(v.total.cached_input_tokens==nil or type(v.total.cached_input_tokens)=="number")
    end
    if v.parent then assert(v.parent<i and d.sessions[v.parent].codex_id,"分岐元が不正です") end
  end
  for article,n in pairs(d.articles) do assert(article:match("^%d+$") and d.sessions[n]) end
  return d
end

-- Both arguments are real paths. Do not expand literal $NAME components.
local function contains(base,path)
  if vim.fn.has("win32")==1 then
    base,path=base:lower():gsub("\\","/"),path:lower():gsub("\\","/")
  end
  return path==base or vim.startswith(path,base:gsub("/$","").."/")
end

local function external(path,write)
  local S=require("labo.store")
  assert(type(path)=="string" and vim.trim(path)~="" and not path:find("%c"),"作業ディレクトリを指定してください")
  path=vim.trim(path)
  if path:sub(1,2)=="~/" then path=uv.os_homedir()..path:sub(2) end
  assert(path:sub(1,1)=="/" or (vim.fn.has("win32")==1 and path:match("^%a:[/\\]")),
    "作業ディレクトリは絶対パスまたは ~/ から指定してください")
  local real=assert(uv.fs_realpath(path),"ディレクトリが存在しないか参照できません: "..path)
  assert((uv.fs_stat(real) or {}).type=="directory","ディレクトリではありません: "..path)
  assert(not contains(S.labs,real) and not contains(real,S.labs)
    and not contains(S.root.."/.trash",real),"Labo の保存領域と重なる場所は指定できません: "..real)
  assert(uv.fs_access(real,write and "RWX" or "RX"),"作業ディレクトリの権限が不足しています: "..real)
  return real
end

function M.cwd(p,n,write)
  local v=assert(p.sessions.sessions[n or p.sessions.active_session],"セッションがありません")
  if not v.cwd then
    assert(not write,"$experiment は実験ディレクトリか自由入力で作成したセッションで使用してください")
    return p.path
  end
  -- Never follow a replacement symlink or silently fall back to the project.
  assert(external(v.cwd,write)==v.cwd,"セッションの作業場所が変更されています: "..v.cwd)
  return v.cwd
end

-- All writes go through the same stale-file and atomic replacement checks.
local function update(p,change)
  local d=vim.deepcopy(p.sessions)
  change(d)
  if not vim.deep_equal(d,p.sessions) or not p.sessionRaw then
    require("labo.store").saveSessions(p,M.validate(d))
  end
end

function M.select(p,n)
  M.cwd(p,n)
  update(p,function(d)
    assert(d.sessions[n])
    d.active_session=n
  end)
end

function M.directory(p,location,path)
  if location=="experiment" then
    path=require("labo.store").article(p,1).work
    assert(path and path~="","起点記事の実験ディレクトリが未設定です")
  elseif location~="custom" then
    assert(location==nil or location=="project","作業場所が不正です")
    return nil
  end
  return external(path,true)
end

function M.create(p,name,parent,location,path,reviewer,expected)
  local cwd=M.directory(p,location,path)
  assert(not expected or expected==cwd,"作業場所が変更されました。選択し直してください")
  if not cwd then location=nil end
  update(p,function(d)
    if parent then assert(d.sessions[parent].codex_id,"分岐元に先に質問してください") end
    table.insert(d.sessions,{name=vim.trim(name),parent=parent,location=location,cwd=cwd,reviewer=reviewer})
    d.active_session=#d.sessions
  end)
end

function M.setReviewer(p,n,reviewer)
  assert(p.sessions.sessions[n].cwd,"実験ディレクトリか自由入力のセッションを選んでください")
  update(p,function(d) d.sessions[n].reviewer=reviewer end)
end

function M.rename(p,n,name)
  update(p,function(d) d.sessions[n].name=vim.trim(name) end)
end

function M.request(p,selected)
  local d=p.sessions
  local n=selected or d.active_session
  local v=d.sessions[n]
  local source=v.parent and d.sessions[v.parent].codex_id
  local mode=v.codex_id and "resume" or source and "fork" or "new"
  return {index=n,mode=mode,id=v.codex_id or source,reviewer=v.reviewer or "user"}
end

function M.prepare(p,id,selected)
  local request=M.request(p,selected)
  local n=request.index
  update(p,function(next)
    next.active_session=n
    next.articles[tostring(id)]=n
    next.last_article=id
  end)
  return request
end

-- codex-cli 0.179 reports cumulative thread usage, including inherited fork history.
local function difference(total,previous)
  if not total or not previous then return end
  local delta={}
  for key,value in pairs(total) do
    if previous[key] then delta[key]=value-previous[key] end
  end
  if delta.input_tokens<0 or delta.output_tokens<0 then return end
  local cache=delta.cached_input_tokens
  if cache and (cache<0 or cache>delta.input_tokens) then delta.cached_input_tokens=nil end
  return delta
end

function M.complete(p,request,id,total)
  assert(uuid(id),"Codex のセッション ID を取得できませんでした")
  local delta
  update(p,function(d)
    local v=d.sessions[request.index]
    local previous
    if request.mode=="resume" then
      assert(id==request.id and id==v.codex_id,"再開されたセッション ID が異なります")
      previous=v.total
    else
      assert(not v.codex_id,"セッションを開き直してください")
      v.codex_id=id
      if v.parent then previous=d.sessions[v.parent].total end
    end
    if request.mode=="new" then delta=total else delta=difference(total,previous) end
    v.total=total
  end)
  return delta
end

function M.id(p,n)
  local id=p.sessions.sessions[n].codex_id
  assert(uuid(id),"最初の質問を送信してからコピーしてください")
  return id
end

function M.command(p,n)
  local id=M.id(p,n)
  local location=p.sessions.sessions[n].location
  local write=location=="experiment" or location=="custom"
  local cwd=vim.fn.shellescape(M.cwd(p,n,write))
  local sandbox=write and "workspace-write" or "read-only"
  return "cd "..cwd.." && codex resume -C . --sandbox "..sandbox.." "..id,id
end
return M
