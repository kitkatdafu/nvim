-- vim.opt settings — sensible defaults tuned for Python / AI-ML development.
local opt = vim.opt

-- UI
opt.number = true
opt.relativenumber = true
opt.signcolumn = "yes" -- avoid layout shift when signs appear
opt.cursorline = true
opt.termguicolors = true -- 24-bit color (required by the cute theme)
opt.scrolloff = 8
opt.sidescrolloff = 8
opt.wrap = false
opt.colorcolumn = "88" -- Ruff/Black default line length
opt.showmode = false -- mode is in the statusline

-- Indentation (PEP 8: 4 spaces, no tabs)
opt.expandtab = true
opt.shiftwidth = 4
opt.tabstop = 4
opt.softtabstop = 4
opt.smartindent = true

-- Search
opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true
opt.incsearch = true

-- Splits
opt.splitright = true
opt.splitbelow = true

-- Files / undo
opt.swapfile = false
opt.undofile = true -- persistent undo across sessions
opt.updatetime = 250
opt.timeoutlen = 400 -- snappier which-key popup

-- Editing
-- System clipboard. Neovim finds pbcopy (macOS), wl-copy (Wayland), xsel/xclip
-- (X11), win32yank (WSL) or tmux by itself — but with 'clipboard' set it never
-- falls back to OSC 52, so a Linux box with none of those (a server over SSH, a
-- bare console) would fail every yank with "clipboard: No provider". There, use
-- an OSC 52 *copy-only* provider: yanks reach the local terminal's clipboard,
-- and `p` reads Neovim's own register (OSC 52 reads are blocked by many
-- terminals and would stall every paste).
do
  local function exe(name)
    return vim.fn.executable(name) == 1
  end
  local function set(var)
    return var ~= nil and var ~= ""
  end
  local has_provider = vim.fn.has("mac") == 1
    or (set(vim.env.WAYLAND_DISPLAY) and exe("wl-copy") and exe("wl-paste"))
    or (set(vim.env.DISPLAY) and (exe("xsel") or exe("xclip")))
    or exe("win32yank.exe")
    or (set(vim.env.TMUX) and exe("tmux")) -- tmux >= 3.2 forwards it on via OSC 52
    or exe("termux-clipboard-set")
  local ok, osc52 = pcall(require, "vim.ui.clipboard.osc52")
  if not has_provider and ok and vim.g.clipboard == nil then
    local function paste()
      return { vim.split(vim.fn.getreg(""), "\n"), vim.fn.getregtype("") }
    end
    vim.g.clipboard = {
      name = "OSC 52 (copy-only)",
      copy = { ["+"] = osc52.copy("+"), ["*"] = osc52.copy("*") },
      paste = { ["+"] = paste, ["*"] = paste },
    }
  end
end
opt.clipboard = "unnamedplus" -- use system clipboard
opt.mouse = "a"
opt.completeopt = "menu,menuone,noselect,fuzzy" -- 0.11 native 'fuzzy' completion
opt.confirm = true
opt.list = true
opt.listchars = { tab = "» ", trail = "·", nbsp = "␣" }

-- Diagnostics (0.11: virtual_text is opt-in; jump API replaces goto_next/prev)
vim.diagnostic.config({
  virtual_text = { spacing = 2, prefix = "●" },
  severity_sort = true,
  underline = true,
  update_in_insert = false,
  float = { border = "rounded", source = true },
  signs = {
    text = {
      [vim.diagnostic.severity.ERROR] = "󰅚 ",
      [vim.diagnostic.severity.WARN] = "󰀪 ",
      [vim.diagnostic.severity.INFO] = "󰋽 ",
      [vim.diagnostic.severity.HINT] = "󰌶 ",
    },
  },
})
