local uv=vim.uv
local M={}

-- Only accept the path shape emitted by youtube.py, never arbitrary Markdown paths.
local function copy(p,path)
  local video,interval,name=path:match("^youtube/([%w_-]+)/frames/(%d+%-%d+%-[124]fps)/([%w_-]+%.jpg)$")
  if not video or #video~=11 then return end
  local src=p.path.."/sources/"..path
  local assets=p.path.."/articles/assets"
  assert(uv.fs_realpath(src)==src and uv.fs_lstat(src).type=="file","画像の保存元を確認してください")
  assert(uv.fs_realpath(assets)==assets,"添付先を確認してください")
  local file=assert(io.open(src,"rb"))
  local header=file:read(3)
  file:close()
  assert(header=="\255\216\255","JPEG ではありません")
  local rel="assets/youtube-"..video.."-"..interval.."-"..name
  local dest=p.path.."/articles/"..rel
  local existing=uv.fs_lstat(dest)
  if existing then
    assert(existing.type=="file" and vim.deep_equal(vim.fn.readfile(src,"b"),vim.fn.readfile(dest,"b")),
      "同名の異なる添付ファイルがあります")
  else
    assert(uv.fs_copyfile(src,dest,{excl=true}))
  end
  return rel
end

function M.attach(p,answer,attachments)
  local lines=vim.split(answer,"\n",{plain=true})
  local copied,fence={}
  for i,line in ipairs(lines) do
    local marker=line:match("^ ? ? ?(```+)") or line:match("^ ? ? ?(~~~+)")
    if fence then
      if marker and vim.startswith(marker,fence) and vim.trim(line)==marker then fence=nil end
    elseif marker then
      fence=marker
    else
      local prefix,path,suffix=line:match("^( ? ? ?!%b[]%()([^()]+)(%)[ \t]*)$")
      if path then
        path=path:gsub("^%.%./sources/",""):gsub("^sources/","")
        if copied[path]==nil then
          local ok,rel=pcall(copy,p,path)
          if not ok then
            require("labo.style").notify("画像を添付できません: "..path.." · "..rel,vim.log.levels.WARN)
          end
          copied[path]=ok and rel or false
          if attachments and copied[path] then table.insert(attachments,p.path.."/articles/"..rel) end
        end
        if copied[path] then lines[i]=prefix..copied[path]..suffix end
      end
    end
  end
  return table.concat(lines,"\n")
end
return M
