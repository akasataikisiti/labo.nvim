local M={}
function M.setup(opts)
  opts=opts or {}
  require("labo.style").icons=opts.icons~=false
  local S=require("labo.store")
  S.init(opts or {})
  local ui=require("labo.ui")
  ui.keys=vim.tbl_extend("force",ui.defaults,opts.keys or {})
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
      local project=S.find_project(file~="" and file or vim.fn.getcwd())
      local function checkpoint(name)
        vim.ui.input({prompt="次の一手: "},function(v)
          if not v or vim.trim(v)=="" then return end
          local p=project or S.project(dir,name)
          S.checkpoint(p,v,file)
          vim.fn.writefile({p},S.root.."/.last")
          require("labo.style").notify("再開地点を保存しました")
        end)
      end
      if project then checkpoint() else ui.name(checkpoint) end
    end,
  }
  vim.api.nvim_create_user_command("LaboAsk",function(args) ui.ask_new(args.args) end,{nargs="*"})
  for name,action in pairs(commands) do
    vim.api.nvim_create_user_command(name,function() action() end,{})
  end
end
return M
