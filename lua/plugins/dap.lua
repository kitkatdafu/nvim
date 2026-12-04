-- Debugging — nvim-dap with a UI and inline values.
--   • Python: dap-python (debugpy) under the project's uv `.venv`, so install it
--     there:  uv add --dev debugpy   (see README → "Debugging").
--   • C/C++ and Rust: whichever native DAP debugger config/cc.lua finds —
--       lldb-dap  macOS: ships with the Xcode Command Line Tools (there is no gdb
--                 on macOS arm64). Linux: the `lldb` package (lldb-dap-NN).
--       codelldb  optional everywhere; Rust's preferred one (knows Rust types).
--       gdb >= 14 Linux: `gdb --interpreter=dap` is built in — no extra adapter.
--     <leader>dR builds the current file/target with debug info and launches it.
return {
  "mfussenegger/nvim-dap",
  dependencies = {
    "mfussenegger/nvim-dap-python",
    { "rcarriga/nvim-dap-ui", dependencies = { "nvim-neotest/nvim-nio" } },
    "theHamsta/nvim-dap-virtual-text",
  },
  keys = {
    { "<leader>db", function() require("dap").toggle_breakpoint() end, desc = "Toggle breakpoint" },
    {
      "<leader>dB",
      function()
        require("dap").set_breakpoint(vim.fn.input("Breakpoint condition: "))
      end,
      desc = "Conditional breakpoint",
    },
    { "<leader>dc", function() require("dap").continue() end, desc = "Continue / start" },
    { "<leader>di", function() require("dap").step_into() end, desc = "Step into" },
    { "<leader>do", function() require("dap").step_over() end, desc = "Step over" },
    { "<leader>dO", function() require("dap").step_out() end, desc = "Step out" },
    { "<leader>dr", function() require("dap").repl.toggle() end, desc = "Toggle REPL" },
    { "<leader>du", function() require("dapui").toggle() end, desc = "Toggle DAP UI" },
    { "<leader>dt", function() require("dap").terminate() end, desc = "Terminate" },
    { "<leader>dn", function() require("dap-python").test_method() end, desc = "Debug test method" },
    { "<leader>df", function() require("dap-python").test_class() end, desc = "Debug test class" },
    { "<F5>", function() require("dap").continue() end, desc = "Continue" },
    { "<F10>", function() require("dap").step_over() end, desc = "Step over" },
    { "<F11>", function() require("dap").step_into() end, desc = "Step into" },
    { "<F12>", function() require("dap").step_out() end, desc = "Step out" },
  },
  config = function()
    local dap = require("dap")
    local dapui = require("dapui")
    dapui.setup()
    require("nvim-dap-virtual-text").setup({})

    -- debugpy launched with the project's uv venv python.
    local py = require("config.python")
    require("dap-python").setup(py.python())
    require("dap-python").resolve_python = function()
      return py.python()
    end

    -- Native adapters — registered for every debugger that is installed, under
    -- the names config/cc.lua's debugger() returns as a config `type`. All are
    -- plain stdio ("executable") adapters: the Command Line Tools' lldb-dap has
    -- no --port flag, so the `type = "server"` recipes found online can't work.
    local cc = require("config.cc")
    local lldb = cc.lldb_dap()
    if lldb then
      dap.adapters.lldb = { type = "executable", command = lldb, name = "lldb" }
    end
    local codelldb = cc.codelldb()
    if codelldb then
      dap.adapters.codelldb = { type = "executable", command = codelldb, name = "codelldb" }
    end
    local gdb = cc.gdb_dap()
    if gdb then
      -- gdb < 16 starts the program the moment it handles `launch` (its
      -- configurationDone is a no-op), and nvim-dap always sends `launch` before
      -- `setBreakpoints` — so every breakpoint arrived after the program had
      -- already run to completion. (stopAtBeginningOfMainSubprogram doesn't
      -- help: gdb only resolves it for languages that mark their main, not
      -- C/C++.) A pending temporary breakpoint at `main` holds the program until
      -- the real ones are inserted; the listener below continues past it.
      local gdb_args = {
        "--interpreter=dap",
        "--eval-command",
        "set print pretty on",
        "--eval-command",
        "set breakpoint pending on",
        "--eval-command",
        "tbreak main",
      }
      -- That tbreak is breakpoint #1 of a fresh gdb. A first stop that hit
      -- *only* #1 is ours → continue. If a user breakpoint sits on the same
      -- line, its id is in hitBreakpointIds too and the session stays stopped.
      dap.listeners.before.event_stopped["cute_gdb_entry"] = function(session, body)
        local kind = session.config and session.config.type
        if (kind ~= "gdb" and kind ~= "rust-gdb") or session.cute_entry_done then
          return
        end
        session.cute_entry_done = true
        local ids = body.hitBreakpointIds or {}
        if #ids == 1 and ids[1] == 1 then
          session:request("continue", { threadId = body.threadId }, function() end)
        end
      end
      dap.adapters.gdb = { type = "executable", command = gdb, args = gdb_args, name = "gdb" }
      -- rust-gdb (ships with every rustup toolchain) is gdb plus the Rust
      -- pretty-printers; config/rust.lua picks it for Rust programs.
      local rust_gdb = vim.fn.exepath("rust-gdb")
      if rust_gdb ~= "" then
        dap.adapters["rust-gdb"] = { type = "executable", command = rust_gdb, args = gdb_args, name = "rust-gdb" }
      end
    end

    -- `<leader>dc` with no session asks for a program. <leader>dR (build, then
    -- launch the right binary) is the usual way in; these are the manual path.
    local function ask_program(default_dir)
      return function()
        return vim.fn.input("Path to executable: ", default_dir(), "file")
      end
    end
    local cwd_slash = function()
      return vim.fn.getcwd() .. "/"
    end
    local c_cfg = cc.dap_launch_config("x", "${workspaceFolder}")
    if c_cfg then
      c_cfg.name = "Launch (" .. c_cfg.type .. ")"
      c_cfg.program = ask_program(cwd_slash)
      for _, ft in ipairs({ "c", "cpp", "objc", "objcpp", "cuda" }) do
        dap.configurations[ft] = { c_cfg }
      end
      -- macOS: breakpoints need DWARF, which macOS keeps *outside* the
      -- executable in a sibling .dSYM (one-step `clang++ -g` builds one
      -- automatically). Delete it and breakpoints silently never bind.
    end
    local rust_cfg = require("config.rust").dap_config("x", "${workspaceFolder}")
    if rust_cfg then
      rust_cfg.name = "Launch (" .. rust_cfg.type .. ")"
      rust_cfg.program = ask_program(function()
        return (vim.fs.root(0, { "Cargo.toml" }) or vim.fn.getcwd()) .. "/target/debug/"
      end)
      dap.configurations.rust = { rust_cfg }
    end

    -- Auto open/close the UI around sessions.
    dap.listeners.before.attach.dapui_config = function() dapui.open() end
    dap.listeners.before.launch.dapui_config = function() dapui.open() end
    dap.listeners.before.event_terminated.dapui_config = function() dapui.close() end
    dap.listeners.before.event_exited.dapui_config = function() dapui.close() end

    -- Signs (colors from the cute theme).
    vim.fn.sign_define("DapBreakpoint", { text = "●", texthl = "DapBreakpoint" })
    vim.fn.sign_define("DapBreakpointCondition", { text = "◆", texthl = "DapBreakpointCondition" })
    vim.fn.sign_define("DapLogPoint", { text = "◆", texthl = "DapLogPoint" })
    vim.fn.sign_define("DapStopped", { text = "▶", texthl = "DapStopped", linehl = "DapStoppedLine" })
  end,
}
