local util = require("lanes.util")
local window = require("lanes.ui.window")
local hl = require("lanes.ui.highlights")

local M = {}

---@param title string
---@param spec table<string, lanes.KeySpec>
---@param descs table<string, string>
---@param order string[]
function M.open(title, spec, descs, order)
  local rows = {}
  local key_w = 0
  for _, action in ipairs(order) do
    local keys = spec[action]
    if keys then
      local text = table.concat(type(keys) == "table" and keys or { keys }, "  ")
      rows[#rows + 1] = { text, descs[action] or action }
      key_w = math.max(key_w, util.width(text))
    end
  end
  local lines, width = {}, 0
  for _, r in ipairs(rows) do
    local l = util.line():add("  "):add(util.pad(r[1], key_w), "LanesKey"):add("   "):add(r[2]):add("  ")
    lines[#lines + 1] = l
    width = math.max(width, l:width())
  end
  local buf = window.scratch({ filetype = "lanes_help" })
  util.render(buf, hl.ns, lines)
  local height = #lines
  local win = window.open(buf, {
    enter = true,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    width = width,
    height = height,
    border = require("lanes.config").ui.border,
    title = { { " " .. title .. " ", "LanesTitle" } },
    title_pos = "center",
    footer = { { " q to close ", "LanesMuted" } },
    footer_pos = "center",
    zindex = 80,
  }, { winhighlight = "NormalFloat:LanesNormal,FloatBorder:LanesBorderActive", cursorline = true })
  local function close()
    window.close(win)
    window.delete(buf)
  end
  for _, key in ipairs({ "q", "<Esc>", "?", "g?" }) do
    vim.keymap.set("n", key, close, { buffer = buf, nowait = true })
  end
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })
end

return M
