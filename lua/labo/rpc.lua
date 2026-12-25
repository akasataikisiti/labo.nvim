-- A single stdio app-server per experiment. JSONL frames can span pipe reads.
local M={}
function M.open(cwd,onMessage,onExit)
  local rpc={pending={},seq=0}
  local partial,stderr="",""
  local process
  local function fail(reason)
    if rpc.closed then return end
    rpc:close()
    onExit(tostring(reason))
  end
  function rpc:close()
    if self.closed then return end
    self.closed=true
    pcall(process.write,process,nil)
    vim.defer_fn(function()
      if not process:is_closing() then pcall(process.kill,process,15) end
    end,1500)
  end
  function rpc:send(data)
    if self.closed then return end
    local ok,err=pcall(process.write,process,vim.json.encode(data).."\n")
    if not ok then vim.schedule(function() fail(err) end) end
  end
  function rpc:call(method,params,callback,timeout)
    self.seq=self.seq+1
    local id=self.seq
    self.pending[id]=callback
    self:send({method=method,id=id,params=params})
    vim.defer_fn(function()
      if self.pending[id] then fail(method.." がタイムアウトしました") end
    end,timeout or 60000)
  end
  local function dispatch(line)
    local msg=vim.json.decode(line,{luanil={object=true}})
    if msg.method then return onMessage(msg) end
    local cb=rpc.pending[msg.id]
    if not cb then return end
    rpc.pending[msg.id]=nil
    cb(msg.result,msg.error and msg.error.message)
  end
  local function read(err,data)
    if err then return fail(err) end
    if not data or rpc.closed then return end
    local lines=vim.split(partial..data,"\n",{plain=true})
    partial=table.remove(lines)
    for _,line in ipairs(lines) do
      if rpc.closed then return end
      if line~="" then
        local ok,why=pcall(dispatch,line)
        if not ok then return fail(why) end
      end
    end
  end
  process=vim.system({"codex","app-server","--stdio","--enable","default_mode_request_user_input",
    "-c","sandbox_workspace_write.network_access=false","-c","sandbox_workspace_write.writable_roots=[]"},
    {cwd=cwd,stdin=true,stdout=vim.schedule_wrap(read),stderr=function(_,data)
      if data then stderr=(stderr..data):sub(-600) end
    end},vim.schedule_wrap(function(r)
      fail("Codex app-server が終了しました ("..r.code..") "..stderr)
    end))
  return rpc
end
return M
