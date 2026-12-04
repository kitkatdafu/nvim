-- su99est.state — one snapshot of "where the user is" per refresh.
--
-- What's in it, and why each part predicts the next action:
--   where      filetype, buffer kind, project kind (cargo / cmake / uv…),
--              path relative to the project — decides which keys exist at all
--   doing      mode, visual size, unsaved edits, seconds since the last save,
--              a search highlight — "just saved" → run; "selection" → act on it
--   cursor     enclosing function (and whether it's a test), word under the
--              cursor, a Rust macro call, a Cargo.toml dependency line, and
--              (opt-out: send_code) the few lines around it
--   problems   diagnostics here (with their messages) and in the buffer, a
--              build-error quickfix list, the last program run's exit code
--   vcs        changed hunks, cursor on one, branch
--   debugging  a live dap session, breakpoints set
--   layout     quickfix / terminal windows open, number of windows
-- plus `tags`: the discrete situation ("err_here", "in_test", "just_saved"…),
-- which is what usage history is keyed by — no code ever goes into history.
local M = {}

local uv = vim.uv or vim.loop

M.saved_at = nil -- uv.now() of the last write (set by init.lua)

local PROJECT_MARKERS = {
  { "cargo", "Cargo.toml" },
  { "cmake", "CMakeLists.txt" },
  { "uv", "pyproject.toml" },
  { "make", "Makefile" },
  { "git", ".git" },
}

local function project(path)
  for _, pm in ipairs(PROJECT_MARKERS) do
    local root = vim.fs.root(path, pm[2])
    if root then
      return pm[1], root
    end
  end
  return "none", vim.fn.getcwd()
end

local FUNC_TYPES = {
  function_item = true, -- rust
  function_definition = true, -- python, c, cpp, lua
  function_declaration = true, -- lua
  method_definition = true,
  impl_item = false,
}

--- Enclosing function name and whether it is a test.
local function scope(buf, ft)
  local ok, node = pcall(vim.treesitter.get_node, { bufnr = buf })
  if not ok then
    return nil, false
  end
  while node do
    if FUNC_TYPES[node:type()] then
      local name_node = node:field("name")[1] or node:field("declarator")[1]
      local name = name_node and vim.treesitter.get_node_text(name_node, buf):match("[%w_:]+") or "?"
      local is_test = false
      if ft == "rust" then
        -- #[test], #[tokio::test], #[rstest]… sit just above the fn
        local prev = node:prev_named_sibling()
        while prev and prev:type() == "attribute_item" do
          if vim.treesitter.get_node_text(prev, buf):find("test") then
            is_test = true
          end
          prev = prev:prev_named_sibling()
        end
      elseif ft == "python" then
        is_test = vim.startswith(name, "test")
      end
      return name, is_test
    end
    node = node:parent()
  end
  return nil, false
end

local function hunks(buf, lnum)
  local gs = package.loaded.gitsigns
  local list = gs and gs.get_hunks and gs.get_hunks(buf) or nil
  if not list then
    return 0, false
  end
  for _, h in ipairs(list) do
    local first = math.max(h.added.start, 1)
    if lnum >= first and lnum <= first + math.max(h.added.count, 1) - 1 then
      return #list, true
    end
  end
  return #list, false
end

local function trunc(s, n)
  s = vim.trim(s or "")
  return #s > n and (s:sub(1, n - 1) .. "…") or s
end

---@param opts { send_code: boolean, context_lines: integer }
function M.gather(opts)
  local buf = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local lnum, col0 = unpack(vim.api.nvim_win_get_cursor(win))
  local raw_mode = vim.api.nvim_get_mode().mode
  local mode = raw_mode:sub(1, 1) == "n" and "n" or (raw_mode:match("^[vV\22]") and "x" or raw_mode)
  local ft = vim.bo[buf].filetype
  local name = vim.api.nvim_buf_get_name(buf)
  local line = vim.api.nvim_get_current_line()
  local sev = vim.diagnostic.severity

  local proj, root = project(name ~= "" and name or vim.fn.getcwd())
  local rel = name ~= "" and (vim.fs.relpath and vim.fs.relpath(root, name) or vim.fn.fnamemodify(name, ":.")) or ""

  local c = {
    buf = buf,
    ft = ft,
    mode = mode,
    name = name,
    base = vim.fs.basename(name),
    path = rel or vim.fs.basename(name),
    project = proj,
    buftype = vim.bo[buf].buftype,
    modified = vim.bo[buf].modified,
    lnum = lnum,
    lines = vim.api.nvim_buf_line_count(buf),
    word = vim.fn.expand("<cword>"),
    errors = #vim.diagnostic.get(buf, { severity = sev.ERROR }),
    warnings = #vim.diagnostic.get(buf, { severity = sev.WARN }),
    lsp = vim.tbl_map(function(cl)
      return cl.name
    end, vim.lsp.get_clients({ bufnr = buf })),
    hlsearch = vim.v.hlsearch == 1 and vim.fn.getreg("/") ~= "",
    since_save = M.saved_at and math.floor((uv.now() - M.saved_at) / 1000) or nil,
    windows = #vim.tbl_filter(function(w)
      return vim.api.nvim_win_get_config(w).relative == ""
    end, vim.api.nvim_tabpage_list_wins(0)),
  }

  -- problems at the cursor (rust-analyzer and rustc report the same error
  -- twice; one copy is enough)
  c.diag_here = {}
  local seen = {}
  local here = vim.diagnostic.get(buf, { lnum = lnum - 1 })
  table.sort(here, function(a, b)
    return a.severity < b.severity
  end)
  for _, d in ipairs(here) do
    local msg = trunc(d.message:match("[^\n]*"), 140)
    if not seen[msg] and #c.diag_here < 3 then
      seen[msg] = true
      c.diag_here[#c.diag_here + 1] = {
        severity = vim.diagnostic.severity[d.severity]:lower(),
        message = msg,
        code = type(d.code) == "string" and d.code or nil,
      }
    end
  end

  c.scope, c.in_test = scope(buf, ft)
  c.hunks, c.on_hunk = hunks(buf, lnum)
  c.branch = vim.b[buf].gitsigns_head

  local qf = vim.fn.getqflist({ title = 1, size = 1, winid = 1 })
  c.qf_build = qf.size > 0 and vim.startswith(qf.title or "", "build: ") and qf.size or 0
  c.qf_open = qf.winid ~= 0
  c.term_open = false
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(w)].buftype == "terminal" then
      c.term_open = true
    end
  end

  local cc = package.loaded["config.cc"]
  local lr = cc and cc.last_run
  if lr and os.time() - lr.at < 30 * 60 then
    c.last_run = { what = lr.title, exit = lr.code, ago_s = os.time() - lr.at }
  end

  local dap = package.loaded.dap
  c.debugging = dap ~= nil and dap.session() ~= nil
  local bps = package.loaded["dap.breakpoints"]
  c.breakpoints = bps and vim.tbl_count(bps.get()) or 0

  if mode == "x" then
    c.selection_lines = math.abs(vim.fn.line("v") - lnum) + 1
  end

  -- `foo!(` / `foo! {` under the cursor: a Rust macro call
  local word_end = line:find("[^%w_]", col0 + 1) or (#line + 1)
  c.macro = ft == "rust" and c.word ~= "" and line:sub(word_end, word_end) == "!"
  c.cargo_dep = c.base == "Cargo.toml" and line:match("^%s*[%w_-]+%s*=") ~= nil

  if opts.send_code and c.buftype == "" and name ~= "" then
    local n = opts.context_lines
    local from = math.max(1, lnum - n)
    local chunk = vim.api.nvim_buf_get_lines(buf, from - 1, lnum + n, false)
    for i, l in ipairs(chunk) do
      l = #l > 160 and (l:sub(1, 159) .. "…") or l -- keep indentation
      chunk[i] = (from + i - 1 == lnum and "> " or "  ") .. l
    end
    c.code = chunk
  end

  -- the discrete situation (history is keyed by these)
  local t = {}
  local function tag(cond, name_)
    if cond then
      t[#t + 1] = name_
    end
  end
  tag(mode == "x", "visual")
  tag(c.buftype == "terminal", "terminal")
  tag(name == "" and c.buftype == "", "empty_buf")
  tag(#c.diag_here > 0 and c.diag_here[1].severity == "error", "err_here")
  tag(#c.diag_here > 0 and c.diag_here[1].severity ~= "error", "diag_here")
  tag(#c.diag_here == 0 and c.errors > 0, "errors_elsewhere")
  tag(c.qf_build > 0, "build_failed")
  tag(c.last_run ~= nil and c.last_run.exit ~= 0, "run_failed")
  tag(c.in_test, "in_test")
  tag(c.on_hunk, "on_hunk")
  tag(c.modified, "unsaved")
  tag(not c.modified and c.since_save ~= nil and c.since_save < 60, "just_saved")
  tag(c.debugging, "debugging")
  tag(c.breakpoints > 0 and not c.debugging, "breakpoints")
  tag(c.macro, "macro")
  tag(c.cargo_dep, "cargo_dep")
  tag(c.hlsearch, "search")
  c.tags = t
  return c
end

--- The mapped keys available right here, with their descriptions — the
--- vocabulary predictions are chosen from. Buffer-local maps win.
---@return table<string, { key: string, lhs: string, desc: string }>, string[]
function M.catalogue(mode)
  mode = mode == "x" and "x" or "n"
  local out, order = {}, {}
  local function take(maps)
    for _, m in ipairs(maps) do
      local lhs = m.lhs or ""
      local desc = m.desc
      -- Neovim's own defaults (Y, &, …) say ":help …"; <Plug> maps aren't keys.
      if desc and desc ~= "" and not lhs:find("<Plug>", 1, true) and not desc:find("^:help ") then
        local key = vim.fn.keytrans(m.lhsraw or vim.keycode(lhs))
        if not out[key] then
          order[#order + 1] = key
        end
        out[key] = { key = key, lhs = lhs, desc = desc }
      end
    end
  end
  take(vim.api.nvim_get_keymap(mode))
  take(vim.api.nvim_buf_get_keymap(0, mode))
  return out, order
end

return M
