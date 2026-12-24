local M={}
function M.setup(opts)
  opts=opts or {}
  local prefix=opts.prefix or "<localleader>"
  assert(type(prefix)=="string" and prefix~="", "labo: prefix は空でない文字列を指定してください")
  local default=opts.default_model
  if default~=nil then
    assert(type(default)=="table" and type(default.id)=="string" and vim.trim(default.id)~="",
      "labo: default_model.id を指定してください")
    assert(default.effort==nil or type(default.effort)=="string" and vim.trim(default.effort)~="",
      "labo: default_model.effort は空でない文字列を指定してください")
  end
  require("labo.store").setup(opts.root)
  require("labo.ai").source_skill=opts.source_skill
  vim.api.nvim_create_user_command("Labo",function()
    require("labo.ui").toggle(opts.models or {},prefix,default)
  end,{desc="Labo を開く・閉じる"})
  vim.api.nvim_create_autocmd("VimLeavePre",{
    group=vim.api.nvim_create_augroup("LaboExit",{clear=true}),
    callback=function() require("labo.ai").stop() end,
  })
end
return M
