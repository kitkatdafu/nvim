-- ============================================================================
-- :checkhealth cute — every external tool this config uses, whether it's there,
-- and the exact command that installs it on *this* OS (Homebrew on macOS; apt,
-- dnf or pacman on Linux). README.md → "Install" has the same steps in order.
-- ============================================================================
local M = {}

local h = vim.health
local uv = vim.uv or vim.loop

local function exe(name)
  return vim.fn.executable(name) == 1
end

local pm_cache = nil

--- "brew" | "apt" | "dnf" | "pacman" | "linux"
local function pm()
  if pm_cache then
    return pm_cache
  end
  if vim.fn.has("mac") == 1 then
    pm_cache = "brew"
    return pm_cache
  end
  local ids = ""
  local fd = io.open("/etc/os-release", "r")
  if fd then
    for line in fd:lines() do
      local key, value = line:match("^(%w+)=(.*)$")
      if key == "ID" or key == "ID_LIKE" then
        ids = ids .. " " .. value:gsub('"', "")
      end
    end
    fd:close()
  end
  if ids:find("debian") or ids:find("ubuntu") then
    pm_cache = "apt"
  elseif ids:find("fedora") or ids:find("rhel") then
    pm_cache = "dnf"
  elseif ids:find("arch") then
    pm_cache = "pacman"
  else
    pm_cache = "linux"
  end
  return pm_cache
end

local RUSTUP = "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh"
local NODE_LINUX = "curl -fsSL https://fnm.vercel.app/install | bash && fnm install 22"

-- How to install each thing. `any` applies wherever the OS has no own entry.
local INSTALL = {
  build = {
    brew = "xcode-select --install",
    apt = "sudo apt install build-essential git curl unzip",
    dnf = "sudo dnf install gcc gcc-c++ make git curl unzip",
    pacman = "sudo pacman -S --needed base-devel git curl unzip",
  },
  neovim = {
    brew = "brew install neovim",
    any = "sudo snap install nvim --classic   — or the release tarball: "
      .. "https://github.com/neovim/neovim/releases (nvim-linux-x86_64.tar.gz / nvim-linux-arm64.tar.gz)",
    pacman = "sudo pacman -S neovim",
  },
  ["tree-sitter"] = {
    brew = "brew install tree-sitter-cli   (the plain `tree-sitter` formula is library-only)",
    pacman = "sudo pacman -S tree-sitter-cli",
    any = "cargo install --locked tree-sitter-cli   — or the prebuilt binary: "
      .. "curl -L https://github.com/tree-sitter/tree-sitter/releases/latest/download/tree-sitter-linux-x64.gz"
      .. " | gunzip > ~/.local/bin/tree-sitter && chmod +x ~/.local/bin/tree-sitter   (arm64: tree-sitter-linux-arm64.gz)",
  },
  rg = { brew = "brew install ripgrep", apt = "sudo apt install ripgrep", dnf = "sudo dnf install ripgrep", pacman = "sudo pacman -S ripgrep" },
  fd = {
    brew = "brew install fd",
    apt = "sudo apt install fd-find   (the binary is `fdfind`; telescope finds it)",
    dnf = "sudo dnf install fd-find",
    pacman = "sudo pacman -S fd",
  },
  clipboard = {
    any = "Wayland: wl-clipboard · X11: xclip or xsel (e.g. sudo apt install wl-clipboard xclip). "
      .. "Over SSH nothing is needed (OSC 52); inside tmux: `set -g set-clipboard on`",
  },
  uv = { brew = "brew install uv", any = "curl -LsSf https://astral.sh/uv/install.sh | sh" },
  ruff = { any = "uv tool install ruff" },
  pyrefly = { any = "uv tool install pyrefly" },
  clangd = {
    brew = "xcode-select --install",
    apt = "sudo apt install clangd clang-format",
    dnf = "sudo dnf install clang-tools-extra",
    pacman = "sudo pacman -S clang",
  },
  debugger = {
    brew = "xcode-select --install   (provides lldb-dap)",
    apt = "sudo apt install gdb   (Ubuntu 24.04+/Debian 13+ ship gdb >= 14 with DAP built in) — or: sudo apt install lldb",
    dnf = "sudo dnf install gdb",
    pacman = "sudo pacman -S gdb   (or lldb)",
  },
  cmake = {
    brew = "brew install cmake ninja",
    apt = "sudo apt install cmake ninja-build",
    dnf = "sudo dnf install cmake ninja-build",
    pacman = "sudo pacman -S cmake ninja",
  },
  rust = { any = RUSTUP .. "   then restart the shell (or: source ~/.cargo/env)" },
  ["rust-analyzer"] = { any = "rustup component add rust-analyzer rust-src" },
  ["rust-src"] = { any = "rustup component add rust-src" },
  rustfmt = { any = "rustup component add rustfmt" },
  clippy = { any = "rustup component add clippy" },
  marksman = {
    brew = "brew install marksman",
    any = "sudo snap install marksman   — or: curl -L -o ~/.local/bin/marksman "
      .. "https://github.com/artempyanykh/marksman/releases/latest/download/marksman-linux-x64 && chmod +x ~/.local/bin/marksman",
  },
  node = {
    brew = "brew install node",
    apt = "curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash - && sudo apt install nodejs   (apt's own nodejs is too old)",
    any = NODE_LINUX,
    pacman = "sudo pacman -S nodejs npm",
  },
  font = {
    brew = "brew install --cask font-jetbrains-mono-nerd-font",
    any = "curl -fLo /tmp/JBM.zip https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip"
      .. " && unzip -o /tmp/JBM.zip -d ~/.local/share/fonts/JetBrainsMono && fc-cache -f   — then select it in your terminal",
  },
}

