local M={}
function M.setup(opts)
  require("labo.style").icons=opts.icons~=false
  local S=require("labo.store")
  S.init(opts or {})
  local ui=require("labo.ui")
  local commands={
    Labo=function() ui.open() end,
    LaboInbox=function() ui.open() end,
    LaboProjects=function() ui.open() end,
    LaboKnowledge=function() ui.knowledge() end,
    LaboQuestions=function() require("labo.questions").open() end,
    LaboCapture=ui.capture,
    LaboStop=function()
      require("labo.video").stop()
      local job=require("labo.ai").job
      if job then job:kill(15) end
    end,
    LaboCheckpoint=function()
      local file=vim.api.nvim_buf_get_name(0)
      local dir=vim.fs.root(0,".git") or vim.fn.getcwd()
      vim.ui.input({prompt="次の一手: "},function(v)
        if v and v~="" then
          local p=S.find_project(file~="" and file or vim.fn.getcwd()) or S.project(dir)
          S.checkpoint(p,v,file)
          vim.fn.writefile({p},S.root.."/.last")
          require("labo.style").notify("再開地点を保存しました")
        end
      end)
    end,
  }
  for name,action in pairs(commands) do
    vim.api.nvim_create_user_command(name,function() action() end,{})
  end
end
return M
