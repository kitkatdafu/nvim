-- ============================================================================
-- Neovim config — Python (uv-native) + C/C++ + Rust, on Linux and macOS
--   • LSP: pyrefly + ruff · clangd · rust-analyzer          • Completion: blink.cmp
--   • C/C++: clang or gcc · clang-format · lldb-dap/gdb      • Rust: cargo · rustfmt
--   • Debug/Test: nvim-dap + neotest                         • Markdown: render-markdown
--   • AI: GitHub Copilot — OFF unless vim.g.cute_copilot = true (or NVIM_COPILOT=1)
--   • Theme: "cute" (pink light port) + nyan-cat statusline
-- Entry point: sets leaders, loads config/, bootstraps lazy.nvim, applies theme.
-- `:checkhealth cute` lists any missing prerequisite with the install command.
-- ============================================================================

-- Leaders MUST be set before lazy loads so plugin mappings register correctly.
-- <leader> = Space (global maps), <localleader> = \ (table-mode's \t… maps).
vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

-- GitHub Copilot is disabled by default. Opt in for good in lua/config/local.lua
-- (`vim.g.cute_copilot = true`), or for one session with `NVIM_COPILOT=1 nvim`.
if vim.g.cute_copilot == nil then
  vim.g.cute_copilot = vim.env.NVIM_COPILOT == "1"
end

-- Core (non-plugin) config first.
require("config.options")
require("config.keymaps")
require("config.autocmds")
require("config.python") -- uv venv resolver + run/REPL keymaps
require("config.cc") -- C/C++ toolchain: build/run/debug keymaps + filetypes
require("config.rust") -- Rust / Cargo toolchain: build/run/test/debug keymaps

-- Optional per-machine overrides (git-ignored). Loaded after the modules above
-- (so it can tweak their .settings) and before lazy.setup (so flags such as
-- `vim.g.cute_copilot = true` decide which plugins load).
local local_cfg = vim.fn.stdpath("config") .. "/lua/config/local.lua"
if (vim.uv or vim.loop).fs_stat(local_cfg) then
  require("config.local")
end

-- Bootstrap lazy.nvim (official snippet, stable branch).
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  spec = { { import = "plugins" } },
  install = { colorscheme = { "cute" } },
  rocks = { enabled = false }, -- no plugin here needs luarocks; skips hererocks entirely
  checker = { enabled = true, notify = false }, -- background update check
  change_detection = { notify = false },
  ui = { border = "rounded" },
})

-- Apply the bespoke "cute" colorscheme (lua/cute/ + colors/cute.lua).
vim.o.background = "light"
pcall(vim.cmd.colorscheme, "cute")
