local api=vim.api
local S=require("labo.store")
local D=require("labo.style")
local M={}

local function move(w,line,col)
  local b=api.nvim_win_get_buf(w)
  local row=math.min(line or 1,api.nvim_buf_line_count(b))
  api.nvim_win_set_cursor(w,{math.max(1,row),math.max(0,(col or 1)-1)})
  api.nvim_win_call(w,function() vim.cmd("normal! zz") end)
end
M.move=move

-- Auxiliary views (Research, prompt editors, etc.) must keep their own buffer.
local function open_document(path,line,col)
  local b=vim.fn.bufadd(path)
  vim.fn.bufload(b)
  local w=api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    row=2,col=3,width=vim.o.columns-8,height=vim.o.lines-7,zindex=98})
  D.frame(w,S.title(path),":w 保存  :q 戻る")
  M.bind(b,w)
  move(w,line,col)
end

function M.open(method,project,show)
  local ok,t=pcall(require,"telescope.builtin")
  if not ok then return require("labo.style").notify("Telescope が必要です") end
  local opts={cwd=S.root}
  local allowed
  if project then
    allowed={}
    local paths={}
    for _,file in ipairs(require("labo.projects").documents(project)) do
      allowed[file]=true
      table.insert(paths,vim.fs.relpath(S.root,file))
    end
    if #paths==0 then return require("labo.style").notify("検索対象のファイルがありません") end
    opts.search_dirs=paths
    opts.grep_open_files=false
    opts.prompt_title=S.title(project).." · "..(method=="find_files" and "ファイル" or "全文検索")
    if method=="find_files" then opts.find_command={"rg","--files"} end
  end
  local origin=api.nvim_get_current_win()
  opts.attach_mappings=function(buf)
    local actions=require("telescope.actions")
    local state=require("telescope.actions.state")
    -- Keep Telescope above a zoomed dashboard and other Labo floats.
    local picker=state.get_current_picker(buf)
    for _,win in pairs({picker.prompt_win,picker.results_win,picker.preview_win,
        picker.prompt_border and picker.prompt_border.winid,
        picker.results_border and picker.results_border.winid,
        picker.preview_border and picker.preview_border.winid}) do
      if type(win)=="number" and api.nvim_win_is_valid(win) then
        api.nvim_win_set_config(win,{zindex=105})
      end
    end
    require("telescope.actions.set").select:replace(function()
      local entry=state.get_selected_entry()
      local file=entry and (entry.path or entry.filename or entry.value)
      if type(file)=="string" then
        file=vim.fs.normalize(file:sub(1,1)=="/" and file or S.root.."/"..file)
      end
      actions.close(buf)
      if not file or (allowed and not allowed[file]) or not vim.fs.relpath(S.root,file) then return end
      vim.schedule(function()
        if api.nvim_win_is_valid(origin) and vim.fn.filereadable(file)==1 then
          (show or open_document)(file,entry.lnum,entry.col)
        end
      end)
    end)
    return true
  end
  t[method](opts)
end

-- Restore any existing local maps when a real Markdown editing window closes.
function M.bind(b,w)
  local saved={}
  api.nvim_buf_call(b,function()
    for key,method in pairs({["<leader>ff"]="find_files",["<leader>fr"]="live_grep"}) do
      local old=vim.fn.maparg(key,"n",false,true)
      saved[key]=old.buffer==1 and old or false
      vim.keymap.set("n",key,function() M.open(method) end,
        {buffer=b,silent=true,desc="Labo · "..method})
    end
  end)
  if w then
    api.nvim_create_autocmd("WinClosed",{pattern=tostring(w),once=true,callback=function()
      if not api.nvim_buf_is_loaded(b) then return end
      api.nvim_buf_call(b,function()
        for key,old in pairs(saved) do
          pcall(vim.keymap.del,"n",key,{buffer=b})
          if old then vim.fn.mapset("n",false,old) end
        end
      end)
    end})
  end
end
return M
