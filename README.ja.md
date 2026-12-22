[English](README.md) | 日本語

# neovim_doctor

あなたの vimrc を読み込んだ Neovim で、何が使えて何が使えないかを調べます。

キーを押すと何が起きるかを、map → command → function → 外部コマンドの順にたどり、どこで途切れているか、
どの設定に上書きされているかを、ファイル名と行番号つきで表示します。割り当ての中身は実行しません。

```
:NeovimDoctor key Q

Q (ノーマル)  ✗ 使えない
  ✓ map      Q → :NoSuchCommand<CR>
             ~/.config/nvim/init.vim:4
    └ ✗ command  :NoSuchCommand
                 コマンドが存在しない
  元からある機能を置き換えている: Q  replay last recorded register
  定義の履歴 (読み込んだ順)
    ~/.config/nvim/init.vim:3  gq
    ~/.config/nvim/init.vim:4  :NoSuchCommand<CR>  ← 今効いている
```

## 必要なもの

Neovim 0.12 以降。ほかに入れるものはありません。

## インストール

[vim-plug](https://github.com/junegunn/vim-plug):

```vim
Plug 'oskbt/neovim_doctor'
```

[lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ 'oskbt/neovim_doctor', cmd = 'NeovimDoctor' }
```

## 使い方

| コマンド | すること |
|---|---|
| `:NeovimDoctor` | 設定全体を調べ、問題のあるものを並べる |
| `:NeovimDoctor key <leader>f` | キーの先をたどる。`-m nx` でモードを絞る |
| `:NeovimDoctor command Files` | コマンドの先をたどる |
| `:NeovimDoctor function foo#bar` | 関数の先をたどる |
| `:NeovimDoctor options` | 標準から変えたオプションと、その値・設定した場所・効き目を調べる |
| `:NeovimDoctor autocmds` | autocmd の呼び先と、二重の登録を調べる |
| `:NeovimDoctor features` | 移動・レジスタ・検索・折りたたみ・補完などの機能と、その裏側にある外部ツールが使えるかを試す |
| `:NeovimDoctor help` | `:help` に載っている項目を全部調べる。`help keys` のように種類を絞れる |
| `:NeovimDoctor ssh myhost` | `:connect ssh://` に使う ssh で、実際にそのホストへ入れるか試す |

結果の画面では、`<CR>` でカーソル行のファイルと行を開き、`q` で閉じます。

オプション:

- `-a` で、プラグイン自身の問題と、省略した分も出します。
- `-f {ファイル}` で、そのファイルを開いた状態で調べます。ファイル種別ごとの割り当てが見えます。
  `:NeovimDoctor key` は、今開いているファイルを自動で使います。
- `--nvim {パス}` で、別の版の Neovim で同じ設定を調べます。
- `-u {vimrc}` で、別の設定を調べます。

表示の言語は `v:lang` に従います。選ぶときは `g:neovim_doctor_lang` に `'ja'` か `'en'` を設定してください。

### シェルから使う

プラグインとして入れなくても同じ検査ができます。設定が壊れて起動しないときに使えます。中身はすべて Lua で、
`neovim_doctor` (sh)・`neovim_doctor.cmd`・`neovim_doctor.ps1` は次のコマンドを呼ぶだけの入り口です。

```
nvim -l lua/neovim_doctor/cli.lua key "<leader>f"
```

Windows のコマンドプロンプトでは `<` `>` が特別な意味を持つので、`{leader}f` と書いてください。
オプションの一覧は `--help` で出ます。

## 見つけるもの

- 存在しないコマンド・関数・Lua モジュール・外部コマンドを呼んでいる割り当て
- 割り当てのない `<Plug>` を呼んでいる
- 引数の過不足や、`-bar` のないコマンドの後ろに書いた `|`
- あとの定義に上書きされた割り当て、消えた割り当て、バッファ専用の割り当てに隠れた割り当て
- 続きのあるキーがあって待たされる割り当て、前半のキーに塞がれて届かない標準のキー
- 効いていないオプション (`ignorecase` のない `smartcase`、書き込めない `undodir` など) と、何度も設定しているオプション
- 呼び先のない autocmd と、`augroup` で消していないために重なった autocmd
- 動きが標準と変わっている機能と、その原因のオプション
- 設定が原因で使えない機能 (何も設定していない Neovim と比べます)

記号の意味: `✓` 使える、`✗` 使えない、`!` 条件によって使えない、`?` その先は分からない、`↺` 別のものに置き換えてある

## 知っておくこと

- **設定は、別に起動した Neovim で実際に読み込みます。** 起動時に通信やファイルの書き込みをするプラグインは、
  ふだんと同じように動きます。shada・スワップファイルと、終了時の autocmd は動かしません。
- **信頼できない設定には使わないでください。** 設定を読み込むと、そこに書かれた処理が実行されます。
- 実行時に組み立てるコマンド (`:execute` など)、辞書に入った関数、まだ読み込まれていないプラグインの先は、
  追い切れないことがあります。
- 「使える」は、経路が最後までつながっているという意味です。期待どおりの結果になることまでは確かめません。
- 機能は、割り当てを通さず一時バッファで試します。関わるキーが割り当て直されていれば `↺` で示します。
- キーの届き方は端末ごとに違うので調べません。
- Windows の `:terminal` は、シェルから実行し、結果を画面に直接出しているときだけ試します。

## テスト

```
nvim -l tests/run.lua
nvim --clean -l tests/plugin.lua
```

## ライセンス

MIT。[LICENSE](LICENSE) を参照してください。
