-- su99est.llm — re-rank the next actions with a fast model on OpenRouter.
--
-- The local rules + habits answer instantly; this refines them once the state
-- has been still for `idle` ms. The model only picks from the keys that are
-- really mapped here (`available_keys`), so an answer is always runnable.
--
-- Cost/latency guards: one request at a time (a newer state cancels it),
-- answers cached per state signature, `min_interval` between requests, an
-- hourly cap, and a hard `timeout`. A 401/402/403 turns the LLM off for the
-- session with one message instead of failing on every move.
--
-- The API key is read from $OPENROUTER_API_KEY (or settings.llm.api_key in the
-- git-ignored lua/config/local.lua). It's handed to curl in a 0600 header file
-- under Neovim's private tempdir, never on the command line (`ps` shows argv).
local M = {}

local uv = vim.uv or vim.loop

M.last_error = nil
M.last_latency = nil
M.calls = 0

local inflight = nil -- vim.SystemObj
local cache = {} -- signature → { list, at }
local cache_order = {}
local last_call = 0
local hour = { start = 0, n = 0 }
local disabled_reason = nil
local header_file = nil

local SYSTEM = [[
You are su99est, a next-action predictor inside the Neovim editor. From the
user's current editor state, their recent actions and their personal usage
history, predict the actions they are most likely to take next.

Rules:
- Choose ONLY keys listed in available_keys, copied exactly.
- This user's own history (recent_actions, usually_*) beats generic advice;
  use the editor state to decide between candidates.
- Return up to 3 items, most likely first. `why` is at most 6 plain words,
  specific to the situation (e.g. "error E0308 on this line").]]

local SCHEMA = {
  type = "object",
  properties = {
    next = {
      type = "array",
      items = {
        type = "object",
        properties = { key = { type = "string" }, why = { type = "string" } },
        required = { "key", "why" },
        additionalProperties = false,
      },
    },
  },
  required = { "next" },
  additionalProperties = false,
}

---@param s table  settings.llm
function M.api_key(s)
  if s.api_key and s.api_key ~= "" then
    return s.api_key
  end
  local env = vim.env[s.api_key_env or "OPENROUTER_API_KEY"]
  return env ~= "" and env or nil
end

---@param s table  settings.llm
---@return boolean, string|nil  usable, why not
function M.usable(s)
  if not s.enabled then
    return false, "disabled in settings"
  end
  if disabled_reason then
    return false, disabled_reason
  end
  if vim.fn.executable("curl") == 0 then
    return false, "curl not found"
  end
  if not M.api_key(s) then
    return false, "no API key ($" .. (s.api_key_env or "OPENROUTER_API_KEY") .. ")"
  end
  return true
end

--- A coarse key for "the same situation": moving within a line, or between
--- two lines of the same function with the same problems, reuses the answer.
function M.signature(ctx, last_action)
  local diag = ctx.diag_here[1]
  return table.concat({
    ctx.ft,
    ctx.mode,
    ctx.path,
    ctx.scope or "",
    table.concat(ctx.tags, ","),
    diag and diag.message or "",
    last_action or "",
    ctx.macro and ctx.word or "",
  }, "|")
end

function M.cached(sig)
  local hit = cache[sig]
  return hit and hit.list or nil
end

