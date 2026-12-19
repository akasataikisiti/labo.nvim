local api,fn=vim.api,vim.fn
local S=require("labo.store")
local D=require("labo.style")
local M={}

function M.dir(project)
  return S.root.."/memos/"..fn.fnamemodify(project,":t:r")
end

function M.list(project)
  local files=fn.globpath(M.dir(project),"memo_*.md",false,true)
  local ids={}
  for _,f in ipairs(files) do
    local id=f:match("/memo_(%d+)%.md$")
    local stat=vim.uv.fs_lstat(f)
    if id and stat and stat.type=="file" then ids[f]=tonumber(id) end
  end
  files=vim.tbl_keys(ids)
  table.sort(files,function(a,b) return ids[a]<ids[b] end)
  return files
end

function M.close(s)
  local w=s.w[5]
  if not w then return end
  if s.unbind then s.unbind() end
  s.w[5],s.b[5]=nil,nil
  if s.zoom==5 then s.zoom=nil end
  if api.nvim_win_is_valid(w) then api.nvim_win_close(w,true) end
end

function M.open(s,layout,focus,zoom,search,selected)
  local p=s.path
  if not p then return D.notify("プロジェクトを選択してください") end
  local dir=M.dir(p)
  local initial=api.nvim_create_buf(false,true)
  local w=api.nvim_open_win(initial,false,{relative="editor",style="minimal",border="rounded",
    width=10,height=4,row=0,col=0})
  s.w[5],s.b[5]=w,initial
  local function close()
    M.close(s)
    layout(s)
    focus(s,4)
  end
  api.nvim_create_autocmd("WinClosed",{pattern=tostring(w),once=true,callback=function()
    if s.w[5]==w then
      s.w[5]=nil
      if s.unbind then s.unbind() end
      if s.zoom==5 then s.zoom=nil end
      s.b[5]=nil
      vim.schedule(function() if api.nvim_win_is_valid(s.w[4]) then layout(s) end end)
    end
  end})
  local list,open
  local function display(b,file)
    if s.unbind then s.unbind() end
    s.b[5]=b
    api.nvim_win_set_buf(w,b)
    focus(s,5)
    layout(s)
    vim.wo[w].wrap=file~=nil
    vim.wo[w].cursorline=not file
    D.frame(w,"5  "..(file and vim.fs.basename(file) or "Memos"),
      file and ":w 保存  BS 一覧" or "n 新規  d 削除  Enter 開く",true)
    local saved={}
    local function map(key,cb)
      local old=fn.maparg(key,"n",false,true)
      table.insert(saved,{key=key,old=old.buffer==1 and old or nil})
      vim.keymap.set("n",key,cb,{buffer=b,nowait=true,silent=true,desc="Labo · Memo"})
    end
    s.unbind=function()
      s.unbind=nil
      if not api.nvim_buf_is_valid(b) or not api.nvim_buf_is_loaded(b) then return end
      api.nvim_buf_call(b,function()
        for _,entry in ipairs(saved) do
          pcall(vim.keymap.del,"n",entry.key,{buffer=b})
          if entry.old then fn.mapset("n",false,entry.old) end
        end
      end)
    end
    map(s.keys.memo,close)
    map(s.keys.zoom,zoom)
    map("<leader>ff",function() search("find_files") end)
    map("<leader>fr",function() search("live_grep") end)
    for i=1,5 do map(tostring(i),function() focus(s,i) end) end
    map("<BS>",function() if file then list(file) else close() end end)
    map("<Esc>",function() focus(s,4) end)
    map("q",close)
    return map
  end
  open=function(file)
    if not vim.tbl_contains(M.list(p),file) then return list() end
    local b=fn.bufadd(file)
    fn.bufload(b)
    vim.bo[b].bufhidden="hide"
    vim.bo[b].buflisted=true
    vim.bo[b].filetype="markdown"
    S.update(p,{last_memo=vim.fs.basename(file)})
    display(b,file)
  end
  list=function(previous)
    local files=M.list(p)
    local rows={}
    for _,f in ipairs(files) do
      local label=S.read(f)[1] or ""
      table.insert(rows,vim.fs.basename(f).."  "..label:gsub("^#%s*",""))
    end
    local b=api.nvim_create_buf(false,true)
    vim.bo[b].bufhidden="wipe"
    api.nvim_buf_set_lines(b,0,-1,false,#rows>0 and rows or {"n  最初のメモを作成"})
    vim.bo[b].modifiable=false
    local map=display(b)
    api.nvim_win_set_cursor(w,{math.max(1,fn.index(files,previous or "")+1),0})
    map("<CR>",function()
      local f=files[fn.line(".")]
      if f then open(f) end
    end)
    map("n",function()
      fn.mkdir(dir,"p")
      local id=math.max(S.meta(p).memo_id or 0,tonumber((files[#files] or ""):match("_(%d+)%.md$")) or 0)+1
      local f=dir.."/memo_"..id..".md"
      local fd,err=vim.uv.fs_open(f,"wx",384)
      if not fd then return D.notify(err) end
      vim.uv.fs_close(fd)
      S.update(p,{memo_id=id})
      open(f)
    end)
    map("d",function()
      local f=files[fn.line(".")]
      if not f then return end
      vim.ui.select({"キャンセル","削除"},{prompt=vim.fs.basename(f).." をゴミ箱に移動しますか？"},function(_,i)
        if i~=2 or s.w[5]~=w or s.b[5]~=b then return end
        local buf=fn.bufnr(f)
        if buf>0 and (vim.bo[buf].modified or #fn.win_findbuf(buf)>0) then
          return D.notify("編集中のメモを保存し、閉じてください")
        end
        fn.mkdir(dir.."/.trash","p")
        local ok,err=vim.uv.fs_rename(f,dir.."/.trash/"..vim.uv.hrtime().."-"..vim.fs.basename(f))
        if not ok then return D.notify(err) end
        if buf>0 then api.nvim_buf_delete(buf,{}) end
        if S.meta(p).last_memo==vim.fs.basename(f) then S.update(p,{last_memo=false}) end
        list()
      end)
    end)
  end
  vim.bo[initial].bufhidden="wipe"
  local last=S.meta(p).last_memo
  if selected then open(selected)
  elseif last then open(dir.."/"..last)
  else list() end
end
return M
