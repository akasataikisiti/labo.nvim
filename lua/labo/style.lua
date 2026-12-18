local api,fn=vim.api,vim.fn
local M={ns=api.nvim_create_namespace("labo.style"),icons=true}
local links={
  Focus="DiagnosticInfo",Edge="Comment",Heading="Title",Key="Special",Muted="Comment",
  Selection="Visual",AI="Keyword",Link="Underlined",Done="DiagnosticOk",
  Pending="DiagnosticWarn",Error="DiagnosticError",Code="String",Quote="Comment",
}
local function colors()
  for name,target in pairs(links) do
    api.nvim_set_hl(0,"Labo"..name,{default=true,link=target})
  end
end
colors()
api.nvim_create_autocmd("ColorScheme",{group=api.nvim_create_augroup("LaboColors",{clear=true}),callback=colors})

function M.icon(glyph)
  return M.icons and glyph.." " or ""
end

function M.note_icon()
  if not M.icons then return "" end
  local ok,devicons=pcall(require,"nvim-web-devicons")
  if ok then
    local found,glyph=pcall(devicons.get_icon,"note.md","md")
    if found and glyph then return M.icon(glyph) end
  end
  return M.icon("󰈙")
end

function M.fit(text,width)
  if width<=0 then return "" end
  if fn.strdisplaywidth(text)<=width then return text end
  local lo,hi=0,fn.strchars(text)
  while lo<hi do
    local mid=math.ceil((lo+hi)/2)
    if fn.strdisplaywidth(fn.strcharpart(text,0,mid).."…")<=width then lo=mid else hi=mid-1 end
  end
  return fn.strcharpart(text,0,lo).."…"
end

function M.window(w,active)
  vim.wo[w].winhighlight="FloatBorder:"..(active and "LaboFocus" or "LaboEdge")..
    ",FloatTitle:LaboHeading,FloatFooter:LaboKey,CursorLine:LaboSelection"
  vim.wo[w].linebreak=true
end

function M.frame(w,title,footer,active)
  M.window(w,active~=false)
  local width=api.nvim_win_get_width(w)-2
  api.nvim_win_set_config(w,{title=" "..M.fit(title,width).." ",footer=" "..M.fit(footer,width).." "})
end

function M.mark(b,row,group,start,stop)
  local opts={priority=group=="Code" and 80 or 120}
  if stop then opts.hl_group="Labo"..group; opts.end_col=stop
  else opts.line_hl_group="Labo"..group end
  api.nvim_buf_set_extmark(b,M.ns,row-1,start or 0,opts)
end

-- Decoration stays out of the text used for copying, quoting and AI prompts.
function M.paint(b,lines)
  api.nvim_buf_clear_namespace(b,M.ns,0,-1)
  local patterns={["%*%*.-%*%*"]="Heading",["`[^`]+`"]="Code",
    ["%[.-%]%b()"]="Link",["^https?://%S+"]="Link",["^%s*[-*+] "]="Key"}
  local fence
  for i,line in ipairs(lines) do
    local delim=line:match("^%s*([~`][~`][~`]+)")
    if delim and (not fence or delim==fence) then
      fence=not fence and delim or nil
      M.mark(b,i,"Muted")
    elseif fence then
      M.mark(b,i,"Code")
    elseif line:match("^#+%s") then M.mark(b,i,"Heading")
    elseif line:find("^→ 次の一手") then M.mark(b,i,"Pending")
    elseif line:find("^会話 %d+ 件") then M.mark(b,i,"AI")
    elseif line:find("^関連ノート ") then M.mark(b,i,"Focus")
    elseif line:find("^作成 ") or line:find("^出典 ") then M.mark(b,i,"Muted")
    elseif line:find("^>") then M.mark(b,i,"Quote")
    elseif line:match("^%d+:%d%d") then M.mark(b,i,"Key",0,#line:match("^%d+:%d%d"))
    elseif line:find("取得失敗",1,true) then M.mark(b,i,"Error")
    else
      for pattern,group in pairs(patterns) do
        for first,last in line:gmatch("()"..pattern.."()") do M.mark(b,i,group,first-1,last-1) end
      end
    end
  end
end

function M.markdown(b)
  -- The built-in parser is optional. Keep scratch buffers free of ftplugin mappings.
  if vim.treesitter and vim.treesitter.start then pcall(vim.treesitter.start,b,"markdown") end
end

function M.notify(message,level)
  if not level and (message:find("失敗") or message:find("見つかりません")) then level=vim.log.levels.ERROR end
  vim.notify(message,level or vim.log.levels.INFO,{title="labo.nvim"})
end

local timer
function M.stop_busy()
  if timer then
    timer:stop()
    timer:close()
    timer=nil
  end
end

function M.busy(label)
  M.stop_busy()
  local frames={"⠋","⠙","⠹","⠸","⠼","⠴","⠦","⠧","⠇","⠏"}
  local tick=0
  local active=vim.uv.new_timer()
  timer=active
  active:start(200,140,vim.schedule_wrap(function()
    if timer~=active or fn.mode()~="n" or fn.getcmdtype()~="" then return end
    tick=tick%#frames+1
    api.nvim_echo({{frames[tick].." Codex "..label.."  ","LaboAI"},{":LaboStop 中断","LaboMuted"}},false,{})
  end))
end

return M
