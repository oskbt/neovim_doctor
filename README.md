English | [日本語](README.ja.md)

# vimrc_tuner

Finds out what works and what does not in Neovim with your vimrc.

It follows what happens when you press a key, from the mapping to the command, the function and the external
program, and shows where the path breaks and which setting overrides which, with file names and line numbers.
What the mappings do is not run.

```
:VimrcTuner key Q

Q (Normal)  ✗ broken
  ✓ map      Q → :NoSuchCommand<CR>
             ~/.config/nvim/init.vim:4
    └ ✗ command  :NoSuchCommand
                 no such command
  replaces the built-in: Q  replay last recorded register
  definitions, in load order
    ~/.config/nvim/init.vim:3  gq
    ~/.config/nvim/init.vim:4  :NoSuchCommand<CR>  ← in effect
```

## Requirements

Neovim 0.12 or later. Nothing else.

## Installation

[vim-plug](https://github.com/junegunn/vim-plug):

```vim
Plug 'oskbt/vimrc_tuner'
```

[lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ 'oskbt/vimrc_tuner', cmd = 'VimrcTuner' }
```

## Usage

| Command | What it does |
|---|---|
| `:VimrcTuner` | Checks the whole config and lists what has problems |
| `:VimrcTuner key <leader>f` | Follows a key. `-m nx` limits the modes |
| `:VimrcTuner command Files` | Follows a command |
| `:VimrcTuner function foo#bar` | Follows a function |
| `:VimrcTuner options` | Shows the options you changed, where, and whether they take effect |
| `:VimrcTuner autocmds` | Checks what autocommands call, and finds duplicate ones |
| `:VimrcTuner features` | Tries motions, registers, search, folding, completion and other features, and the external tools behind them |
| `:VimrcTuner help` | Checks everything documented in `:help`. `help keys` limits the kind |
| `:VimrcTuner ssh myhost` | Tries to log in to a host with the ssh that `:connect ssh://` uses |

In the result, `<CR>` opens the file and line under the cursor, and `q` closes the window.

Options:

- `-a` also shows problems inside plugins, and full lists.
- `-f {file}` checks with that file open, which shows filetype-specific mappings. `:VimrcTuner key` uses the
  current file by itself.
- `--nvim {path}` checks the same config with another Neovim.
- `-u {vimrc}` checks another config.

The language follows `v:lang`. To choose it, set `g:vimrc_tuner_lang` to `'en'` or `'ja'`.

### From the shell

The same check runs without the plugin, which helps when the config does not even start. Everything is written in
Lua; the files `vimrc_tuner` (sh), `vimrc_tuner.cmd` and `vimrc_tuner.ps1` only start it, and are the same as:

```
nvim -l lua/vimrc_tuner/cli.lua key "<leader>f"
```

In the Windows command prompt `<` and `>` are special, so write `{leader}f` there. `--help` lists all options.

## What it finds

- Mappings that call a command, function, Lua module or external program that does not exist
- `<Plug>` in a `noremap` mapping, which goes nowhere
- Missing or extra arguments, and `|` after a command defined without `-bar`
- Mappings that are overridden later, removed, or hidden by a buffer-local mapping
- Mappings delayed by longer ones, and built-in keys that a shorter mapping makes unreachable
- Options without effect (`smartcase` without `ignorecase`, an `undodir` that is not writable) and options set more than once
- Autocommands that call something missing, and duplicates left by a missing `autocmd!`
- Features that behave differently from the default, and the option behind it
- Features that your config breaks (compared with Neovim without a config)

Marks: `✓` works, `✗` broken, `!` may fail, `?` cannot be followed further, `↺` replaced by something else

## Good to know

- **Your config is really loaded**, in a separate Neovim. Plugins that use the network or write files at startup do
  so as usual. Shada, swap files and autocommands on exit are off.
- Commands built while running (`:execute`), functions held in dictionaries and plugins that are not loaded yet
  cannot always be followed.
- "Works" means that the path is complete. It does not mean that the result is what you want.
- Features are tried in a scratch buffer without your mappings. `↺` marks the ones whose keys you have remapped.
- Which keys arrive depends on the terminal, and is not checked.
- On Windows, `:terminal` is only tried when the shell version prints straight to a terminal.

## Tests

```
nvim -l tests/run.lua
nvim --clean -l tests/plugin.lua
```

## License

MIT. See [LICENSE](LICENSE).
