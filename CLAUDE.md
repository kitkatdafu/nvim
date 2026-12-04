# CLAUDE.md

Guidance for AI assistants working in this Neovim configuration.

## What this is

A hand-rolled (not a distro) Neovim 0.12+ config for **Python**, **C/C++** and
**Rust**, on **Linux and macOS** alike, managed by **lazy.nvim**, designed to be
**uv-native**, with **GitHub Copilot available but OFF by default**, and themed with a
bespoke **`cute`** pink-light colorscheme + a Nyan-cat statusline.

## Architecture

```
init.lua                    leaders → Copilot flag → require config/* → config/local.lua
                            (if present) → lazy bootstrap → colorscheme "cute"
lua/config/options.lua      vim.opt + clipboard fallback + vim.diagnostic.config
lua/config/keymaps.lua      global, non-plugin maps
lua/config/autocmds.lua     yank-hl, trim-whitespace, last-loc, q-to-close
lua/config/python.lua       *** uv integration: venv resolver + run/REPL keymaps ***
lua/config/cc.lua           *** C/C++ integration: tool discovery ($PATH, xcrun on
                            macOS, versioned LLVM on Linux), compiler choice (clang →
                            gcc), project detection, quickfix errorformat, THE RUN
                            TERMINAL + build reporting (shared with rust.lua),
                            debugger discovery (lldb-dap / codelldb / gdb>=14),
                            single-file + CMake + Makefile builds, ctest, .h sniffing,
                            cindent, <leader>r keymaps ***
lua/config/rust.lua         *** Rust integration: ~/.cargo/bin on PATH, rustup-proxy
                            aware tool lookup, cargo/rustc JSON diagnostics → quickfix,
                            binary choice from cargo artifacts, single-file rustc,
                            tests via rust-analyzer runnables, debug configs,
                            cargo add/update/fmt/doc, rust-analyzer extension
                            requests (expandMacro, parentModule, externalDocs),
                            cargo keymaps in .rs AND Cargo.toml buffers ***
lua/config/local.lua        per-machine overrides — git-ignored, optional
lua/cute/init.lua           colorscheme: palette + load() (sets all highlights)
lua/cute/lualine.lua        lualine theme table (reads cute.palette)
lua/cute/nyan.lua           width-capped animated nyan statusline component
lua/cute/cheatsheet.lua     <F1> floating keymap cheatsheet
lua/cute/health.lua         :checkhealth cute — every prerequisite + per-OS install command
lua/su99est/                next-action hints (local plugin, virtual lazy spec in
                            plugins/su99est.lua): state.lua (snapshot + tags +
                            key catalogue), rules.lua, history.lua (usage log +
                            habits), llm.lua (OpenRouter), ui.lua, health.lua
colors/cute.lua             `:colorscheme cute` → require("cute").load()
lua/plugins/*.lua           one concern per file, auto-imported by lazy
```

Plugin files: `treesitter`, `lsp`, `completion` (blink), `conform` (format),
`copilot` (engine + chat, opt-in), `dap`, `neotest`, `telescope`, `oil`, `lualine`,
`gitsigns`, `which-key`, `editor`, `trouble`, `markdown` (render-markdown +
vim-table-mode), `crates` (crates.nvim, Cargo.toml only), `su99est` (virtual — the
code is lua/su99est/).

## Conventions — follow these

- **Both OSes, always.** Anything touching a tool path, a package name or an install
  hint must work on Linux *and* macOS. OS branches go in `config/cc.lua` /
  `config/rust.lua` (`is_mac`) or `cute/health.lua` (`pm()`), never ad hoc in a plugin
  spec. When adding a prerequisite, add it to `cute/health.lua` (with apt / dnf /
  pacman / brew commands) **and** to README's install steps.
- **Native LSP only.** Use `vim.lsp.config(name, {...})` + `vim.lsp.enable(name)`.
  Do **not** use the deprecated `require("lspconfig").x.setup{}`. No rustaceanvim /
  clangd_extensions / mason — servers come from the system or rustup.
- **One interpreter, via `config.python`.** Anything Python-related (LSP, dap,
  neotest, run/REPL) must resolve the interpreter through
  `require("config.python").venv_python()` / `.python()`. Never hardcode `python3`.
- **One C/C++ toolchain, via `config.cc`.** clangd's argv, clang-format's path, the
  compiler and the debug adapters all come from `require("config.cc")`
  (`.clangd_cmd()`, `.clang_format()`, `.compiler()`, `.debugger()`). Never hardcode a
  compiler, `clangd-18`, or a `/Library/Developer/...` path — `M.tool()` resolves
  $PATH, then `xcrun -f` (macOS) or `<name>-22…-14` / `/usr/lib/llvm-N/bin` (Linux),
  and memoizes. Build/run/debug logic belongs in `cc.lua`, not in a plugin spec.
