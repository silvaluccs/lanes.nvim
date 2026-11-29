--- Highlight groups. Everything is derived from the active colour scheme
--- (and from the colours of statuses / tags / users), so the board blends in
--- with any theme. Dynamic groups are created on demand and cached.
local M = {}

M.ns = vim.api.nvim_create_namespace("lanes")

local cache = {}

---@param name string
---@param attr "fg"|"bg"
---@return integer?
local function get(name, attr)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if ok and hl then
    return hl[attr]
  end
end

---@param c integer
local function split(c)
  return bit.rshift(c, 16), bit.band(bit.rshift(c, 8), 0xff), bit.band(c, 0xff)
end

---@param hex any
---@return integer?
function M.parse(hex)
  if type(hex) == "number" then
    return hex
  end
  if type(hex) ~= "string" then
    return nil
  end
  hex = hex:gsub("^#", "")
  if #hex == 3 then
    hex = hex:gsub(".", "%0%0")
  end
  return #hex == 6 and tonumber(hex, 16) or nil
end

--- Blend `a` towards `b` by `alpha` (0..1).
---@param a integer
---@param b integer
---@param alpha number
function M.blend(a, b, alpha)
  local ar, ag, ab = split(a)
  local br, bg, bb = split(b)
  local function mix(x, y)
    return math.floor(x + (y - x) * alpha + 0.5)
  end
  return mix(ar, br) * 65536 + mix(ag, bg) * 256 + mix(ab, bb)
end

---@param c integer
function M.is_light(c)
  local r, g, b = split(c)
  return (0.299 * r + 0.587 * g + 0.114 * b) > 150
end

--- Background of floating windows (falls back to a dark grey for transparent themes).
function M.base()
  return get("NormalFloat", "bg") or get("Normal", "bg") or 0x1e1e2e
end

function M.text()
  return get("NormalFloat", "fg") or get("Normal", "fg") or 0xc0caf5
end

function M.accent()
  return get("Function", "fg") or get("Special", "fg") or 0x7aa2f7
end

--- Background of the board surface (behind the columns).
function M.surface()
  local base = M.base()
  return M.blend(base, 0x000000, M.is_light(base) and 0.03 or 0.12)
end

function M.muted()
  return get("Comment", "fg") or M.blend(M.text(), M.base(), 0.45)
end

--- Readable text colour on top of `bg`.
---@param bg integer
function M.contrast(bg)
  return M.is_light(bg) and 0x1a1b26 or 0xffffff
end

--- Create (once) and return a highlight group for `spec`.
---@param spec { fg?: integer, bg?: integer, bold?: boolean, italic?: boolean }
---@return string
function M.make(spec)
  local name = ("Lanes_%s_%s_%s%s"):format(
    spec.fg and ("%06x"):format(spec.fg) or "x",
    spec.bg and ("%06x"):format(spec.bg) or "x",
    spec.bold and "b" or "",
    spec.italic and "i" or ""
  )
  if not cache[name] then
    vim.api.nvim_set_hl(0, name, { fg = spec.fg, bg = spec.bg, bold = spec.bold, italic = spec.italic })
    cache[name] = true
  end
  return name
end

--- Foreground group for a hex colour, or `fallback`.
---@param hex? string
---@param fallback string
function M.fg(hex, fallback)
  local c = M.parse(hex)
  return c and M.make({ fg = c, bold = true }) or fallback
end

--- Solid "pill" (status badges in the task view).
---@param hex? string
---@param fallback string
function M.pill(hex, fallback)
  local c = M.parse(hex)
  return c and M.make({ bg = c, fg = M.contrast(c), bold = true }) or fallback
end

--- Kept for compatibility: tinted tag on the float background.
---@param hex? string
---@param fallback string
function M.tag(hex, fallback)
  local c = M.parse(hex)
  if not c then
    return fallback
  end
  local base = M.base()
  return M.make({ bg = M.blend(base, c, 0.28), fg = M.blend(c, M.is_light(base) and 0 or 0xffffff, 0.35) })
end

--- Groups for a rounded "bubble" drawn on top of `surface`:
--- `cap` for the half circles, `body` for the text.
---@param color integer|string|nil
---@param surface integer
---@param opts? { soft?: boolean }
---@return { cap: string, body: string }
function M.bubble(color, surface, opts)
  local c = M.parse(color) or M.muted()
  if opts and opts.soft then
    -- tinted body, coloured text: quieter, used for tags
    local body = M.blend(surface, c, 0.30)
    local fg = M.blend(c, M.is_light(surface) and 0x000000 or 0xffffff, 0.45)
    return { cap = M.make({ fg = body, bg = surface }), body = M.make({ fg = fg, bg = body }) }
  end
  return { cap = M.make({ fg = c, bg = surface }), body = M.make({ fg = M.contrast(c), bg = c, bold = true }) }
