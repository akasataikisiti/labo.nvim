local RPC=require("labo.rpc")
local Sessions=require("labo.sessions")
local notify=require("labo.style").notify
local M={}
local requests={
  ["item/commandExecution/requestApproval"]="コマンド承認",
  ["item/fileChange/requestApproval"]="ファイル変更の承認",
  ["item/permissions/requestApproval"]="追加権限の承認",
  ["item/tool/requestUserInput"]="質問",
}
local function input(text)
  return {{type="text",text=text,text_elements={}}}
end

function M.start(job,cwd,prompt,done)
  local session=job.session
  local reviewer=session.reviewer or "user"
  local live={cwd=cwd,queue={},log={},status="接続中"}
  local rpc,thread,turn,answer,usage
  local items={}
  local function finish(err)
    if live.closed then return end
    live.closed=true
    rpc:close()
    if live.closePopup then live.closePopup() end
    done(answer,usage,thread,err)
  end
  local function progress(text)
    if not text or text=="" then return end
    table.insert(live.log,vim.fn.strcharpart(text:gsub("%s+"," "),0,300))
    if #live.log>40 then table.remove(live.log,1) end
    live.dirty=true
  end
  local function remove(id)
    for i,q in ipairs(live.queue) do
      if q.id==id then
        table.remove(live.queue,i)
        if live.showing==q then live.closePopup() end
        live.dirty=true
        return
      end
    end
  end
  function live.respond(q,result)
    assert(not live.closed and not job.cancelled and live.showing==q,"この依頼は終了しました")
    remove(q.id)
    if q.async then
      local lines={}
      for _,question in ipairs(q.params.questions) do
        table.insert(lines,question.question.."\n"..result.answers[question.id].answers[1])
      end
      return live.steer(table.concat(lines,"\n\n"))
    end
    rpc:send({id=q.id,result=result})
    progress(q.title.." · 送信済み")
  end
  function live.steer(text)
    assert(turn and not live.closed and not job.cancelled,"実行中のターンがありません")
    rpc:call("turn/steer",{threadId=thread,expectedTurnId=turn,input=input(text)},function(_,err)
      if err then return notify(err,vim.log.levels.ERROR) end
      progress("追加指示を送信しました")
    end)
  end
  function live.stop()
    if job.cancelled or live.closed then return end
    job.cancelled=true
    live.status="中断中"
    live.dirty=true
    live.queue={}
    if live.closePopup then live.closePopup() end
    if not turn then return finish("中断しました") end
    rpc:call("turn/interrupt",{threadId=thread,turnId=turn},function(_,err)
      if err then finish(err) end
    end)
    vim.defer_fn(function() finish("中断しました") end,3000)
  end
  local function enqueue(q)
    -- A nonblocking question must never hide a blocking approval.
    local pos=#live.queue+1
    if not q.async then
      while pos>1 and live.queue[pos-1].async do pos=pos-1 end
    end
    table.insert(live.queue,pos,q)
    live.dirty=true
    notify("Labo · "..job.p.name.." #"..job.id.." · "..q.title.."（パネル3で Enter）")
  end
  local function request(msg)
    local p=msg.params
    local title=requests[msg.method]
    if msg.method=="item/tool/requestUserInput" then
      for _,question in ipairs(p.questions) do
        if question.isSecret then title=nil end
      end
    end
    if not title or not turn or p.threadId~=thread or p.turnId~=turn or job.cancelled then
      rpc:send({id=msg.id,error={code=-32601,message="Unsupported or inactive request"}})
      return progress("未対応の依頼を拒否 · "..msg.method)
    end
    enqueue({id=msg.id,method=msg.method,title=title,params=p,item=items[p.itemId]})
  end
  local function itemEvent(item,completed)
    if completed then items[item.id]=nil else items[item.id]=item end
    if item.type=="agentMessage" and completed then
      if item.delivery=="async" and item.questions and #item.questions>0 and not job.cancelled then
        local questions={}
        for i,q in ipairs(item.questions) do
          local options={}
          for _,label in ipairs(q.options or {}) do table.insert(options,{label=label,description=""}) end
          questions[i]={id=i,header=item.text,question=q.title,options=options}
        end
        enqueue({async=true,id={},title="質問あり",params={questions=questions}})
      elseif item.delivery~="async" and (not item.phase or item.phase=="final_answer") then
        answer=vim.trim(item.text)
      end
      progress(item.text)
    elseif item.type=="plan" and completed then progress(item.text)
    elseif item.type=="commandExecution" or item.type=="fileChange" or item.type=="mcpToolCall" then
      local label=item.command or item.tool
      if item.changes then
        local paths={}
        for _,change in ipairs(item.changes) do table.insert(paths,change.path) end
        label="編集 "..table.concat(paths,", ")
      end
      local mark=completed and (item.status=="completed" and "✓ " or "× ") or "▶ "
      progress(mark..(label or item.type))
    end
  end
  local function message(msg)
    if msg.id~=nil then return request(msg) end
    local m,p=msg.method,msg.params
    if not thread or not p or p.threadId~=thread then return end
    if m=="serverRequest/resolved" then return remove(p.requestId) end
    if m=="turn/started" and not turn then turn=p.turn.id end
    if not turn or (p.turnId and p.turnId~=turn) or (p.turn and p.turn.id~=turn) then return end
    if m=="item/autoApprovalReview/started" then
      progress("AI 自動審査中")
    elseif m=="item/autoApprovalReview/completed" then
      local labels={approved="許可",denied="拒否",timedOut="時間切れ",aborted="中断"}
      progress("AI 自動審査 · "..(labels[p.review and p.review.status] or "終了"))
    elseif m=="item/started" or m=="item/completed" then
      itemEvent(p.item,m=="item/completed")
    elseif m=="item/fileChange/patchUpdated" then
      local item=items[p.itemId]
      if item and not vim.deep_equal(item.changes,p.changes) then
        item.changes=p.changes
        for _,q in ipairs(live.queue) do
          if q.item==item then q.token=nil; live.dirty=true end
        end
        if live.showing and live.showing.item==item then
          live.closePopup()
          notify("差分が更新されました。もう一度内容を確認してください")
        end
      end
    elseif m=="thread/tokenUsage/updated" then
      local u=p.tokenUsage.total
      usage={input_tokens=u.inputTokens,output_tokens=u.outputTokens,cached_input_tokens=u.cachedInputTokens}
    elseif m=="error" then
      progress(p.error.message)
    elseif m=="turn/completed" then
      if p.turn.status=="interrupted" then job.cancelled=true end
      if p.turn.status~="completed" then
        return finish(p.turn.error and p.turn.error.message or "ターン終了 · "..p.turn.status)
      end
      if not answer or answer=="" then return finish("最終回答がありません") end
      finish()
    end
  end

  rpc=RPC.open(cwd,message,finish)
  job.live=live
  local function started(r,err)
    if err then return finish(err) end
    if r.approvalsReviewer~=reviewer or r.approvalPolicy~="on-request" then
      return finish(Sessions.reviewerLabel(session).."を有効にできません。Codex の設定を確認してください")
    end
    if r.cwd~=cwd or r.sandbox.type~="workspaceWrite" or r.sandbox.networkAccess~=false then
      return finish("Codex の作業場所または権限が一致しません")
    end
    for _,root in ipairs(r.sandbox.writableRoots) do
      if root~=cwd then return finish("想定外の書き込み先 · "..root) end
    end
    for _,root in ipairs(r.runtimeWorkspaceRoots or {}) do
      if root~=cwd then return finish("想定外の作業場所 · "..root) end
    end
    thread=r.thread.id
    live.thread=thread
    if session.mode=="resume" and thread~=session.id or session.mode=="fork" and thread==session.id then
      thread=nil
      return finish("Codex のセッション ID が一致しません")
    end
    live.status="開始中"
    live.dirty=true
    rpc:call("turn/start",{threadId=thread,input=input(prompt),effort=job.model and job.model.effort},
      function(result,why)
        if why then return finish(why) end
        turn=result.turn.id
        live.status="実行中"
        live.dirty=true
      end)
  end
  rpc:call("initialize",{clientInfo={name="labo_nvim",version="1.0"},
    capabilities={experimentalApi=true}},function(_,err)
    if err then return finish(err) end
    rpc:send({method="initialized",params=vim.empty_dict()})
    local method=session.mode=="new" and "start" or session.mode
    rpc:call("thread/"..method,{threadId=session.id,cwd=cwd,runtimeWorkspaceRoots={cwd},
      approvalPolicy="on-request",approvalsReviewer=reviewer,sandbox="workspace-write",
      model=job.model and job.model.id},started)
  end)
end
return M
