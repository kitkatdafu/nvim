-- ============================================================================
-- Rust integration — what config/cc.lua is for C/C++, this is for Cargo.
-- Single source of truth for "how do I build, run, test and debug Rust".
--
-- Every Rust tool resolves through here: rust-analyzer's argv
-- (lua/plugins/lsp.lua), rustfmt (conform.lua), the debug configs (via
-- config.cc's debugger discovery, adapters in dap.lua) and the <leader>r keymaps
-- at the bottom. The run window and quickfix reporting are config.cc's, so
-- <leader>rl re-runs the last program whichever language started it.
--
-- Two modes, chosen per buffer, no configuration:
--   • cargo  — the file sits under a Cargo.toml: `cargo build` with JSON
--              diagnostics → quickfix, then run the produced binary directly.
--   • single — a lone .rs (scratch code, exercises): `rustc` straight into the
--              cache dir and run.
--
-- Diagnostics are parsed from cargo/rustc's `--message-format=json`, not from
-- the human output with 'errorformat': exact spans, exact error/warning/note
-- typing, and the paths of the binaries cargo produced (no guessing at
-- target/debug/<name>). `:make` still works through the runtime's
-- `compiler cargo`, which ftplugin/rust.vim sets up on its own.
-- ============================================================================
local M = {}

local uv = vim.uv or vim.loop
local cc = require("config.cc")

-- ---------------------------------------------------------------------------
-- Settings. Override in lua/config/local.lua, e.g.
--   require("config.rust").settings.release = true
-- ---------------------------------------------------------------------------
M.settings = {
  release = false, -- cargo --release / rustc -O   (<leader>ro toggles)
  edition = nil, -- single-file `rustc --edition`; nil = newest the toolchain knows
  clippy = true, -- rust-analyzer's check-on-save runs clippy when it's installed
  column = 100, -- colorcolumn (rustfmt's default max_width)
}

-- Per-package choice of which binary <leader>rr runs, keyed by package dir.
local chosen_bin = {}

-- ---------------------------------------------------------------------------
-- 1. Tool discovery
-- ---------------------------------------------------------------------------
local function cargo_home()
  local home = vim.env.CARGO_HOME
  if home and home ~= "" then
    return home
  end
  return (vim.env.HOME or "") .. "/.cargo"
end

local function rustup_home()
  local home = vim.env.RUSTUP_HOME
  if home and home ~= "" then
    return home
  end
  return (vim.env.HOME or "") .. "/.rustup"
end

-- rustup installs every tool into $CARGO_HOME/bin and then *edits shell rc
-- files* to put that on $PATH — which a desktop launcher, a fresh SSH session,
-- or a fish shell without rustup's conf.d snippet never sources. Prepend it
-- (when it exists) so cargo, rustfmt and rust-analyzer resolve the same way for
-- us, for conform and for the LSP client, however Neovim was started.
do
  local bin = cargo_home() .. "/bin"
  local path = vim.env.PATH or ""
  if uv.fs_stat(bin) and not (":" .. path .. ":"):find(":" .. bin .. ":", 1, true) then
    vim.env.PATH = bin .. ":" .. path
  end
end

local tool_cache = {}

--- Absolute path to a binary on $PATH (memoized), or nil.
---@param name string
---@return string|nil
function M.tool(name)
  local hit = tool_cache[name]
  if hit == nil then
    local path = vim.fn.exepath(name)
    hit = path ~= "" and path or false
    tool_cache[name] = hit
  end
  return hit or nil
end

--- rustup puts a *proxy* for every component in $CARGO_HOME/bin whether the
--- component is installed or not: `rust-analyzer` is on $PATH, but exits with
--- "Unknown binary 'rust-analyzer' in official toolchain" until
--- `rustup component add rust-analyzer`. A proxy only counts when some
--- installed toolchain really ships the binary.
---@param name string  binary name inside the toolchain (rust-analyzer, rustfmt, cargo-clippy)
---@return string|nil
function M.component(name)
  local path = M.tool(name)
  if not path or not vim.startswith(path, cargo_home() .. "/bin/") then
    return path -- distro package, Homebrew, a release binary: take it as is
  end
  local toolchains = rustup_home() .. "/toolchains"
  if not uv.fs_stat(toolchains) then
    return path -- something else lives in ~/.cargo/bin (cargo install …)
  end
  for dir in vim.fs.dir(toolchains) do
    if uv.fs_stat(toolchains .. "/" .. dir .. "/bin/" .. name) then
      return path
    end
  end
  return nil
end

--- argv for rust-analyzer, or nil when it isn't (really) installed.
---@return string[]|nil
function M.rust_analyzer_cmd()
  local ra = M.component("rust-analyzer")
  return ra and { ra } or nil
end

--- clippy is a cargo subcommand; its binary is `cargo-clippy`.
---@return boolean
function M.has_clippy()
  return M.component("cargo-clippy") ~= nil
end

local rustc_info = nil

--- `rustc --version` and `--print sysroot`, read once.
---@return { version: vim.Version|nil, sysroot: string|nil }
local function rustc()
  if rustc_info then
    return rustc_info
  end
  rustc_info = {}
  local bin = M.tool("rustc")
  if bin then
    local ver = vim.system({ bin, "--version" }, { text = true }):wait()
    if ver.code == 0 then
      rustc_info.version = vim.version.parse((ver.stdout or ""):match("rustc%s+(%S+)") or "")
    end
    local sys = vim.system({ bin, "--print", "sysroot" }, { text = true }):wait()
    if sys.code == 0 then
      rustc_info.sysroot = vim.trim(sys.stdout or "")
    end
  end
  return rustc_info
end

--- Edition for single-file builds: 2024 on rustc >= 1.85, else 2021.
---@return string
function M.edition()
  if M.settings.edition then
    return M.settings.edition
  end
  local v = rustc().version
  return (v and not vim.version.lt(v, { 1, 85, 0 })) and "2024" or "2021"
end

-- ---------------------------------------------------------------------------
-- 2. Project detection
-- ---------------------------------------------------------------------------
-- The last Rust buffer that was current: a build started from the run terminal
-- or the quickfix window (via :Rs* commands) still acts on the right project.
local last_source = nil

--- A Rust file or a Cargo manifest: the buffers the cargo keymaps belong to.
---@param buf integer
---@return boolean
local function is_source(buf)
  return vim.bo[buf].filetype == "rust" or vim.fs.basename(vim.api.nvim_buf_get_name(buf)) == "Cargo.toml"
end

---@return integer
local function source_buf()
  local cur = vim.api.nvim_get_current_buf()
  if not is_source(cur) and last_source and vim.api.nvim_buf_is_valid(last_source) then
    return last_source
  end
  return cur
end

--- A non-empty path to search upward from (vim.fs.root asserts on "").
local function bufpath(buf)
  local name = vim.api.nvim_buf_get_name(buf or source_buf())
  if name ~= "" then
    return name
  end
  local cwd = vim.fn.getcwd()
  return cwd ~= "" and cwd or (vim.env.HOME or "/")
end

--- Directory of the package (nearest Cargo.toml) that owns the buffer, or nil.
---@return string|nil
function M.package_dir(buf)
  return vim.fs.root(bufpath(buf), { "Cargo.toml" })
end

local function declares_workspace(manifest)
  local fd = io.open(manifest, "r")
  if not fd then
    return false
  end
  for line in fd:lines() do
    if line:match("^%s*%[workspace%]") then
      fd:close()
      return true
    end
  end
  fd:close()
  return false
end

--- Workspace root: like cargo, the first Cargo.toml at or above the package
--- that declares [workspace]; the package itself when none does. rustc reports
--- paths relative to it (cargo runs rustc from the workspace root).
---@return string|nil
function M.root(buf)
  local pkg = M.package_dir(buf)
  if not pkg then
    return nil
  end
  local dir = pkg
  while dir do
    if declares_workspace(dir .. "/Cargo.toml") then
      return dir
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir then
      break
    end
    dir = parent
  end
  return pkg
end

--- "cargo" | "single"
---@return string
function M.kind(buf)
  return M.package_dir(buf) and "cargo" or "single"
end

-- ---------------------------------------------------------------------------
-- 3. JSON diagnostics → quickfix
-- ---------------------------------------------------------------------------
local TOP_TYPE = { error = "E", warning = "W", ["error: internal compiler error"] = "E" }

--- Follow a span out of macro definitions (std's `println!`, a dependency's
--- derive) back to the call site in *this* workspace, so the entry is jumpable.
local function local_span(span, root)
  local hops = 0
  while span and span.expansion and span.expansion.span and hops < 16 do
    local f = span.file_name or ""
    local foreign = f:sub(1, 1) == "<" or (f:sub(1, 1) == "/" and not vim.startswith(f, root .. "/"))
    if not foreign then
      break
    end
    span, hops = span.expansion.span, hops + 1
  end
  return span
end

local function primary_span(spans)
  for _, s in ipairs(spans or {}) do
    if s.is_primary then
      return s
    end
  end
  return (spans or {})[1]
end

--- Parse cargo (`{"reason": …}` lines on stdout) or bare rustc
--- (`--error-format=json`, one diagnostic per stderr line) output.
---@param lines string[]
---@param bases string[]  directories relative file names may be relative to
---@return { items: table[], errors: integer, warnings: integer, artifacts: table[], docs: table[] }
function M.parse(lines, bases)
  local out = { items = {}, errors = 0, warnings = 0, artifacts = {}, docs = {} }
  local seen = {} -- rustc repeats a diagnostic once per target (lib, bin, test)
  local root = bases[1] or ""

  local function resolve(file)
    if not file or file == "" or file:sub(1, 1) == "/" then
      return file
    end
    for _, base in ipairs(bases) do
      local candidate = base .. "/" .. file
      if uv.fs_stat(candidate) then
        return candidate
      end
    end
    return root .. "/" .. file
  end

  local function located(item, span)
    span = local_span(span, root)
    if span and span.file_name and span.file_name:sub(1, 1) ~= "<" then
      item.filename = resolve(span.file_name)
      item.lnum, item.col = span.line_start, span.column_start
      item.end_lnum, item.end_col = span.line_end, span.column_end
    else
      item.valid = 0
    end
    return item
  end

  local function add(diag)
    local msg = diag.message or ""
    local kind = TOP_TYPE[diag.level]
    -- Tallies and `rustc --explain` hints rustc prints after the real ones.
    if diag.level == "failure-note" or msg:match("^aborting due to") or msg:match("^%d+ warnings? emitted") then
      return
    end
    local code = type(diag.code) == "table" and diag.code.code or nil
    local text = code and ("[" .. code .. "] " .. msg) or msg
    local span = primary_span(diag.spans)
    if span and span.label and span.label ~= "" then
      text = text .. " — " .. span.label
    end
    local item = located({ text = text, type = kind or "N" }, span)
    local key = table.concat({ item.filename or "", item.lnum or 0, item.col or 0, text }, "\0")
    if seen[key] then
      return
    end
    seen[key] = true
    out.items[#out.items + 1] = item
    if kind == "E" then
      out.errors = out.errors + 1
    elseif kind == "W" then
      out.warnings = out.warnings + 1
    end
    -- Children: located notes/help become their own (untyped) entries; the
    -- rest read like rustc's `= note:` lines, right under their parent.
    for _, child in ipairs(diag.children or {}) do
      local first = vim.split(child.message or "", "\n", { plain = true })[1]
      if #first > 200 then
        first = first:sub(1, 200) .. "…" -- linker notes carry the whole command line
      end
      local label = (child.level or "note") .. ": " .. first
      local cspan = primary_span(child.spans)
      if cspan then
        out.items[#out.items + 1] = located({ text = label, type = child.level == "note" and "N" or "" }, cspan)
      else
        out.items[#out.items + 1] = { text = "  = " .. label, valid = 0 }
      end
    end
  end

  for _, line in ipairs(lines) do
    if line:sub(1, 1) == "{" then
      local ok, obj = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
      if ok and type(obj) == "table" then
        if obj.reason == "compiler-message" and obj.message then
          add(obj.message)
        elseif obj.reason == "compiler-artifact" and obj.executable then
          out.artifacts[#out.artifacts + 1] = {
            name = obj.target and obj.target.name,
            kind = obj.target and obj.target.kind or {},
            src_path = obj.target and obj.target.src_path,
            test = obj.profile and obj.profile.test or false,
            executable = obj.executable,
          }
        elseif obj.reason == "compiler-artifact" and obj.filenames and (obj.filenames[1] or ""):match("/index%.html$") then
          -- `cargo doc`: the crate's front page (CARGO_TARGET_DIR-proof).
          out.docs[#out.docs + 1] = {
            kind = obj.target and obj.target.kind or {},
            src_path = obj.target and obj.target.src_path,
            path = obj.filenames[1],
          }
        elseif obj.reason == nil and obj.level and obj.message then
          add(obj) -- bare rustc
        end
      end
    end
  end
  return out
end

--- Lines cargo itself writes to stderr that aren't progress chatter — what's
--- left to show when it fails *before* rustc runs (a bad Cargo.toml, an
--- unresolvable dependency, no network for a new crate).
local function cargo_stderr_items(stderr)
  local items = {}
  for _, line in ipairs(vim.split(stderr or "", "\n", { trimempty = true })) do
    -- "   Compiling foo v0.1.0", "    Finished `dev` profile", "    Blocking …"
    if line:match("%S") and not line:match("^%s+%u%l+%s") then
      items[#items + 1] = { text = line, valid = 0, type = line:match("^error") and "E" or "" }
    end
  end
  return items
end

-- ---------------------------------------------------------------------------
-- 4. Building
-- ---------------------------------------------------------------------------
--- Save modified Rust buffers and manifests of this workspace: cargo compiles
--- the whole crate, so an unsaved edit in another file would silently be left
--- out.
local function save_workspace(root)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified and is_source(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and (not root or vim.startswith(name, root .. "/")) then
        vim.api.nvim_buf_call(b, function()
          vim.cmd("silent write") -- through BufWritePre: format-on-save applies
        end)
      end
    end
  end
end

--- `cargo <subcommand> --message-format=json …` for the buffer's package.
--- Diagnostics land in the quickfix list; `done(artifacts)` runs on success.
---@param sub string                       build | check | clippy | test
---@param extra? string[]                  more cargo args
---@param done? fun(artifacts: table[], docs: table[])
function M.cargo(sub, extra, done)
  local cargo = M.tool("cargo")
  if not cargo then
    vim.notify("cargo not found — install Rust with rustup (see :checkhealth cute)", vim.log.levels.ERROR)
    return
  end
  if sub == "clippy" and not M.has_clippy() then
    vim.notify("clippy isn't installed — `rustup component add clippy`", vim.log.levels.ERROR)
    return
  end
  local buf = source_buf()
  local pkg, root = M.package_dir(buf), M.root(buf)
  if not pkg then
    vim.notify("No Cargo.toml above this file", vim.log.levels.WARN)
    return
  end
  save_workspace(root)
  local argv = { cargo, sub, "--message-format=json", "--manifest-path", pkg .. "/Cargo.toml" }
  if M.settings.release then
    argv[#argv + 1] = "--release"
  end
  vim.list_extend(argv, extra or {})
  local title = vim.trim(table.concat({ "cargo", sub, unpack(extra or {}) }, " "))
  cc.echo("  " .. title .. " …")
  vim.system(argv, { text = true, cwd = pkg, env = { CARGO_TERM_COLOR = "never" } }, function(res)
    vim.schedule(function()
      local parsed = M.parse(vim.split(res.stdout or "", "\n", { trimempty = true }), { root, pkg })
      local items = parsed.items
      if cc.failed(res) and parsed.errors == 0 then
        vim.list_extend(items, cargo_stderr_items(res.stderr))
      end
      vim.fn.setqflist({}, " ", { title = cc.QF_PREFIX .. title, items = items })
      cc.report_build(cc.failed(res), parsed.errors, parsed.warnings, title, done and function()
        done(parsed.artifacts, parsed.docs)
      end)
    end)
  end)
end

--- `examples/foo.rs` or `examples/foo/main.rs` → "foo".
local function example_name(pkg, file)
  local rel = vim.startswith(file, pkg .. "/examples/") and file:sub(#pkg + 11) or nil
  return rel and (rel:match("^([^/]+)%.rs$") or rel:match("^([^/]+)/main%.rs$")) or nil
end

-- ---------------------------------------------------------------------------
-- 5. Single-file mode (no Cargo.toml)
-- ---------------------------------------------------------------------------
local function cache_bin(file)
  local dir = ("%s/cute-rust/%s"):format(vim.fn.stdpath("cache"), vim.fn.sha256(vim.fs.dirname(file)):sub(1, 12))
  vim.fn.mkdir(dir, "p")
  return dir .. "/" .. vim.fn.fnamemodify(file, ":t:r")
end

--- Compile the current file with rustc. `done(binary)` runs on success.
---@param done fun(binary: string)
function M.compile_single(done)
  local bin = M.tool("rustc")
  if not bin then
    vim.notify("rustc not found — install Rust with rustup (see :checkhealth cute)", vim.log.levels.ERROR)
    return
  end
  local buf = source_buf()
  local file = vim.api.nvim_buf_get_name(buf)
  if vim.bo[buf].filetype ~= "rust" or file == "" then
    vim.notify("Not a saved Rust buffer", vim.log.levels.WARN)
    return
  end
  if vim.bo[buf].modified then
    vim.api.nvim_buf_call(buf, function()
      vim.cmd.write()
    end)
  end
  local out = cache_bin(file)
  -- A crate name must be an identifier: `two-sum.rs` would otherwise fail with
  -- "invalid character '-' in crate name" before compiling a single line.
  local crate = vim.fn.fnamemodify(file, ":t:r"):gsub("[^%w_]", "_"):gsub("^(%d)", "_%1")
  local argv = { bin, "--edition", M.edition(), "--crate-name", crate, "--error-format=json" }
  vim.list_extend(argv, M.settings.release and { "-O" } or { "-g" })
  vim.list_extend(argv, { file, "-o", out })
  local name, dir = vim.fs.basename(file), vim.fs.dirname(file)
  cc.echo("  rustc " .. name .. " …")
  vim.system(argv, { text = true, cwd = dir }, function(res)
    vim.schedule(function()
      local parsed = M.parse(vim.split(res.stderr or "", "\n", { trimempty = true }), { dir })
      vim.fn.setqflist({}, " ", { title = cc.QF_PREFIX .. "rustc " .. name, items = parsed.items })
      cc.report_build(cc.failed(res), parsed.errors, parsed.warnings, "rustc " .. name, function()
        done(out)
      end)
    end)
  end)
end

-- ---------------------------------------------------------------------------
-- 6. Running
-- ---------------------------------------------------------------------------
local RUN_ENV = { RUST_BACKTRACE = "1" }

local function run_title(name, opts)
  local title = vim.trim(name .. " " .. (opts.args or ""))
  if opts.stdin then
    title = title .. " < " .. vim.fs.basename(opts.stdin)
  end
  return title
end

--- Which produced binary to run: the one whose source *is* this buffer
--- (src/main.rs, src/bin/foo.rs, an example), else the only one, else the one
--- picked before, else ask.
local function choose_bin(pkg, file, bins, cb, force)
  for _, b in ipairs(bins) do
    if not force and b.src_path == file then
      return cb(b)
    end
  end
  if #bins == 1 then
    return cb(bins[1])
  end
  if not force then
    for _, b in ipairs(bins) do
      if b.name == chosen_bin[pkg] then
        return cb(b)
      end
    end
  end
  vim.ui.select(bins, {
    prompt = "Binary to run:",
    format_item = function(b)
      return b.name
    end,
  }, function(pick)
    if pick then
      chosen_bin[pkg] = pick.name
      cb(pick)
    end
  end)
end

--- Build the package (or this example) and hand the binary to `cb`.
---@param cb fun(bin: table, pkg: string)
---@param force? boolean  re-ask which binary even when one is remembered
local function build_bin(cb, force)
  local buf = source_buf()
  local pkg = M.package_dir(buf)
  local file = vim.api.nvim_buf_get_name(buf)
  local example = pkg and example_name(pkg, file)
  M.cargo("build", example and { "--example", example } or nil, function(artifacts)
    local bins = {}
    for _, a in ipairs(artifacts) do
      if not a.test and (vim.tbl_contains(a.kind, "bin") or vim.tbl_contains(a.kind, "example")) then
        bins[#bins + 1] = a
      end
    end
    if #bins == 0 then
      vim.notify("Built — but this package has no binary target (a library? try <leader>tt)", vim.log.levels.WARN)
      return
    end
    table.sort(bins, function(a, b)
      return a.name < b.name
    end)
    choose_bin(pkg, file, bins, function(bin)
      cb(bin, pkg)
    end, force)
  end)
end

---@param opts? { args?: string, stdin?: string }
function M.run_cargo(opts)
  opts = opts or {}
  local file = vim.api.nvim_buf_get_name(source_buf())
  local stdin = opts.stdin or cc.default_stdin(file)
  build_bin(function(bin, pkg)
    cc.terminal(cc.launch_cmd(bin.executable, opts.args, stdin), {
      cwd = pkg,
      title = run_title(bin.name, { args = opts.args, stdin = stdin }),
      env = RUN_ENV,
    })
  end)
end

---@param opts? { args?: string, stdin?: string }
function M.run_single(opts)
  opts = opts or {}
  local file = vim.api.nvim_buf_get_name(source_buf())
  local stdin = opts.stdin or cc.default_stdin(file)
  M.compile_single(function(bin)
    cc.terminal(cc.launch_cmd(bin, opts.args, stdin), {
      cwd = vim.fs.dirname(file),
      title = run_title(vim.fs.basename(bin), { args = opts.args, stdin = stdin }),
      env = RUN_ENV,
    })
  end)
end

---@param opts? { args?: string, stdin?: string }
function M.run(opts)
  if M.kind() == "cargo" then
    M.run_cargo(opts)
  else
    M.run_single(opts)
  end
end

function M.build()
  if M.kind() == "cargo" then
    M.cargo("build")
  else
    M.compile_single(function(bin)
      cc.echo("  built " .. vim.fs.basename(bin))
    end)
  end
end

function M.run_with_args()
  vim.ui.input({ prompt = "run args: " }, function(args)
    if args ~= nil then
      M.run({ args = args })
    end
  end)
end

function M.run_with_stdin()
  local file = vim.api.nvim_buf_get_name(source_buf())
  vim.ui.input({ prompt = "stdin file: ", default = cc.default_stdin(file) or "", completion = "file" }, function(path)
    if path and path ~= "" then
      if not uv.fs_stat(path) then
        vim.notify("No such file: " .. path, vim.log.levels.ERROR)
        return
      end
      M.run({ stdin = path })
    end
  end)
end

--- Re-choose which binary <leader>rr runs.
function M.select_bin()
  if M.kind() ~= "cargo" then
    vim.notify("Not in a Cargo package", vim.log.levels.WARN)
    return
  end
  build_bin(function(bin)
    vim.notify("binary: " .. bin.name, vim.log.levels.INFO)
  end, true)
end

-- ---------------------------------------------------------------------------
-- 7. Tests — rust-analyzer knows exactly which test is under the cursor
--    (`experimental/runnables`); without it, fall back to a name filter.
-- ---------------------------------------------------------------------------
--- Ask rust-analyzer for runnables. `at_cursor` narrows them to those whose
--- range contains the cursor; `cb` also gets the cursor's 0-based row.
---@param buf integer
---@param at_cursor boolean
---@param cb fun(runnables: table[]|nil, row: integer)
local function runnables(buf, at_cursor, cb)
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local client = vim.lsp.get_clients({ bufnr = buf, name = "rust_analyzer" })[1]
  if not client then
    return cb(nil, row)
  end
  local params = { textDocument = vim.lsp.util.make_text_document_params(buf) }
  if at_cursor then
    params.position = vim.lsp.util.make_position_params(0, client.offset_encoding).position
  end
  client:request("experimental/runnables", params, function(err, result)
    vim.schedule(function()
      cb((not err and type(result) == "table") and result or nil, row)
    end)
  end, buf)
end

--- A runnable → argv + cwd. Handles both the "cargo" shape and the "shell"
--- one rust-analyzer emits when runnables.test.overrideCommand is configured.
local function runnable_cmd(r)
  local a = r.args or {}
  if r.kind == "shell" then
    return vim.list_extend({ a.program }, a.args or {}), a.cwd
  end
  local cmd = { M.tool("cargo") or "cargo" }
  vim.list_extend(cmd, a.cargoArgs or {})
  vim.list_extend(cmd, a.cargoExtraArgs or {})
  if a.executableArgs and #a.executableArgs > 0 then
    cmd[#cmd + 1] = "--"
    vim.list_extend(cmd, a.executableArgs)
  end
  return cmd, a.cwd or a.workspaceRoot
end

local function is_test(r)
  local args = (r.args or {}).cargoArgs or {}
  return args[1] == "test" or (r.label or ""):match("^test") or (r.label or ""):match("^doctest")
end

--- The smallest test runnable whose range contains the cursor.
local function nearest(list, row)
  local best, best_size
  for _, r in ipairs(list or {}) do
    local range = r.location and r.location.targetRange
    if range and is_test(r) and range.start.line <= row and row <= range["end"].line then
      local size = range["end"].line - range.start.line
      if not best or size < best_size then
        best, best_size = r, size
      end
    end
  end
  return best
end

--- The enclosing `#[test]`-ish fn by name — the fallback without rust-analyzer.
local function test_name_at_cursor(buf)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(buf, 0, row, false)
  for i = #lines, 1, -1 do
    local name = lines[i]:match("^%s*[%w_%s()]-fn%s+([%w_]+)")
    if name then
      for j = math.max(1, i - 4), i - 1 do
        if lines[j]:match("#%[[%w_:]*test") then
          return name
        end
      end
      return nil -- inside a non-test fn
    end
  end
  return nil
end

local function run_test_cmd(cmd, cwd, title)
  save_workspace(M.root())
  cc.terminal(cmd, { cwd = cwd or M.package_dir() or vim.fn.getcwd(), title = title, env = RUN_ENV })
end

--- Test under the cursor (or the whole package when not inside one).
function M.test_nearest()
  if M.kind() ~= "cargo" then
    vim.notify("Tests need a Cargo package (cargo new / cargo init)", vim.log.levels.WARN)
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  runnables(buf, true, function(list, row)
    local r = nearest(list, row)
    if r then
      local cmd, cwd = runnable_cmd(r)
      return run_test_cmd(cmd, cwd, r.label)
    end
    local name = test_name_at_cursor(buf)
    local cmd = { M.tool("cargo") or "cargo", "test", "--manifest-path", M.package_dir() .. "/Cargo.toml" }
    if name then
      cmd[#cmd + 1] = name
    end
    run_test_cmd(cmd, nil, "cargo test " .. (name or ""))
  end)
end

--- Pick any test (or test module) in this file.
function M.test_pick()
  local buf = vim.api.nvim_get_current_buf()
  runnables(buf, false, function(list)
    local tests = vim.tbl_filter(is_test, list or {})
    if #tests == 0 then
      vim.notify("No tests found here (is rust-analyzer running?) — running the package's tests", vim.log.levels.INFO)
      return M.test_all(false)
    end
    vim.ui.select(tests, {
      prompt = "cargo test:",
      format_item = function(r)
        return r.label
      end,
    }, function(r)
      if r then
        local cmd, cwd = runnable_cmd(r)
        run_test_cmd(cmd, cwd, r.label)
      end
    end)
  end)
end

---@param workspace? boolean  every member, not just this package
function M.test_all(workspace)
  local pkg = M.package_dir()
  if not pkg then
    vim.notify("Tests need a Cargo package", vim.log.levels.WARN)
    return
  end
  local cmd = { M.tool("cargo") or "cargo", "test", "--manifest-path", pkg .. "/Cargo.toml" }
  if workspace then
    cmd[#cmd + 1] = "--workspace"
  end
  run_test_cmd(cmd, pkg, "cargo test" .. (workspace and " --workspace" or ""))
end

-- ---------------------------------------------------------------------------
-- 8. Debugging — config.cc finds the debugger; Rust prefers codelldb (native
--    Rust type support), then lldb-dap, then gdb (>= 14).
-- ---------------------------------------------------------------------------
local PREFER = { "codelldb", "lldb", "gdb" }

--- A launch config with Rust's pretty-printers wired into whichever debugger.
---@return table|nil
function M.dap_config(program, cwd, args)
  local cfg = cc.dap_launch_config(program, cwd, args, PREFER)
  if not cfg then
    return nil
  end
  if cfg.type == "codelldb" then
    cfg.sourceLanguages = { "rust" }
  elseif cfg.type == "lldb" then
    -- What `rust-lldb` does: load the toolchain's formatters for Vec/String/….
    local etc = (rustc().sysroot or "") .. "/lib/rustlib/etc"
    if uv.fs_stat(etc .. "/lldb_lookup.py") then
      cfg.initCommands = {
        ("command script import '%s/lldb_lookup.py'"):format(etc),
        ("command source -s true '%s/lldb_commands'"):format(etc),
      }
    end
  elseif cfg.type == "gdb" and M.tool("rust-gdb") then
    -- rust-gdb = gdb + the toolchain's pretty-printers on the auto-load path.
    -- dap.lua registers it as its own adapter.
    cfg.type = "rust-gdb"
  end
  return cfg
end

local function dap_run(cfg)
  local ok, dap = pcall(require, "dap")
  if not ok then
    vim.notify("nvim-dap is not loaded", vim.log.levels.ERROR)
    return
  end
  dap.run(cfg)
end

--- Build with debug info, then debug the binary.
function M.debug()
  if not cc.debugger(PREFER) then
    vim.notify(cc.debugger_hint(), vim.log.levels.ERROR)
    return
  end
  if M.settings.release then
    M.settings.release = false
    vim.notify("switched to a dev build (debug info) for the debugger", vim.log.levels.INFO)
  end
  if M.kind() == "cargo" then
    build_bin(function(bin, pkg)
      dap_run(M.dap_config(bin.executable, pkg))
    end)
  else
    local file = vim.api.nvim_buf_get_name(source_buf())
    M.compile_single(function(bin)
      dap_run(M.dap_config(bin, vim.fs.dirname(file)))
    end)
  end
end

--- Debug the test under the cursor: build the test binary with --no-run, then
--- launch it filtered to that one test.
function M.debug_test()
  if not cc.debugger(PREFER) then
    vim.notify(cc.debugger_hint(), vim.log.levels.ERROR)
    return
  end
  if M.kind() ~= "cargo" then
    vim.notify("Tests need a Cargo package", vim.log.levels.WARN)
    return
  end
  M.settings.release = false
  local buf = vim.api.nvim_get_current_buf()
  runnables(buf, true, function(list, row)
    local r = nearest(list, row)
    local extra, exe_args = {}, {}
    if r and r.args and r.args.cargoArgs then
      -- cargoArgs = { "test", "--package", "foo", "--lib" } → drop the "test".
      extra = vim.list_slice(r.args.cargoArgs, 2)
      vim.list_extend(extra, r.args.cargoExtraArgs or {})
      exe_args = vim.tbl_filter(function(a)
        return a ~= "--show-output"
      end, r.args.executableArgs or {})
    else
      local name = test_name_at_cursor(buf)
      if name then
        exe_args = { name }
      end
    end
    extra[#extra + 1] = "--no-run"
    M.cargo("test", extra, function(artifacts)
      local tests = vim.tbl_filter(function(a)
        return a.test
      end, artifacts)
      if #tests == 0 then
        vim.notify("No test binary was built", vim.log.levels.WARN)
        return
      end
      local function launch(t)
        dap_run(M.dap_config(t.executable, M.package_dir(), exe_args))
      end
      if #tests == 1 then
        return launch(tests[1])
      end
      vim.ui.select(tests, {
        prompt = "Test binary:",
        format_item = function(t)
          return t.name .. " (" .. table.concat(t.kind, ",") .. ")"
        end,
      }, function(t)
        if t then
          launch(t)
        end
      end)
    end)
  end)
end

-- ---------------------------------------------------------------------------
-- 9. Clean, toggles, info
-- ---------------------------------------------------------------------------
function M.clean()
  local pkg = M.package_dir()
  if pkg then
    local argv = { M.tool("cargo") or "cargo", "clean", "--manifest-path", pkg .. "/Cargo.toml" }
    vim.system(argv, { text = true }, function(res)
      vim.schedule(function()
        if res.code == 0 then
          vim.notify("cargo clean: done", vim.log.levels.INFO)
        else
          vim.notify("cargo clean failed\n" .. (res.stderr or ""), vim.log.levels.ERROR)
        end
      end)
    end)
    return
  end
  local file = vim.api.nvim_buf_get_name(source_buf())
  if file ~= "" then
    local bin = cache_bin(file)
    local removed = uv.fs_stat(bin) ~= nil
    if removed then
      uv.fs_unlink(bin)
    end
    vim.notify(removed and ("removed " .. bin) or "nothing to clean", vim.log.levels.INFO)
  end
end

function M.toggle_release()
  M.settings.release = not M.settings.release
  vim.notify("profile: " .. (M.settings.release and "release" or "dev"), vim.log.levels.INFO)
end

function M.info()
  local kind = M.kind()
  local dbg = cc.debugger(PREFER)
  local lines = {
    "mode           " .. kind,
    "workspace      " .. (M.root() or "-"),
    "package        " .. (M.package_dir() or "-"),
    "profile        " .. (M.settings.release and "release" or "dev"),
    "cargo          " .. (M.tool("cargo") or "not found"),
    "rustc          " .. (M.tool("rustc") or "not found") .. (rustc().version and (" " .. tostring(rustc().version)) or ""),
    "rust-analyzer  " .. (M.component("rust-analyzer") or "not installed"),
    "rustfmt        " .. (M.component("rustfmt") or "not installed"),
    "clippy         " .. (M.has_clippy() and "yes" or "not installed"),
    "debugger       " .. (dbg and (dbg.type .. "  " .. dbg.command) or "not found"),
  }
  if kind == "single" then
    lines[#lines + 1] = "edition        " .. M.edition()
    local file = vim.api.nvim_buf_get_name(source_buf())
    if file ~= "" then
      lines[#lines + 1] = "stdin          " .. (cc.default_stdin(file) or "(none)")
    end
  end
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO, { title = "Rust build" })
end

-- ---------------------------------------------------------------------------
-- 10. Manifest + docs — cargo add / update / fmt / doc
-- ---------------------------------------------------------------------------
--- A cargo subcommand without JSON output, for the buffer's package (or the
--- whole workspace). Its stderr is the report; files it rewrote (Cargo.toml,
--- formatted sources) are reloaded afterwards.
---@param args string[]  subcommand + its arguments (--manifest-path is added)
---@param opts? { workspace?: boolean }
local function cargo_plain(args, opts)
  local cargo = M.tool("cargo")
  if not cargo then
    vim.notify("cargo not found — install Rust with rustup (see :checkhealth cute)", vim.log.levels.ERROR)
    return
  end
  local buf = source_buf()
  local pkg, root = M.package_dir(buf), M.root(buf)
  if not pkg then
    vim.notify("No Cargo.toml above this file", vim.log.levels.WARN)
    return
  end
  save_workspace(root)
  local dir = (opts and opts.workspace) and root or pkg
  local argv = { cargo, args[1], "--manifest-path", dir .. "/Cargo.toml", unpack(args, 2) }
  local title = "cargo " .. table.concat(args, " ")
  cc.echo("  " .. title .. " …")
  vim.system(argv, { text = true, cwd = dir, env = { CARGO_TERM_COLOR = "never" } }, function(res)
    vim.schedule(function()
      vim.cmd("silent! checktime") -- 'autoread' picks up what cargo rewrote
      local out = vim.trim((res.stderr or "") .. "\n" .. (res.stdout or ""))
      if cc.failed(res) then
        vim.notify(title .. " failed\n" .. out, vim.log.levels.ERROR)
      else
        vim.notify(out ~= "" and out or (title .. ": done"), vim.log.levels.INFO, { title = title })
      end
    end)
  end)
end

--- `cargo add <what you type>` — e.g. `serde -F derive`, `--dev pretty_assertions`.
function M.add()
  vim.ui.input({ prompt = "cargo add " }, function(input)
    local args = input and vim.split(vim.trim(input), "%s+", { trimempty = true }) or {}
    if #args > 0 then
      cargo_plain({ "add", unpack(args) })
    end
  end)
end

--- `cargo update` for the workspace's Cargo.lock.
function M.update()
  cargo_plain({ "update" })
end

--- `cargo fmt --all`: every file of the workspace, not just the open ones
--- (format-on-save already covers those).
function M.fmt_all()
  if not M.component("rustfmt") then
    vim.notify("rustfmt isn't installed — `rustup component add rustfmt`", vim.log.levels.ERROR)
    return
  end
  cargo_plain({ "fmt", "--all" }, { workspace = true })
end

--- `cargo doc --no-deps`, then open the package's front page — its lib when it
--- has one. Dependencies' docs are one <leader>cD away on docs.rs.
function M.doc()
  M.cargo("doc", { "--no-deps" }, function(_, docs)
    table.sort(docs, function(a, b)
      return vim.tbl_contains(a.kind, "lib") and not vim.tbl_contains(b.kind, "lib")
    end)
    if docs[1] then
      vim.ui.open(docs[1].path)
    end
  end)
end

--- Open the Cargo.toml of the package that owns this file.
function M.open_manifest()
  local pkg = M.package_dir()
  if pkg then
    vim.cmd.edit(vim.fn.fnameescape(pkg .. "/Cargo.toml"))
  else
    vim.notify("No Cargo.toml above this file", vim.log.levels.WARN)
  end
end

-- ---------------------------------------------------------------------------
-- 11. rust-analyzer extensions — the parts of rustaceanvim worth having,
--     straight through the native client (no plugin).
-- ---------------------------------------------------------------------------
--- Send a rust-analyzer extension request with the cursor position.
---@param method string
---@param handler fun(result: any, client: vim.lsp.Client)
local function ra_request(method, handler)
  local buf = vim.api.nvim_get_current_buf()
  local client = vim.lsp.get_clients({ bufnr = buf, name = "rust_analyzer" })[1]
  if not client then
    vim.notify("rust-analyzer isn't attached to this buffer", vim.log.levels.WARN)
    return
  end
  local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
  client:request(method, params, function(err, result)
    if err then
      vim.notify(method .. ": " .. err.message, vim.log.levels.ERROR)
    else
      handler(result, client)
    end
  end, buf)
end

--- What the macro call under the cursor expands to, in a float.
function M.expand_macro()
  ra_request("rust-analyzer/expandMacro", function(result)
    if not result then
      vim.notify("No macro call under the cursor", vim.log.levels.INFO)
      return
    end
    local lines = vim.list_extend({ "```rust" }, vim.split(result.expansion, "\n"))
    lines[#lines + 1] = "```"
    vim.lsp.util.open_floating_preview(lines, "markdown", {
      border = "rounded",
      title = " " .. result.name .. " ", -- "println!", "derive(Debug)", …
      focus_id = "rust_expand_macro",
    })
  end)
end

--- Jump to the `mod foo;` that declares this file / the enclosing module.
function M.parent_module()
  ra_request("experimental/parentModule", function(result, client)
    local loc = vim.islist(result) and result[1] or result
    if not loc or vim.tbl_isempty(loc) then
      vim.notify("Already at the crate root", vim.log.levels.INFO)
      return
    end
    vim.lsp.util.show_document(loc, client.offset_encoding, { focus = true })
  end)
end

--- docs.rs / doc.rust-lang.org page for the symbol under the cursor.
function M.open_docs()
  ra_request("experimental/externalDocs", function(result)
    local url = type(result) == "table" and (result.web or result["local"]) or result
    if type(url) == "string" and url ~= "" then
      vim.ui.open(url)
    else
      vim.notify("No documentation for the symbol under the cursor", vim.log.levels.INFO)
    end
  end)
end

--- The diagnostics on this line as cargo prints them (arrows, notes, help),
--- plus `rustc --explain` for an error code.
function M.explain()
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local diags = vim.diagnostic.get(0, { lnum = row })
  if #diags == 0 then
    vim.notify("No diagnostic on this line", vim.log.levels.INFO)
    return
  end
  -- rust-analyzer's check-on-save (cargo/clippy) diagnostics carry rustc's
  -- full rendering. Its native ones (and rustc's "related" hints) repeat the
  -- same error with only a message — show those only when nothing better exists.
  local function rendering(d)
    return vim.tbl_get(d, "user_data", "lsp", "data", "rendered")
  end
  local full = vim.tbl_filter(rendering, diags)
  local lines, explained = {}, {}
  for _, d in ipairs(#full > 0 and full or diags) do
    local lsp = vim.tbl_get(d, "user_data", "lsp") or {}
    local rendered = rendering(d) or d.message
    vim.list_extend(lines, { "```text" })
    vim.list_extend(lines, vim.split(vim.trim(rendered), "\n"))
    vim.list_extend(lines, { "```" })
    local href = vim.tbl_get(lsp, "codeDescription", "href")
    if href then
      lines[#lines + 1] = "<" .. href .. ">"
    end
    local code = type(d.code) == "string" and d.code:match("^E%d%d%d%d$")
    if code and not explained[code] and M.tool("rustc") then
      explained[code] = true
      local res = vim.system({ M.tool("rustc"), "--explain", code }, { text = true }):wait(3000)
      if res.code == 0 and res.stdout then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "## " .. code
        lines[#lines + 1] = ""
        vim.list_extend(lines, vim.split(vim.trim(res.stdout), "\n"))
      end
    end
    lines[#lines + 1] = ""
  end
  vim.lsp.util.open_floating_preview(lines, "markdown", {
    border = "rounded",
    focus_id = "rust_explain",
    max_width = math.max(80, math.floor(vim.o.columns * 0.7)),
    max_height = math.floor(vim.o.lines * 0.7),
  })
end

-- ---------------------------------------------------------------------------
-- 12. Buffer-local setup + keymaps — .rs files and Cargo.toml alike
-- ---------------------------------------------------------------------------
local group = vim.api.nvim_create_augroup("cute_rust", { clear = true })

vim.api.nvim_create_autocmd("BufEnter", {
  group = group,
  desc = "Track the current Rust source buffer",
  callback = function(ev)
    if is_source(ev.buf) then
      last_source = ev.buf
    end
  end,
})

--- The cargo keymaps both a .rs buffer and a Cargo.toml get. Buffer-local, so
--- they also shadow config.python's global <leader>r maps (uv run / uv add).
local function cargo_keymaps(buf)
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, desc = desc })
  end
  -- run / build — <leader>r (same letters as C/C++)
  map("<leader>rr", function() M.run() end, "Build & run")
  map("<leader>rb", M.build, "cargo build")
  map("<leader>rk", function() M.cargo("check", { "--all-targets" }) end, "cargo check (all targets)")
  map("<leader>rx", function() M.cargo("clippy", { "--all-targets" }) end, "cargo clippy (all targets)")
  map("<leader>rR", M.run_with_args, "Build & run with args…")
  map("<leader>ri", M.run_with_stdin, "Build & run with stdin file…")
  map("<leader>rl", cc.rerun, "Re-run last command")
  map("<leader>rp", M.select_bin, "Pick binary to run")
  map("<leader>rc", M.clean, "cargo clean")
  map("<leader>ro", M.toggle_release, "Toggle dev / release")
  map("<leader>rq", cc.quickfix, "Build errors (quickfix)")
  map("<leader>rf", M.info, "Show Rust toolchain + settings")
  -- manifest + docs (<leader>ra mirrors `uv add` in Python buffers)
  map("<leader>ra", M.add, "cargo add <crate>…")
  map("<leader>ru", M.update, "cargo update")
  map("<leader>rF", M.fmt_all, "cargo fmt --all (whole workspace)")
  map("<leader>rd", M.doc, "cargo doc → open in browser")
  -- test — <leader>t
  map("<leader>tA", function() M.test_all(true) end, "cargo test --workspace")
  -- debug — <leader>d
  map("<leader>dR", M.debug, "Build & debug")
end

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "rust",
  desc = "Rust buffer options + cargo keymaps",
  callback = function(ev)
    local buf = ev.buf
    -- The runtime ftplugin already sets 4-space indent, `// %s` comments and
    -- `compiler cargo` (so plain :make works); only the guide column is ours.
    vim.opt_local.colorcolumn = tostring(M.settings.column)

    cargo_keymaps(buf)
    local function map(lhs, rhs, desc)
      vim.keymap.set("n", lhs, rhs, { buffer = buf, desc = desc })
    end
    map("<leader>rs", function() M.run_single() end, "Build & run this file alone (rustc)")
    -- test / debug what's under the cursor (needs rust-analyzer's runnables)
    map("<leader>tt", M.test_nearest, "cargo test (nearest)")
    map("<leader>tf", M.test_pick, "cargo test — pick in file")
    map("<leader>dn", M.debug_test, "Debug nearest test")
    -- rust-analyzer extensions — <leader>c
    map("<leader>ce", M.expand_macro, "Expand macro (rust-analyzer)")
    map("<leader>cE", M.explain, "Explain diagnostic (full rustc output)")
    map("<leader>cp", M.parent_module, "Parent module")
    map("<leader>cD", M.open_docs, "Open docs.rs for symbol")
    map("<leader>cm", M.open_manifest, "Open Cargo.toml")
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "toml",
  desc = "cargo keymaps in Cargo.toml",
  callback = function(ev)
    if vim.fs.basename(vim.api.nvim_buf_get_name(ev.buf)) == "Cargo.toml" then
      cargo_keymaps(ev.buf)
    end
  end,
})

-- ---------------------------------------------------------------------------
-- 13. Commands. `Rs*`, because the runtime ftplugin already owns :RustRun,
--     :RustTest, :RustInfo, :Cargo, :Cbuild, :Crun … (buffer-local, rust.vim).
-- ---------------------------------------------------------------------------
local command = vim.api.nvim_create_user_command
command("RsRun", function(a)
  M.run({ args = a.args })
end, { nargs = "*", desc = "Build & run (Rust)" })
command("RsBuild", M.build, { desc = "cargo build / rustc (Rust)" })
command("RsCheck", function()
  M.cargo("check", { "--all-targets" })
end, { desc = "cargo check → quickfix" })
command("RsClippy", function()
  M.cargo("clippy", { "--all-targets" })
end, { desc = "cargo clippy → quickfix" })
command("RsTest", function(a)
  if a.args ~= "" then
    run_test_cmd({ M.tool("cargo") or "cargo", "test", a.args }, M.package_dir(), "cargo test " .. a.args)
  else
    M.test_all(false)
  end
end, { nargs = "?", desc = "cargo test [filter]" })
command("RsDebug", M.debug, { desc = "Build & debug (Rust)" })
command("RsClean", M.clean, { desc = "cargo clean" })
command("RsInfo", M.info, { desc = "Show the Rust toolchain + settings" })
command("RsAdd", function(a)
  if a.args == "" then
    M.add()
  else
    cargo_plain({ "add", unpack(a.fargs) })
  end
end, { nargs = "*", desc = "cargo add <crate> [flags]" })
command("RsUpdate", M.update, { desc = "cargo update" })
command("RsFmt", M.fmt_all, { desc = "cargo fmt --all" })
command("RsDoc", M.doc, { desc = "cargo doc → open in browser" })
command("RsExpand", M.expand_macro, { desc = "Expand the macro under the cursor" })

return M
