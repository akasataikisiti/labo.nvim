local S=require("labo.store")
local M={enabled=false,auto={}}

function M.setup(opts)
  if opts==nil then opts={} end
  assert(type(opts)=="table","labo: git はテーブルで指定してください")
  assert(opts.enabled==nil or type(opts.enabled)=="boolean","labo: git.enabled は true または false を指定してください")
  local auto=opts.auto_commit
  if auto==nil then auto={} end
  assert(type(auto)=="table","labo: git.auto_commit はテーブルで指定してください")
  M.auto={}
  for _,event in ipairs({"before_revision","after_answer","before_delete"}) do
    assert(auto[event]==nil or type(auto[event])=="boolean","labo: git.auto_commit."..event.." は真偽値で指定してください")
    M.auto[event]=auto[event]==true
  end
  M.enabled=opts.enabled==true
end

-- Do not discover an enclosing dotfiles repository or change Git configuration.
function M.available()
  return M.enabled and vim.uv.fs_lstat(S.root.."/.git")~=nil
end

local function run(args)
  assert(M.available(),"Wiki 直下の Git リポジトリが必要です")
  local cmd={"git","--no-pager","--literal-pathspecs","--git-dir="..S.root.."/.git","--work-tree="..S.root}
  local env=vim.fn.environ()
  -- Neovim may have been started by Git in an unrelated repository.
  for _,key in ipairs({"GIT_DIR","GIT_WORK_TREE","GIT_COMMON_DIR","GIT_INDEX_FILE","GIT_OBJECT_DIRECTORY",
    "GIT_ALTERNATE_OBJECT_DIRECTORIES","GIT_PREFIX","GIT_NAMESPACE"}) do env[key]=nil end
  env.GIT_TERMINAL_PROMPT="0"
  local r=vim.system(vim.list_extend(cmd,args),{cwd=S.root,clear_env=true,env=env}):wait(5000)
  assert(r.code==0,"Labo Git · "..vim.trim(r.stderr~="" and r.stderr or r.stdout))
  return r.stdout
end

local function relative(path)
  return (assert(vim.fs.relpath(S.root,path),"Wiki 外のパスです"))
end

local function status(paths)
  local args={"--no-optional-locks","status","--porcelain=v1","--no-renames","-z","-uall","--"}
  return run(vim.list_extend(args,paths))
end

function M.dirty()
  local out={}
  if not M.available() then return out end
  for path in status({"labs"}):gmatch(".. labs/([^/]+)/[^%z]*%z") do
    out[S.labs.."/"..path]=true
  end
  return out
end

-- Only pass changed, explicit paths. --only leaves unrelated staged work intact.
local function commit(paths,message)
  local changed,new={},{}
  for entry in status(paths):gmatch("[^%z]+") do
    local code,path=entry:sub(1,2),entry:sub(4)
    assert(code=="??" or code==" M" or code==" A","Labo Git · ステージ済み・競合・削除を確認してください: "..path)
    table.insert(changed,path)
    if code=="??" then table.insert(new,path) end
  end
  if #changed==0 then return end
  assert(vim.trim(run({"symbolic-ref","--short","HEAD"}))~="","ブランチを確認してください")
  if #new>0 then run(vim.list_extend({"add","--intent-to-add","--"},new)) end
  run(vim.list_extend({"commit","--only","-m",message,"--"},changed))
end

local function files(p,id)
  local folder=relative(p.path)
  local paths={folder.."/project.json",folder.."/sessions.json"}
  if id then
    table.insert(paths,relative(S.file(p,id)))
  else
    table.insert(paths,folder.."/articles")
    table.insert(paths,folder.."/memo")
  end
  return paths
end

function M.beforeRevision(p,id)
  if not M.available() or not M.auto.before_revision then return end
  local path=relative(S.file(p,id))
  commit({path},"before-revision: "..p.name.." #"..id)
  run({"ls-files","--error-unmatch","--",path})
end

function M.beforeDelete(p,memo)
  if not M.available() or not M.auto.before_delete then return end
  local paths=memo and {relative(memo)} or files(p)
  commit(paths,"before-delete: "..p.name..(memo and " "..vim.fs.basename(memo) or ""))
  if memo then run({"ls-files","--error-unmatch","--",paths[1]}) end
end

function M.afterAnswer(p,id,revision,attachments)
  if not M.available() or not M.auto.after_answer then return end
  local ok,err=pcall(function()
    local paths=files(p,id)
    for _,file in ipairs(attachments or {}) do table.insert(paths,relative(file)) end
    commit(paths,(revision and "revision: " or "answer: ")..p.name.." #"..id)
  end)
  if not ok then return "回答は保存済みです。Git の記録に失敗しました · "..tostring(err) end
end

return M