- **One Rust toolchain, via `config.rust`.** rust-analyzer's argv
  (`.rust_analyzer_cmd()`), rustfmt (`.component("rustfmt")`), clippy and the Rust
  debug config (`.dap_config()`) come from there. It reuses `cc.terminal`,
  `cc.launch_cmd`, `cc.report_build`, `cc.debugger(prefer)` — don't fork a second run
  window or debugger finder.
- **Tool responsibilities are split:** pyrefly = types + hover; ruff = lint +
  code actions + organize imports; conform = formatting (ruff, clang-format, rustfmt).
  ruff's hover is disabled on attach (see `lua/plugins/lsp.lua`) — keep it that way.
- **Diagnostics API:** use `vim.diagnostic.jump({count=…})`, not the deprecated
  `goto_next/goto_prev`. Use `vim.hl.on_yank`, not `vim.highlight.on_yank`.
- **Leader namespaces:** `f`=find, `c`=code/lsp, `r`=run/build, `t`=test, `d`=debug,
  `a`=AI (only when Copilot is enabled), `h`=git, `x`=diagnostics, `w`=window/splits,
  `m`=markdown, `<Tab>`=tabs, `<leader>n`/`<leader>.` = su99est toggle / do top hint. `<localleader>` (`\`) = vim-table-mode's `\t…` maps.
  C/C++ and Rust use the **same letters** under `<leader>r`/`t`/`d`, buffer-local.
  Register new groups in `lua/plugins/which-key.lua`.
- **Style:** `.stylua.toml` governs Lua formatting (2-space indent, 120 cols). Match it.

## Pinned facts (don't "fix" these)

- **treesitter is on `branch = "main"`** (the 0.12-compatible rewrite). The old
  `master` branch crashes on Neovim 0.12. `main` installs parsers via
  `require("nvim-treesitter").install{...}` into `stdpath("data")/site` and
  highlighting is started per-buffer with `vim.treesitter.start()` in a FileType
  autocmd. Every parser is built by the `tree-sitter` CLI + a C compiler — so
  `treesitter.lua` calls `install()` **only when both exist**, else shows ONE warning
  (otherwise each of ~20 parsers logs its own failure on every start). Neovim's
  bundled c/lua/markdown/query/vim/vimdoc parsers keep working meanwhile.
- **blink.cmp is pinned `version = "1.*"`** — v2 is unreleased; keep v1.
- **No `ANTHROPIC_API_KEY`** — AI is GitHub Copilot via `:Copilot auth`. Don't add
  Claude/CodeCompanion unless asked. The one other AI call is su99est's, through
  **OpenRouter** (`$OPENROUTER_API_KEY`), and it's optional: no key → local only.

## Pinned facts — su99est (don't "fix" them)

- **History is on by default and local** (`stdpath("state")/su99est/`). Entries
  hold key + filetype + project kind + situation tags — never code or file names.
- **The model can only pick keys from `available_keys`** (what's mapped in this
  buffer/mode, via `state.catalogue()`); `llm.lua` drops anything else. Rules may
  name language-specific keys freely — unmapped ones are filtered by the catalogue.
- **The API key never goes in argv**: curl reads it from a 0600 header file in
  Neovim's private tempdir (`-H @file`). Body via stdin.
- **No `temperature`/sampling params** — Claude Haiku 5.5 rejects non-default
  values. Reasoning is `{ effort = "low" }` (Claude rejects `"none"`), routing
  `provider.sort = "latency"`, output a strict `json_schema`. `max_tokens` covers
  reasoning too — keep it ≥ 1024 or answers can come back empty.
- **Cost guards are load-bearing**: per-signature cache, one in-flight request
  (newer state kills it), `min_interval`, `max_per_hour`; 401/402/403 disables the
  LLM for the session with a single notice.
- **`config.cc` exposes `M.last_run`** (set in the run terminal's `on_exit`) — the
  "last run failed" state comes from there.
- **Copilot is OFF by default.** `vim.g.cute_copilot` (set in `config/local.lua`, or
  `NVIM_COPILOT=1`) gates copilot.lua, CopilotChat and blink-copilot with lazy's
  **`cond`**, not `enabled`: while off they're neither installed nor loaded and
  register no keys, but their lazy-lock.json pins are kept and an existing checkout
  isn't uninstalled. `completion.lua` adds the `copilot` blink source, `which-key.lua`
  the `<leader>a` group and `cheatsheet.lua` the AI section only when the flag is on.
- **Copilot ghost-text is intentionally OFF** (when enabled) — Copilot shows in the
  blink menu via `fang2hou/blink-copilot`. Don't enable both (duplicate suggestions).
- **CopilotChat has no `build` step** — `make tiktoken` needs luarocks; it's optional.
  `rocks.enabled = false` in `init.lua` for the same reason.
- **Markdown is deliberately basic**: render-markdown (with `latex.enabled = false`),
  vim-table-mode, optional marksman. The image pipeline (snacks.image, image.nvim,
  pdflatex/ImageMagick/kitty graphics) and Jupyter (molten, jupytext) were removed
  on purpose — don't re-add them unless asked.
- **Theme is light by design.** `lua/cute/` is a faithful port of webfreak's
  "Cute Pink Light" VS Code theme (white bg + pink chrome + Light+ syntax).
- **nyan statusline** uses `lua/cute/nyan.lua` (capped width); the real
  `nyan-modoki.vim` is installed but its full-width `g:NyanModoki()` is not used in
  lualine on purpose (it sizes to winwidth/2).
- **`~` toggles a bottom-split terminal** (`lua/config/keymaps.lua`), intentionally
  overriding the built-in case-toggle — `g~{motion}` still toggles case.
- **Auto-hover uses a libuv timer, not `updatetime`** (`lua/plugins/lsp.lua`, augroup
  `cute_auto_hover`). Keep the timer — the global `updatetime` is 250ms.
- **Cheatsheet floats lower-right** (`lua/cute/cheatsheet.lua`), not centered.
- **Clipboard fallback** (`options.lua`): Neovim finds pbcopy / wl-copy / xsel / xclip /
  win32yank / tmux itself, but with `clipboard=unnamedplus` it **never** falls back to
  OSC 52. Only when none of those exist does the config install a *copy-only* OSC 52
  provider (paste reads Neovim's own register — OSC 52 reads stall or are blocked).
  Don't make paste use OSC 52, and don't override a real provider.

## Pinned facts — C/C++ (don't "fix" them)

- **Zero new plugins.** clangd, clang-format and a debugger come from the system:
  Xcode CLT on macOS (`clang-format`/`lldb-dap` are off-PATH → `xcrun -f`), distro
  packages on Linux (possibly only as `clangd-18` etc. → versioned lookup). Don't add
  clangd_extensions, cmake-tools.nvim, or a DAP installer.
- **Compiler = clang if present, else gcc** (`M.compiler()`). Flags differ:
  `-fno-color-diagnostics -fdiagnostics-absolute-paths` are clang-only; gcc gets
  `-fdiagnostics-color=never` (`is_clang()` decides). An ANSI escape inside `%f`
  makes the quickfix entry unopenable.
- **Two clangd server configs on purpose** (`clangd` for cpp/objcpp/cuda,
  `clangd_c` for c/objc): `fallbackFlags = {"-std=c++23"}` makes a bare .cpp work but
  clangd hard-errors if it reaches a .c file, and init_options are per-server.
- **Never set `on_attach` (or `root_markers`) in `vim.lsp.config("clangd", …)`.**
  `vim.lsp.config` merges with `tbl_deep_extend("force")`, which overwrites
  lspconfig's function values (`:LspClangdSwitchSourceHeader`) and replaces lists
  wholesale. Keymaps go in the `LspAttach` autocmd.
- **Linux clangd gets `--query-driver`** (system gcc/g++/clang globs): otherwise
  clangd guesses the GCC install and on Ubuntu picks the newest
  `/usr/lib/gcc/<triple>/N` even without its libstdc++ headers → "'iostream' file not
  found". `:checkhealth cute` detects that exact state. No `--query-driver` on macOS
  and **no `-isysroot` anywhere** (Apple clangd injects the SDK; a hardcoded path
  goes stale after an Xcode update).
- **The custom `errorformat` is load-bearing** (`cc.M.errorformat`). Patterns are
  END-ANCHORED; the default types nothing for clang and turns include breadcrumbs
  into junk entries. GCC's `foo.c: In function 'main':` lines are `%-G` ignored.
  The `": "` in `%-Gmake: %.%#` is required. GNU ld lines use `%\S%#ld: …` —
  **`%*/…` is invalid efm (E375) and makes `setqflist()` throw**, which broke every
  failed Linux build once. Test efm changes against real gcc *and* clang output.
- **Quickfix titles start with `cc.QF_PREFIX` ("build: ")** — `close_quickfix()` only
  closes lists that carry it (C/C++ and Rust both use it).
- **`-fno-sanitize-recover=undefined` is not optional** with `<leader>rz`. A signal
  death reaches `vim.system` as `code = 0, signal = 6` — hence `failed()` and
  `launch_cmd()`'s `; exit $?`. Never put `detect_leaks=1` in ASAN_OPTIONS (aborts on
  macOS arm64).
