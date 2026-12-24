local api=vim.api
local D=require("labo.style")
local AI=require("labo.ai")
local V={}
function V.guard(f)
  return function(...)
    local ok,err=pcall(f,...)
    if not ok then D.notify(tostring(err),vim.log.levels.ERROR) end
  end
end

function V.buffer(lines)
  local b=api.nvim_create_buf(false,true)
  vim.bo[b].bufhidden="wipe"
  if lines then api.nvim_buf_set_lines(b,0,-1,false,lines) end
  return b
end
function V.window(b)
  return api.nvim_open_win(b,false,{relative="editor",row=0,col=0,width=5,height=2,style="minimal",border="rounded"})
end
function V.map(b,key,f,mode)
  vim.keymap.set(mode or "n",key,V.guard(f),{buffer=b,silent=true,nowait=key~="s"})
end
function V.list(w,lines,row)
  local b=api.nvim_win_get_buf(w)
  vim.bo[b].modifiable=true
  api.nvim_buf_set_lines(b,0,-1,false,lines)
  vim.bo[b].modifiable=false
  api.nvim_win_set_cursor(w,{math.max(1,math.min(row or 1,#lines)),0})
end
local frames={"⠋","⠙","⠹","⠸","⠼","⠴","⠦","⠧","⠇","⠏"}
local function modelName(model)
  if not model then return "Codex の既定" end
  return model.id..(model.effort and " · "..model.effort or "")
end
-- Only display simple top-level settings. Profiles and server-side choices
-- may differ from these local defaults.
local function defaults()
  local path=(vim.env.CODEX_HOME or vim.fn.expand("~/.codex")).."/config.toml"
  local f=io.open(path,"r")
  local out={}
  if not f then return out end
  for line in f:lines() do
    if line:match("^%s*%[") then break end
    local key,value=line:match([=[^%s*([%w_]+)%s*=%s*["']([%w%._%-]+)["']]=])
    if key=="model" or key=="model_reasoning_effort" or key=="service_tier" then out[key]=value end
  end
  f:close()
  return out
end
local function articleFrame(s)
  local w=s.w[4]
  if not api.nvim_win_is_valid(w) then return end
  local title="4 記事 · "..modelName(s.model)
  local j=AI.job
  if j then
    local label=j.revision and " 回答修正中 " or " 回答生成中 "
    title=frames[math.floor(vim.uv.now()/140)%10+1]..label..j.p.name.." #"..j.id
  end
  D.frame(w,title,"ta 続き  tb 分岐  Ctrl-s 送信",api.nvim_get_current_win()==w)
end
function V.status(s)
  articleFrame(s)
  if not api.nvim_win_is_valid(s.w[3]) then return end
  local sessions=s.p and s.p.sessions.sessions
  local w=s.w[3]
  vim.wo[w].cursorline=s.page==2
  if s.page==2 then
    local lines={}
    for n,v in ipairs(sessions or {}) do
      local pending=not v.codex_id and (v.parent and " (分岐待ち)" or " (未送信)") or ""
      lines[n]=(n==s.session and "● " or "  ")..v.name..pending
    end
    D.frame(w,"3 セッション","[ ] 切替  H 操作",api.nvim_get_current_win()==w)
    local pos=s.sessionRow or api.nvim_win_get_cursor(w)[1]
    s.sessionRow=nil
    return V.list(w,sessions and lines or {"プロジェクト未選択"},pos)
  end
  if s.page==1 then
    local a=s.p and s.p.a[s.id]
    local u=a and a.usage
    local lines={a and "記録なし" or "記事未選択"}
    if type(u)=="table" and type(u.input_tokens)=="number" and type(u.output_tokens)=="number" then
      lines={"入力  "..u.input_tokens,"出力  "..u.output_tokens,"合計  "..(u.input_tokens+u.output_tokens)}
      if u.cached_input_tokens then
        table.insert(lines,"キャッシュ  "..u.cached_input_tokens)
        table.insert(lines,"未キャッシュ  "..(u.input_tokens-u.cached_input_tokens))
      end
    end
    local total=sessions and sessions[s.session].total
    if total then
      table.insert(lines,"会話累計 (CLI)")
      table.insert(lines,"入力  "..total.input_tokens)
      table.insert(lines,"出力  "..total.output_tokens)
      if total.cached_input_tokens then table.insert(lines,"キャッシュ  "..total.cached_input_tokens) end
    end
    D.frame(s.w[3],"3 初回推定"..(a and " #"..s.id or ""),"[ ] 切替",api.nvim_get_current_win()==s.w[3])
    return V.list(s.w[3],lines)
  end
  s.defaults=s.defaults or defaults()
  local d=s.defaults
  local m=s.model or {}
  local tier=d.service_tier
  if tier=="priority" or tier=="fast" then tier="Fast" end
  local lines={m.id or d.model or "Codex の既定",
    "推論  "..(m.effort or d.model_reasoning_effort or "既定"),
    "速度  "..(tier or "既定")}
  if sessions then table.insert(lines,"会話  "..sessions[s.session].name) end
  local j=AI.job
  if j and j.model~=s.model then
    table.insert(lines,"処理中の設定")
    table.insert(lines,modelName(j.model))
  end
  D.frame(s.w[3],"3 AI 設定","[ ] 切替",api.nvim_get_current_win()==s.w[3])
  V.list(s.w[3],lines)
end
function V.timer(s)
  if s.timer then s.timer:close(); s.timer=nil end
  V.status(s)
  if AI.job then
    local t=vim.uv.new_timer()
    s.timer=t
    t:start(140,140,vim.schedule_wrap(function() if s.timer==t then articleFrame(s) end end))
  end
end
function V.layout(s)
  local width,height=vim.o.columns,vim.o.lines-2
  local left=math.max(19,math.min(50,math.floor(width*(width<100 and .36 or .31))))
  local unit=math.floor(height/3)
  local memo=s.w[5] and math.floor((width-left)*.38) or 0
  local names={"1 Projects","2 "..(s.depth and "親子順" or "作成順"),"3 AI 設定","4 記事",s.side}
  local hints={"n 新規  X 削除  U 復元","s 表示順  Enter 開く","","",s.draft and "Ctrl-s 送信  q 戻る" or "n 新規  d 削除  BS 戻る"}
  for i,w in ipairs(s.w) do
    local right,big=i>=4,i==s.zoom
    api.nvim_win_set_config(w,{relative="editor",style="minimal",border="rounded",
      row=(big or right) and 0 or (i-1)*unit,col=(big or not right) and 0 or i==5 and width-memo or left,
      width=math.max(1,(big and width or i==5 and memo or right and width-left-memo or left)-2),
      height=math.max(1,(big and height or right and height or i==3 and height-2*unit or unit)-2),
      zindex=big and 46 or 45})
    vim.wo[w].wrap=right
    vim.wo[w].cursorline=i<=2
    D.frame(w,names[i],hints[i],api.nvim_get_current_win()==w)
  end
  V.status(s)
end

function V.help(s,i)
  local panel=i
  if i==5 then
    if s.draft then panel=7
    elseif vim.bo.buftype=="" then panel=6 end
  end
  local names={"1 プロジェクト","2 記事ツリー","3 AI 設定","4 記事","5 メモ一覧","5 メモ編集","5 下書き"}
  local prefix=vim.fn.keytrans(api.nvim_replace_termcodes(s.prefix,true,true,true))
  local actions={
    {"n             新規プロジェクト","Enter         開く","X             ゴミ箱へ移動","U             復元"},
    {"Enter         選択した記事を開く","s             作成順・親子順の切替"},
    {"[ / ]         AI 設定・記事作成時のトークン数・セッション",
     "セッション一覧で j/k 選択、Enter 切替","n 新規    f 最新状態から分岐    r 名前変更",
     "yi ID をコピー    yc CLI 再開コマンドをコピー","モデルの変更はパネル4で "..prefix.."m"},
    {"[ / ]         親記事・本線の続き","{ / }         前・次の兄弟記事",
     "ta / tb       本線・分岐の下書き（選択中は引用）","Ctrl+s        保存して質問を送信",
     "tc            Labo を閉じて元のタブで記事を開く",
     "yi / yc       セッション ID/ CLI 再開コマンドをコピー",
     "ys            実験ディレクトリをコピー","Ctrl+w 1 / 2  プロジェクト・記事ツリー",
     prefix.."a            同じ記事で返信",
     prefix.."r            回答修正（例「回答3について …」）",
     prefix.."m  モデル選択    "..prefix.."x  生成中断"},
    {"n             新しいメモ","Enter         編集","d             完全削除（確認あり）",
     "q / BS        メモを閉じる","Esc           記事に移動"},
    {":w            メモを保存","BS            メモ一覧へ","Esc           記事に移動"},
    {"Ctrl+s        子記事を作成して送信","q             下書きを閉じる（変更時は確認）"},
  }
  local lines=actions[panel]
  if AI.source_skill and (panel==4 or panel==7) then
    table.insert(lines,"挿入時 $      質問先頭でスキル補完（Ctrl+n → Ctrl+y）")
    if panel==4 then table.insert(lines,"              返信でも使用可。Ctrl+e で取消") end
  end
  if i<=4 then
    table.insert(lines,prefix.."f / "..prefix.."g       記事タイトル / 全文検索")
    table.insert(lines,prefix.."F / "..prefix.."G       全プロジェクトで同じ検索")
  end
  if i<=3 then table.insert(lines,"q             Labo を閉じる") end
  if panel~=7 then
    table.insert(lines,"te            メモ開閉")
    table.insert(lines,"+             拡大・復帰")
  end
  vim.list_extend(lines,{"","1〜5           パネル移動","Tab / S-Tab   次・前のパネル","H             このキー一覧"})
  local b=V.buffer(lines)
  vim.bo[b].modifiable=false
  local width=math.min(60,math.max(1,vim.o.columns-6))
  local height=math.min(#lines,math.max(1,vim.o.lines-6))
  local w=api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    width=width,height=height,row=math.floor((vim.o.lines-height-2)/2),
    col=math.floor((vim.o.columns-width-2)/2),zindex=90})
  s.help=w
  D.frame(w,names[panel].." · キー一覧","H / q / Esc  閉じる")
  for _,key in ipairs({"H","q","<Esc>"}) do
    V.map(b,key,function() api.nvim_win_close(w,true) end)
  end
end

function V.popup(title,lines,accept)
  local b=V.buffer(lines)
  local w=api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    row=2,col=3,width=vim.o.columns-8,height=math.min(vim.o.lines-7,lines and 30 or 6),zindex=90})
  vim.bo[b].modifiable=not lines
  D.frame(w,title,accept and (lines and "Enter 採用  q 戻る" or "Enter 送信  q 戻る") or "q 閉じる")
  local function close() api.nvim_win_close(w,true) end
  V.map(b,"q",close)
  V.map(b,"<Esc>",close)
  if accept then
    V.map(b,"<CR>",function()
      local text=vim.trim(table.concat(api.nvim_buf_get_lines(b,0,-1,false),"\n"))
      if text=="" then return end
      if accept(text)==false then return end
      close()
    end)
  end
  if not lines then vim.cmd.startinsert() end
  return b
end

function V.models(s)
  local items={"Codex の既定"}
  local choices={false}
  local found=false
  for _,m in ipairs(s.models) do
    local isDefault=s.default_model and m.id==s.default_model.id and m.effort==s.default_model.effort
    table.insert(items,m.label.." · "..modelName(m)..(isDefault and " (Labo の既定)" or ""))
    table.insert(choices,m)
    found=found or isDefault
  end
  if s.default_model and not found then
    table.insert(items,"Labo の既定 · "..modelName(s.default_model))
    table.insert(choices,s.default_model)
  end
  table.insert(items,"モデル ID を直接入力")
  local function choose(item)
    if not item then return end
    local i=vim.fn.index(items,item)+1
    if i==#items then
      vim.ui.input({prompt="モデル ID: "},function(id)
        if id and vim.trim(id)~="" then s.model={id=vim.trim(id)}; V.status(s) end
      end)
    else s.model=choices[i] or nil; V.status(s) end
  end
  local ok,pickers=pcall(require,"telescope.pickers")
  if not ok then return vim.ui.select(items,{prompt="AI モデル"},choose) end
  local actions=require("telescope.actions")
  pickers.new({},{
    prompt_title="AI · "..modelName(s.model),
    finder=require("telescope.finders").new_table({results=items}),
    sorter=require("telescope.config").values.generic_sorter({}),
    attach_mappings=function(b)
      actions.select_default:replace(function()
        local e=require("telescope.actions.state").get_selected_entry()
        actions.close(b)
        if e then choose(e.value) end
      end)
      return true
    end,
  }):find()
end
return V
