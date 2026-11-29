--- The board: one floating window per visible column, a header and a backdrop.
local config = require("lanes.config")
local util = require("lanes.util")
local hl = require("lanes.ui.highlights")
local window = require("lanes.ui.window")
local cache = require("lanes.cache")

local api = vim.api

local M = {}

---@type lanes.BoardView?
M.current = nil

M.descriptions = {
  close = "Close the board",
  cancel = "Cancel cut",
  down = "Next card",
  up = "Previous card",
  left = "Previous column",
  right = "Next column",
  first_card = "First card",
  last_card = "Last card",
  first_column = "First column",
  last_column = "Last column",
  open = "Open task (description + comments)",
  cut = "Cut card (then paste in another column)",
  paste = "Paste cut card here (changes status)",
  move_left = "Move card to previous status",
  move_right = "Move card to next status",
  set_status = "Pick a status for the card",
  filter = "Filter cards (title, tag, assignee)",
  mine = "Only my tasks",
  toggle_empty = "Show/hide empty columns",
  refresh = "Reload from server",
  browser = "Open task in the browser",
  yank_url = "Copy task URL",
  help = "Show keymaps",
}

M.order = {
  "down",
  "up",
  "left",
  "right",
  "first_card",
  "last_card",
  "first_column",
  "last_column",
  "open",
  "cut",
  "paste",
  "move_left",
  "move_right",
  "set_status",
  "filter",
  "mine",
  "toggle_empty",
  "refresh",
  "browser",
  "yank_url",
  "cancel",
  "close",
  "help",
}

---@class lanes.Column
---@field key string lowercase status name
---@field status lanes.Status
---@field tasks lanes.Task[] tasks after filters
---@field total integer tasks before filters
---@field buf integer
---@field cards { task: lanes.Task, first: integer, last: integer }[]
---@field sel_id? string selected task id

---@class lanes.BoardView
---@field provider lanes.Provider
---@field board? lanes.Board
---@field tasks lanes.Task[]
---@field columns lanes.Column[]
---@field bufs table<string, integer> column key -> buffer
---@field col integer active column (index into visible columns)
---@field offset integer first visible column - 1
---@field slots integer[] column windows
---@field me? lanes.User
---@field clip? string id of the task being moved (cut)
---@field filter? string
---@field mine boolean
---@field hide_empty boolean
---@field loading boolean
---@field error? string
---@field pending table<string, string> task id -> status being saved
---@field fetching boolean a request to the server is in flight
---@field synced_at? integer epoch seconds of the data on screen
local Board = {}
Board.__index = Board

local function key(name)
  return vim.fn.tolower(name or "")
end

---@param provider lanes.Provider
---@return lanes.BoardView
function M.open(provider)
  if M.current then
    M.current:close()
  end
  hl.setup()
  local self = setmetatable({
    provider = provider,
    tasks = {},
    columns = {},
    bufs = {},
    col = 1,
    offset = 0,
    slots = {},
    mine = false,
    hide_empty = config.ui.hide_empty,
    loading = true,
    fetching = false,
    pending = {},
  }, Board)
  M.current = self
  self:mount()
  self:load()
  return self
end

-- Layout ---------------------------------------------------------------------

function Board:layout()
  local ui = config.ui
  local total_h = vim.o.lines - vim.o.cmdheight - (vim.o.laststatus > 0 and 1 or 0)
  local width = util.size(ui.width, vim.o.columns)
  local height = math.max(util.size(ui.height, total_h), 8)
  local row = math.floor((total_h - height) / 2)
  local col = math.floor((vim.o.columns - width) / 2)
  local gap = 1
  local n = math.max(1, math.floor((width + gap) / (ui.column_width + 2 + gap)))
  local outer = math.floor((width + gap) / n) - gap
  return {
    row = row,
    col = col,
    width = width,
    height = height,
    n = n,
    gap = gap,
    outer = outer,
    inner = outer - 2,
    body_row = row + 2,
    body_height = height - 4, -- header (1) + spacer (1) + borders (2)
  }
end

