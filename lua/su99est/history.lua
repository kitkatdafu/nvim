-- su99est.history — what this user actually does, recorded locally (on by
-- default; `history = false` turns it off). Nothing here leaves the machine
-- except the summaries the LLM prompt is built from.
--
--   stdpath("state")/su99est/history.jsonl  one line per action:
--       { t, ft, project, mode, key, prev, tags }   (no file names, no code)
--   stdpath("state")/su99est/stats.json     aggregates, for instant scoring:
--       freq[ft][key]     how often, per filetype
--       trans[prev][key]  what follows what
--       bytag[tag][key]   what was done in which situation (err_here, in_test…)
--
-- Actions are recognised from typed keys (vim.on_key) matched against the
-- current buffer's mappings, plus ex commands (`:w`, `:Lazy`…).
local M = {}

local uv = vim.uv or vim.loop

local DIR = vim.fn.stdpath("state") .. "/su99est"
M.log_file = DIR .. "/history.jsonl"
M.stats_file = DIR .. "/stats.json"

M.enabled = true
M.max_lines = 20000

local stats = { freq = {}, trans = {}, bytag = {} }
local recent = {} -- last 30 actions: { key, t, ft }
local pending = {} -- log lines not yet flushed
local dirty = false
local RECENT_WINDOW = 5 * 60 -- s: an older previous action doesn't predict this one

local function decode(s)
  local ok, v = pcall(vim.json.decode, s, { luanil = { object = true, array = true } })
  return ok and v or nil
end

