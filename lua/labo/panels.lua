-- Help and preview operations are local to the dashboard's scratch buffers.
local api,fn=vim.api,vim.fn
local D=require("labo.style")
local S=require("labo.store")
local M={}
local names={"Projects","Streams","会話ツリー","本文"}
function M.footer(s,width)
  local k=s.keys
  local hint=s.turn and (k.continue.." 続き  "..k.branch.." 分岐") or s.view=="Overview" and "Enter リンク  D 参考" or k.continue.." 質問"
  if s.result then hint="Enter 編集  Esc 戻る" end
  local text=k.memo.." メモ  "..hint
  if fn.strdisplaywidth(text)+14<width then text=text.."  ? 操作  Esc 戻る" end
  return text
end

function M.help(s,i)
  local k=s.keys
  local lines={"# "..i.."  "..names[i],""}
  local by_panel={
    {"n 新規   i URL   p 作業場所から登録   gn 新規の質問",
     "d 作業場所   D 参考コードのディレクトリ   o 開く   gR 再開",
     "T 種類   # タグ   * お気に入り   A アーカイブ   F 絞り込み",
     "X プロジェクトをゴミ箱へ   U 復元",
     "f プロジェクト内のファイル検索   r プロジェクト内の全文検索",
    "Enter 概要を読む   h 会話履歴   / プロジェクト検索"},
    {"[ ]  Info → Question → Development → Info",
     "Info の件数は寄り道を含みます。Enter で選択した一覧へ。",
     "各一覧は本流のみ。Enter で本文へ。/ で絞り込み。"},
    {"[ ] ストリーム切替   Enter 質問と回答を読む   / 会話検索",
     "h / l 折りたたみ・展開   za 開閉   H / L 親・最初の子",
     "● 質問   │ 他の枝   ↳ 寄り道   ▶ 折りたたみ   S 学習ノート"},
    {k.continue.." 続き   "..k.branch.." 分岐   v / V で選択して同じキーで抜粋に質問",
     k.memo.." メモを開閉   5 メモへ   n 新規   d 削除   BS 一覧",
     "Enter Markdown リンクを開く・会話なら Research   gx URL",
     "[ ] 前後の項目   H / L 親・最初の子   Y コピー   Esc 戻る",
     "gN 新しい話題   gV 動画   / 本文検索   n / N 次・前の一致"},
  }
  vim.list_extend(lines,by_panel[i])
  vim.list_extend(lines,{"","## 共通",
    "1–4 パネル移動   "..k.zoom.." 全画面切替   q 閉じる",
    "a 質問   R 調査   Q 疑問   P 回答取込   K 知識ノート   e 編集",
    "<leader>ff ファイル検索   <leader>fr 全文検索   gp プロジェクト"})
  local width=math.min(vim.o.columns-6,82)
  local height=math.min(vim.o.lines-6,#lines+4)
  local b=api.nvim_create_buf(false,true)
  require("labo.search").bind(b)
  vim.bo[b].bufhidden="wipe"
  api.nvim_buf_set_lines(b,0,-1,false,lines)
  vim.bo[b].modifiable=false
  local w=api.nvim_open_win(b,true,{relative="editor",style="minimal",border="rounded",
    width=width,height=height,row=math.floor((vim.o.lines-height)/2)-1,
    col=math.floor((vim.o.columns-width)/2)-1,zindex=95})
  D.frame(w,"操作ガイド","j/k スクロール  ? / q / Esc 戻る")
  D.paint(b,lines)
  vim.wo[w].wrap=true
  for _,k in ipairs({"q","?","<Esc>","<BS>"}) do
    vim.keymap.set("n",k,function() api.nvim_win_close(w,true) end,{buffer=b,nowait=true})
  end
end

function M.copy(s)
  local text
  if s.turn then
    local _,answer=S.dialogue(s.turn)
    text=answer
  else
    text=table.concat(api.nvim_buf_get_lines(s.b[4],0,-1,false),"\n")
  end
  if fn.has("clipboard")==1 then fn.setreg("+",text) end
  fn.setreg('"',text)
  D.notify(s.turn and "回答をコピーしました" or "表示内容をコピーしました")
end

function M.selection(s,key,done)
  local mode=fn.mode()
  local lines=fn.getregion(fn.getpos("v"),fn.getpos("."),{type=mode})
  vim.cmd("normal! \27")
  local text=vim.trim(table.concat(lines,"\n"))
  if not s.path or text=="" then return D.notify("本文を選択してください") end
  local source=s.turn or s.note or s.path
  if key=="Q" then
    require("labo.questions").capture(source,(text:gsub("\n"," ")))
  elseif key=="m" then
    local block={"","### プレビューからの引用"}
    if source~=s.path then table.insert(block,S.link(source,"引用元")) end
    for _,l in ipairs(lines) do table.insert(block,"> "..l) end
    S.append(s.path,block)
    D.notify("プロジェクトノートに引用を追加しました")
  else
    if key=="b" and not s.turn then return D.notify("会話を選択すると分岐できます") end
    local path,parent=s.path,s.turn
    local default=key=="b" and fn.strcharpart(text:gsub("\n"," "),0,40).."とは？" or ""
    vim.ui.input({prompt=key=="b" and "分岐先の質問: " or "選択部分への質問: ",default=default},function(q)
      if not q or vim.trim(q)=="" then return end
      require("labo.ai").ask(path,q,done,parent,{branch=key=="b",continue=key=="continue",stream=s.stream,excerpt="抜粋：\n"..text})
    end)
  end
end
return M