- **Debuggers, in `cc.debugger(prefer)` order** — C/C++: lldb-dap → codelldb → gdb≥14;
  Rust: codelldb → lldb-dap → gdb (as `rust-gdb` when present). `dap.lua` registers an
  adapter for each one installed under the same names. All are `type = "executable"`
  (CLT lldb-dap has no `--port`).
- **`runInTerminal = false` for lldb-dap, permanently** (macOS won't let the adapter
  attach to the Apple-signed launcher). Stdout reaches the dap REPL; no stdin.
- **gdb adapter args include `-ex "set breakpoint pending on" -ex "tbreak main"`**, and
  `dap.lua` has a `before.event_stopped` listener that continues past that first stop
  when it hit *only* breakpoint #1. Reason: gdb < 16 runs the program as soon as it
  handles `launch` (`configurationDone` is a no-op in its `dap/launch.py`) while
  nvim-dap always sends `launch` before `setBreakpoints`; `stopAtBeginningOfMain
  Subprogram` relies on `inferior.main_name`, which C/C++ doesn't provide. **This was
  NOT end-to-end verified**: the dev machine has `kernel.yama.ptrace_scope = 3`
  (deliberate hardening), so no debugger can trace anything there. Re-verify on a
  machine where ptrace works before changing it.
- **CMake targets come from the File API** (query file written before generating;
  `artifacts[].path` is relative to the top-level build dir). "Configured" means
  `CMakeCache.txt` **and** a `Makefile`/`build.ninja`.
