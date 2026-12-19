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

-- Draw one rail per fork, keeping linear conversations in a single column.
function M.graph(tree,fold)
  local rows,ids={},{}
  local function visit(id,prefix,join)
    local children=tree.children[id]
    local title=tree.titles[id]
    local label=({video="映",dev="開",learn="学",research="調",notes="整"})[tree.meta[id].mode]
    if label then title="["..label.."] "..title end
    local node=fold[id] and #children>0 and "▶ " or "● "
    local side=tree.meta[id].edge=="aside" and "↳ " or ""
    table.insert(ids,id)
    table.insert(rows,prefix..join..node..side..title)
    if fold[id] then return end
    local rail=join=="├─" and "│ " or join=="└─" and "  " or ""
    for i,child in ipairs(children) do
      local fork=#children>1 or tree.meta[child].edge=="aside"
      visit(child,prefix..rail,fork and (i==#children and "└─" or "├─") or "")
    end
  end
  for _,id in ipairs(tree.roots) do visit(id,"","") end
  return rows,ids
end
return M
