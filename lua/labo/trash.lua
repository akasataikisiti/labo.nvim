local S=require("labo.store")
local P=require("labo.projects")
local uv,fn=vim.uv,vim.fn
local M={}

local function bin() return S.root.."/.trash/projects" end

-- Only move individual Wiki files, never directories or paths from project metadata.
local function check(path)
  local real=assert(uv.fs_realpath(path))
  local root=assert(uv.fs_realpath(S.root))
  assert(real==root..path:sub(#S.root+1),"リンク先は移動できません: "..path)
end

local function transfer(from,to,files)
  assert(not require("labo.ai").job,"調査が終わってから操作してください")
  local moves={}
  for _,rel in ipairs(files) do
    local src,dst=from.."/"..rel,to.."/"..rel
    check(src)
    assert(uv.fs_lstat(src).type=="file","通常ファイルではありません: "..src)
    local dir=vim.fs.dirname(dst)
    local parent=dir
    while not uv.fs_lstat(parent) do parent=vim.fs.dirname(parent) end
    check(parent)
    fn.mkdir(dir,"p")
    check(dir)
    local _,_,code=uv.fs_lstat(dst)
    assert(code=="ENOENT","移動先を確認してください: "..dst)
    for _,path in ipairs({src,dst}) do
      local b=fn.bufnr(path)
      assert(b<0 or not vim.bo[b].modified,"先に保存してください: "..path)
    end
    table.insert(moves,{src,dst})
  end
  for i,m in ipairs(moves) do
    local ok,err=uv.fs_rename(m[1],m[2])
    if not ok then
      for j=i-1,1,-1 do
        local prev=moves[j]
        local back,msg=uv.fs_rename(prev[2],prev[1])
        if not back then err=err.."\n"..msg end
      end
      error(err)
    end
  end
end

function M.remove(p)
  assert(vim.fs.dirname(p)==S.root.."/projects" and fn.filereadable(p)==1,"プロジェクトがありません")
  local shared={}
  for _,other in ipairs(S.list("projects")) do
    if other~=p then
      for _,f in ipairs(P.documents(other)) do shared[f]=true end
    end
  end
  local files={}
  for _,f in ipairs(P.documents(p)) do
    if f~=p and not shared[f] then table.insert(files,vim.fs.relpath(S.root,f)) end
  end
  local meta=S.metadata(p)
  if uv.fs_lstat(meta) then table.insert(files,vim.fs.relpath(S.root,meta)) end
  table.insert(files,vim.fs.relpath(S.root,p))
  local dest=bin()..os.date("/%Y%m%d-%H%M%S-")..string.format("%.0f",uv.hrtime())
  transfer(S.root,dest,files)
end

function M.list()
  local items={}
  for _,p in ipairs(fn.globpath(bin(),"*/projects/*.md",false,true)) do
    check(p)
    table.insert(items,{path=p,title=S.title(p),dir=vim.fs.dirname(vim.fs.dirname(p))})
  end
  table.sort(items,function(a,b) return a.dir>b.dir end)
  return items
end

function M.restore(item)
  local dir=item.dir
  assert(vim.fs.dirname(dir)==bin())
  check(dir)
  local files={}
  for rel,kind in vim.fs.dir(dir,{depth=3}) do
    if kind=="file" then
      local group=rel:match("^([^/]+)/[^/]+%.md$")
      assert(vim.tbl_contains({"projects","knowledge","conversations","questions","videos"},group)
        or rel:match("^%.projects/%x+%.json$") or rel:match("^memos/[^/]+/memo_%d+%.md$"),
        "復元対象外: "..rel)
      table.insert(files,rel)
    end
  end
  assert(vim.tbl_contains(files,"projects/"..vim.fs.basename(item.path)),"復元するプロジェクトがありません")
  transfer(dir,S.root,files)
  return S.root.."/projects/"..vim.fs.basename(item.path)
end
return M
