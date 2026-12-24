# labo.nvim

Neovim で質問と回答を Markdown に残す学習ノートです。左にプロジェクト・記事ツリー・AI 設定、右に記事、必要なときだけ右端に下書きかメモを表示します。設計の詳細は [SPEC.md](SPEC.md) にあります。

## 導入

Neovim 0.11 以降、Telescope、plenary を使います。AI への送信には認証済みの Codex CLI が必要です。以下は lazy.nvim でこの作業コピーを読む例です。既存の登録がある場合は旧コマンドとキーマップを外して置き換えてください。

```lua
return {
  {
    dir = vim.fn.expand("~/ai_work/labo.nvim"),
    name = "labo.nvim",
    main = "labo",
    cmd = "Labo",
    keys = { { "<leader>aa", "<cmd>Labo<cr>", desc = "Labo" } },
    dependencies = { "nvim-telescope/telescope.nvim", "nvim-lua/plenary.nvim" },
    opts = {
      prefix = "s",
      root = "~/labo_wiki",
      default_model = { id = "gpt-6.3-astra", effort = "low" },
      models = {
        { label = "要約用", id = "gpt-6.3-astra", effort = "low" },
        { label = "詳しい解説用", id = "gpt-6.3-astra", effort = "medium" },
      },
    },
  },
}
```

## 個人設定を変えずに試す

このリポジトリの直下で以下を実行すると、通常の Neovim 設定を読み込まずに起動できます。この場合はモデル選択に標準の選択画面を使います。保存先は通常の `~/labo_wiki/labs/` です。

```sh
nvim --clean --cmd 'set rtp^=.' -c 'lua require("labo").setup()' -c Labo
```

## 最初の質問

1. `:Labo` → `n` で表示名と好きなディレクトリ名を順に入力します。
2. 右側の `init.md` に目的と最初の質問を書きます。URL と実験ディレクトリは任意です。テンプレートの見出しは残してください。
3. ノーマルモードで `Ctrl+s` を押すと質問を保存して送信します。回答も自動保存します。
4. 本文で `ta` は本線、`tb` は分岐です。先に範囲を選択すると引用に入ります。右端で質問を書き、ノーマルモードで `Ctrl+s` を押すと記事が作成されます。未送信の下書きは `q` で閉じます。

## 操作

`:Labo` で開き、もう一度実行すると元のウィンドウに戻ります。未保存の記事・メモや下書きがあるときは閉じません。画面を閉じても AI の処理は続きます。

以下は `prefix = "s"` の例です。本文のノーマルモードでは単独の `s` は何もしません。ツリーの `s` は表示順を切り替えます。設定を省略すると従来の `<localleader>` を使います。

| 場所 | キー |
|---|---|
| 全パネル（ノーマルモード） | `H` で現在のキー一覧を表示。`H` / `q` / `Esc` で閉じる |
| 全パネル（ノーマルモード） | `1` プロジェクト、`2` ツリー、`3` AI 設定、`4` 本文、`5` メモまたは編集中の下書き |
| 全パネル（ノーマルモード） | `Tab` は次、`Shift+Tab` は前。表示中のパネルを番号順に循環 |
| 一覧 | `Enter` 開く、`q` 終了 |
| プロジェクト | `n` 新規、`X` ゴミ箱、`U` 復元 |
| 記事ツリー | `s` 作成順と親子順を切替。● は現在の記事、★ は本線の続き |
| AI 設定（パネル3） | `[` / `]` でパネル4の記事の初回トークン数と AI 設定を切り替え |
| 本文 | `[` 親、`]` 本線の続き、`{` `}` 前後の兄弟、`ys` 実験パスのコピー |
| 本文 | `Ctrl+w 1` / `Ctrl+w 2` で左の一覧へ移動。`q` はマクロ記録 |
| 本文 | `tc` で Labo を閉じ、元のタブで現在の記事を開く。元のウィンドウに未保存の編集がある場合は同じタブ内で分割 |
| 本文 | `sm` モデル選択、`sr` 回答修正、`sx` 中断 |
| 修正 | 入力窓で指示を書き `Esc` → `Enter` で送信。修正案で `Enter` 採用、`q` キャンセル |
| メモ | `te` 開閉、`n` 新規、`Enter` 編集、`:w` 保存、`BS` 一覧、`d` 完全削除、`Esc` 本文 |
| 各パネル | `+` 拡大・復帰 |

