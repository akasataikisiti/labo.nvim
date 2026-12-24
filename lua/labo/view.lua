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
  vim.keymap.set(mode or "n",key,V.guard(f),{buffer=b,silent=true,nowait=true})
end
function V.list(w,lines,row)
  local b=api.nvim_win_get_buf(w)
  vim.bo[b].modifiable=true
  api.nvim_buf_set_lines(b,0,-1,false,lines)
  vim.bo[b].modifiable=false
  api.nvim_win_set_cursor(w,{math.max(1,math.min(row or 1,#lines)),0})
end
local frames={"⠋","⠙","⠹","⠸","⠼","⠴","⠦","⠧","⠇","⠏"}
function V.status(s)
  local w=s.w[4]
  if not api.nvim_win_is_valid(w) then return end
  local title="4 記事 · "..(s.model or "Codex の既定")
  local j=AI.job
  if j then
    local label=j.revision and " 回答修正中 " or " 回答生成中 "
    title=frames[math.floor(vim.uv.now()/140)%10+1]..label..j.p.name.." #"..j.id
  end
  D.frame(w,title,"ta 続き  tb 分岐  Ctrl-s 送信",api.nvim_get_current_win()==w)
end
function V.timer(s)
  if s.timer then s.timer:close(); s.timer=nil end
  V.status(s)
  if AI.job then
    local t=vim.uv.new_timer()
    s.timer=t
    t:start(140,140,vim.schedule_wrap(function() if s.timer==t then V.status(s) end end))
  end
end
function V.layout(s)
  local width,height=vim.o.columns,vim.o.lines-2
  local left=math.max(19,math.min(50,math.floor(width*(width<100 and .36 or .31))))
  local unit=math.floor(height/3)
  local memo=s.w[5] and math.floor((width-left)*.38) or 0
  local names={"1 Projects","2 "..(s.depth and "親子順" or "作成順"),"3 予約","4 記事",s.side}
  local hints={"n 新規  X 削除  U 復元","s 表示順  Enter 開く","","",s.draft and "Ctrl-s 送信  q 戻る" or "n 新規  d 削除  BS 戻る"}
  for i,w in ipairs(s.w) do
    local right,big=i>=4,i==s.zoom
    api.nvim_win_set_config(w,{relative="editor",style="minimal",border="rounded",
      row=(big or right) and 0 or (i-1)*unit,col=(big or not right) and 0 or i==5 and width-memo or left,
      width=math.max(1,(big and width or i==5 and memo or right and width-left-memo or left)-2),
      height=math.max(1,(big and height or right and height or i==3 and height-2*unit or unit)-2),
      zindex=big and 60 or 45})
    vim.wo[w].wrap=right
    vim.wo[w].cursorline=not right
    D.frame(w,names[i],hints[i],api.nvim_get_current_win()==w)
  end
  V.status(s)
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
      accept(text)
      close()
    end)
  end
  if not lines then vim.cmd.startinsert() end
end

function V.models(s)
  local items={"Codex の既定"}
  for _,m in ipairs(s.models) do table.insert(items,m.label.." · "..m.id) end
  table.insert(items,"モデル ID を直接入力")
  local function choose(item)
    if not item then return end
    local i=vim.fn.index(items,item)+1
    if i==#items then
      vim.ui.input({prompt="モデル ID: "},function(id)
        if id and vim.trim(id)~="" then s.model=vim.trim(id); V.status(s) end
      end)
    else s.model=i>1 and s.models[i-1].id or nil; V.status(s) end
  end
  local ok,pickers=pcall(require,"telescope.pickers")
  if not ok then return vim.ui.select(items,{prompt="AI モデル"},choose) end
  local actions=require("telescope.actions")
  pickers.new({},{
    prompt_title="AI · "..(s.model or items[1]),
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