local function remember(sig, list)
  if not cache[sig] then
    cache_order[#cache_order + 1] = sig
    if #cache_order > 64 then
      cache[table.remove(cache_order, 1)] = nil
    end
  end
  cache[sig] = { list = list, at = os.time() }
end

function M.cancel()
  if inflight then
    pcall(function()
      inflight:kill(15)
    end)
    inflight = nil
  end
end

local function headers(key)
  if not header_file then
    header_file = vim.fn.tempname() .. "-su99est-headers"
  end
  local fd = uv.fs_open(header_file, "w", tonumber("600", 8))
  if not fd then
    return nil
  end
  uv.fs_write(fd, "Authorization: Bearer " .. key .. "\nContent-Type: application/json\n")
  uv.fs_close(fd)
  return header_file
end

--- The state as the model sees it: everything useful, nothing identifying
--- beyond a project-relative path.
local function describe(ctx)
  return {
    filetype = ctx.ft,
    buffer = ctx.buftype ~= "" and ctx.buftype or "file",
    path = ctx.path,
    project = ctx.project,
    mode = ctx.mode == "n" and "normal" or (ctx.mode == "x" and "visual" or ctx.mode),
    selection_lines = ctx.selection_lines,
    unsaved_changes = ctx.modified,
    seconds_since_save = ctx.since_save,
    cursor = { line = ctx.lnum, of = ctx.lines, word = ctx.word ~= "" and ctx.word or nil, in_function = ctx.scope },
    in_test = ctx.in_test,
    rust_macro_call = ctx.macro or nil,
    code_around_cursor = ctx.code, -- "> " marks the cursor line; absent when send_code = false
    diagnostics_on_line = ctx.diag_here,
    buffer_errors = ctx.errors,
    buffer_warnings = ctx.warnings,
    build_errors_in_quickfix = ctx.qf_build,
    quickfix_open = ctx.qf_open,
    last_program_run = ctx.last_run,
    git = { branch = ctx.branch, changed_hunks = ctx.hunks, cursor_on_change = ctx.on_hunk },
    debugger = { session_active = ctx.debugging, breakpoints = ctx.breakpoints },
    lsp = ctx.lsp,
    search_highlighted = ctx.hlsearch,
    windows = ctx.windows,
    terminal_open = ctx.term_open,
    situation = ctx.tags,
  }
end

---@param s table           settings.llm
---@param ctx table         state snapshot
---@param keys { key: string, desc: string }[]  available keys (catalogue subset)
---@param history table     history.summary()
---@param local_guess string[]
---@param cb fun(list: { key: string, why: string }[])
function M.request(s, sig, ctx, keys, history, local_guess, cb)
  local now = uv.now()
  if now - last_call < s.min_interval then
    return false
  end
  if os.time() - hour.start >= 3600 then
    hour = { start = os.time(), n = 0 }
  end
  if hour.n >= s.max_per_hour then
    M.last_error = "hourly request cap reached (" .. s.max_per_hour .. ")"
    return false
  end
  local key = M.api_key(s)
  local hfile = key and headers(key)
  if not hfile then
    return false
  end
  M.cancel()
  last_call, hour.n, M.calls = now, hour.n + 1, M.calls + 1

  local user = vim.json.encode({
    state = describe(ctx),
    history = history,
    local_guess = local_guess,
    available_keys = keys,
  })
  local body = vim.tbl_deep_extend("force", {
    model = s.model,
    max_tokens = s.max_tokens,
    messages = {
      { role = "system", content = SYSTEM },
      { role = "user", content = user },
    },
    response_format = {
      type = "json_schema",
      json_schema = { name = "next_actions", strict = true, schema = SCHEMA },
    },
  }, s.body or {})

  local argv = {
    "curl",
    "-sS",
    "--max-time",
    tostring(s.timeout),
    "-H",
    "@" .. hfile,
    "-H",
    "X-OpenRouter-Title: su99est (Neovim)",
    "--data-binary",
    "@-",
    "-w",
    "\n%{http_code}",
    s.url,
  }
  local started = uv.now()
  local valid = {}
  for _, k in ipairs(keys) do
    valid[k.key] = true
  end

  local job
  job = vim.system(argv, { text = true, stdin = vim.json.encode(body) }, function(res)
    vim.schedule(function()
      if inflight == job then
        inflight = nil
      end
      if res.signal ~= 0 then
        return -- cancelled by a newer state
      end
      M.last_latency = uv.now() - started
      local out = res.stdout or ""
      local payload, code = out:match("^(.*)\n(%d+)$")
      code = tonumber(code)
      if res.code ~= 0 or not code then
        M.last_error = "curl: " .. vim.trim(res.stderr or ("exit " .. res.code))
        return
      end
      local ok, data = pcall(vim.json.decode, payload, { luanil = { object = true, array = true } })
      if code ~= 200 or not ok or type(data) ~= "table" then
        local msg = ok and type(data) == "table" and vim.tbl_get(data, "error", "message") or payload:sub(1, 200)
        M.last_error = ("HTTP %s: %s"):format(code, msg)
        if code == 401 or code == 402 or code == 403 then
          disabled_reason = M.last_error
          vim.notify("su99est: OpenRouter refused the request — LLM off for this session\n" .. M.last_error, vim.log.levels.WARN)
        end
        return
      end
      local content = vim.tbl_get(data, "choices", 1, "message", "content")
      if type(content) ~= "string" then
        M.last_error = "empty answer (finish_reason: " .. tostring(vim.tbl_get(data, "choices", 1, "finish_reason")) .. ")"
        return
      end
      local ok2, parsed = pcall(vim.json.decode, content:match("%b{}") or content)
      if not ok2 or type(parsed) ~= "table" or type(parsed.next) ~= "table" then
        M.last_error = "unparseable answer: " .. content:sub(1, 120)
        return
      end
      local list = {}
      for _, item in ipairs(parsed.next) do
        if type(item) == "table" and valid[item.key] and #list < 3 then
          list[#list + 1] = { key = item.key, why = tostring(item.why or "") }
        end
      end
      M.last_error = nil
      remember(sig, list)
      cb(list)
    end)
  end)
  inflight = job
  return true
end

return M
