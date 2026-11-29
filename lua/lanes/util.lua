local M = {}

local strwidth = vim.api.nvim_strwidth

---@param s string
---@return integer
function M.width(s)
  return strwidth(s)
end

--- Truncate `s` so it fits in `max` display cells, appending `…` when cut.
---@param s string
---@param max integer
---@return string
function M.truncate(s, max)
  if max <= 0 then
    return ""
  end
  if strwidth(s) <= max then
    return s
  end
  local out, w = {}, 0
  for _, ch in ipairs(vim.fn.split(s, [[\zs]])) do
    local cw = strwidth(ch)
    if w + cw > max - 1 then
      break
    end
    out[#out + 1] = ch
    w = w + cw
  end
  return table.concat(out) .. "…"
end

--- Pad `s` with spaces up to `width` display cells.
---@param s string
---@param width integer
---@param align? "left"|"right"|"center"
function M.pad(s, width, align)
  local gap = width - strwidth(s)
  if gap <= 0 then
    return s
  end
  if align == "right" then
    return string.rep(" ", gap) .. s
  elseif align == "center" then
    local l = math.floor(gap / 2)
    return string.rep(" ", l) .. s .. string.rep(" ", gap - l)
  end
  return s .. string.rep(" ", gap)
end

--- Word-wrap `text` into lines of at most `width` display cells.
---@param text string
---@param width integer
---@param max_lines? integer when set, the last kept line ends with `…`
---@return string[]
function M.wrap(text, width, max_lines)
  local lines = {}
  width = math.max(width, 4)
  for _, para in ipairs(vim.split(text or "", "\n", { plain = true })) do
    local cur = ""
    for word in para:gmatch("%S+") do
      while strwidth(word) > width do
        if cur ~= "" then
          lines[#lines + 1] = cur
          cur = ""
        end
        local head = M.truncate(word, width + 1):gsub("…$", "")
        lines[#lines + 1] = head
        word = word:sub(#head + 1)
      end
      if cur == "" then
        cur = word
      elseif strwidth(cur) + 1 + strwidth(word) <= width then
        cur = cur .. " " .. word
      else
        lines[#lines + 1] = cur
        cur = word
      end
    end
    lines[#lines + 1] = cur
  end
  if max_lines and #lines > max_lines then
    local kept = vim.list_slice(lines, 1, max_lines)
    local last = kept[max_lines]
    if strwidth(last) + 1 <= width then
      kept[max_lines] = last .. "…"
    else
      kept[max_lines] = M.truncate(last, width)
    end
    return kept
  end
  return lines
end

---@param ms? number|string epoch milliseconds
---@return string
function M.relative_time(ms, now)
  ms = tonumber(ms)
  if not ms then
    return ""
  end
  now = now or os.time()
  local diff = now - math.floor(ms / 1000)
  if diff < 60 then
    return "now"
  elseif diff < 3600 then
    return math.floor(diff / 60) .. "m ago"
  elseif diff < 86400 then
    return math.floor(diff / 3600) .. "h ago"
  elseif diff < 86400 * 30 then
    return math.floor(diff / 86400) .. "d ago"
  end
  return os.date("%d %b %Y", math.floor(ms / 1000)) --[[@as string]]
end

---@param ms? number|string
---@return string
function M.short_date(ms)
  ms = tonumber(ms)
  if not ms then
    return ""
  end
  local t = math.floor(ms / 1000)
  local fmt = os.date("%Y", t) == os.date("%Y") and "%d %b" or "%d %b %y"
  return os.date(fmt, t) --[[@as string]]
end

---@param ms? number|string
function M.is_overdue(ms)
  ms = tonumber(ms)
  return ms ~= nil and ms / 1000 < os.time()
end

---@param name? string
---@return string
function M.first_name(name)
  if not name or name == "" then
    return "?"
  end
  return (name:match("^(%S+)") or name)
end

--- Builds a line out of `{ text, hl }` chunks, tracking byte columns for highlights.
---@class lanes.Line
---@field text string
---@field hls { [1]: integer, [2]: integer, [3]: string, [4]?: integer }[] start, end, group, priority
local Line = {}
Line.__index = Line

---@return lanes.Line
function M.line()
  return setmetatable({ text = "", hls = {} }, Line)
end

---@param text string
---@param hl? string
---@param priority? integer
---@return lanes.Line
function Line:add(text, hl, priority)
  if text == "" then
    return self
  end
  local start = #self.text
  self.text = self.text .. text
  if hl then
    self.hls[#self.hls + 1] = { start, #self.text, hl, priority }
  end
  return self
end

--- Highlight a byte range already in the line (e.g. a background under text).
---@param from integer
---@param to integer
---@param hl string
---@param priority? integer
---@return lanes.Line
function Line:mark(from, to, hl, priority)
  self.hls[#self.hls + 1] = { from, to, hl, priority }
  return self
end

--- Append another line's text and highlights.
---@param other lanes.Line
---@return lanes.Line
function Line:append(other)
  local offset = #self.text
  self.text = self.text .. other.text
  for _, h in ipairs(other.hls) do
    self.hls[#self.hls + 1] = { h[1] + offset, h[2] + offset, h[3], h[4] }
  end
  return self
end

---@return integer
function Line:width()
  return strwidth(self.text)
end

--- Write lines into a buffer and apply their highlights.
---@param buf integer
---@param ns integer
---@param lines lanes.Line[]
---@param line_hls? table<integer, string> 0-based row -> line highlight group
function M.render(buf, ns, lines, line_hls)
  local text = {}
  for i, l in ipairs(lines) do
    text[i] = l.text
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for row, l in ipairs(lines) do
    for _, h in ipairs(l.hls) do
      vim.api.nvim_buf_set_extmark(buf, ns, row - 1, h[1], { end_col = h[2], hl_group = h[3], priority = h[4] or 120 })
    end
  end
  for row, group in pairs(line_hls or {}) do
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { line_hl_group = group, priority = 50 })
  end
end

---@param msg string
---@param level? integer
function M.notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "lanes" })
end

---@param win? integer
function M.win_valid(win)
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

---@param buf? integer
function M.buf_valid(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

--- Resolve a size given either as a fraction (<= 1) or as an absolute value.
---@param value number
---@param total integer
function M.size(value, total)
  if value <= 1 then
    return math.floor(total * value)
  end
  return math.min(math.floor(value), total)
end

return M
