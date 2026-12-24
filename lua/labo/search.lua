local S=require("labo.store")
local M={}

-- Read registered articles once per picker. Never traverse memo, sources or trash.
local function collect(projects,full)
  local articles={}
  for _,p in ipairs(projects) do
    for id in ipairs(p.a) do
      local file=S.file(p,id)
      local lines=S.read(file)
      local title=S.title(S.parse(lines),id)
      table.insert(articles,{project=p,id=id,file=file,title=title,
        label=p.name.." #"..id.." · "..title,lines=full and lines or nil})
    end
  end
  return articles
end

local function titleEntry(article)
  return {value=article,filename=article.file,ordinal=article.title,display=article.label}
end

local function matches(articles,prompt)
  local results={}
  if prompt=="" then return results end
  local ignoreCase=not prompt:find("%u")
  for _,article in ipairs(articles) do
    for n,line in ipairs(article.lines) do
      local col=(ignoreCase and line:lower() or line):find(prompt,1,true)
      if col then
        table.insert(results,{value=article,filename=article.file,lnum=n,col=col,
          ordinal=line,text=line,display=article.project.name.." #"..article.id..":"..n.." · "..vim.trim(line)})
      end
    end
  end
  return results
end

function M.open(projects,scope,full,choose)
  local pickers=require("telescope.pickers")
  local finders=require("telescope.finders")
  local config=require("telescope.config").values
  local actions=require("telescope.actions")
  local articles=collect(projects,full)
  local finder,sorter
  if full then
    finder=finders.new_dynamic({
      fn=function(prompt) return matches(articles,prompt) end,
      entry_maker=function(entry) return entry end,
    })
    sorter=require("telescope.sorters").highlighter_only()
  else
    finder=finders.new_table({results=articles,entry_maker=titleEntry})
    sorter=config.generic_sorter({})
  end
  pickers.new({},{
    prompt_title=scope..(full and " · 全文検索" or " · 記事タイトル"),
    finder=finder,sorter=sorter,
    previewer=full and config.grep_previewer({}) or config.file_previewer({}),
    attach_mappings=function(b)
      -- Keep all selection variants in Labo instead of splitting a panel.
      local function select()
        local entry=require("telescope.actions.state").get_selected_entry()
        if not entry then return end
        actions.close(b)
        choose(entry.value,entry.lnum or 1,entry.col or 1)
      end
      for _,action in ipairs({actions.select_default,actions.select_horizontal,actions.select_vertical,actions.select_tab}) do
        action:replace(select)
      end
      return true
    end,
  }):find()
end
return M