- **C/C++ indent is `cindent`, not treesitter** (a non-empty `'indentexpr'`
  overrules `'cindent'`); treesitter only sets `indentexpr` when an `indents` query
  exists.
- **`.h` sniffing is deliberate** (Neovim resolves `.h` to cpp); the entry replaces
  the built-in, so it must always return a filetype.
- **conform entries for C/C++/Rust are functions** returning `{}` when the formatter
  is missing — the only fully silent path. clang-format's `range_args` override is
  required.
- **Project queries resolve from the *source* buffer** (`source_buf()` / `last_source`
  in both cc.lua and rust.lua), not the focused run terminal / quickfix window.

## Pinned facts — Rust (don't "fix" them)

- **No rustaceanvim.** rust-analyzer runs through `vim.lsp.config("rust_analyzer")`.
  lspconfig's `lsp/rust_analyzer.lua` has a `root_dir` function (workspace via cargo
  metadata), `before_init` and `on_attach` (`:LspCargoReload`) — set only `cmd` and
  `settings`, never those (same overwrite rule as clangd). The rustaceanvim extras
  that matter (expand macro, parent module, external docs, rendered diagnostics)
  are plain `client:request()`s in rust.lua.
- **crates.nvim is the only Rust plugin** (Cargo.toml only). Its in-process LSP
  (`lsp.enabled`) feeds blink, K and `<leader>ca` directly — no blink source needed.
