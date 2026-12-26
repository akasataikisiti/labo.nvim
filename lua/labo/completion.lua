local api,fn=vim.api,vim.fn
local M={}

local function atStart(s,b,line,col)
  if not api.nvim_get_current_line():sub(1,col):match("^%s*$") then return false end
  local reply=b==s.reply
  if not reply and not (s.draft and s.draft.b==b)
    and not (s.p and api.nvim_get_current_win()==s.w[4] and b==api.nvim_win_get_buf(s.w[4])) then return false end
  local i=line-1
  while i>0 do
    local text=api.nvim_buf_get_lines(b,i-1,i,false)[1]
    if not text:match("^%s*$") then
      if reply or (text~="## 最初の質問" and text~="## 質問") then return false end
      -- A Markdown heading in an answer is not a question field.
      local before=api.nvim_buf_get_lines(b,0,i,false)
      local doc=require("labo.store").parse(before)
      return not doc.start and doc.question==""
    end
    i=i-1
  end
  return reply
end

function M.start(s)
  local line,col=unpack(api.nvim_win_get_cursor(0))
  if not atStart(s,api.nvim_get_current_buf(),line,col) then
    return require("labo.style").notify("質問の先頭にカーソルを移動してください")
  end
  -- Trigger the same InsertCharPre completion as typing a literal $.
  api.nvim_feedkeys("i$","n",false)
end

local function offer(b,col,items)
  local old=vim.bo[b].completeopt
  vim.bo[b].completeopt="menuone,noinsert,noselect"
  -- Temporarily bypass insert mappings that would open a second completion menu.
  local saved={}
  for _,key in ipairs({"<C-n>","<C-p>","<C-y>","<C-e>"}) do
    local map=fn.maparg(key,"i",false,true)
    if not vim.tbl_isempty(map) then
      saved[key]=map
      vim.keymap.set("i",key,key,{buffer=b,nowait=true})
    end
  end
  api.nvim_create_autocmd("CompleteDone",{buffer=b,once=true,callback=function()
    vim.bo[b].completeopt=old
    for key,map in pairs(saved) do
      vim.keymap.del("i",key,{buffer=b})
      if map.buffer==1 then fn.mapset("i",false,map) end
    end
  end})
  fn.complete(col,items)
end

function M.setup(s)
  api.nvim_create_autocmd("InsertCharPre",{group=s.group,callback=function(ev)
    if vim.v.char~="$" then return end
    local b=ev.buf
    local line,col=unpack(api.nvim_win_get_cursor(0))
    if not atStart(s,b,line,col) then return end
    vim.schedule(function()
      if fn.mode()~="i" or api.nvim_get_current_buf()~=b or fn.line(".")~=line
        or fn.col(".")~=col+2 or api.nvim_get_current_line():sub(col+1,col+1)~="$" then return end
      local items=vim.tbl_map(function(skill)
        return {word="$"..skill.." ",abbr="$"..skill,menu="[Labo]"}
      end,require("labo.ai").skills(s))
      if #items>0 then offer(b,col+1,items) end
    end)
  end})
end
return M
