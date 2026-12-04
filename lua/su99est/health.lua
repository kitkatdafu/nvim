-- :checkhealth su99est (also run by :checkhealth cute)
local M = {}

function M.check()
  local h = vim.health
  h.start("su99est (next-action hints)")
  local ok, su = pcall(require, "su99est")
  if not ok then
    h.error("can't load su99est: " .. tostring(su))
    return
  end
  local s = vim.tbl_deep_extend("force", su.settings, vim.g.su99est or {})
  local history = require("su99est.history")
  local llm = require("su99est.llm")

  if s.history then
    h.ok("usage history: on — " .. history.log_file .. " (local only; `history = false` turns it off)")
  else
    h.info("usage history: off — predictions use rules only, no personal habits")
  end

  if vim.fn.executable("curl") == 0 then
    h.warn("curl not found — no LLM re-ranking (local predictions still work)")
    return
  end
  if not s.llm.enabled then
    h.info("LLM re-ranking: disabled in settings")
    return
  end
  if not llm.api_key(s.llm) then
    h.warn(
      "no OpenRouter API key — predictions stay local (rules + your habits)",
      {
        "Create a key at https://openrouter.ai/keys, then export it in your shell rc:",
        "  export " .. s.llm.api_key_env .. "=sk-or-…        (fish: set -gx " .. s.llm.api_key_env .. " sk-or-…)",
        "or set vim.g.su99est = { llm = { api_key = … } } in the git-ignored lua/config/local.lua",
      }
    )
    return
  end
  h.ok(("LLM re-ranking: %s via OpenRouter (key from %s)"):format(
    s.llm.model,
    s.llm.api_key and "settings" or ("$" .. s.llm.api_key_env)
  ))
  if s.llm.send_code then
    h.info(("sends the %d lines around the cursor with each request (`llm.send_code = false` to stop)"):format(
      s.llm.context_lines * 2 + 1
    ))
  end
  if llm.last_error then
    h.warn("last request failed: " .. llm.last_error)
  end
end

return M
