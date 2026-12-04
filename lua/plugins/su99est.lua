-- su99est — next-action hints (lua/su99est/). A local plugin: nothing to
-- install, and `virtual` keeps it out of lazy-lock.json. Settings go in
-- `vim.g.su99est` (lua/config/local.lua); the LLM re-ranking needs
-- $OPENROUTER_API_KEY — without it predictions stay local.
return {
  "su99est",
  virtual = true,
  event = "VeryLazy",
  cmd = "Su99est",
  keys = {
    {
      "<leader>n",
      function()
        require("su99est").toggle()
      end,
      desc = "Toggle su99est (next-action hints)",
    },
    {
      "<leader>.",
      function()
        require("su99est").run_top()
      end,
      desc = "Do su99est's top suggestion",
    },
  },
  config = function()
    require("su99est").setup()
  end,
}
