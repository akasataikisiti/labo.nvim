local store=require("labo.store")
local D=require("labo.style")
local Route=require("labo.route")
local M={}
local api=vim.api

function M.prompt(path,question,turn,route)
  local template=store.read(store.root.."/templates/research.md")
  if #template==0 then template={"日本語で回答し、確認できた事実と推測を区別してください。"} end
  local doc=store.read(path)
  local r=route or Route.plan(path,question,turn)
  local material=(r.mode=="video" or not r.parent and r.video) and require("labo.video").context(path) or ""
  if r.mode=="video" and material=="" then
    material="\n動画資料なし。字幕・説明の取得は V → u。未確認の内容を補完しない。"
  end
  return table.concat(template,"\n").."\n\n"..Route.guidance(r)
    .."\n\n# 対象ノート\n"..table.concat(doc,"\n")..material
    .."\n\n# 選択した枝の会話（抜粋）\n"..r.context.."\n\n# 今回の依頼\n"..question
end

function M.run(prompt,cb,opts)
  if M.job then return D.notify("調査中です。中断は :LaboStop") end
  if vim.fn.executable("codex")==0 then return D.notify("codex が見つかりません",vim.log.levels.ERROR) end
  local tmp=vim.fn.tempname()
  vim.fn.mkdir(tmp,"p",448)
  local args={"codex","--search","exec","--ephemeral","--skip-git-repo-check",
    "--sandbox","read-only","--color","never","-"}
  if opts and opts.summary then
    args={"codex","exec","-c",'web_search="disabled"',"--ephemeral","--skip-git-repo-check",
      "--sandbox","read-only","--color","never","-"}
  end
  for _,image in ipairs(opts and opts.images or {}) do
    table.insert(args,#args,"--image")
    table.insert(args,#args,image)
  end
  local ok,job=pcall(vim.system,args,{text=true,cwd=opts and opts.cwd or tmp,stdin=prompt},vim.schedule_wrap(function(r)
    M.job=nil
    D.stop_busy()
    vim.uv.fs_rmdir(tmp)
    if r.code~=0 or not r.stdout or vim.trim(r.stdout)=="" then
      return D.notify("調査失敗または中断\n"..(r.stderr or ""):sub(-600),vim.log.levels.ERROR)
    end
    cb(vim.trim(r.stdout))
  end))
  if not ok then vim.uv.fs_rmdir(tmp); return D.notify(tostring(job),vim.log.levels.ERROR) end
  M.job=job
  D.busy(opts and opts.summary and "整理中" or "調査中")
  D.notify("Codex で調査中。画面を閉じても Neovim 内で続行します")
end

function M.ask(path,question,done,turn,opts)
  opts=opts or {}
  local route
  if opts.prompt and opts.agent=="Codex · 動画概要" and #store.thread(path)==0 then
    opts.first_video=true
    opts.prompt="最初の1行に LABO_SUMMARY に続けて、この質問から読み取れるプロジェクトの目的を日本語で一文にまとめる。2行目から次の形式で回答する。\n"..opts.prompt
  end
  if not opts.prompt then
    route=Route.plan(path,question,turn,opts)
    if opts.excerpt then question=question.."\n\n"..opts.excerpt end
    route.first=#store.thread(path)==0
    turn=route.parent
    opts.cwd=route.cwd
    opts.summary=route.summary
    local relation=turn and ((route.edge=="aside" and "分岐" or "続き").." #"..route.parent_id) or "起点"
    opts.title=require("labo.streams").names[route.stream].." · "..Route.labels[route.mode].." · "..relation
      ..(opts.cwd and " · 作業場所を参照" or opts.summary and " · 検索なし" or " · Web検索可")
  end
  local b=api.nvim_create_buf(false,true)
  require("labo.search").bind(b)
  local w=api.nvim_open_win(b,true,{relative="editor",row=2,col=3,width=vim.o.columns-8,
    height=vim.o.lines-7,border="rounded",style="minimal",zindex=90})
  D.frame(w,D.icon("")..(opts.title or "送信前の確認 · Codex＋Web検索"),
    "Ctrl-S 送信  y 本文コピー  q 戻る")
  D.markdown(b)
  vim.wo[w].wrap=true
  api.nvim_buf_set_lines(b,0,-1,false,vim.split(opts.prompt or M.prompt(path,question,turn,route),"\n",{plain=true}))
  vim.bo[b].bufhidden="wipe"
  local function contents() return table.concat(api.nvim_buf_get_lines(b,0,-1,false),"\n") end
  local function close() api.nvim_win_close(w,true) end
  vim.keymap.set("n","q",close,{buffer=b})
  vim.keymap.set("n","y",function()
    local copy=contents()
    if route then copy=copy:gsub("1行目だけ LABO [^\n]+\n前の話題の続きなら [^\n]+","回答本文のみを返す。") end
    vim.fn.setreg("+",copy); vim.fn.setreg('"',copy)
    close(); D.notify("テキストをコピーしました。回答は一覧で P を押して取り込み")
  end,{buffer=b})
  vim.keymap.set("n","<C-s>",function()
    local prompt=contents()
    if M.job then return D.notify("調査中です") end
    close()
    M.run(prompt,function(answer)
      local mode,edge
      if route then answer,mode,edge=Route.parse(answer,route) end
      local agent=opts.agent or ("Codex · "..(Route.labels[mode] or "回答"))
      if (route and route.first) or opts.first_video then
        local summary,body=answer:match("^LABO_SUMMARY +([^\n]+)\n(.+)$")
        if summary and vim.trim(body)~="" then
          if #store.thread(path)==0 then store.update(path,{summary=vim.fn.strcharpart(summary,0,240)}) end
          answer=vim.trim(body)
        end
      end
      done(store.record(path,prompt,answer,agent,turn,mode,edge,route and route.stream))
      D.notify("調査完了 · "..store.title(path))
    end,opts)
  end,{buffer=b})
end
return M
