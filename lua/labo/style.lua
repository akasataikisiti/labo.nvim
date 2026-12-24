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

function M.notify(message,level)
  if not level and (message:find("失敗") or message:find("見つかりません")) then level=vim.log.levels.ERROR end
  vim.notify(message,level or vim.log.levels.INFO,{title="labo.nvim"})
end

return M