end

--- Append a rounded bubble (` text `) to `line`.
---@param line lanes.Line
---@param text string
---@param color integer|string|nil
---@param surface integer background the bubble sits on
---@param opts? { soft?: boolean }
---@return lanes.Line
function M.add_bubble(line, text, color, surface, opts)
  local icons = require("lanes.config").ui.icons
  local g = M.bubble(color, surface, opts)
  return line:add(icons.pill_left, g.cap):add(text, g.body):add(icons.pill_right, g.cap)
end

---@class lanes.ColumnPalette
---@field color integer
---@field bg integer column background
---@field card integer card background
---@field selected integer selected card background
---@field normal string column window Normal
---@field border string column border
---@field border_active string column border when focused
---@field card_bg string
---@field card_border string
---@field sel_bg string
---@field sel_border string
---@field cut_border string
---@field count string
---@field muted string muted text on the column background
---@field label string card id on the border
---@field label_sel string card id on the border, selected card

--- Palette for a column, tinted by its status colour (like the web app).
--- The focused column gets a slightly stronger tint.
---@param hex? string
---@param active? boolean
---@return lanes.ColumnPalette
function M.column(hex, active)
  local base, text, accent = M.base(), M.text(), M.accent()
  local light = M.is_light(base)
  local c = M.parse(hex) or M.muted()
  local key = ("column%06x%s"):format(c, active and "a" or "")
  if cache[key] then
    return cache[key]
  end
  local lift = light and 0x000000 or 0xffffff
  local bg = M.blend(base, c, (light and 0.05 or 0.06) + (active and 0.04 or 0))
  local card = M.blend(bg, lift, light and 0.05 or 0.07)
  local selected = M.blend(card, accent, 0.14)
  local warn = get("DiagnosticWarn", "fg") or 0xe0af68
  local p = {
    color = c,
    bg = bg,
    card = card,
    selected = selected,
    normal = M.make({ fg = text, bg = bg }),
    border = M.make({ fg = bg, bg = bg }),
    border_active = M.make({ fg = bg, bg = bg }),
    card_bg = M.make({ bg = card }),
    card_border = M.make({ fg = M.blend(bg, text, 0.16), bg = bg }),
    sel_bg = M.make({ bg = selected }),
    sel_border = M.make({ fg = accent, bg = bg, bold = true }),
    cut_border = M.make({ fg = warn, bg = bg, bold = true }),
    count = M.make({ fg = M.blend(c, text, 0.4), bg = bg, bold = true }),
    muted = M.make({ fg = M.muted(), bg = bg }),
    label = M.make({ fg = M.blend(bg, text, 0.45), bg = bg }),
    label_sel = M.make({ fg = accent, bg = bg, bold = true }),
  }
  cache[key] = p
  return p
end

function M.setup()
  cache = {}
  local base, text, accent = M.base(), M.text(), M.accent()
  local light = M.is_light(base)
  local lift = light and 0x000000 or 0xffffff
  local function set(name, val)
    val.default = true
    vim.api.nvim_set_hl(0, name, val)
  end

  set("LanesNormal", { link = "NormalFloat" })
  set("LanesBorder", { link = "FloatBorder" })
  set("LanesBorderActive", { fg = accent, bold = true })
  set("LanesTitle", { link = "FloatTitle" })
  set("LanesMuted", { link = "Comment" })
  set("LanesAccent", { fg = accent, bold = true })
  set("LanesCardTitle", { fg = text, bold = true })
  set("LanesCount", { link = "Comment" })
  set("LanesOverdue", { fg = get("DiagnosticError", "fg") or 0xf7768e, bold = true })
  set("LanesError", { link = "DiagnosticError" })
  set("LanesWarn", { link = "DiagnosticWarn" })
  set("LanesKey", { fg = accent, bold = true })
  set("LanesAuthor", { fg = accent, bold = true })
  set("LanesSelectedBar", { fg = accent, bold = true })
  set("LanesHiddenCursor", { blend = 100, nocombine = true })
  set("LanesSurface", { bg = M.surface() })
  set("LanesHeader", { fg = text, bg = M.surface() })
  set("LanesCard", { bg = M.blend(base, lift, 0.05) })
  set("LanesCardSelected", { bg = M.blend(base, accent, 0.20) })
  set("LanesCardCut", { bg = M.blend(base, get("DiagnosticWarn", "fg") or 0xe0af68, 0.18), italic = true })
  set("LanesBubble", { bg = M.blend(base, lift, 0.07) })
  set("LanesBubbleMine", { bg = M.blend(base, accent, 0.25) })
  set("LanesBackdrop", { bg = 0x000000 })
end

return M
