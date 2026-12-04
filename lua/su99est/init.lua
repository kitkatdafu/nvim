-- ============================================================================
-- su99est — predicts what you'll do next in Neovim and shows it, with the
-- keys, in a small corner float.
--
--   state.lua    what's going on (mode, file, cursor, problems, git, debug…)
--   rules.lua    instant local guesses from that state
--   history.lua  YOUR usage, recorded locally (on by default) → habits
--   llm.lua      a fast model on OpenRouter re-ranks it all (needs
--                $OPENROUTER_API_KEY; without it everything stays local)
--   ui.lua       the float ("✦" marks the model's picks)
--
-- <leader>n toggles it, <leader>. does the top suggestion, :Su99est why shows
-- the scoring, :Su99est status the model / history state.
--
-- Settings — override in lua/config/local.lua, before lazy loads it:
--   vim.g.su99est = { llm = { model = "google/gemini-3.1-flash-lite" }, history = false }
-- ============================================================================
local M = {}

local uv = vim.uv or vim.loop
local state = require("su99est.state")
local rules = require("su99est.rules")
local history = require("su99est.history")
local llm = require("su99est.llm")
local ui = require("su99est.ui")

M.settings = {
  enabled = true,
  max = 3, -- suggestions shown
  delay = 150, -- ms of quiet before the local refresh
  min_score = 0.2, -- weaker local guesses aren't worth the space
  width = 50, -- max float width
  history = true, -- record usage locally (stdpath("state")/su99est/)
  history_max = 20000, -- history.jsonl lines kept
  llm = {
    enabled = true, -- used whenever an API key is found
    model = "anthropic/claude-haiku-5.5", -- fast + cheap; any OpenRouter slug works
    api_key_env = "OPENROUTER_API_KEY",
    api_key = nil, -- or put it here (only in the git-ignored config/local.lua)
    url = "https://openrouter.ai/api/v1/chat/completions",
    idle = 500, -- ms the state must stay put before asking
    min_interval = 1500, -- ms between two requests
    max_per_hour = 400,
    timeout = 6, -- s
    max_tokens = 1024, -- includes any reasoning tokens; the answer itself is ~60
    send_code = true, -- send the lines around the cursor (false: state only)
    context_lines = 3,
    max_keys = 80, -- available keys offered to the model
    -- merged into the request body; low reasoning + latency routing = quick
    body = { reasoning = { effort = "low" }, provider = { sort = "latency" } },
  },
}

local ctx = nil -- latest snapshot
local catalogue = {} -- key → { key, lhs, desc }
local local_list = {} -- latest local ranking
local shown = {} -- what the float shows (for run_top)
local refresh_timer, llm_timer
local pending_sig = nil

-- ---------------------------------------------------------------------------
-- Ranking
-- ---------------------------------------------------------------------------
local function entry(key, score, why)
  local item = catalogue[key]
  if not item then
    return nil
  end
  return { key = key, lhs = item.lhs, desc = item.desc, score = score, why = why }
end

--- Rules + habits, only for keys mapped here, best first.
local function rank_local(c)
  local cand = {}
  for key, v in pairs(rules.run(c)) do
    cand[key] = entry(key, v[1], v[2])
  end
  for _, key in ipairs(history.habits(c)) do
    if not cand[key] then
      cand[key] = entry(key, 0, "your habit")
    end
    if key:sub(1, 1) == ":" and not cand[key] then
      cand[key] = { key = key, lhs = key .. "<CR>", desc = "(command)", score = 0, why = "your habit" }
    end
  end
  local list = {}
  for key, s in pairs(cand) do
    local b, why = history.boost(key, c)
    s.score = s.score + b
    if why and s.why ~= why then
      s.why = s.why .. " · " .. why
    end
    if s.score >= M.settings.min_score then
      list[#list + 1] = s
    end
  end
  table.sort(list, function(a, b)
    return a.score > b.score
  end)
  return list
end

--- The model's picks first, then local ones to fill up.
local function merge(picks, list)
  local out, seen = {}, {}
  for _, p in ipairs(picks or {}) do
    local e = entry(p.key, 1, p.why) or (p.key:sub(1, 1) == ":" and {
      key = p.key,
      lhs = p.key .. "<CR>",
      desc = "(command)",
      score = 1,
      why = p.why,
    })
    if e and not seen[e.key] then
      e.llm = true
      out[#out + 1] = e
      seen[e.key] = true
    end
  end
  for _, s in ipairs(list) do
    if #out >= M.settings.max then
      break
    end
    if not seen[s.key] then
      out[#out + 1] = s
      seen[s.key] = true
    end
  end
  return vim.list_slice(out, 1, M.settings.max)
end

local function title(source)
  return source == "llm" and " su99est ✦ " or (source == "wait" and " su99est … " or " su99est ")
end

local function render(list, source)
  shown = list
  ui.show(list, { width = M.settings.width, title = title(source) })
end

-- ---------------------------------------------------------------------------
-- The model
-- ---------------------------------------------------------------------------
--- What the model may choose from: this context's candidates first, then the
--- rest of the mapped keys, then the ex commands this user repeats.
local function offer(c)
  local keys, seen = {}, {}
  local function add(key, desc)
    if not seen[key] and #keys < M.settings.llm.max_keys then
      seen[key] = true
      keys[#keys + 1] = { key = key, desc = desc }
    end
  end
  for _, s in ipairs(local_list) do
    add(s.key, s.desc)
  end
  for _, cmd in ipairs(history.frequent_commands(c)) do
    add(cmd, "ex command")
  end
  local rest = vim.tbl_keys(catalogue)
  table.sort(rest, function(a, b)
    -- <leader> maps are the vocabulary that matters; then the short motions
    local la, lb = vim.startswith(a, "<Space>"), vim.startswith(b, "<Space>")
    if la ~= lb then
      return la
    end
    return a < b
  end)
  for _, key in ipairs(rest) do
    add(key, catalogue[key].desc)
  end
  return keys
end

local function ask_llm()
  local c = ctx
  if not c or not llm.usable(M.settings.llm) then
    return
  end
  local sig = llm.signature(c, history.last())
  if sig ~= pending_sig then
    return -- the state moved on while we waited
  end
  local guess = vim.tbl_map(function(s)
    return s.key
  end, vim.list_slice(local_list, 1, 5))
  local started = llm.request(M.settings.llm, sig, c, offer(c), history.summary(c), guess, function(picks)
    if ctx and llm.signature(ctx, history.last()) == sig and M.settings.enabled then
      render(merge(picks, local_list), "llm")
    end
  end)
  if started and #shown > 0 then
    render(shown, "wait")
  end
end

-- ---------------------------------------------------------------------------
-- Refresh loop
-- ---------------------------------------------------------------------------
local function eligible()
  if vim.api.nvim_win_get_config(0).relative ~= "" then
    return false -- inside a float (telescope, lazy, a hover…)
  end
  local mode = vim.api.nvim_get_mode().mode
  if not (mode:sub(1, 1) == "n" or mode:match("^[vV\22]")) or mode == "no" then
    return false -- typing, cmdline, terminal input, operator-pending
  end
  local bt = vim.bo.buftype
  return bt == "" or bt == "terminal" or bt == "quickfix"
end

function M.refresh()
  if not M.settings.enabled or not eligible() then
    shown = {}
    return ui.hide()
  end
  local ok, err = pcall(function()
    ctx = state.gather(M.settings.llm)
    catalogue = state.catalogue(ctx.mode)
    history.index(catalogue)
    local_list = rank_local(ctx)
  end)
  if not ok then
    M.last_error = err
    return ui.hide()
  end

  local usable = llm.usable(M.settings.llm)
  local sig = usable and llm.signature(ctx, history.last()) or nil
  local cached = sig and llm.cached(sig)
  if cached then
    render(merge(cached, local_list), "llm")
    return
  end
  render(vim.list_slice(local_list, 1, M.settings.max), "local")
  if usable then
    pending_sig = sig
    llm_timer:stop()
    llm_timer:start(M.settings.llm.idle, 0, vim.schedule_wrap(ask_llm))
  end
end

local function schedule()
  if refresh_timer then
    refresh_timer:stop()
    refresh_timer:start(M.settings.delay, 0, vim.schedule_wrap(M.refresh))
  end
end

-- ---------------------------------------------------------------------------
-- Commands
-- ---------------------------------------------------------------------------
--- Do the top suggestion, as if typed.
function M.run_top()
  local top = shown[1]
  if not top then
    vim.notify("su99est: nothing to suggest right now", vim.log.levels.INFO)
    return
  end
  history.record(top.key, ctx)
  vim.api.nvim_feedkeys(vim.keycode(top.lhs), "m", false)
end

function M.why()
  M.refresh()
  local lines = { "last action: " .. (history.last() or "-"), "situation:   " .. table.concat(ctx and ctx.tags or {}, ", ") }
  lines[#lines + 1] = ""
  lines[#lines + 1] = "shown:"
  for _, s in ipairs(shown) do
    lines[#lines + 1] = ("  %s %-12s %-30s %s"):format(s.llm and "✦" or " ", ui.pretty(s.key), s.desc, s.why or "")
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "local ranking:"
  for _, s in ipairs(vim.list_slice(local_list, 1, 10)) do
    lines[#lines + 1] = ("  %5.2f %-12s %-30s %s"):format(s.score, ui.pretty(s.key), s.desc, s.why or "")
  end
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO, { title = "su99est" })
end

function M.status()
  local s = M.settings.llm
  local ok, why = llm.usable(s)
  local h = history.stats()
  vim.notify(
    table.concat({
      "model:     " .. s.model .. (ok and "" or ("  (off: " .. why .. ")")),
      "requests:  " .. llm.calls .. (llm.last_latency and ("  · last " .. llm.last_latency .. "ms") or ""),
      "error:     " .. (llm.last_error or "-"),
      "history:   " .. (M.settings.history and "on" or "off") .. " · " .. h.actions .. " actions · " .. history.log_file,
    }, "\n"),
    vim.log.levels.INFO,
    { title = "su99est" }
  )
end

function M.toggle(on)
  if on == nil then
    on = not M.settings.enabled
  end
  M.settings.enabled = on
  if on then
    M.refresh()
  else
    llm.cancel()
    ui.hide()
  end
  vim.notify("su99est: " .. (on and "on" or "off"), vim.log.levels.INFO)
end

function M.setup(opts)
  M.settings = vim.tbl_deep_extend("force", M.settings, vim.g.su99est or {}, opts or {})
  history.enabled = M.settings.history
  history.max_lines = M.settings.history_max
  history.load()
  ui.highlights()
  refresh_timer, llm_timer = uv.new_timer(), uv.new_timer()

  local group = vim.api.nvim_create_augroup("su99est", { clear = true })
  vim.api.nvim_create_autocmd({
    "CursorMoved",
    "ModeChanged",
    "BufEnter",
    "WinEnter",
    "WinScrolled",
    "VimResized",
    "DiagnosticChanged",
    "TextChanged",
    "QuickFixCmdPost",
    "LspAttach",
    "TermClose",
  }, { group = group, callback = schedule })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "GitSignsUpdate", "DapProgressUpdate" },
    callback = schedule,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function()
      state.saved_at = uv.now()
      schedule()
    end,
  })
  vim.api.nvim_create_autocmd({ "InsertEnter", "CmdlineEnter" }, {
    group = group,
    callback = function()
      llm.cancel()
      ui.hide()
    end,
  })
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = ui.highlights })
  vim.api.nvim_create_autocmd({ "VimLeavePre", "FocusLost" }, { group = group, callback = history.flush })

  history.attach(function()
    return ctx
  end, vim.api.nvim_create_namespace("su99est_keys"))
  uv.new_timer():start(30 * 1000, 30 * 1000, vim.schedule_wrap(history.flush))

  local subs = {
    toggle = function()
      M.toggle()
    end,
    on = function()
      M.toggle(true)
    end,
    off = function()
      M.toggle(false)
    end,
    why = M.why,
    status = M.status,
    reset = function()
      history.reset()
      vim.notify("su99est: usage history cleared", vim.log.levels.INFO)
    end,
  }
  vim.api.nvim_create_user_command("Su99est", function(a)
    local fn = subs[a.args ~= "" and a.args or "toggle"]
    if fn then
      fn()
    else
      vim.notify("Su99est [toggle|on|off|why|status|reset]", vim.log.levels.WARN)
    end
  end, {
    nargs = "?",
    complete = function()
      return vim.tbl_keys(subs)
    end,
    desc = "su99est next-action hints",
  })
  M.refresh()
end

return M