---@return string[]
local function how(key)
  local t = INSTALL[key] or {}
  local cmd = t[pm()] or t.any
  return cmd and { cmd } or {}
end

--- First line of `cmd --version`-like output, or nil.
local function version_of(argv)
  local ok, res = pcall(function()
    return vim.system(argv, { text = true }):wait(3000)
  end)
  if not ok or not res or res.code ~= 0 then
    return nil
  end
  return ((res.stdout or "") .. (res.stderr or "")):match("(%d+%.%d+%.?%d*)")
end

local function require_tool(name, key, why)
  local path = vim.fn.exepath(name)
  if path ~= "" then
    h.ok(("%s: %s"):format(name, path))
    return true
  end
  h.error(("%s not found — %s"):format(name, why), how(key or name))
  return false
end

local function optional_tool(name, key, why)
  local path = vim.fn.exepath(name)
  if path ~= "" then
    h.ok(("%s: %s"):format(name, path))
    return true
  end
  h.warn(("%s not found (optional) — %s"):format(name, why), how(key or name))
  return false
end

-- ---------------------------------------------------------------------------
local function check_core()
  h.start("cute: core (" .. (vim.fn.has("mac") == 1 and "macOS" or ("Linux, " .. pm())) .. ")")
  if vim.fn.has("nvim-0.12") == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error("Neovim >= 0.12 required (nvim-treesitter `main`)", how("neovim"))
  end
  require_tool("git", "build", "lazy.nvim clones plugins with it")
  require_tool("curl", "build", "blink.cmp downloads its prebuilt fuzzy matcher")
  local cc = exe("cc") or exe("gcc") or exe("clang")
  if cc then
    h.ok("C compiler: " .. (vim.fn.exepath("cc") ~= "" and vim.fn.exepath("cc") or "gcc/clang"))
  else
    h.error("no C compiler — treesitter parsers and telescope-fzf-native are compiled locally", how("build"))
  end
  require_tool("make", "build", "telescope-fzf-native's build step")

  local ts = vim.fn.exepath("tree-sitter")
  if ts == "" then
    h.error("tree-sitter CLI not found — nvim-treesitter `main` builds every parser with it", how("tree-sitter"))
  else
    local v = version_of({ ts, "--version" })
    local parsed = v and vim.version.parse(v)
    if parsed and vim.version.lt(parsed, { 0, 26, 1 }) then
      h.error(("tree-sitter %s is too old (need >= 0.26.1)"):format(v), how("tree-sitter"))
    else
      h.ok(("tree-sitter %s: %s"):format(v or "?", ts))
    end
  end

  require_tool("rg", "rg", "Telescope live grep")
  if exe("fd") or exe("fdfind") then
    h.ok("fd: " .. (exe("fd") and vim.fn.exepath("fd") or vim.fn.exepath("fdfind")))
  else
    h.warn("fd not found — Telescope find_files falls back to rg (slower, fewer options)", how("fd"))
  end

  local provider = vim.g.clipboard and vim.g.clipboard.name
  if not provider then
    local ok, name = pcall(vim.fn["provider#clipboard#Executable"])
    provider = ok and name ~= "" and name or nil
  end
  if provider then
    h.ok("clipboard: " .. provider)
  else
    h.warn("no clipboard provider — yanks won't reach the system clipboard", how("clipboard"))
  end
  h.info("Icons need a Nerd Font selected in the terminal: " .. (how("font")[1] or ""))
