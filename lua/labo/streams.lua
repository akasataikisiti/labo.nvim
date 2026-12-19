local S=require("labo.store")
local M={names={question="Question Stream",development="Development Stream"}}

function M.index(path)
  local groups={question={},development={}}
  for _,turn in ipairs(S.thread(path)) do
    table.insert(groups[S.stream(turn)],turn)
  end
  return groups
end

-- A continuation of a side branch stays on that branch.
function M.main(tree)
  local main,rows={},{}
  for id in ipairs(tree.turns) do
    local parent=tree.parent[id]
    if not parent or (main[parent] and tree.meta[id].edge~="aside") then
      main[id]=true
      table.insert(rows,id)
    end
  end
  return rows
end

-- Rows stay in creation order. A live column points to its next visible turn.
function M.graph(tree,fold)
  local rows,ids,columns,pending={},{},{},{}
  local width=1
  local function reserve(id,col)
    while pending[col] do col=col+1 end
    pending[col],columns[id]=id,col
    width=math.max(width,col)
    return col
  end
  for id in ipairs(tree.turns) do
    if not tree.parent[id] then reserve(id,1) end
    local col=columns[id]
    -- Descendants of a collapsed node never receive a column.
    if col then
      pending[col]=nil
      local children=tree.children[id]
      local closed=fold[id] and #children>0
      local fork,last={},col
      if not closed and #children>0 then
        local main=children[1]
        for _,child in ipairs(children) do
          if tree.meta[child].edge~="aside" then main=child; break end
        end
        reserve(main,col)
        for _,child in ipairs(children) do
          if child~=main then
            last=reserve(child,last+1)
            fork[last]=true
          end
        end
      end
      local cells={}
      for lane=1,width do
        local mark=pending[lane] and "│" or " "
        if lane==col then mark=closed and "▶" or "●"
        elseif fork[lane] then mark=lane==last and "┐" or "┬" end
        cells[lane]=mark..(lane>=col and lane<last and "─" or " ")
      end
      local meta=tree.meta[id]
      local label=({video="映",dev="開",learn="学",research="調",notes="整"})[meta.mode]
      local title=(meta.edge=="aside" and "↳ " or "")..(label and "["..label.."] " or "")..tree.titles[id]
      rows[#rows+1]={graph=table.concat(cells),width=width,title=title}
      ids[#ids+1]=id
    end
  end
  for i,row in ipairs(rows) do
    rows[i]=row.graph..string.rep(" ",(width-row.width)*2)..row.title
  end
  return rows,ids
end
return M