function Board:mount()
  local L = self:layout()
  self.group = api.nvim_create_augroup("lanes.board", { clear = true })

  if config.ui.backdrop and config.ui.backdrop < 100 then
    self.backdrop_buf = window.scratch()
    self.backdrop_win = window.open(self.backdrop_buf, {
      row = 0,
      col = 0,
      width = vim.o.columns,
      height = vim.o.lines,
      focusable = false,
      zindex = 40,
      border = "none",
    }, { winhighlight = "Normal:LanesBackdrop,NormalFloat:LanesBackdrop", winblend = config.ui.backdrop })
  end

  -- Opaque surface behind header and columns, so the gaps between columns
  -- don't show what is under the (translucent) backdrop.
  self.surface_buf = window.scratch()
  local surface_wo = { winhighlight = "NormalFloat:LanesSurface" }
  self.surface_win = window.open(self.surface_buf, self:surface_config(L), surface_wo)

  self.header_buf = window.scratch({ filetype = "lanes_header" })
  self.header_win = window.open(self.header_buf, {
    row = L.row,
    col = L.col,
    width = L.width,
    height = 1,
    focusable = false,
    zindex = 45,
    border = "none",
  }, { winhighlight = "NormalFloat:LanesHeader" })
  self:render_header()

  -- Placeholder column while loading so focus stays inside the board.
  self:sync_windows()
  api.nvim_set_current_win(self.slots[1])
  self:update_cursor(true)

  api.nvim_create_autocmd("VimResized", {
    group = self.group,
    callback = function()
      self:resize()
    end,
  })
  api.nvim_create_autocmd("WinEnter", {
    group = self.group,
    callback = function()
      self:on_win_enter()
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = self.group,
    callback = function(ev)
      local win = tonumber(ev.match)
      if not self.syncing and vim.tbl_contains(self.slots, win) then
        vim.schedule(function()
          self:close()
        end)
      end
    end,
  })
  api.nvim_create_autocmd("ColorScheme", {
    group = self.group,
    callback = function()
      hl.setup()
      self:render()
    end,
  })
end

---@param L table layout
function Board:surface_config(L)
  return {
    relative = "editor",
    row = L.row,
    col = L.col,
    width = L.width,
    height = L.height,
    focusable = false,
    zindex = 44,
    border = "none",
  }
end

function Board:resize()
  if util.win_valid(self.backdrop_win) then
    api.nvim_win_set_config(self.backdrop_win, {
      relative = "editor",
      row = 0,
      col = 0,
      width = vim.o.columns,
      height = vim.o.lines,
    })
  end
  local L = self:layout()
  if util.win_valid(self.surface_win) then
    api.nvim_win_set_config(self.surface_win, self:surface_config(L))
  end
  if util.win_valid(self.header_win) then
    api.nvim_win_set_config(self.header_win, { relative = "editor", row = L.row, col = L.col, width = L.width })
  end
  self:render()
end

