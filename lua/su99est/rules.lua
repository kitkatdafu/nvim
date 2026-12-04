-- su99est.rules — instant, local guesses from the editor state alone.
-- Each rule returns { [lhs] = { score 0..1, reason } }. Keys that aren't
-- mapped in the current buffer/mode are dropped later, so a rule may name a
-- language-specific key (<leader>cE is Rust-only) without checking.
local M = {}

local L = "<leader>"
local RUNNABLE = { python = true, c = true, cpp = true, rust = true, cuda = true, objc = true, objcpp = true }
local rules = {}

local function rule(fn)
  rules[#rules + 1] = fn
end

-- Problems first: what's under the cursor, then what's elsewhere.
rule(function(c)
  if c.mode ~= "n" then
    return
  end
  if #c.diag_here > 0 then
    return {
      [L .. "ca"] = { 0.8, "fix it" },
      [L .. (c.ft == "rust" and "cE" or "cd")] = { 0.75, "diagnostic here" },
    }
  elseif c.errors > 0 then
    return { ["]d"] = { 0.7, c.errors .. " error(s)" }, [L .. "xX"] = { 0.3, "list them" } }
  elseif c.warnings > 0 then
    return { ["]d"] = { 0.35, c.warnings .. " warning(s)" } }
  end
end)

-- A failed build left typed entries in the quickfix list.
rule(function(c)
  if c.mode == "n" and c.qf_build > 0 then
    if c.qf_open then
      return { ["]q"] = { 0.7, "next build error" } }
    end
    return { [L .. "rq"] = { 0.75, "build errors" } }
  end
end)

-- The program just crashed / exited non-zero: debug it, or run it again.
rule(function(c)
  if c.mode == "n" and c.last_run and c.last_run.exit ~= 0 and c.last_run.ago_s < 300 then
    return { [L .. "dR"] = { 0.5, "last run failed" }, [L .. "rl"] = { 0.35, "re-run" } }
  end
end)

-- In a test: run it, or debug it.
rule(function(c)
  if c.mode == "n" and c.in_test then
    return {
      [L .. "tt"] = { 0.85, "cursor in a test" },
      [L .. (c.ft == "rust" and "dn" or "td")] = { 0.35, "debug this test" },
    }
  end
end)

-- Clean, runnable code: run it (more so right after a save).
rule(function(c)
  if c.mode == "n" and RUNNABLE[c.ft] and c.buftype == "" and c.errors == 0 and not c.in_test then
    local fresh = not c.modified and c.since_save and c.since_save < 60
    return { [L .. "rr"] = { fresh and 0.6 or 0.4, fresh and "just saved" or "no errors" } }
  end
end)

-- A debug session is live: stepping is what you'll do.
rule(function(c)
  if c.debugging then
    return {
      [L .. "do"] = { 0.9, "debugging" },
      [L .. "di"] = { 0.7, "debugging" },
      [L .. "dc"] = { 0.6, "debugging" },
    }
  elseif c.breakpoints > 0 and c.mode == "n" then
    return { [L .. (c.ft == "rust" and "dR" or "dc")] = { 0.5, "breakpoints set" } }
  end
end)

-- Rust specifics.
rule(function(c)
  if c.mode ~= "n" then
    return
  end
  if c.macro then
    return { [L .. "ce"] = { 0.6, "macro call" } }
  end
  if c.base == "Cargo.toml" then
    local out = { [L .. "rb"] = { 0.35, "manifest" }, [L .. "ra"] = { 0.3, "manifest" } }
    if c.cargo_dep then
      out[L .. "cu"] = { 0.55, "dependency" }
      out[L .. "cv"] = { 0.4, "dependency" }
    end
    return out
  end
end)

-- Git: you're on a change.
rule(function(c)
  if c.on_hunk then
    local out = { [L .. "hs"] = { c.mode == "x" and 0.6 or 0.5, "on a change" } }
    if c.mode == "n" then
      out[L .. "hp"] = { 0.45, "on a change" }
    end
    return out
  elseif c.mode == "n" and c.hunks > 0 and not c.modified then
    return { ["]c"] = { 0.25, c.hunks .. " change(s)" } }
  end
end)

-- On a symbol with a language server.
rule(function(c)
  if c.mode == "n" and #c.lsp > 0 and c.word:match("^[%a_][%w_]*$") then
    return {
      gd = { 0.3, "on a symbol" },
      K = { 0.25, "on a symbol" },
      grr = { 0.2, "on a symbol" },
    }
  end
end)

-- A selection: act on it.
rule(function(c)
  if c.mode == "x" then
    return {
      [L .. "ca"] = { 0.45, "selection" },
      [L .. "cf"] = { 0.4, "selection" },
      gc = { 0.35, "selection" },
    }
  end
end)

-- Nothing open yet.
rule(function(c)
  if c.mode == "n" and c.name == "" and c.buftype == "" and not c.modified then
    return {
      [L .. "ff"] = { 0.6, "empty buffer" },
      [L .. "fr"] = { 0.5, "empty buffer" },
      [L .. "fg"] = { 0.35, "empty buffer" },
    }
  end
end)

-- Leftovers.
rule(function(c)
  if c.mode == "n" and c.hlsearch then
    return { ["<Esc>"] = { 0.2, "search highlight" } }
  end
end)

--- { [key] = { score, why } }, keys normalised with keytrans().
function M.run(c)
  local out = {}
  for _, r in ipairs(rules) do
    local ok, res = pcall(r, c)
    if ok and res then
      for lhs, v in pairs(res) do
        local key = vim.fn.keytrans(vim.keycode(lhs))
        if not out[key] or out[key][1] < v[1] then
          out[key] = v
        end
      end
    end
  end
  return out
end

return M
