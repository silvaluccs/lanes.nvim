local M = {}

M.ns = vim.api.nvim_create_namespace("lanes")

local cache = {}

---@param name string
---@return integer? rgb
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

---@param hex string
---@return integer?
function M.parse(hex)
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
---@return boolean
function M.is_light(c)
  local r, g, b = split(c)
  return (0.299 * r + 0.587 * g + 0.114 * b) > 150
end

local function bg()
  return get("NormalFloat", "bg") or get("Normal", "bg")
end

local function fg()
  return get("NormalFloat", "fg") or get("Normal", "fg") or 0xc0caf5
end

--- Highlight group with `hex` as foreground.
---@param hex? string
---@param fallback string
function M.fg(hex, fallback)
  local c = M.parse(hex)
  if not c then
    return fallback
  end
  local name = ("LanesFg%06x"):format(c)
  if not cache[name] then
    vim.api.nvim_set_hl(0, name, { fg = c, bold = true })
    cache[name] = true
  end
  return name
end

--- "Pill" highlight: `hex` as background with a readable foreground.
---@param hex? string
---@param fallback string
function M.pill(hex, fallback)
  local c = M.parse(hex)
  if not c then
    return fallback
  end
  local name = ("LanesPill%06x"):format(c)
  if not cache[name] then
    vim.api.nvim_set_hl(0, name, { bg = c, fg = M.is_light(c) and 0x1a1b26 or 0xffffff, bold = true })
    cache[name] = true
  end
  return name
end

--- Softer pill used for tags: tinted background, colored text.
---@param hex? string
---@param fallback string
function M.tag(hex, fallback)
  local c, base = M.parse(hex), bg()
  if not c or not base then
    return M.pill(hex, fallback)
  end
  local name = ("LanesTag%06x"):format(c)
  if not cache[name] then
    local text = M.blend(c, M.is_light(base) and 0x000000 or 0xffffff, 0.35)
    vim.api.nvim_set_hl(0, name, { bg = M.blend(base, c, 0.28), fg = text })
    cache[name] = true
  end
  return name
end

function M.setup()
  cache = {}
  local base, text = bg(), fg()
  local accent = get("Function", "fg") or get("Special", "fg") or 0x7aa2f7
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
  set("LanesOverdue", { link = "DiagnosticError" })
  set("LanesError", { link = "DiagnosticError" })
  set("LanesWarn", { link = "DiagnosticWarn" })
  set("LanesKey", { link = "Special" })
  set("LanesAuthor", { fg = accent, bold = true })
  set("LanesSelectedBar", { fg = accent, bold = true })
  set("LanesHiddenCursor", { blend = 100, nocombine = true })
  if base then
    local lift = M.is_light(base) and 0x000000 or 0xffffff
    set("LanesCard", { bg = M.blend(base, lift, 0.05) })
    set("LanesCardSelected", { bg = M.blend(base, accent, 0.20) })
    set("LanesCardCut", { bg = M.blend(base, get("DiagnosticWarn", "fg") or 0xe0af68, 0.18), italic = true })
    set("LanesBubble", { bg = M.blend(base, lift, 0.07) })
    set("LanesBubbleMine", { bg = M.blend(base, accent, 0.25) })
    set("LanesBackdrop", { bg = 0x000000 })
  else
    set("LanesCard", { link = "CursorLine" })
    set("LanesCardSelected", { link = "Visual" })
    set("LanesCardCut", { link = "DiffChange" })
    set("LanesBubble", { link = "CursorLine" })
    set("LanesBubbleMine", { link = "Visual" })
    set("LanesBackdrop", { bg = 0x000000 })
  end
end

return M
