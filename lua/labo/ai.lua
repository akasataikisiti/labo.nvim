local store=require("labo.store")
local M={}
local api=vim.api

function M.prompt(path,question,turn)
  local template=store.read(store.root.."/templates/research.md")
  if #template==0 then template={"日本語で回答し、確認できた事実と推測を区別してください。"} end
  local doc=store.read(path)
  local turns=store.thread(path)
  local prev=""
  if turn or #turns>0 then
    local _,answer=store.dialogue(turn or turns[#turns])
    prev=answer
    prev=vim.fn.strcharpart(prev,0,3500)
  end
  return table.concat(template,"\n").."\n\n# 対象ノート\n"..table.concat(doc,"\n")
    .."\n\n# 参考にする回答（抜粋）\n"..prev.."\n\n# 今回の依頼\n"..question
end

function M.run(prompt,cb,opts)
  if M.job then return vim.notify("調査中です。中断は :LaboStop") end
  if vim.fn.executable("codex")==0 then return vim.notify("codex が見つかりません",vim.log.levels.ERROR) end
  local tmp=vim.fn.tempname()
  vim.fn.mkdir(tmp,"p",448)
  local args={"codex","--search","exec","--ephemeral","--skip-git-repo-check",
    "--sandbox","read-only","--color","never","-"}
  if opts and opts.summary then
    args={"codex","exec","-c",'web_search="disabled"',"--ephemeral","--skip-git-repo-check",
      "--sandbox","read-only","--color","never","-"}
  end
  local ok,job=pcall(vim.system,args,{text=true,cwd=tmp,stdin=prompt},vim.schedule_wrap(function(r)
    M.job=nil
    vim.uv.fs_rmdir(tmp)
    if r.code~=0 or not r.stdout or vim.trim(r.stdout)=="" then
      return vim.notify("調査失敗または中断\n"..(r.stderr or ""):sub(-600),vim.log.levels.ERROR)
    end
    cb(vim.trim(r.stdout))
  end))
  if not ok then vim.uv.fs_rmdir(tmp); return vim.notify(tostring(job),vim.log.levels.ERROR) end
  M.job=job
  vim.notify("Codex で調査中。画面を閉じても Neovim 内で続行します")
end

function M.ask(path,question,done,turn)
  local b=api.nvim_create_buf(false,true)
  local w=api.nvim_open_win(b,true,{relative="editor",row=2,col=3,width=vim.o.columns-8,
    height=vim.o.lines-7,border="rounded",style="minimal",zindex=90,
    title=" 送信内容を編集  Ctrl-S: Codex＋Web検索  y: コピー  q: 戻る "})
  vim.wo[w].wrap=true
  api.nvim_buf_set_lines(b,0,-1,false,vim.split(M.prompt(path,question,turn),"\n",{plain=true}))
  vim.bo[b].bufhidden="wipe"
  local function contents() return table.concat(api.nvim_buf_get_lines(b,0,-1,false),"\n") end
  local function close() api.nvim_win_close(w,true) end
  vim.keymap.set("n","q",close,{buffer=b})
  vim.keymap.set("n","y",function()
    vim.fn.setreg("+",contents()); vim.fn.setreg('"',contents())
    close(); vim.notify("ChatGPT 用にコピーしました。回答をコピーして P で取り込み")
  end,{buffer=b})
  vim.keymap.set("n","<C-s>",function()
    local prompt=contents()
    if M.job then return vim.notify("調査中です") end
    close()
    M.run(prompt,function(answer)
      done(store.record(path,prompt,answer,"Codex",turn))
      vim.notify("調査完了 · "..store.title(path))
    end)
  end,{buffer=b})
end
return M