end

local function check_python()
  h.start("cute: Python (uv)")
  require_tool("uv", "uv", "runs files, the REPL and every venv lookup")
  require_tool("ruff", "ruff", "lint + format")
  require_tool("pyrefly", "pyrefly", "types + hover")
  h.info("Per project: `uv add --dev debugpy pytest` for debugging + neotest")
end

local function check_cc()
  h.start("cute: C / C++")
  local cc = require("config.cc")
  local cxx = cc.compiler(false)
  if cxx then
    h.ok("C++ compiler: " .. cxx)
  else
    h.error("no C/C++ compiler", how("build"))
  end
  local clangd = cc.tool("clangd")
  if clangd then
    h.ok("clangd: " .. clangd)
  else
    h.warn("clangd not found — no C/C++ LSP", how("clangd"))
  end
  local fmt = cc.clang_format()
  if fmt then
    h.ok("clang-format: " .. fmt)
  else
    h.warn("clang-format not found — C/C++ buffers won't format on save", how("clangd"))
  end

  -- Debian/Ubuntu trap: clang (and so clangd) uses the *newest* GCC under
  -- /usr/lib/gcc/<triple>/N. A stray libgcc-N-dev without libstdc++-N-dev
  -- makes every standard header vanish: "'iostream' file not found".
  if clangd and vim.fn.has("mac") == 0 then
    local newest
    for _, dir in ipairs(vim.fn.glob("/usr/lib/gcc/*/*", false, true)) do
      local n = tonumber(vim.fs.basename(dir))
      if n and (not newest or n > newest) then
        newest = n
      end
    end
    if newest and not uv.fs_stat("/usr/include/c++/" .. newest) then
      h.warn(
        ("GCC %d is installed without its C++ headers: clangd will resolve against it and fail to find <iostream>"):format(newest),
        { pm() == "apt" and ("sudo apt install libstdc++-%d-dev"):format(newest) or ("install libstdc++ headers for GCC %d (g++-%d)"):format(newest, newest) }
      )
    end
  end

  local dbg = cc.debugger()
  if dbg then
    h.ok(("debugger: %s (%s)"):format(dbg.command, dbg.type))
  else
    local gdb = vim.fn.exepath("gdb")
    h.warn(
      gdb ~= "" and ("gdb at %s is older than 14 (no DAP) — no C/C++/Rust debugging"):format(gdb)
        or "no DAP-capable debugger — <leader>dR / <leader>dc can't debug C/C++/Rust",
      how("debugger")
    )
  end
  -- Yama: 2 = only CAP_SYS_PTRACE may trace (even a debugger's own child), 3 =
  -- nobody, and 3 can't be lowered without a reboot. Every native debugger
  -- (gdb, lldb, codelldb) needs ptrace; programs die at launch without it.
  local fd = io.open("/proc/sys/kernel/yama/ptrace_scope", "r")
  local scope = fd and tonumber(fd:read("*l") or "")
  if fd then
    fd:close()
  end
  if scope and scope >= 2 then
    -- Often deliberate hardening, so report it rather than urge undoing it.
    h.warn(
      ("ptrace is restricted (kernel.yama.ptrace_scope = %d): gdb/lldb/codelldb cannot run programs here, so <leader>dR can't debug C/C++/Rust"):format(scope),
      {
        "See where it's set: grep -rn ptrace_scope /etc/sysctl.conf /etc/sysctl.d/",
        "If that's an intentional security setting, keep it and debug elsewhere (VM/container). Otherwise Ubuntu's default is 1"
          .. (scope == 3 and "; 3 only changes after a reboot." or "."),
      }
    )
  end
  optional_tool("cmake", "cmake", "CMake projects + ctest")
  optional_tool("ninja", "cmake", "faster CMake builds (auto-detected)")
end

local function check_rust()
  h.start("cute: Rust")
  local rust = require("config.rust")
  local cargo = rust.tool("cargo")
  if not cargo then
    h.warn("cargo not found — no Rust support (everything else works)", how("rust"))
    return
  end
  h.ok("cargo: " .. cargo)
  local rustc = rust.tool("rustc")
  local v = rustc and version_of({ rustc, "--version" })
  if rustc then
    h.ok(("rustc %s: %s"):format(v or "?", rustc))
  else
    h.error("rustc not found", how("rust"))
  end

  if rust.component("rust-analyzer") then
    h.ok("rust-analyzer: " .. rust.component("rust-analyzer"))
  elseif rust.tool("rust-analyzer") then
    h.error("rust-analyzer is only a rustup proxy — the component isn't installed", how("rust-analyzer"))
  else
    h.warn("rust-analyzer not found — no Rust LSP", how("rust-analyzer"))
  end
  -- rust-analyzer analyzes std from source; without rust-src it can't resolve
  -- Vec/String/… and every method on them is unknown.
  if rustc then
    local res = vim.system({ rustc, "--print", "sysroot" }, { text = true }):wait(3000)
    local sysroot = res.code == 0 and vim.trim(res.stdout or "") or nil
    if sysroot and not uv.fs_stat(sysroot .. "/lib/rustlib/src/rust/library") then
      h.warn("rust-src isn't installed — rust-analyzer can't see the standard library", how("rust-src"))
    end
  end
  if rust.component("rustfmt") then
    h.ok("rustfmt: " .. rust.component("rustfmt"))
  else
    h.warn("rustfmt not installed — Rust buffers won't format on save", how("rustfmt"))
  end
  if rust.has_clippy() then
    h.ok("clippy: installed (rust-analyzer checks with it on save)")
  else
    h.warn("clippy not installed — rust-analyzer falls back to `cargo check`", how("clippy"))
  end
  local dbg = require("config.cc").debugger({ "codelldb", "lldb", "gdb" })
  if dbg then
    local how_ = dbg.type == "gdb" and (rust.tool("rust-gdb") and " via rust-gdb (pretty-printers)" or "") or ""
    h.ok(("debugger: %s (%s)%s"):format(dbg.command, dbg.type, how_))
  else
    h.warn("no DAP-capable debugger for Rust", how("debugger"))
  end
end

local function check_extras()
  h.start("cute: Markdown + extras")
  optional_tool("marksman", "marksman", "Markdown LSP (link / heading / reference completion)")
  if exe("lua-language-server") then
    h.ok("lua-language-server: " .. vim.fn.exepath("lua-language-server"))
  else
    h.info("lua-language-server not found (optional — only for editing this config)")
  end

  h.start("cute: GitHub Copilot")
  if vim.g.cute_copilot ~= true then
    h.info("disabled (the default). Enable: `vim.g.cute_copilot = true` in lua/config/local.lua, or NVIM_COPILOT=1")
    return
  end
  local node = vim.fn.exepath("node")
  local v = node ~= "" and version_of({ node, "--version" })
  local parsed = v and vim.version.parse(v)
  if not parsed then
    h.error("Copilot is enabled but node isn't on $PATH", how("node"))
  elseif vim.version.lt(parsed, { 22, 0, 0 }) then
    h.error(("node %s is too old for copilot.lua (need >= 22)"):format(v), how("node"))
  else
    h.ok(("node %s: %s — sign in with :Copilot auth"):format(v, node))
  end
end

function M.check()
  check_core()
  check_python()
  check_cc()
  check_rust()
  check_extras()
  require("su99est.health").check()
end

return M