`default_model` は起動時とプロジェクト切替時に適用します。省略すると Codex の既定を使います。`sm` で変更しても、同じプロジェクト内では選択を維持します。

初回の回答保存時に Codex CLI が報告した入力・出力トークン数を `project.json` に記録します。合計は両者の和です。回答修正分は含めません。過去の記事など使用量が不明な場合は「記録なし」と表示します。

パネル3には次回のモデル・推論・速度を表示します。未指定の値は Labo 起動時に Codex の config.toml のトップレベルから読み取ります。プロファイルやサーバー側での変更は反映しません。

送信は Neovim ごとに1件です。Labo を閉じても処理は続き、Neovim の終了で中断します。回答が空の既存記事は `Ctrl+s` で再送できます。通常の質問と回答修正では Codex を一時ディレクトリで読み取り専用実行します。質問時には目的、参照URL、親までの経路の引用・質問・回答、今回の引用と質問を送ります。URL 先の動画・字幕の取得は保証されません。修正時には対象の引用・質問・回答と修正指示を送ります。実験パス欄やメモは自動添付しません。

## 任意の追加機能　YouTube 学習資料

[スキル本体](skills/youtube-learning/SKILL.md) を同梱しています。Neovim プラグインの導入だけでは有効になりません。Python 3、yt-dlp、YouTube 用の対応 JS ランタイム、映像確認には FFmpeg が必要です。

1. リポジトリ直下で次を実行します。リンク先はプラグイン更新に追従します。固定したい場合はフォルダを手動でコピーしてください。

   ```sh
   mkdir -p ~/.agents/skills
   ln -sT "$PWD/skills/youtube-learning" ~/.agents/skills/youtube-learning
   ```

2. labo.nvim の `opts` に `source_skill = "youtube-learning",` を追加し、Neovim を再起動します。普段の Codex CLI でも `$youtube-learning` と明示して使えます。動画の URL や質問内容だけでこのスキルが自動選択されることはありません。
3. 起点の参照URL欄に動画 URL を入れ、**質問欄の先頭**にスキル名と空白を付けて送信します。子記事でも同じ指定ができます。

   ```text
   $youtube-learning 参照URLの字幕を取得し、話の順に時刻付きで要約してください。
   ```

   ```text
   $youtube-learning 09:30〜09:38 の画面に出る数式と日本語の文字を確認してください。
   ```

この指定をした質問のみ、Codex CLI の作業場所をプロジェクトの `sources/` にし、`workspace-write` とネットワーク通信を有効にします。通信先を YouTube のみに制限する設定ではありません。信頼できるスキルと質問で使ってください。権限は実行環境にも依存します。スキル指定は親記事から継承しません。

字幕原本・時刻付きの `transcript.md`・`metadata.json`・必要な区間の静止画は `sources/youtube/<動画ID>/` に保存し、同じ条件で再利用します。音声は取得しません。指定区間は1回60枚までです。字幕や映像を取得できない動画もあります。プロジェクトのゴミ箱移動・復元には資料も含まれます。

## 保存と復元

新形式は `~/labo_wiki/labs/<名前>/` に保存します。旧データの移行は行いません。`project.json` と `articles/`、`memo/` をまとめてバックアップしてください。添付は `articles/assets/` に置けます。実験コードは必ずプロジェクト外に置いてください。

`X` はプロジェクト全体を `~/labo_wiki/.trash/projects/` に移します。完全削除は手動です。メモ単体の削除は復元できません。

## テスト

プロジェクト直下で実行します。テスト用 Wiki は一時ディレクトリに作成し、AI 応答は模擬します。

```sh
nvim --clean --headless --cmd 'set rtp^=.' -l tests/storage.lua
nvim --clean --headless --cmd 'set rtp^=.' -l tests/minimal.lua
```

`tests/telescope.lua` の実行時は Telescope と plenary のディレクトリも runtimepath に追加してください。
