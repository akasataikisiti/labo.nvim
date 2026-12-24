local M={}
function M.setup(opts)
  opts=opts or {}
  require("labo.store").setup(opts.root)
  vim.api.nvim_create_user_command("Labo",function() require("labo.ui").open(opts.models or {}) end,{})
  vim.api.nvim_create_autocmd("VimLeavePre",{
    group=vim.api.nvim_create_augroup("LaboExit",{clear=true}),
    callback=function() require("labo.ai").stop() end,
  })
end
return M
