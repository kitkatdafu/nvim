# 🌸 cute.nvim

**A Neovim 0.12 config for Python, C/C++ and Rust on Linux and macOS.** One key
builds and runs whatever you're editing, errors land in the quickfix list at the
exact spot, and a small hint box learns what you're likely to do next. It's all
wrapped in a pink light theme with a Nyan-cat statusline.

It's hand-rolled, not a distro: about 7,600 lines of Lua, managed by
[lazy.nvim](https://github.com/folke/lazy.nvim). Language servers, formatters and
debuggers come from your system, not from Mason, and the config finds them itself,
including the tools Xcode keeps off `$PATH` on macOS and Ubuntu's versioned
`clangd-18`-style binaries. When something is missing, `:checkhealth cute` names it
and prints the install command for your OS (apt, dnf, pacman or brew).

### Per language

|                     | Python                                    | C / C++                                          | Rust                                                     |
|---------------------|-------------------------------------------|--------------------------------------------------|----------------------------------------------------------|
| **Language server** | [pyrefly](https://github.com/facebook/pyrefly) (types) + [ruff](https://docs.astral.sh/ruff/) (lint, fixes) | clangd with clang-tidy | rust-analyzer, clippy on save |
| **Format on save**  | ruff                                      | clang-format                                     | rustfmt                                                  |
| **`<leader>rr`**    | `uv run` the file                         | compile & run one file, or a CMake / Makefile project | `cargo build`, then run the right binary; a lone `.rs` goes through `rustc` |
| **Build errors**    | —                                         | quickfix, typed errors and warnings              | quickfix from cargo's JSON, followed out of macros       |
| **Tests**           | [neotest](https://github.com/nvim-neotest/neotest) + pytest | ctest                                     | `cargo test`, the test under the cursor via rust-analyzer |
| **Debugger**        | debugpy                                   | lldb-dap, codelldb or gdb ≥ 14                   | codelldb, lldb-dap or rust-gdb                           |
| **Extras**          | the project's `.venv` found automatically, ipython REPL, `uv add` / `uv sync` | sanitizer toggle, `.clangd` and `CMakeLists.txt` scaffolding | `cargo add` / `update` / `doc`, macro expansion, full rustc error explanations, [crates.nvim](https://github.com/saecki/crates.nvim) for `Cargo.toml` |

The C/C++ and Rust keys use the same letters (`<leader>r` run, `<leader>t` test,
`<leader>d` debug), so switching languages doesn't mean relearning them.

### Also included

- 🔮 **[su99est](#su99est--next-action-hints)**: a corner box with the 3 actions you'll most likely take next, and their keys. It reads the editor state (an error on this line, the test you're in, a failed build) and your own usage history, which is stored locally. With an [OpenRouter](https://openrouter.ai) key, a fast LLM re-ranks the suggestions.
- 🔍 **Hover on idle**: rest on a symbol for 3s to see its definition in a corner window that never covers your code.
- ⚡ **Completion** with [blink.cmp](https://github.com/saghen/blink.cmp). **GitHub Copilot** is available but [off until you turn it on](#github-copilot-opt-in).
- 📝 **Markdown** rendered in the buffer ([render-markdown](https://github.com/MeanderingProgrammer/render-markdown.nvim)), with auto-aligning tables ([vim-table-mode](https://github.com/dhruvasagar/vim-table-mode)).
- 🪟 Quick splits, tabs, and a bottom terminal that `~` toggles.
- 🌳 Treesitter, Telescope, oil, gitsigns, which-key, Trouble, todo-comments, mini.\*. `<F1>` opens a cheatsheet of every key.

> **Theme:** a faithful port of [webfreak's "Cute Pink Light"](https://marketplace.visualstudio.com/items?itemName=webfreak.cute-theme) VS Code theme.
> **Nyan cat:** the position indicator is based on [nyan-modoki.vim](https://github.com/nefo-mi/nyan-modoki.vim) (a port of [nyan-mode.el](https://github.com/TeMPOraL/nyan-mode)).

## Quick start

```sh
mv ~/.config/nvim ~/.config/nvim.bak 2>/dev/null           # keep your old config
git clone https://github.com/kitkatdafu/nvim.git ~/.config/nvim
nvim                                                        # plugins install on first launch
```

Then run `:checkhealth cute` inside Neovim and install whatever it flags. The
[install steps](#install--linux) below cover everything, in order, for each OS.

## Contents

- [Requirements](#requirements) · [Install: Linux](#install--linux) · [Install: macOS](#install--macos) · [First launch](#first-launch--verify) · [Troubleshooting](#troubleshooting)
- Languages: [Python / uv](#uv-workflow) · [C / C++](#c--c) · [Rust](#rust)
- [su99est](#su99est--next-action-hints) · [GitHub Copilot](#github-copilot-opt-in) · [Markdown](#markdown)
- [Keymaps](#keymaps) · [Layout](#layout) · [Customizing](#customizing)

---

## Requirements

Everything the config uses, and which parts of it stop working without it.
Nothing marked *optional* is needed to start Neovim.

| Tool | Needed for | |
|------|------------|---|
| **Neovim ≥ 0.12** | everything (nvim-treesitter `main` branch) | required |
| **git, curl, unzip** | lazy.nvim clones plugins; blink.cmp downloads its matcher | required |
| **C compiler + make** | builds treesitter parsers and telescope-fzf-native | required |
| **tree-sitter CLI ≥ 0.26.1** | syntax parsers (`main` compiles every parser locally) | required |
| **ripgrep**, **fd** | Telescope live grep / find files | required / recommended |
| **A Nerd Font** | icons | recommended |
| **Clipboard tool** | `wl-clipboard` (Wayland) or `xclip`/`xsel` (X11) — Linux only; SSH and tmux need none | recommended |
| **uv**, **ruff**, **pyrefly** | Python: envs + running, lint/format, types | for Python |
| **clangd**, **clang-format** | C/C++ LSP + formatting | for C/C++ |
| **gdb ≥ 14** *or* **lldb-dap** *or* **codelldb** | debugging C/C++/Rust | for debugging |
| **cmake** (+ **ninja**) | CMake projects + ctest | optional |
| **rustup** → cargo, rustc, rust-analyzer, rust-src, clippy, rustfmt | Rust | for Rust |
| **marksman** | Markdown LSP (link/heading completion) | optional |
| **Node.js ≥ 22** | GitHub Copilot — only if you enable it | optional |

The sections below install all of it, in order. Pick your OS, run the blocks,
then [launch and verify](#first-launch--verify).

## Install — Linux

### Ubuntu / Debian

Tested on Ubuntu 24.04. Ubuntu 22.04 and Debian 12 work too, but see the
[gdb note](#gdb-is-older-than-14-ubuntu-2204-debian-12) for debugging.

```sh
# 1. Build tools, search tools, clipboard
sudo apt update
sudo apt install -y build-essential git curl unzip ripgrep fd-find
sudo apt install -y wl-clipboard     # Wayland desktop — or `xclip` on X11; skip on a server
#    Debian/Ubuntu name fd's binary `fdfind`; Telescope finds it as-is.

# 2. Neovim >= 0.12 — apt's neovim is far too old. Either the official tarball…
curl -LO https://github.com/neovim/neovim/releases/latest/download/nvim-linux-x86_64.tar.gz
sudo tar -C /opt -xzf nvim-linux-x86_64.tar.gz
sudo ln -sf /opt/nvim-linux-x86_64/bin/nvim /usr/local/bin/nvim
#    (ARM: nvim-linux-arm64.tar.gz)  …or the snap:  sudo snap install nvim --classic

# 3. C / C++: gcc/g++ came with build-essential; add the language server,
#    formatter, debugger and (optionally) CMake.
sudo apt install -y clangd clang-format gdb cmake ninja-build
#    Optional: `clang` (preferred over gcc when present), `lldb`.
#    Only the versioned binary installed (clangd-18, clang-format-18)? That's fine —
#    the config finds versioned LLVM tools on its own.

# 4. Rust, via rustup (needs nothing from apt beyond step 1)
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
. "$HOME/.cargo/env"                   # fish: source "$HOME/.cargo/env.fish"
rustup component add rust-analyzer rust-src clippy rustfmt

# 5. tree-sitter CLI >= 0.26.1 — not packaged by apt. Build it with cargo…
cargo install --locked tree-sitter-cli
#    …or use the prebuilt binary (ARM: tree-sitter-linux-arm64.gz):
#    mkdir -p ~/.local/bin && curl -L https://github.com/tree-sitter/tree-sitter/releases/latest/download/tree-sitter-linux-x64.gz \
#      | gunzip > ~/.local/bin/tree-sitter && chmod +x ~/.local/bin/tree-sitter

# 6. Python tooling (the uv installer puts ~/.local/bin on your PATH)
curl -LsSf https://astral.sh/uv/install.sh | sh
uv tool install ruff
uv tool install pyrefly

# 7. A Nerd Font — then select "JetBrainsMono Nerd Font" in your terminal's settings
mkdir -p ~/.local/share/fonts
curl -fLo /tmp/JBM.zip https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip
unzip -o /tmp/JBM.zip -d ~/.local/share/fonts/JetBrainsMono && fc-cache -f

# 8. Optional: Markdown LSP
sudo snap install marksman
#    or: curl -L -o ~/.local/bin/marksman https://github.com/artempyanykh/marksman/releases/latest/download/marksman-linux-x64 && chmod +x ~/.local/bin/marksman
```

### Fedora

Same steps; only the package names differ. Steps 4–8 are identical.

```sh
sudo dnf install gcc gcc-c++ make git curl unzip ripgrep fd-find wl-clipboard \
                 clang-tools-extra gdb cmake ninja-build
sudo dnf install neovim      # check `nvim --version` is >= 0.12; otherwise use the tarball above
```

`clang-tools-extra` provides both clangd and clang-format.

### Arch

```sh
sudo pacman -S --needed base-devel git curl unzip ripgrep fd wl-clipboard \
                        neovim tree-sitter-cli clang gdb cmake ninja rustup
rustup default stable
rustup component add rust-analyzer rust-src clippy rustfmt
```

`clang` provides clangd and clang-format. Then steps 6–8 from Ubuntu.

## Install — macOS

```sh
# 1. Xcode Command Line Tools: clang, clangd, clang-format, lldb-dap, git, make.
#    (clang-format and lldb-dap aren't on $PATH; the config finds them via `xcrun -f`.)
xcode-select --install

# 2. Homebrew packages (https://brew.sh)
brew install neovim ripgrep fd tree-sitter-cli cmake ninja
#    `tree-sitter-cli`, not `tree-sitter` — the plain formula is library-only.
brew install --cask font-jetbrains-mono-nerd-font   # then select it in your terminal

# 3. Rust
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
. "$HOME/.cargo/env"
rustup component add rust-analyzer rust-src clippy rustfmt

# 4. Python tooling
curl -LsSf https://astral.sh/uv/install.sh | sh
uv tool install ruff
uv tool install pyrefly

# 5. Optional: Markdown LSP
brew install marksman
```

There is no gdb on Apple Silicon; lldb-dap from step 1 is the debugger for C, C++
and Rust.

## First launch + verify

```sh
git clone https://github.com/kitkatdafu/nvim.git ~/.config/nvim   # this repo IS the nvim config
nvim                                          # lazy.nvim installs every plugin, then parsers build
```

Inside Neovim:

```vim
:checkhealth cute     " every prerequisite above — with the install command for this OS
:Lazy                 " plugin status
```

Fix anything `:checkhealth cute` flags, restart, and you're done. If parsers were
skipped because the tree-sitter CLI was missing, run `:TSUpdate` once it's installed.

## GitHub Copilot (opt-in)

Copilot is **disabled by default**: its plugins aren't installed or loaded, there's
no Copilot source in the completion menu, and the `<leader>a` keys don't exist.
To turn it on for a machine, create the git-ignored `lua/config/local.lua`:

```lua
vim.g.cute_copilot = true
```

(or try it for one session with `NVIM_COPILOT=1 nvim`). Then restart, let lazy
install the plugins, and sign in with `:Copilot auth` (browser login, no API key).
Copilot needs **Node.js ≥ 22**: `brew install node` on macOS. On Linux, distro
Node is usually too old; use [NodeSource](https://github.com/nodesource/distributions)
or `curl -fsSL https://fnm.vercel.app/install | bash && fnm install 22`.

With it on, Copilot suggestions show at the top of the blink.cmp menu (ghost text
stays off), and `<leader>a` opens CopilotChat (`aa` chat · `am` model · `ap` prompts ·
`aq` quick chat · visual `ae`/`af`/`at`/`ar`).

## Troubleshooting

#### `treesitter: parsers not installed` at startup
The `tree-sitter` CLI (≥ 0.26.1) or a C compiler is missing. Install it (step 5
on Linux, `brew install tree-sitter-cli` on macOS), restart, and run `:TSUpdate`.
Until then C, Lua, Markdown and Vimscript still highlight (Neovim bundles those
parsers); Python, C++ and Rust don't.

#### clangd: `'iostream' file not found` (Ubuntu / Debian)
clang (and so clangd) picks the *newest* GCC under `/usr/lib/gcc/<triple>/N`. Some
package pulled in `libgcc-14-dev` without the matching C++ headers.
`:checkhealth cute` names the version; install its headers, e.g.
`sudo apt install libstdc++-14-dev`. (For CMake projects the config also passes
`--query-driver`, so clangd asks g++ itself.)

#### Yanking doesn't reach the system clipboard (Linux)
Install `wl-clipboard` (Wayland) or `xclip` (X11). Over SSH without either, the
config sends yanks to your *local* terminal with OSC 52 automatically, and `p`
pastes from Neovim's own register. Inside tmux, add `set -g set-clipboard on` to
`~/.tmux.conf`.

#### rust-analyzer: `Unknown binary 'rust-analyzer' in official toolchain`
rustup put a proxy on `$PATH` but the component isn't installed:
`rustup component add rust-analyzer rust-src`. The config doesn't start the
server until it is, so you get no error spam meanwhile.

#### Rust tools aren't found when Neovim is started from a desktop launcher
Nothing to do: the config adds `~/.cargo/bin` (or `$CARGO_HOME/bin`) to Neovim's
`$PATH` when it exists, so the LSP, rustfmt and cargo resolve however Neovim was started.

#### gdb is older than 14 (Ubuntu 22.04, Debian 12)
gdb learned the Debug Adapter Protocol in version 14. On older releases install
lldb from [apt.llvm.org](https://apt.llvm.org) (its `lldb-dap-NN` is found
automatically) or put [codelldb](https://github.com/vadimcn/codelldb/releases) on
`$PATH`. `:checkhealth cute` shows which debugger was picked.

#### The debugger starts, but the program dies immediately (Linux)
Check `cat /proc/sys/kernel/yama/ptrace_scope`. At `2` or `3`, no debugger may
trace programs (Ubuntu's default is `1`). If it was set on purpose as hardening,
debug elsewhere; otherwise find the setting with
`grep -rn ptrace_scope /etc/sysctl.conf /etc/sysctl.d/`. A value of `3` can only
be lowered by a reboot.

## uv workflow

The config resolves **one interpreter** for every Python tool — the active
`$VIRTUAL_ENV`, else the project's `.venv` (uv's default), found by walking up
for `.venv` / `pyproject.toml` / `uv.lock` / `.git`. No `source .venv/bin/activate`
needed; just launch `nvim` from inside the project.

```sh
uv init my-project && cd my-project
uv add numpy pandas                     # runtime deps
uv add --dev debugpy pytest ipython     # dev tooling used by this config
nvim main.py
```

| Key | Action |
|-----|--------|
| `<leader>rr` | Run current file via `uv run` (bottom terminal) |
| `<leader>ri` | Open `uv run ipython` REPL |
| `<leader>rs` | `uv sync` |
| `<leader>ra` | `uv add <pkg>` (prompts) |

> After creating/changing the venv (`uv sync`), run `:lsp restart` so pyrefly/ruff
> re-resolve it. To **pin** the interpreter explicitly, add to `pyproject.toml`:
> ```toml
> [tool.pyrefly]
> python-interpreter-path = ".venv/bin/python"
> ```

## C / C++

Everything lives in [`lua/config/cc.lua`](lua/config/cc.lua) — the single source of
truth for how C/C++ is built, run and debugged (the mirror of `config/python.lua`).
**No extra plugins.** Tools are found on `$PATH` first; then, on macOS, through
`xcrun -f` (the Command Line Tools keep clang-format and lldb-dap off `$PATH`); on
Linux, as Debian/Ubuntu's versioned LLVM binaries (`clangd-18`,
`/usr/lib/llvm-18/bin/…`). The compiler is clang when installed, else gcc.

### Compile & run: `<leader>rr`

One key, and it does the right thing for the buffer you're in:

| Your project | What `<leader>rr` does |
|--------------|------------------------|
| a lone `.c` / `.cpp` | compiles it to the cache dir (source tree stays clean) and runs it |
| a `CMakeLists.txt` above it | configures if needed → builds → runs the executable target |
| a `Makefile` above it | `make run` if that rule exists, else builds and runs the binary |

Compiler errors (clang's or gcc's, linker errors included) go to the **quickfix
list**, typed and jumpable, with the cursor dropped on the first one. Output appears
in a reusable bottom split whose winbar reports the exit code and wall time
(`✓ hello · exit 0 · 12ms`). `q` closes it.

Two conveniences for exercises and competitive programming: if a `<name>.in` (or
`input.txt`) sits next to the source it is **piped to stdin automatically**, and
`<leader>rs` always compiles just the current file even inside a big project.

```
<leader>rr   build & run (smart)        <leader>rg   cmake configure (generate)
<leader>rs   build & run this file only <leader>rp   pick the CMake target
<leader>rb   build only (all targets)   <leader>rc   clean build products
<leader>rR   build & run with args…     <leader>rz   toggle asan + ubsan
<leader>ri   build & run with stdin…    <leader>ro   toggle Debug / Release
<leader>rl   re-run the last command    <leader>rv   pick the language standard
<leader>rq   build errors (quickfix)    <leader>rf   show the build settings
<leader>rn   write a project .clangd    <leader>rP   scaffold a CMakeLists.txt
<leader>tt   ctest (all)                <leader>tf   ctest — pick one test
<leader>dR   build with -g & debug      <leader>cS / <M-o>   switch source ↔ header
```

Same thing as commands, for scripting: `:CcRun`, `:CcBuild`, `:CcDebug`, `:CcTest`,
`:CcConfigure`, `:CcClean`, `:CcInfo`, `:CcClangd`, `:CcInit`.

### Defaults

`-std=c++23` / `-std=c17` (clang ≥ 17 and gcc ≥ 11 accept both), `-Wall -Wextra
-Wpedantic`, `-g -O0`, 4-space indent, 100-column guide. `<leader>rf` prints the
current settings; override them in `lua/config/local.lua`, e.g.
`require("config.cc").settings.std.cpp = "c++20"`.

`<leader>rz` turns on **AddressSanitizer + UBSan** (with
`-fno-sanitize-recover=undefined`, so undefined behaviour actually fails the run
instead of printing a note and exiting 0).

### clangd

Bare files work with no setup: a lone `.cpp` is told it's C++23 through clangd's
`fallbackFlags`, so `std::format`/`std::span`/ranges resolve without a
`compile_commands.json` anywhere. (C and C++ get separate clangd configs because
clangd rejects a C++ `-std` outright on a `.c` file.) CMake projects get a real
compilation database — `<leader>rg` passes `-DCMAKE_EXPORT_COMPILE_COMMANDS=ON`,
and clangd finds `build/compile_commands.json` on its own. On Linux clangd also
gets `--query-driver` for the system gcc/clang, so it reads the include paths
from the compiler your build actually uses.

Inlay hints (parameter names, deduced types) are **on** in C/C++ buffers —
`<leader>ci` toggles them. clang-tidy runs *inside* clangd, so no separate binary
is needed; with no config, though, zero checks are enabled. `<leader>rn` writes a
project `.clangd` that turns on a sane set (`bugprone-*`, `performance-*`,
`modernize-*`, `readability-*`), pins the standard per file extension, and quiets
IncludeCleaner. The machine-wide equivalent is `~/.config/clangd/config.yaml` on
Linux and `~/Library/Preferences/clangd/config.yaml` on macOS.

### Debugging

`<leader>dR` rebuilds with `-g` and launches the first debugger found:
**lldb-dap → codelldb → gdb ≥ 14** (`gdb --interpreter=dap` is built in, so on
Linux `apt install gdb` is all it takes). `<F5>`/`<leader>dc` and the rest of the
`<leader>d` maps behave as they do for Python. The debuggee's stdout appears in the
dap REPL (`<leader>dr`); it has **no interactive stdin**.

On macOS, breakpoints need the debug info kept *outside* the binary in a sibling
`.dSYM` bundle, which a one-step `clang++ -g` build creates automatically — so
build through `<leader>dR`/`<leader>rb` rather than stripping or moving binaries
by hand.

### Formatting

clang-format via conform, on save. A project `.clang-format` always wins; without
one, the fallback matches this config's editor defaults (LLVM style, 4-space
indent, 100 columns) so typing and formatting agree. Generate a project file with
`clang-format -style='{BasedOnStyle: LLVM, IndentWidth: 4, ColumnLimit: 100}' --dump-config > .clang-format`.

### Indentation

C/C++ use Neovim's built-in `cindent` with tuned `cinoptions` rather than
treesitter's experimental indent — namespaces and `extern "C"` don't add a level,
access specifiers sit at half a shiftwidth, and `case X: { … }` blocks and lambdas
indent correctly. Whole-file reflow is clang-format's job (`<leader>cf`).

## Rust

[`lua/config/rust.lua`](lua/config/rust.lua) is to Cargo what `cc.lua` is to
C/C++ — same keys, same run window, same quickfix behaviour. No rustaceanvim:
rust-analyzer runs on Neovim's built-in LSP client, and the run/test/debug
commands are plain Lua. The one Rust plugin is
[crates.nvim](https://github.com/saecki/crates.nvim), for `Cargo.toml`.

### Compile & run: `<leader>rr`

| Your file | What `<leader>rr` does |
|-----------|------------------------|
| inside a Cargo package | `cargo build`, then runs the binary — the one whose source *is* this file (`src/main.rs`, `src/bin/x.rs`), else the only one, else asks once (`<leader>rp` re-asks) |
| under `examples/` | `cargo build --example <name>`, then runs it |
| a lone `.rs` (no `Cargo.toml`) | `rustc` into the cache dir, then runs it — like a single C file, `<name>.in` is piped to stdin |

Builds use cargo's JSON messages, not its human output, so the quickfix list holds
the exact span of every error and warning (followed out of macros like `println!`
back to your code), with rustc's `help:` lines as their own jumpable entries.
Programs run with `RUST_BACKTRACE=1`.

```
<leader>rr   build & run (smart)          <leader>rk   cargo check --all-targets
<leader>rs   rustc + run this file alone  <leader>rx   cargo clippy --all-targets
<leader>rb   cargo build                  <leader>rp   pick the binary to run
<leader>rR   build & run with args…       <leader>ro   toggle dev / release
<leader>ri   build & run with stdin…      <leader>rc   cargo clean
<leader>rl   re-run the last command      <leader>rf   show toolchain + settings
<leader>rq   build errors (quickfix)
<leader>ra   cargo add <crate>…           <leader>ru   cargo update
<leader>rF   cargo fmt --all (workspace)  <leader>rd   cargo doc → open in browser
<leader>tt   test under the cursor        <leader>tf   pick a test in this file
<leader>tA   cargo test --workspace
<leader>dR   build & debug the binary     <leader>dn   debug the test under the cursor
```

The same `<leader>r` keys (all but `rs`), `<leader>tA` and `<leader>dR` work from
a `Cargo.toml` buffer too. `<leader>ra` takes anything `cargo add` does
(`serde -F derive`, `--dev pretty_assertions`); `Cargo.toml` reloads afterwards.

Commands: `:RsRun [args]`, `:RsBuild`, `:RsCheck`, `:RsClippy`, `:RsTest [filter]`,
`:RsDebug`, `:RsClean`, `:RsInfo`, `:RsAdd [crate…]`, `:RsUpdate`, `:RsFmt`,
`:RsDoc`, `:RsExpand`. (`Rs`, because Neovim's bundled Rust ftplugin
already owns `:RustRun`, `:RustTest`, `:Cargo`, `:Crun`, … — those still work, and
so does plain `:make`, through `compiler cargo`.)

### Language server

rust-analyzer starts for any `.rs` file once installed (`rustup component add
rust-analyzer rust-src` — without `rust-src` it can't see the standard library).
On-save checks use **clippy** when it's installed, inlay hints (types, parameter
names) are on (`<leader>ci` toggles), and `:LspCargoReload` reloads the workspace
after editing `Cargo.toml`. Formatting is **rustfmt** on save, honouring the
project's `rustfmt.toml` and edition (a lone `.rs` gets the edition `<leader>rs`
compiles it with). `<leader>cF` toggles format-on-save.

rust-analyzer's own extensions, called through the native client:

```
<leader>ce   expand the macro under the cursor (float)
<leader>cE   explain this line's diagnostic: rustc's full output + `rustc --explain`
<leader>cp   jump to the parent module (`mod foo;`)
<leader>cD   open docs.rs / std docs for the symbol under the cursor
<leader>cm   open this package's Cargo.toml
```

### Cargo.toml

[crates.nvim](https://github.com/saecki/crates.nvim) shows each dependency's
latest version as virtual text, completes crate names, versions and features
(through blink), and answers `K` / `<leader>ca` like any LSP buffer.

```
<leader>cu   update crate (semver-compatible)   (visual: selected crates)
<leader>cU   upgrade crate to latest            (visual: selected crates)
<leader>cA   upgrade all crates
<leader>cv   versions popup                     <leader>cV   features popup
<leader>cD   open the crate on docs.rs
```

### Tests

`<leader>tt` asks rust-analyzer which test (or test module) contains the cursor
and runs exactly that, in the run window. Without rust-analyzer it falls back to
`cargo test <name of the enclosing #[test] fn>`. `<leader>tf` lists every test in
the file.

### Debugging

`<leader>dR` builds a dev profile and launches the binary; `<leader>dn` builds the
test binary (`cargo test --no-run`) and debugs just the test under the cursor.
Rust prefers **codelldb** (native Rust type support), then **lldb-dap** (loaded
with the toolchain's Rust formatters, as `rust-lldb` does), then **gdb ≥ 14** —
through `rust-gdb` when available, for Rust pretty-printers.

### Settings

Override in `lua/config/local.lua`:

```lua
local rust = require("config.rust")
rust.settings.release = true    -- build --release by default (<leader>ro toggles)
rust.settings.edition = "2021"  -- single-file rustc edition (default: newest your rustc knows)
rust.settings.clippy = false    -- rust-analyzer checks with `cargo check` instead
```

## su99est — next-action hints

A small float in the lower-right corner shows the 3 things you'll most likely do
next, with their keys — e.g. on a Rust error: `␣cE  Explain diagnostic`,
`␣ca  Code action`; inside a test: `␣tt  cargo test (nearest)`; after a save:
`␣rr  Build & run`. `<leader>.` does the top one, `<leader>n` toggles the float.
It steps aside for other floats, moves up when it would cover the cursor, and
hides while you type.

Three layers, each refining the last:

1. **Rules** (instant, local) read the editor state: diagnostics under the
   cursor, a build-error quickfix list, a failed run, the test you're in, the git
   hunk you're on, a live debug session, a Rust macro call, a Cargo.toml
   dependency line, a selection, an empty buffer…
2. **Your history** (local, on by default). Every mapped key you press (and short
   `:commands`) is logged with the *situation* it was pressed in, never with code
   or file names, to `~/.local/state/nvim/su99est/`. That gives "what you do
   after X", "what you do in Rust files" and "what you do when there's an error
   here", and even surfaces habits no rule knows about. `:Su99est reset` wipes it.
3. **An LLM** (OpenRouter, only with a key) re-ranks once the state has been still
   for half a second. It gets the state, your history summary, the local guess
   and the keys mapped *in this buffer*, and can only pick from those. Its picks
   are marked `✦`. The default model is `anthropic/claude-haiku-5.5` (fast,
   ~$0.0002 a request) with low reasoning effort and latency-first routing. Answers
   are cached per situation, there's one request in flight at most, ≥1.5s between
   requests, a 400/hour cap, and a 6s timeout.

```sh
export OPENROUTER_API_KEY=sk-or-…      # https://openrouter.ai/keys — fish: set -gx OPENROUTER_API_KEY sk-or-…
```

With the key set, each request also sends the **7 lines around the cursor**, the
project-relative path and the diagnostics on the line. Turn the code off with
`llm.send_code = false`. Without a key, nothing leaves the machine.

`:Su99est why` shows the scoring, `:Su99est status` the model, the last latency
and error, and the history size, and `:checkhealth su99est` checks the setup.
Settings, in `lua/config/local.lua`:

```lua
vim.g.su99est = {
  history = true,                                     -- record usage (default)
  llm = {
    model = "anthropic/claude-haiku-5.5",             -- any OpenRouter model slug
    send_code = true, context_lines = 3,
    idle = 500, min_interval = 1500, max_per_hour = 400,
  },
}
```

## Markdown

Open any `.md` and it renders in-buffer — headings, lists, code blocks, tables,
callouts, checkboxes. Prose soft-wraps with spell-check on. It's all pure Lua and
Vimscript: no system packages and any terminal. LaTeX math is left as plain
`$…$` source.

| Key | Action |
|-----|--------|
| `<leader>mr` | Toggle live rendering (render-markdown) |
| `<leader>mt` | Toggle table mode — then typing a pipe auto-builds & aligns tables |
| `<leader>mT` | Tableize a visual selection (CSV/TSV → table) |

Optionally install `marksman` for link / heading / reference completion and
`gd` on links (see the install steps).

## Keymaps

Leader = `Space`, localleader = `\`. `<leader>?` shows buffer-local maps; which-key
hints every prefix; `<F1>` opens a cheatsheet.

| Prefix | Group | Highlights |
|--------|-------|------------|
| `<leader>f` | **find** | `ff` files · `fg` grep · `fb` buffers · `fr` recent · `/` in-buffer |
| `<leader>c` | **code / lsp** | `cr` rename · `ca` action · `co` organize · `cf` format · `cd` diag · `ci` inlay hints · `ch`/`cH` hover popup |
| `<leader>r` | **run / build** | *Python:* `rr` run · `ri` ipython · `rs` sync · `ra` add — *C/C++ & Rust:* `rr` build&run · `rb` build · `rq` errors ([C/C++](#compile--run-leaderrr), [Rust](#compile--run-leaderrr-1)) |
| `<leader>t` | **test** | `tt` nearest · `tf` file · `td` debug · `ts` summary · `to` output — *C/C++:* ctest — *Rust:* cargo test |
| `<leader>d` | **debug** | `db` breakpoint · `dc` continue · `du` UI · `dn` debug test · `dR` build & debug (C/C++/Rust) |
| `<leader>h` | **git hunk** | `hs` stage · `hr` reset · `hp` preview · `hb` blame · `]c`/`[c` nav |
| `<leader>x` | **diagnostics** | `xx` Trouble · `xX` buffer · `]d`/`[d` jump |
| `<leader>w` | **window** | `wv` split-v · `ws` split-h · `wc` close · `wo` only |
| `<leader><Tab>` | **tabs** | `n` new · `c` close · `]`/`[` next/prev · `o` only |
| `<leader>m` | **markdown** | `mr` render · `mt` table-mode · `mT` tableize |
| `<leader>a` | **AI** | only when [Copilot is enabled](#github-copilot-opt-in) |
| `<leader>n` `<leader>.` | **su99est** | toggle next-action hints · do the top one ([more](#su99est--next-action-hints)) |
| `~` | **terminal** | toggle a bottom-split shell — persists, respawns after `exit` |
| `gd` `K` `grn` `gra` | **LSP** | definition · hover · rename · code action (0.11 defaults) |
| `-` | oil | edit the filesystem as a buffer |

## Layout

```
init.lua                 leaders, Copilot flag, load config/, bootstrap lazy, apply theme
lua/config/              options · keymaps · autocmds · python (uv resolver + run/repl)
                         cc   (C/C++ toolchain: build · run · debug · filetypes)
                         rust (Cargo / rustc: build · run · test · debug · cargo add/doc ·
                               rust-analyzer extras)
                         local.lua — yours, git-ignored, loaded automatically if present
lua/cute/                colorscheme (init) · lualine theme · nyan · cheatsheet · health
lua/su99est/             next-action hints: state · rules · history · llm (OpenRouter) · ui
lua/plugins/             one file per concern: lsp, completion, conform, dap, neotest,
                         telescope, treesitter, crates, su99est, copilot, …
colors/cute.lua          :colorscheme cute entrypoint
```

## Customizing

- **Per-machine tweaks:** create `lua/config/local.lua` (git-ignored). It's loaded
  automatically after the toolchain modules and before plugins, so it can flip
  `vim.g.cute_copilot`, set `vim.g.su99est = { … }`, and change
  `require("config.cc").settings` / `require("config.rust").settings`.
- **Theme:** edit the palette in `lua/cute/init.lua`. Prefer a maintained theme?
  Swap the `colorscheme` call in `init.lua` for catppuccin (latte) or rose-pine (dawn).
- **More LSP servers:** add `vim.lsp.config(name, {...})` + `vim.lsp.enable(name)`
  in `lua/plugins/lsp.lua`.

## License

[MIT](./LICENSE).
