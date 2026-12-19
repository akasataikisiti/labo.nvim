local api=vim.api
local M={}

function M.open(method,close)
  local ok,t=pcall(require,"telescope.builtin")
  if not ok then return require("labo.style").notify("Telescope が必要です") end
  if close then close() end
  t[method]({cwd=require("labo.store").root})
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