function M.load()
  local fd = io.open(M.stats_file, "r")
  if fd then
    local data = decode(fd:read("*a"))
    fd:close()
    if type(data) == "table" and data.freq and data.trans then
      data.bytag = data.bytag or {}
      stats = data
    end
  end
  -- seed `recent` from the log's tail (cheap: read the last ~8 KiB)
  fd = io.open(M.log_file, "r")
  if fd then
    local size = fd:seek("end")
    fd:seek("set", math.max(0, size - 8192))
    local tail = fd:read("*a")
    fd:close()
    for line in tail:gmatch("[^\n]+") do
      local e = decode(line)
      if type(e) == "table" and e.key and e.t then
        recent[#recent + 1] = { key = e.key, t = e.t, ft = e.ft }
      end
    end
    while #recent > 30 do
      table.remove(recent, 1)
    end
  end
end

--- Keep the log bounded: past max_lines, drop the oldest half.
local function rotate()
  local fd = io.open(M.log_file, "r")
  if not fd then
    return
  end
  local lines = {}
  for l in fd:lines() do
    lines[#lines + 1] = l
  end
  fd:close()
  if #lines <= M.max_lines then
    return
  end
  local keep = vim.list_slice(lines, #lines - math.floor(M.max_lines / 2) + 1)
  fd = io.open(M.log_file, "w")
  if fd then
    fd:write(table.concat(keep, "\n"), "\n")
    fd:close()
  end
end

function M.flush()
  if not M.enabled or (not dirty and #pending == 0) then
    return
  end
  vim.fn.mkdir(DIR, "p")
  if #pending > 0 then
    local fd = io.open(M.log_file, "a")
    if fd then
      fd:write(table.concat(pending, "\n"), "\n")
      fd:close()
      pending = {}
    end
  end
  if dirty then
    local tmp = M.stats_file .. ".tmp"
    local fd = io.open(tmp, "w")
    if fd then
      fd:write(vim.json.encode(stats))
      fd:close()
      uv.fs_rename(tmp, M.stats_file)
      dirty = false
    end
  end
end

local function bump(tbl, a, b)
  tbl[a] = tbl[a] or {}
  tbl[a][b] = (tbl[a][b] or 0) + 1
end

--- The previous action, if recent enough to matter.
function M.last()
  local r = recent[#recent]
  if r and os.time() - r.t < RECENT_WINDOW then
    return r.key
  end
end

--- Record an action taken in situation `ctx` (the latest snapshot).
---@param key string  keytrans()'d lhs ("<Space>rr") or ":cmd"
---@param ctx table|nil
function M.record(key, ctx)
  if not M.enabled then
    return
  end
  local ft = ctx and ctx.ft ~= "" and ctx.ft or "_"
  local prev = M.last()
  bump(stats.freq, ft, key)
  if prev then
    bump(stats.trans, prev, key)
  end
  for _, tag in ipairs(ctx and ctx.tags or {}) do
    bump(stats.bytag, tag, key)
  end
  recent[#recent + 1] = { key = key, t = os.time(), ft = ft }
  if #recent > 30 then
    table.remove(recent, 1)
  end
  pending[#pending + 1] = vim.json.encode({
    t = os.time(),
    ft = ft,
    project = ctx and ctx.project,
    mode = ctx and ctx.mode,
    key = key,
    prev = prev,
    tags = ctx and ctx.tags or {},
  })
  dirty = true
  if #pending >= 50 then
    M.flush()
  end
end

--- share of `key` within a row of counts; 0 below `min_total` observations.
local function share(row, key, min_total)
  if not row then
    return 0
  end
  local total = 0
  for _, n in pairs(row) do
    total = total + n
  end
  if total < (min_total or 3) then
    return 0
  end
  return (row[key] or 0) / total
end

--- Learned boost for `key` in situation `ctx`, plus a reason when it's strong.
---@return number, string|nil
function M.boost(key, ctx)
  local prev = M.last()
  local p_next = prev and share(stats.trans[prev], key) or 0
  local p_ft = share(stats.freq[ctx.ft ~= "" and ctx.ft or "_"], key, 5)
  local p_tag = 0
  for _, tag in ipairs(ctx.tags) do
    p_tag = math.max(p_tag, share(stats.bytag[tag], key, 3))
  end
  local b = 0.3 * p_next + 0.15 * p_ft + 0.25 * p_tag
  local why = (p_next >= 0.3 and "your habit after " .. prev) or (p_tag >= 0.4 and "what you usually do here") or nil
  return b, why
end

--- Keys this user often does next / here, that no rule may have named.
---@return string[]
function M.habits(ctx)
  local out, seen = {}, {}
  local function from(row, min_total, min_share)
    if not row then
      return
    end
    for key in pairs(row) do
      if not seen[key] and share(row, key, min_total) >= min_share then
        seen[key] = true
        out[#out + 1] = key
      end
    end
  end
  local prev = M.last()
  from(prev and stats.trans[prev], 3, 0.3)
  for _, tag in ipairs(ctx.tags) do
    from(stats.bytag[tag], 3, 0.4)
  end
  return out
end

local function top(row, n)
  local list = {}
  for key, count in pairs(row or {}) do
    list[#list + 1] = { key = key, n = count }
  end
  table.sort(list, function(a, b)
    return a.n > b.n
  end)
  return vim.list_slice(list, 1, n)
end

--- Compact personal history for the LLM prompt.
function M.summary(ctx)
  local now = os.time()
  local rec = {}
  for i = #recent, math.max(1, #recent - 11), -1 do
    local r = recent[i]
    rec[#rec + 1] = { key = r.key, ft = r.ft, ago_s = now - r.t }
  end
  local similar = {}
  for _, tag in ipairs(ctx.tags) do
    similar[tag] = top(stats.bytag[tag], 4)
  end
  local prev = M.last()
  return {
    recent_actions = rec, -- newest first
    most_used_in_this_filetype = top(stats.freq[ctx.ft ~= "" and ctx.ft or "_"], 8),
    usually_after_last_action = prev and top(stats.trans[prev], 5) or {},
    usually_in_this_situation = similar,
  }
end

--- Ex commands this user repeats verbatim (`:w`, `:Lazy sync`…), as keys.
function M.frequent_commands(ctx, n)
  local out = {}
  for _, e in ipairs(top(stats.freq[ctx.ft ~= "" and ctx.ft or "_"], 40)) do
    if e.key:sub(1, 1) == ":" and e.n >= 3 then
      out[#out + 1] = e.key
    end
  end
  return vim.list_slice(out, 1, n or 6)
end

function M.reset()
  stats = { freq = {}, trans = {}, bytag = {} }
  recent, pending = {}, {}
  os.remove(M.log_file)
  os.remove(M.stats_file)
  dirty = false
end

function M.stats()
  local n = 0
  for _, row in pairs(stats.freq) do
    for _, c in pairs(row) do
      n = n + c
    end
  end
  return { actions = n, filetypes = vim.tbl_count(stats.freq) }
end

-- ---------------------------------------------------------------------------
-- Watching the keyboard
-- ---------------------------------------------------------------------------
local typed = "" -- recent normal/visual keys, as typed
local known = {} -- raw lhs → key, for the current buffer + mode

--- Re-index the mappings typed keys are matched against (called on refresh).
function M.index(catalogue)
  known = {}
  for key, item in pairs(catalogue) do
    local raw = vim.keycode(item.lhs)
    if #raw >= 2 then -- a lone `-` or `~` would match too eagerly
      known[raw] = key
    end
  end
end

---@param get_ctx fun(): table|nil  the latest state snapshot
function M.attach(get_ctx, ns)
  vim.on_key(function(key, typed_key)
    if not M.enabled then
      return
    end
    local mode = vim.api.nvim_get_mode().mode
    if not (mode:sub(1, 1) == "n" or mode:match("^[vV\22]")) or mode == "no" then
      typed = ""
      return
    end
    typed = (typed .. ((typed_key and typed_key ~= "") and typed_key or key)):sub(-16)
    for len = math.min(#typed, 16), 2, -1 do
      local hit = known[typed:sub(-len)]
      if hit then
        typed = ""
        local ctx = get_ctx()
        vim.schedule(function()
          M.record(hit, ctx)
        end)
        return
      end
    end
  end, ns)

  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = vim.api.nvim_create_augroup("su99est_history", { clear = true }),
    callback = function()
      if not M.enabled or vim.v.event.abort or vim.fn.getcmdtype() ~= ":" then
        return
      end
      local cmd = vim.trim(vim.fn.getcmdline())
      -- short, argument-light commands only: `:e some/file` isn't a habit
      if cmd ~= "" and #cmd <= 24 and not cmd:find("[/~%%]") and not cmd:match("^%d") then
        M.record(":" .. cmd, get_ctx())
      end
    end,
  })
end

return M
