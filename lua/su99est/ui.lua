-- su99est.ui — the little "next" float in the lower-right corner. It never
-- takes focus, moves to the upper-right when it would cover the cursor, and
-- steps aside for any other float there (hover dock, cheatsheet, which-key,
-- completion menu).
local M = {}

local ns = vim.api.nvim_create_namespace("su99est_ui")
local view = { buf = nil, win = nil }

function M.hide()
  if view.win and vim.api.nvim_win_is_valid(view.win) then
    vim.api.nvim_win_close(view.win, true)
  end
  view.win = nil
end

function M.visible()
  return view.win ~= nil and vim.api.nvim_win_is_valid(view.win)
end

local function overlaps(a, b)
  return a.row < b.row + b.h and b.row < a.row + a.h and a.col < b.col + b.w and b.col < a.col + a.w
end

local function crowded(rect)
  if vim.fn.pumvisible() == 1 then
    return true
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if w ~= view.win then
      local cfg = vim.api.nvim_win_get_config(w)
      if cfg.relative ~= "" and not cfg.hide then
        local pos = vim.api.nvim_win_get_position(w)
        local r = {
          row = pos[1],
          col = pos[2],
          h = vim.api.nvim_win_get_height(w) + 2,
          w = vim.api.nvim_win_get_width(w) + 2,
        }
        if overlaps(rect, r) then
          return true
        end
      end
    end
  end
  return false
end

--- "<Space>rr" → "␣rr"
function M.pretty(key)
  return (key:gsub("<Space>", "␣"))
end

---@param list { key: string, desc: string, llm?: boolean }[]
---@param opts { width: integer, title: string }
function M.show(list, opts)
  if #list == 0 then
    return M.hide()
  end
  local keyw = 0
  for _, s in ipairs(list) do
    keyw = math.max(keyw, vim.fn.strdisplaywidth(M.pretty(s.key)))
  end
  local lines, marks = {}, {}
  for i, s in ipairs(list) do
    local k = M.pretty(s.key)
    local room = opts.width - keyw - 5
    local desc = s.desc
    if vim.fn.strdisplaywidth(desc) > room then
      desc = vim.fn.strcharpart(desc, 0, room - 1) .. "…"
    end
    local dot = s.llm and "✦" or " "
    local prefix = " " .. dot .. " "
    lines[i] = prefix .. k .. string.rep(" ", keyw - vim.fn.strdisplaywidth(k)) .. "  " .. desc .. " "
    marks[#marks + 1] = { i - 1, 1, #prefix - 1, "Su99estSpark" }
    marks[#marks + 1] = { i - 1, #prefix, #prefix + #k, i == 1 and "Su99estKeyTop" or "Su99estKey" }
  end
  local width = 0
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  local height = #lines

  local rect = { row = vim.o.lines - height - 4, col = vim.o.columns - width - 2, h = height + 2, w = width + 2 }
  local cur = { row = vim.fn.screenrow() - 1, col = vim.fn.screencol() - 1, h = 1, w = 1 }
  if overlaps(rect, cur) then
    rect.row = 1
  end
  if overlaps(rect, cur) or rect.row < 0 or rect.col < 0 or crowded(rect) then
    return M.hide()
  end

  if not (view.buf and vim.api.nvim_buf_is_valid(view.buf)) then
    view.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[view.buf].bufhidden = "hide"
  end
  vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(view.buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    pcall(vim.api.nvim_buf_set_extmark, view.buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end
  local cfg = {
    relative = "editor",
    row = rect.row,
    col = rect.col,
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = opts.title,
    title_pos = "right",
    focusable = false,
    zindex = 40, -- under completion menus, hover docks, which-key
  }
  if M.visible() then
    vim.api.nvim_win_set_config(view.win, cfg)
  else
    cfg.noautocmd = true
    view.win = vim.api.nvim_open_win(view.buf, false, cfg)
    vim.wo[view.win].winhighlight = "Normal:Su99estNormal,FloatBorder:Su99estBorder,FloatTitle:Su99estTitle"
  end
end

function M.highlights()
  local ok, cute = pcall(require, "cute")
  local p = ok and cute.palette or nil
  local set = vim.api.nvim_set_hl
  set(0, "Su99estNormal", { default = true, link = "NormalFloat" })
  if p then
    set(0, "Su99estBorder", { default = true, fg = p.pink_soft, bg = p.bg_dim })
    set(0, "Su99estTitle", { default = true, fg = p.pink, bg = p.bg_dim, bold = true })
    set(0, "Su99estKey", { default = true, fg = p.purple2, bold = true })
    set(0, "Su99estKeyTop", { default = true, fg = p.pink, bold = true })
    set(0, "Su99estSpark", { default = true, fg = p.rose })
  else
    set(0, "Su99estBorder", { default = true, link = "FloatBorder" })
    set(0, "Su99estTitle", { default = true, link = "FloatTitle" })
    set(0, "Su99estKey", { default = true, link = "Special" })
    set(0, "Su99estKeyTop", { default = true, link = "Title" })
    set(0, "Su99estSpark", { default = true, link = "Comment" })
  end
end

return M
