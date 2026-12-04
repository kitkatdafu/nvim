-- Basic Markdown — pure Lua/Vimscript, no system packages, any terminal.
--   • render-markdown.nvim — in-buffer rendering of headings, lists, code blocks,
--     tables, callouts and checkboxes (treesitter `markdown` + `markdown_inline`,
--     both bundled with Neovim). LaTeX math is left as plain `$…$` source on
--     purpose: rendering it needs LaTeX + ImageMagick + a graphics terminal.
--   • vim-table-mode — auto-create / auto-align GitHub-flavored tables: toggle it,
--     then typing `|` builds and realigns the table as you go.
-- Optional: `marksman` LSP for link / heading / reference completion (see
-- lua/plugins/lsp.lua); snippets come from friendly-snippets via blink.
return {
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "markdown", "markdown.mdx" },
    dependencies = {
      "nvim-treesitter/nvim-treesitter",
      "nvim-tree/nvim-web-devicons",
    },
    ---@module 'render-markdown'
    ---@type render.md.UserConfig
    opts = {
      -- Complete callouts/checkboxes via blink, and link/heading refs via LSP.
      completions = { blink = { enabled = true }, lsp = { enabled = true } },
      -- Math stays raw source: no external converter is required (or probed).
      latex = { enabled = false },
    },
    keys = {
      { "<leader>mr", "<cmd>RenderMarkdown toggle<cr>", ft = "markdown", desc = "Toggle live render" },
    },
  },
  {
    "dhruvasagar/vim-table-mode",
    ft = { "markdown", "markdown.mdx" },
    cmd = { "TableModeToggle", "TableModeEnable", "TableModeRealign", "Tableize" },
    init = function()
      -- GitHub-flavored Markdown tables: `|` corners, `-` header fill.
      vim.g.table_mode_corner = "|"
      vim.g.table_mode_corner_corner = "|"
      vim.g.table_mode_header_fillchar = "-"
      -- Keep the plugin's default maps off the <leader> namespace (<leader>t is
      -- test). Its prefix maps (realign, row/col ops) relocate to \t; the
      -- separate "tableize by delimiter" map uses its own var → relocate too.
      vim.g.table_mode_map_prefix = "<localleader>t"
      vim.g.table_mode_tableize_d_map = "<localleader>T"
    end,
    keys = {
      { "<leader>mt", "<cmd>TableModeToggle<cr>", ft = "markdown", desc = "Toggle table mode" },
      { "<leader>mT", ":Tableize<cr>", mode = "v", ft = "markdown", desc = "Tableize selection" },
    },
  },
}
