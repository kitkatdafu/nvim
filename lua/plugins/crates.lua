-- Cargo.toml — crates.nvim: latest versions as virtual text, version/feature
-- completion, and update/upgrade actions. It runs an in-process LSP server, so
-- completion reaches blink and K / <leader>ca / auto-hover work like in any
-- LSP buffer with no extra wiring. The cargo keymaps (<leader>rb, ra, ru, …)
-- come from config/rust.lua.
return {
  "saecki/crates.nvim",
  tag = "stable",
  event = { "BufRead Cargo.toml" },
  opts = {
    popup = { border = "rounded" },
    lsp = { enabled = true, actions = true, completion = true, hover = true },
    completion = { crates = { enabled = true } },
  },
  config = function(_, opts)
    local crates = require("crates")
    crates.setup(opts)

    local function keymaps(buf)
      local function map(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc })
      end
      map("n", "<leader>cu", crates.update_crate, "Update crate (semver-compatible)")
      map("v", "<leader>cu", crates.update_crates, "Update selected crates")
      map("n", "<leader>cU", crates.upgrade_crate, "Upgrade crate (latest)")
      map("v", "<leader>cU", crates.upgrade_crates, "Upgrade selected crates")
      map("n", "<leader>cA", crates.upgrade_all_crates, "Upgrade all crates")
      map("n", "<leader>cv", crates.show_versions_popup, "Crate versions")
      map("n", "<leader>cV", crates.show_features_popup, "Crate features")
      map("n", "<leader>cD", crates.open_documentation, "Open docs.rs for crate")
    end
    vim.api.nvim_create_autocmd("BufRead", {
      group = vim.api.nvim_create_augroup("cute_crates", { clear = true }),
      pattern = "Cargo.toml",
      callback = function(ev)
        keymaps(ev.buf)
      end,
    })
    -- The buffer whose BufRead loaded this plugin has already been read.
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) and vim.fs.basename(vim.api.nvim_buf_get_name(buf)) == "Cargo.toml" then
        keymaps(buf)
      end
    end
  end,
}
