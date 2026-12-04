-- Keybinding hints (which-key v3). Groups mirror the <leader> namespaces.
local spec = {
  { "<leader>c", group = "code / lsp" },
  { "<leader>d", group = "debug" },
  { "<leader>f", group = "find" },
  { "<leader>h", group = "git hunk" },
  { "<leader>m", group = "markdown" },
  { "<leader>r", group = "run / build (uv · cc · cargo)" },
  { "<leader>t", group = "test" },
  { "<leader>w", group = "window" },
  { "<leader>x", group = "diagnostics / trouble" },
  { "<leader><tab>", group = "tabs" },
}
if vim.g.cute_copilot == true then
  table.insert(spec, 1, { "<leader>a", group = "AI (copilot)" })
end

return {
  "folke/which-key.nvim",
  event = "VeryLazy",
  opts = {
    preset = "helix",
    spec = spec,
  },
  keys = {
    {
      "<leader>?",
      function()
        require("which-key").show({ global = false })
      end,
      desc = "Buffer-local keymaps (which-key)",
    },
  },
}
