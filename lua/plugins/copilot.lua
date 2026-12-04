-- ============================================================================
-- GitHub Copilot — DISABLED BY DEFAULT. Opt in per machine, in the git-ignored
-- lua/config/local.lua:      vim.g.cute_copilot = true
-- (or for one session:       NVIM_COPILOT=1 nvim)
-- then restart, `:Lazy install`, and `:Copilot auth` (browser, no API key).
-- Needs Node.js >= 22 on $PATH (see :checkhealth cute).
--
--   • copilot.lua  → the Copilot engine. Inline ghost-text + panel are OFF;
--     completions surface in the blink.cmp menu via blink-copilot instead.
--   • CopilotChat  → chat buffer + visual-selection actions; `:CopilotChatModels`
--     picks any model on your Copilot plan (GPT, Claude, Gemini, …).
--
-- `cond` (not `enabled`): while off, lazy neither loads nor installs these and
-- registers none of their keys, but keeps their lazy-lock.json pins and never
-- uninstalls a copy that is already there — so flipping the flag on one machine
-- doesn't churn the lockfile for the others.
-- ============================================================================
local function enabled()
  return vim.g.cute_copilot == true
end

return {
  {
    "zbirenbaum/copilot.lua",
    cond = enabled,
    cmd = "Copilot",
    event = "InsertEnter",
    opts = {
      suggestion = { enabled = false }, -- menu shows Copilot, not ghost text
      panel = { enabled = false },
      filetypes = {
        ["*"] = true,
        markdown = true,
        help = false,
        gitcommit = false,
        gitrebase = false,
        TelescopePrompt = false,
      },
      -- copilot_node_command = "node", -- set if your default node is < v22
    },
  },

  -- Copilot as a blink.cmp source (wired up in completion.lua when enabled).
  { "fang2hou/blink-copilot", cond = enabled, lazy = true },

  {
    "CopilotC-Nvim/CopilotChat.nvim",
    cond = enabled,
    cmd = { "CopilotChat", "CopilotChatToggle", "CopilotChatModels", "CopilotChatPrompts" },
    dependencies = {
      "zbirenbaum/copilot.lua",
      { "nvim-lua/plenary.nvim", branch = "master" },
    },
    -- `make tiktoken` (accurate token counts) needs luarocks + a toolchain, which
    -- isn't installed here, so it's omitted. Chat works fine without it. To enable:
    -- install luarocks, then add  build = "make tiktoken".
    opts = {
      model = "gpt-4o", -- change via :CopilotChatModels (Claude/Gemini/… on your plan)
      auto_insert_mode = true,
      window = { layout = "vertical", width = 0.4 },
    },
    keys = {
      { "<leader>aa", "<cmd>CopilotChatToggle<cr>", desc = "Copilot Chat" },
      { "<leader>ax", "<cmd>CopilotChatReset<cr>", desc = "Reset chat" },
      { "<leader>am", "<cmd>CopilotChatModels<cr>", desc = "Pick model" },
      { "<leader>ap", function() require("CopilotChat").select_prompt() end, mode = { "n", "v" }, desc = "Prompt actions" },
      { "<leader>ae", ":CopilotChat /Explain<cr>", mode = "v", desc = "Explain selection" },
      { "<leader>af", ":CopilotChat /Fix<cr>", mode = "v", desc = "Fix selection" },
      { "<leader>at", ":CopilotChat /Tests<cr>", mode = "v", desc = "Generate tests" },
      { "<leader>ar", ":CopilotChat /Review<cr>", mode = "v", desc = "Review selection" },
      {
        "<leader>aq",
        function()
          local input = vim.fn.input("Quick Chat: ")
          if input ~= "" then
            require("CopilotChat").ask(input, { selection = require("CopilotChat.select").buffer })
          end
        end,
        desc = "Quick chat (buffer)",
      },
    },
  },
}
