local M={}

local function sourceSkills(opts)
  local names=opts.source_skills
  if names==nil then names={opts.source_skill} end
  assert(vim.islist(names),"labo: source_skills はスキル名のリストを指定してください")
  local skills={}
  for _,name in ipairs(names) do
    assert(type(name)=="string" and name:match("^[%w_-]+$"),"labo: 資料取得スキル名が不正です")
    assert(name~="experiment","labo: experiment は作業場所の選択で有効になるため source_skills から外してください")
    if not vim.tbl_contains(skills,name) then table.insert(skills,name) end
  end
  return skills
end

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
  local skills=sourceSkills(opts)
  require("labo.prompt").setup(opts.response)
  local nerd=opts.nerd_font
  if nerd==nil then nerd=vim.g.have_nerd_font==true end
  assert(type(nerd)=="boolean","labo: nerd_font は true または false を指定してください")
  require("labo.style").nerd_font=nerd
  require("labo.store").setup(opts.root)
  require("labo.git").setup(opts.git)
  require("labo.daemon").setup(opts)
  local AI=require("labo.ai")
  AI.source_skills=skills
  vim.api.nvim_create_user_command("Labo",function()
    require("labo.ui").toggle(opts.models or {},prefix,default)
  end,{desc="Labo を開く・閉じる"})
  vim.api.nvim_create_user_command("LaboJobs",function()
    require("labo.ui").jobs(opts.models,prefix,default)
  end,{desc="Labo の質問・開発の状況と実行履歴"})
  vim.api.nvim_create_autocmd("VimLeavePre",{
    group=vim.api.nvim_create_augroup("LaboExit",{clear=true}),
    callback=function()
      if AI.job and not AI.job.key then AI.stop() end
    end,
  })
end
return M