---@return lanes.Column[]
function Board:visible()
  -- While a card is being moved every column must be reachable.
  if not self.hide_empty or self.clip then
    return self.columns
  end
  local out = {}
  for _, c in ipairs(self.columns) do
    if #c.tasks > 0 then
      out[#out + 1] = c
    end
  end
  return out
end

---@return lanes.Column?
function Board:active_column()
  return self:visible()[self.col]
end

--- Run `fn` (which may change which columns are visible) keeping the active column.
---@param fn fun()
function Board:keep_active(fn)
  local column = self:active_column()
  fn()
  if column then
    for i, c in ipairs(self:visible()) do
      if c.key == column.key then
        self.col = i
      end
    end
  end
  self:render()
end

--- Make sure there is one window per visible slot, positioned and showing
--- the right column buffer.
function Board:sync_windows()
  local L = self:layout()
  local vis = self:visible()
  local count = math.max(1, math.min(L.n, #vis))
  self.col = math.max(1, math.min(self.col, math.max(#vis, 1)))
  self.offset = math.max(0, math.min(self.offset, #vis - count))
  if self.col <= self.offset then
    self.offset = self.col - 1
  elseif self.col > self.offset + count then
    self.offset = self.col - count
  end

  self.syncing = true
  while #self.slots > count do
    window.close(table.remove(self.slots))
  end
  local used = count * L.outer + (count - 1) * L.gap
  local start_col = L.col + math.floor((L.width - used) / 2)
  for i = 1, count do
    local column = vis[self.offset + i]
    local buf = column and column.buf or self:placeholder_buf()
    local active = column ~= nil and (self.offset + i) == self.col
    local cfg = {
      relative = "editor",
      row = L.body_row,
      col = start_col + (i - 1) * (L.outer + L.gap),
      width = L.inner,
      height = L.body_height,
      border = "solid",
      title = self:column_title(column, active),
      title_pos = "left",
      footer = self:column_footer(column, active),
      -- (columns are borderless tinted panels; cards carry the borders)
      footer_pos = "right",
      zindex = 45,
    }
    local win = self.slots[i]
    if not util.win_valid(win) then
      win = window.open(buf, cfg)
      self.slots[i] = win
    else
      if api.nvim_win_get_buf(win) ~= buf then
        api.nvim_win_set_buf(win, buf)
        window.set_wo(win, window.float_wo)
      end
      api.nvim_win_set_config(win, cfg)
    end
    local pal = hl.column(column and column.status.color, active)
    local border = active and pal.border_active or pal.border
    window.set_wo(win, {
      winhighlight = ("NormalFloat:%s,FloatBorder:%s,FloatTitle:%s,FloatFooter:%s,EndOfBuffer:%s"):format(
        pal.normal,
        border,
        pal.border,
        pal.border,
        pal.normal
      ),
    })
  end
  self.syncing = false
end

function Board:placeholder_buf()
  if not util.buf_valid(self.placeholder) then
    self.placeholder = window.scratch({ filetype = "lanes_board" })
    self:map_keys(self.placeholder)
  end
  local L = self:layout()
  local msg = "No columns"
  if self.error then
    msg = config.ui.icons.error .. " " .. self.error
  elseif self.loading then
    msg = config.ui.icons.loading .. " Loading…"
  end
  local group = self.error and "LanesError" or "LanesMuted"
  local lines = { util.line(), util.line():add(util.pad(msg, L.inner, "center"), group) }
  util.render(self.placeholder, hl.ns, lines)
  return self.placeholder
end

---@param column? lanes.Column
---@param active? boolean
function Board:column_title(column, active)
  local icons = config.ui.icons
  local pal = hl.column(column and column.status.color, active)
  if not column then
    return { { " " }, { " " .. icons.app .. " lanes ", pal.count } }
  end
  local name = vim.fn.toupper(column.status.name)
  local b = hl.bubble(pal.color, pal.bg)
  local count = #column.tasks == column.total and tostring(column.total) or (#column.tasks .. "/" .. column.total)
  return {
    { " ", pal.border },
    { icons.pill_left, b.cap },
    { " " .. icons.column .. " " .. name .. " ", b.body },
    { icons.pill_right, b.cap },
    { " " .. count .. " ", pal.count },
  }
end

---@param column? lanes.Column
---@param active boolean
function Board:column_footer(column, active)
  if not column or not active or #column.tasks == 0 then
    return ""
  end
  local idx = 1
  for i, c in ipairs(column.cards) do
    if c.task.id == column.sel_id then
      idx = i
    end
  end
  return { { (" %d/%d "):format(idx, #column.tasks), hl.column(column.status.color, true).count } }
end

-- Data ------------------------------------------------------------------------

---@return string?
function Board:cache_key()
  return self.provider.cache_key and self.provider:cache_key() or nil
end

function Board:save_cache()
  if self.board then
    cache.set(self:cache_key(), { board = self.board, tasks = self.tasks, me = self.me })
  end
end

--- Load the board. Cached data is shown at once; the server is queried
--- in the background unless the cache is fresher than `cache.ttl`.
---@param opts? { force?: boolean }
function Board:load(opts)
  opts = opts or {}
  if not opts.force and not self.board then
    local entry = cache.get(self:cache_key())
    if entry and entry.data.board and entry.data.tasks then
      local data = vim.deepcopy(entry.data)
      self.board, self.tasks, self.me = data.board, data.tasks, self.me or data.me
      self.synced_at = entry.time
      self.loading = false
      self:rebuild()
      if cache.fresh(entry) then
        return
      end
    end
  end
  if self.fetching then
    return
  end
  self.fetching = true
  self.loading = self.board == nil
  self.error = nil
  self:render_header()

  local board, tasks, failed
  local function done()
    if failed or not (board and tasks) then
      return
    end
    self.fetching, self.loading = false, false
    -- Moves still being saved win over what the server returned.
    for _, t in ipairs(tasks) do
      if self.pending[t.id] then
        t.status = self.pending[t.id]
      end
    end
    self.board, self.tasks = board, tasks
    self.synced_at = os.time()
    self:save_cache()
    self:rebuild()
  end
  local function fail(err)
    if failed then
      return
    end
    failed = true
    self.fetching, self.loading = false, false
    if self.board then
      util.notify("Could not refresh, showing cached data: " .. err, vim.log.levels.WARN)
    else
      self.error = err
      util.notify("Failed to load board: " .. err, vim.log.levels.ERROR)
    end
    self:render()
  end
  self.provider:get_board(function(err, res)
    if not self:alive() then
      return
    end
    if err then
      return fail(err)
    end
    board = res
    done()
  end)
  self.provider:get_tasks(function(err, res)
    if not self:alive() then
      return
    end
    if err then
      return fail(err)
    end
    tasks = res
    done()
  end)
  if not self.me then
    self.provider:get_me(function(err, me)
      if not err and self:alive() then
        self.me = me
        self:save_cache()
        self:render_header()
      end
    end)
  end
end

function Board:alive()
  return M.current == self and util.win_valid(self.header_win)
end

---@param task lanes.Task
function Board:matches(task)
  if self.mine then
    local mine = false
    for _, a in ipairs(task.assignees) do
      if self.me and a.id == self.me.id then
        mine = true
      end
    end
    if not mine then
      return false
    end
  end
  if self.filter and self.filter ~= "" then
    local hay = { task.name, task.custom_id or "", task.id }
    for _, t in ipairs(task.tags) do
      hay[#hay + 1] = t.name
    end
    for _, a in ipairs(task.assignees) do
      hay[#hay + 1] = a.name
    end
    return key(table.concat(hay, " ")):find(key(self.filter), 1, true) ~= nil
  end
  return true
end

--- Re-group tasks into columns (keeps selection) and redraw.
function Board:rebuild()
  if not self.board then
    return self:render()
  end
  local active = self:active_column()
  local active_key = active and active.key
  local prev = {}
  for _, c in ipairs(self.columns) do
    prev[c.key] = c
  end

  local columns, by_key = {}, {}
  local function column(status)
    local k = key(status.name)
    if not by_key[k] then
      local old = prev[k]
      local buf = self.bufs[k]
      if not util.buf_valid(buf) then
        buf = window.scratch({ filetype = "lanes_board" })
        self.bufs[k] = buf
        self:map_keys(buf)
      end
      by_key[k] = {
        key = k,
        status = status,
        tasks = {},
        total = 0,
        buf = buf,
        cards = {},
        sel_id = old and old.sel_id,
      }
      columns[#columns + 1] = by_key[k]
    end
    return by_key[k]
  end
  for _, s in ipairs(self.board.statuses) do
    column(s)
  end
  for _, t in ipairs(self.tasks) do
    local c = by_key[key(t.status)] or column({ name = t.status })
    c.total = c.total + 1
    if self:matches(t) then
      c.tasks[#c.tasks + 1] = t
    end
  end
  self.columns = columns

  if active_key then
    for i, c in ipairs(self:visible()) do
      if c.key == active_key then
        self.col = i
      end
    end
  end
  self:render()
end

-- Rendering -------------------------------------------------------------------

---@param opts? { focus?: boolean } focus: grab focus even from a foreign window
function Board:render(opts)
  if not self:alive() then
    return
  end
  local vis = self:visible()
  self.col = math.max(1, math.min(self.col, math.max(#vis, 1)))
  for i, c in ipairs(vis) do
    self:render_column(c, i == self.col)
  end
  self:sync_windows()
  self:render_header()
  self:place_cursor(opts and opts.focus)
end

---@param s string
---@return string
local function initials(user)
  if user.initials and user.initials ~= "" then
    return vim.fn.toupper(user.initials)
  end
  local out = {}
  for word in (user.name or "?"):gmatch("%S+") do
    out[#out + 1] = vim.fn.strcharpart(word, 0, 1)
    if #out == 2 then
      break
    end
  end
  return vim.fn.toupper(table.concat(out))
end

--- Append a rounded bubble (` text `) to `line`.
---@param line lanes.Line
---@param text string
---@param groups { cap: string, body: string }
local function bubble(line, text, groups)
  local icons = config.ui.icons
  line:add(icons.pill_left, groups.cap):add(text, groups.body):add(icons.pill_right, groups.cap)
  return line
end

---@param text string
local function bubble_width(text)
  local icons = config.ui.icons
  return util.width(icons.pill_left) + util.width(text) + util.width(icons.pill_right)
end

--- Card body lines (without borders), each at most `width` cells wide.
---@param task lanes.Task
---@param width integer
---@param surface integer card background colour
---@return lanes.Line[]
function Board:card_body(task, width, surface)
  local icons = config.ui.icons
  local body = {}

  local title = task.name
  if self.clip == task.id then
    title = icons.cut .. " " .. title
  end
  if self.pending[task.id] then
    title = icons.loading .. " " .. title
  end
  for _, text in ipairs(util.wrap(title, width, config.ui.max_title_lines)) do
    body[#body + 1] = util.line():add(text, "LanesCardTitle")
  end

  -- meta: priority and due date on the left, avatars on the right
  local left, right = util.line(), util.line()
  if task.priority and task.priority.name then
    local name = task.priority.name:gsub("^%l", string.upper)
    left:add(icons.priority .. " " .. name, hl.fg(task.priority.color, "LanesMuted"))
  end
  if task.due then
    if left.text ~= "" then
      left:add("  ")
    end
    local group = util.is_overdue(task.due) and "LanesOverdue" or "LanesMuted"
    left:add(icons.due .. " " .. util.short_date(task.due), group)
  end
  local shown = math.min(#task.assignees, 2)
  for i = 1, shown do
    local a = task.assignees[i]
    if i > 1 then
      right:add(" ")
    end
    bubble(right, initials(a), hl.bubble(a.color, surface))
  end
  if #task.assignees > shown then
    right:add(" +" .. (#task.assignees - shown), "LanesMuted")
  end
  if left.text ~= "" or right.text ~= "" then
    local room = width - right:width() - (right.text ~= "" and 1 or 0)
    if left:width() > room then
      local cut = util.line():add(util.truncate(left.text, math.max(room, 0)), "LanesMuted")
      left = cut
    end
    local line = util.line():append(left)
    line:add(string.rep(" ", math.max(0, width - left:width() - right:width())))
    body[#body + 1] = line:append(right)
  end

  -- tags as soft bubbles
  if #task.tags > 0 then
    local line = util.line()
    for i, tag in ipairs(task.tags) do
      local text = " " .. tag.name .. " "
      local rest = #task.tags - i
      local reserve = rest > 0 and 4 or 0
      local need = bubble_width(text) + (i > 1 and 1 or 0)
      if line:width() + need + reserve > width then
        local room = width - line:width() - (i > 1 and 1 or 0) - reserve - bubble_width("")
        if room >= 4 then
          if i > 1 then
            line:add(" ")
          end
          bubble(line, util.truncate(text, room), hl.bubble(tag.bg, surface, { soft = true }))
        else
          rest = rest + 1
        end
        if rest > 0 then
          line:add(" +" .. rest, "LanesMuted")
        end
        break
      end
      if i > 1 then
        line:add(" ")
      end
      bubble(line, text, hl.bubble(tag.bg, surface, { soft = true }))
    end
    body[#body + 1] = line
  end
  return body
end

---@param column lanes.Column
---@param active boolean
function Board:render_column(column, active)
  local width = self:layout().inner
  local pal = hl.column(column.status.color, active)
  local icons = config.ui.icons
  local lines = { util.line() } -- breathing room under the column title
  column.cards = {}

  if #column.tasks == 0 then
    local msg = icons.empty .. "  " .. (self.filter and "No matches" or "No tasks")
    lines[2] = util.line():add(util.pad(msg, width, "center"), pal.muted)
    util.render(column.buf, hl.ns, lines)
    return
  end

  local found = false
  for _, t in ipairs(column.tasks) do
    if t.id == column.sel_id then
      found = true
    end
  end
  if not found then
    column.sel_id = column.tasks[1].id
  end

  local outer = width -- the window's "solid" border already gives margin
  local inner = outer - 4 -- "│ " … " │"
  local solid = { "╭", "─", "╮", "│", "╯", "─", "╰", "│" }
  local dashed = { "╭", "┄", "╮", "┆", "╯", "┄", "╰", "┆" }

  for _, task in ipairs(column.tasks) do
    local selected = active and task.id == column.sel_id
    local cut = self.clip == task.id
    local b = cut and dashed or solid
    local surface = selected and pal.selected or pal.card
    local bg = selected and pal.sel_bg or pal.card_bg
    local border = cut and pal.cut_border or selected and pal.sel_border or pal.card_border
    local first = #lines

    -- top border, with the task id embedded
    if #column.cards > 0 then
      lines[#lines + 1] = util.line() -- gap between cards
    end
    first = #lines
    local top = util.line():add(b[1] .. b[2], border)
    local label = task.custom_id or ""
    if label ~= "" and util.width(label) + 4 < outer then
      top:add(" " .. label .. " ", selected and pal.label_sel or pal.label)
    end
    top:add(string.rep(b[2], math.max(0, outer - top:width())), border):add(b[3], border)
    lines[#lines + 1] = top

    for _, content in ipairs(self:card_body(task, inner, surface)) do
      local l = util.line():add(b[4], border)
      local start = #l.text
      l:add(" "):append(content)
      l:add(string.rep(" ", math.max(0, inner - content:width())) .. " ")
      l:mark(start, #l.text, bg, 100)
      l:add(b[8], border)
      lines[#lines + 1] = l
    end

    lines[#lines + 1] = util.line():add(b[7] .. string.rep(b[6], outer - 2) .. b[5], border)
    column.cards[#column.cards + 1] = { task = task, first = first, last = #lines - 1 }
  end
  util.render(column.buf, hl.ns, lines)
end

function Board:render_header()
  if not util.win_valid(self.header_win) then
    return
  end
  local icons = config.ui.icons
  local width = api.nvim_win_get_width(self.header_win)
  local surface = hl.surface()
  local left = util.line():add(" ")
  bubble(left, " " .. icons.app .. " lanes ", hl.bubble(hl.accent(), surface))
  left:add("  "):add(self.board and self.board.name or "", "LanesCardTitle")
  if self.loading then
    left:add("   " .. icons.loading .. " loading…", "LanesMuted")
  elseif self.error then
    left:add("   " .. util.truncate(self.error, 60), "LanesError")
  else
    left:add(("   %d tasks"):format(#self.tasks), "LanesMuted")
    if self.fetching then
      left:add("   " .. icons.sync .. " syncing…", "LanesAccent")
    elseif self.synced_at then
      left:add("   " .. icons.sync .. " " .. util.relative_time(self.synced_at * 1000), "LanesMuted")
    end
  end
  local warn = vim.api.nvim_get_hl(0, { name = "DiagnosticWarn", link = false }).fg or 0xe0af68
  local function chip(text, color)
    left:add("  ")
    bubble(left, text, hl.bubble(color, surface, { soft = true }))
  end
  if self.filter and self.filter ~= "" then
    chip(" " .. icons.filter .. " " .. self.filter .. " ", warn)
  end
  if self.mine then
    chip(" " .. icons.mine .. " mine ", warn)
  end
  if self.clip then
    local task = self:find_task(self.clip)
    if task then
      chip(" " .. icons.cut .. " " .. util.truncate(task.name, 28) .. " → p to paste ", warn)
    end
  end
  if config.read_only then
    chip(" " .. icons.lock .. " read-only ", hl.muted())
  end

  local right = util.line()
  local vis = self:visible()
  if #vis > 0 then
    right:add(self.offset > 0 and (icons.left .. " ") or "  ", "LanesAccent")
    right:add(("%d/%d"):format(self.col, #vis), "LanesMuted")
    right:add(self.offset + #self.slots < #vis and (" " .. icons.right) or "  ", "LanesAccent")
    right:add("    ")
  end
  local hints = { { "x", "cut" }, { "p", "paste" }, { "⏎", "open" }, { "?", "help" }, { "q", "close" } }
  for i, h in ipairs(hints) do
    right:add(h[1], "LanesKey"):add(" " .. h[2], "LanesMuted")
    if i < #hints then
      right:add("  ")
    end
  end
  right:add(" ")

  local line = left
  local gap = width - left:width() - right:width()
  if gap > 0 then
    line:add(string.rep(" ", gap)):append(right)
  end
  util.render(self.header_buf, hl.ns, { line })
end

---@param win integer
function Board:is_slot(win)
  return vim.tbl_contains(self.slots, win)
end

--- Put the cursor on the selected card. Focus moves to the board only when it
--- already had it (or lost it to a regular window), unless `force` is set, so
--- the detail view or a picker never gets its focus stolen.
---@param force? boolean
function Board:place_cursor(force)
  local win = self.slots[self.col - self.offset]
  if not util.win_valid(win) then
    return
  end
  local column = self:active_column()
  if column and api.nvim_win_get_buf(win) == column.buf then
    for i, card in ipairs(column.cards) do
      if card.task.id == column.sel_id then
        local last = math.min(card.last + 2, api.nvim_buf_line_count(column.buf))
        api.nvim_win_set_cursor(win, { last, 0 })
        api.nvim_win_set_cursor(win, { card.first + 1, 0 })
        if i == 1 then
          api.nvim_win_call(win, function()
            vim.fn.winrestview({ topline = 1 })
          end)
        end
      end
    end
  end
  local cur = api.nvim_get_current_win()
  if cur == win then
    return
  end
  if force or self:is_slot(cur) or api.nvim_win_get_config(cur).relative == "" then
    self.moving_cursor = true
    api.nvim_set_current_win(win)
    self.moving_cursor = false
  end
end

-- Focus & navigation ---------------------------------------------------------

function Board:on_win_enter()
  if self.syncing then
    return
  end
  local win = api.nvim_get_current_win()
  local idx = nil
  for i, w in ipairs(self.slots) do
    if w == win then
      idx = i
    end
  end
  self:update_cursor(idx ~= nil)
  if idx then
    local target = self.offset + idx
    if target ~= self.col and not self.moving_cursor and target <= #self:visible() then
      self.col = target
      vim.schedule(function()
        self:render()
      end)
    end
    return
  end
  -- The board only closes with `q`: if focus lands on a regular window
  -- (<C-w>w, mouse…) bring it back. The task view handles itself.
  if api.nvim_win_get_config(win).relative == "" then
    vim.schedule(function()
      local cur = api.nvim_get_current_win()
      local detail_open = require("lanes.ui.detail").current ~= nil
      if self:alive() and not detail_open and api.nvim_win_get_config(cur).relative == "" then
        self:render({ focus = true })
      end
    end)
  end
end

---@param inside boolean
function Board:update_cursor(inside)
  if not config.ui.hide_cursor then
    return
  end
  if inside and not self.guicursor then
    self.guicursor = vim.o.guicursor
    vim.o.guicursor = "a:LanesHiddenCursor"
  elseif not inside and self.guicursor then
    vim.o.guicursor = self.guicursor
    self.guicursor = nil
  end
end

---@param idx integer
function Board:focus_column(idx)
  local vis = self:visible()
  if #vis == 0 then
    return
  end
  self.col = math.max(1, math.min(idx, #vis))
  self:render()
end

---@param delta integer
function Board:move_selection(delta)
  local column = self:active_column()
  if not column or #column.tasks == 0 then
    return
  end
  local idx = 1
  for i, t in ipairs(column.tasks) do
    if t.id == column.sel_id then
      idx = i
    end
  end
  idx = math.max(1, math.min(idx + delta, #column.tasks))
  column.sel_id = column.tasks[idx].id
  self:render_column(column, true)
  self:sync_windows()
  self:place_cursor()
end

---@return lanes.Task?
function Board:selected()
  local column = self:active_column()
  if not column then
    return nil
  end
  for _, t in ipairs(column.tasks) do
    if t.id == column.sel_id then
      return t
    end
  end
end

---@param id string
---@return lanes.Task?
function Board:find_task(id)
  for _, t in ipairs(self.tasks) do
    if t.id == id then
      return t
    end
  end
end

--- Select the column that holds `status` and the card `task_id`.
---@param opts? { focus?: boolean }
function Board:reveal(status, task_id, opts)
  for i, c in ipairs(self:visible()) do
    if c.key == key(status) then
      self.col = i
      c.sel_id = task_id or c.sel_id
    end
  end
  self:render(opts)
end

-- Actions ---------------------------------------------------------------------

---@param task lanes.Task
---@param status string
---@param opts? { follow?: boolean, focus?: boolean, on_done?: fun(err?: string) }
function Board:move(task, status, opts)
  opts = opts or {}
  if config.read_only then
    util.notify("read-only mode: status not changed", vim.log.levels.WARN)
    return opts.on_done and opts.on_done("read-only")
  end
  if key(task.status) == key(status) then
    return opts.on_done and opts.on_done()
  end
  local function apply()
    local old = task.status
    task.status = status
    -- Moved cards go to the top of their new column.
    for i, t in ipairs(self.tasks) do
      if t == task then
        table.remove(self.tasks, i)
        break
      end
    end
    table.insert(self.tasks, 1, task)
    self.pending[task.id] = status
    self:rebuild()
    if opts.follow ~= false then
      self:reveal(status, task.id, { focus = opts.focus })
    end
    self.provider:set_status(task.id, status, function(err)
      self.pending[task.id] = nil
      if err then
        task.status = old
        util.notify(("Could not move %q: %s"):format(task.name, err), vim.log.levels.ERROR)
      else
        util.notify(("%s → %s"):format(util.truncate(task.name, 50), vim.fn.toupper(status)))
        self:save_cache()
      end
      if self:alive() then
        self:rebuild()
      end
      if opts.on_done then
        opts.on_done(err)
      end
    end)
  end
  if config.confirm_move then
    vim.ui.select({ "Yes", "No" }, {
      prompt = ("Move %q to %s?"):format(util.truncate(task.name, 40), vim.fn.toupper(status)),
    }, function(choice)
      vim.schedule(function()
        if choice == "Yes" then
          opts.focus = opts.follow ~= false
          apply()
        else
          self:render({ focus = opts.follow ~= false })
        end
      end)
    end)
  else
    apply()
  end
end

---@param task lanes.Task
---@param cb fun(status: lanes.Status)
function Board:pick_status(task, cb)
  if not self.board then
    return
  end
  vim.ui.select(self.board.statuses, {
    prompt = "Move to",
    format_item = function(s)
      local name = vim.fn.toupper(s.name)
      return key(s.name) == key(task.status) and (name .. "  (current)") or name
    end,
  }, function(choice)
    vim.schedule(function()
      if choice then
        cb(choice)
      end
    end)
  end)
end

---@param delta integer
function Board:shift(delta)
  local task = self:selected()
  if not task or not self.board then
    return
  end
  local statuses = self.board.statuses
  for i, s in ipairs(statuses) do
    if key(s.name) == key(task.status) then
      local target = statuses[i + delta]
      if target then
        self:move(task, target.name)
      end
      return
    end
  end
end

function Board:cut()
  local task = self:selected()
  if not task then
    return
  end
  if config.read_only then
    return util.notify("read-only mode: moving is disabled", vim.log.levels.WARN)
  end
  self:keep_active(function()
    self.clip = self.clip ~= task.id and task.id or nil
  end)
end

function Board:paste()
  if not self.clip then
    return util.notify("Nothing to paste: cut a card first (x)", vim.log.levels.WARN)
  end
  local task = self:find_task(self.clip)
  local column = self:active_column()
  self:keep_active(function()
    self.clip = nil
  end)
  if task and column and key(task.status) ~= column.key then
    self:move(task, column.status.name)
  end
end

function Board:cancel()
  if self.clip then
    self:keep_active(function()
      self.clip = nil
    end)
  end
end

function Board:open_detail()
  local task = self:selected()
  if task then
    require("lanes.ui.detail").open(self, task)
  end
end

function Board:prompt_filter()
  vim.ui.input({ prompt = "Filter: ", default = self.filter or "" }, function(input)
    vim.schedule(function()
      if input ~= nil then
        self.filter = vim.trim(input) ~= "" and vim.trim(input) or nil
        self:rebuild()
      end
      self:render({ focus = true })
    end)
  end)
end

function Board:toggle_mine()
  if not self.me then
    return util.notify("Current user not loaded yet", vim.log.levels.WARN)
  end
  self.mine = not self.mine
  self:rebuild()
end

function Board:toggle_empty()
  self:keep_active(function()
    self.hide_empty = not self.hide_empty
  end)
end

---@param task? lanes.Task
function M.browse(task)
  if task and task.url then
    vim.ui.open(task.url)
  end
end

---@param task? lanes.Task
function M.yank(task)
  if task and task.url then
    vim.fn.setreg("+", task.url)
    vim.fn.setreg('"', task.url)
    util.notify("Copied " .. task.url)
  end
end

---@param buf integer
function Board:map_keys(buf)
  local s = self
  local actions = {
    close = function()
      s:close()
    end,
    cancel = function()
      s:cancel()
    end,
    down = function()
      s:move_selection(vim.v.count1)
    end,
    up = function()
      s:move_selection(-vim.v.count1)
    end,
    left = function()
      s:focus_column(s.col - vim.v.count1)
    end,
    right = function()
      s:focus_column(s.col + vim.v.count1)
    end,
    first_card = function()
      s:move_selection(-math.huge)
    end,
    last_card = function()
      s:move_selection(math.huge)
    end,
    first_column = function()
      s:focus_column(1)
    end,
    last_column = function()
      s:focus_column(#s:visible())
    end,
    open = function()
      s:open_detail()
    end,
    cut = function()
      s:cut()
    end,
    paste = function()
      s:paste()
    end,
    move_left = function()
      s:shift(-1)
    end,
    move_right = function()
      s:shift(1)
    end,
    set_status = function()
      local task = s:selected()
      if task then
        s:pick_status(task, function(status)
          if key(status.name) == key(task.status) then
            return s:render({ focus = true })
          end
          s:move(task, status.name, { focus = true })
        end)
      end
    end,
    filter = function()
      s:prompt_filter()
    end,
    mine = function()
      s:toggle_mine()
    end,
    toggle_empty = function()
      s:toggle_empty()
    end,
    refresh = function()
      s:load({ force = true })
    end,
    browser = function()
      M.browse(s:selected())
    end,
    yank_url = function()
      M.yank(s:selected())
    end,
    help = function()
      require("lanes.ui.help").open("lanes · board", config.keymaps.board, M.descriptions, M.order)
    end,
  }
  window.map(buf, config.keymaps.board, actions, M.descriptions)
  api.nvim_create_autocmd("CursorMoved", {
    buffer = buf,
    callback = function()
      s:sync_selection_from_cursor(buf)
    end,
  })
end

--- Keep the selection in sync when the cursor is moved by other means (mouse, search…).
function Board:sync_selection_from_cursor(buf)
  local column = self:active_column()
  if self.moving_cursor or not column or column.buf ~= buf then
    return
  end
  local row = api.nvim_win_get_cursor(0)[1] - 1
  for _, card in ipairs(column.cards) do
    if row >= card.first and row <= card.last + 1 then
      if card.task.id ~= column.sel_id then
        column.sel_id = card.task.id
        local view = vim.fn.winsaveview()
        self:render_column(column, true)
        self:sync_windows()
        vim.fn.winrestview(view)
      end
      return
    end
  end
end

function Board:close()
  if self.closed then
    return
  end
  self.closed = true
  pcall(require("lanes.ui.detail").close)
  self:update_cursor(false)
  pcall(api.nvim_del_augroup_by_id, self.group)
  self.syncing = true
  for _, w in ipairs(self.slots) do
    window.close(w)
  end
  window.close(self.header_win)
  window.close(self.surface_win)
  window.close(self.backdrop_win)
  window.delete(self.header_buf)
  window.delete(self.surface_buf)
  window.delete(self.backdrop_buf)
  window.delete(self.placeholder)
  for _, b in pairs(self.bufs) do
    window.delete(b)
  end
  if M.current == self then
    M.current = nil
  end
end

return M
