local M={}
function M.setup(opts)
  opts=opts or {}
  local prefix=opts.prefix or "<localleader>"
  assert(type(prefix)=="string" and prefix~="", "labo: prefix は空でない文字列を指定してください")
  require("labo.store").setup(opts.root)
  vim.api.nvim_create_user_command("Labo",function()
    require("labo.ui").toggle(opts.models or {},prefix)
  end,{desc="Labo を開く・閉じる"})
  vim.api.nvim_create_autocmd("VimLeavePre",{
    group=vim.api.nvim_create_augroup("LaboExit",{clear=true}),
    callback=function() require("labo.ai").stop() end,
  })
end
return M