- **`~/.cargo/bin` is prepended to `$PATH`** at load (when it exists and isn't there):
  desktop launchers / fresh SSH / fish without rustup's snippet otherwise lose
  cargo, rustfmt and rust-analyzer for the LSP client and conform.
- **rustup proxies lie.** `~/.cargo/bin/rust-analyzer` exists even when the component
  isn't installed ("Unknown binary … in official toolchain"). `M.component()` only
  accepts a proxy if some `$RUSTUP_HOME/toolchains/*/bin/<name>` exists; lsp.lua
  doesn't enable the server otherwise. `rust-src` is required for std analysis.
- **Diagnostics come from `--message-format=json` / `--error-format=json`**, not
  'errorformat': exact spans, `failure-note`/"aborting due to"/"N warnings emitted"
  dropped, duplicates (lib + test targets) deduped, macro spans followed back to the
  workspace via `expansion`. File names are relative to the **workspace root** (cargo
  runs rustc there) — `M.root()` finds it like cargo does (first `[workspace]` upward).
  `vim.json.decode` must use `luanil` or JSON null becomes `vim.NIL` (truthy).
- **Binaries come from `compiler-artifact.executable`**, never from guessing
  `target/debug/<name>`. The one whose `src_path` is the current buffer wins.
- **Cargo runs with `--manifest-path <package>/Cargo.toml`, cwd = package dir** —
  in a workspace that scopes the build to the current member.
- **Single-file `rustc` passes `--crate-name`** (a `two-sum.rs` stem is not a valid
  crate name) and `--edition` 2024 only for rustc ≥ 1.85.
- **Cargo keymaps are also set in `Cargo.toml`** (`is_source()`), so `source_buf()`
  / `save_workspace()` treat the manifest as a source buffer. They're buffer-local
  and therefore shadow config.python's *global* `<leader>rr`/`ra`.
- **conform's rustfmt `args` are overridden** only to replace its lone-file
  fallback edition (2021) with `rust.edition()`; Cargo.toml's edition still wins.
- **User commands are `:Rs*`** — Neovim's bundled `ftplugin/rust.vim` already defines
  buffer-local `:RustRun`, `:RustTest`, `:RustInfo`, `:Cargo`, `:Cbuild`, `:Crun`, … and
  sets `compiler cargo`. Don't shadow them.

## Validate after changes

```sh
# Parse every lua file + load the theme (fast, no plugin install):
nvim --headless +"lua for _,f in ipairs(vim.fn.globpath(vim.fn.stdpath('config'),'**/*.lua',false,true)) do assert(loadfile(f)) end; require('cute').load(); print('OK')" +q

# Prerequisites report (also the quickest end-to-end load of cc.lua + rust.lua):
nvim --headless +"checkhealth cute" +"w! /tmp/health.txt" +qa && cat /tmp/health.txt

# Full plugin install / spec validation:
nvim --headless "+Lazy! sync" +qa

# Startup smoke test (theme applied, statusline renders):
nvim --headless +"sleep 2" +"lua print(vim.g.colors_name)" +qa!
```

C/C++ and Rust are mostly async — check them end to end:

```sh
# C/C++: a lone /tmp/x.cpp → <leader>rr (winbar "exit 0 · Nms"); break it → quickfix
#   gets typed entries; <leader>rz on a signed overflow must NOT report exit 0.
#   Do this with BOTH clang and gcc when touching flags or errorformat.
# Rust: `cargo new demo` → <leader>rr runs; an error → quickfix at the right line;
#   src/bin/x.rs → <leader>rr runs x; <leader>tt inside a #[test]; a lone .rs runs.
#   rust.lua's parser can be tested without a toolchain by feeding M.parse() cargo
#   JSON lines (`{"reason":"compiler-message",…}`).
# Copilot gate: default → no :Copilot, blink sources lack "copilot";
#   NVIM_COPILOT=1 → both present.
#
# `nvim -l script.lua` does NOT load init.lua: use `nvim --headless "+luafile x.lua" +qa`
# for integration tests. Async work needs vim.wait(); a vim.ui.select prompt blocks
# a headless run (feed </dev/null, and make sure the test can't hit an ambiguous pick).
```

## Known external dependencies (user-installed, not in repo)

`:checkhealth cute` checks all of these and prints the install command for the
current OS (brew / apt / dnf / pacman). README → "Install" has them in order.

- **Neovim ≥ 0.12**; git, curl, unzip, a C compiler + make (parsers, fzf-native)
- **`tree-sitter` CLI ≥ 0.26.1 — REQUIRED** for parsers. brew `tree-sitter-cli`;
  pacman `tree-sitter-cli`; elsewhere `cargo install --locked tree-sitter-cli` or the
  release binary into `~/.local/bin`.
- ripgrep, fd (Debian/Ubuntu: `fd-find`, binary `fdfind` — telescope finds it)
- Linux clipboard: wl-clipboard or xclip/xsel (SSH/tmux need none)
- `uv`; `pyrefly`, `ruff` (`uv tool install …`); per project `debugpy`/`pytest`
- C/C++: macOS → Xcode CLT only. Linux → `build-essential` (gcc), `clangd`,
  `clang-format`, `gdb` ≥ 14 (Ubuntu 24.04+; older → lldb/codelldb). Optional: cmake,
  ninja, clang, `cmake-language-server`.
- Rust: rustup + `rustup component add rust-analyzer rust-src clippy rustfmt`.
  Optional: codelldb on $PATH.
- Optional: `marksman`, `lua-language-server`, `stylua`; Node ≥ 22 only if Copilot is
  enabled; a Nerd Font.
