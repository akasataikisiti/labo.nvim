-- Interleaved creation order, with a side question before the main reply.
local graph=require("labo.streams").graph
local tree={turns={},parent={[2]=1,[3]=1,[4]=2,[5]=1,[6]=3,[7]=2},
  children={{2,3,5},{4,7},{6},{},{},{},{}},titles={},meta={}}
for i=1,7 do
  tree.turns[i]=i
  tree.titles[i]="Q"..i
  tree.meta[i]={edge=(i==2 or i==5 or i==7) and "aside" or "next"}
end
local rows,ids=graph(tree,{})
assert(vim.deep_equal(rows,{
  "●─┬─┐   Q1",
  "│ ●─│─┐ ↳ Q2",
  "● │ │ │ Q3",
  "│ ● │ │ Q4",
  "│   ● │ ↳ Q5",
  "●     │ Q6",
  "      ● ↳ Q7",
}),vim.inspect(rows))
assert(vim.deep_equal(ids,{1,2,3,4,5,6,7}))
rows,ids=graph(tree,{[2]=true})
assert(vim.deep_equal(ids,{1,2,3,5,6}))
assert(rows[2]=="│ ▶ │ ↳ Q2" and rows[4]=="│   ● ↳ Q5")
rows,ids=graph(tree,{[1]=true})
assert(#ids==1 and rows[1]=="▶ Q1")
print("GRAPH PASS")
