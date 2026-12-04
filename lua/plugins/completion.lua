-- Completion — blink.cmp (v1, prebuilt Rust fuzzy matcher). When GitHub Copilot
-- is opted into (vim.g.cute_copilot, see copilot.lua) it is surfaced as a source
-- via fang2hou/blink-copilot, ranked on top; Copilot's own ghost-text stays OFF.
-- With Copilot off (the default) the copilot source is simply not configured.
local copilot = vim.g.cute_copilot == true

local sources = {
  default = { "lsp", "path", "snippets", "buffer" },
  providers = {},
}
if copilot then
  -- Copilot first so it ranks above LSP/snippet/path/buffer.
  table.insert(sources.default, 1, "copilot")
  sources.providers.copilot = {
    name = "copilot",
    module = "blink-copilot",
    score_offset = 100,
    async = true,
    opts = {
      max_completions = 3,
      kind_name = "Copilot",
      kind_icon = " ",
    },
  }
end

return {
  "saghen/blink.cmp",
  version = "1.*", -- pin a release => lazy auto-downloads the prebuilt binary
  event = { "InsertEnter", "CmdlineEnter" },
  dependencies = {
    "rafamadriz/friendly-snippets",
    { "L3MON4D3/LuaSnip", version = "v2.*" },
    -- Copilot source for blink; its spec (and `cond`) lives in copilot.lua.
    { "fang2hou/blink-copilot", cond = copilot },
  },
  ---@module 'blink.cmp'
  ---@type blink.cmp.Config
  opts = {
    -- Based on 'default' (C-space menu/docs, C-n/C-p or Up/Down to navigate,
    -- C-e hide, C-k signature), but Tab AND Enter accept the highlighted item.
    -- When the menu is closed they fall back to a literal tab / newline (and Tab
    -- still jumps snippet placeholders).
    keymap = {
      preset = "default",
      ["<CR>"] = { "accept", "fallback" },
      ["<Tab>"] = { "accept", "snippet_forward", "fallback" },
      ["<S-Tab>"] = { "snippet_backward", "fallback" },
    },
    appearance = {
      nerd_font_variant = "mono",
      kind_icons = { Copilot = "" },
    },
    completion = {
      documentation = { auto_show = true, auto_show_delay_ms = 250 },
      ghost_text = { enabled = false }, -- Copilot's own ghost text is off too
      menu = { border = "rounded" },
    },
    sources = sources,
    snippets = { preset = "luasnip" },
    signature = { enabled = true }, -- opt-in in v1; <C-k> toggles it
    fuzzy = { implementation = "prefer_rust_with_warning" },
  },
  opts_extend = { "sources.default" },
}
