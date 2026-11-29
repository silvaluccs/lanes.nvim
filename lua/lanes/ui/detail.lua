--- Task detail: header, markdown description and a chat-like comment pane.
local config = require("lanes.config")
local util = require("lanes.util")
local hl = require("lanes.ui.highlights")
local window = require("lanes.ui.window")
local cache = require("lanes.cache")

local api = vim.api

local M = {}

---@class lanes.DetailView
---@field board lanes.BoardView
---@field task lanes.Task
---@field comments? lanes.Comment[]
---@field comments_error? string
---@field loading_task boolean
---@field sending boolean
---@field wins { header?: integer, desc?: integer, comments?: integer, input?: integer }
---@field bufs { header?: integer, desc?: integer, comments?: integer, input?: integer }
local Detail = {}
Detail.__index = Detail

---@type lanes.DetailView?
M.current = nil

M.descriptions = {
  close = "Close",
  cycle = "Next pane",
  cycle_back = "Previous pane",
  compose = "Write a comment",
  send = "Send comment (also <CR> in normal mode)",
  set_status = "Change status",
  browser = "Open in the browser",
  yank_url = "Copy task URL",
  refresh = "Reload task and comments",
  help = "Show keymaps",
}
M.order = { "cycle", "cycle_back", "compose", "send", "set_status", "refresh", "browser", "yank_url", "close", "help" }

local PANES = { "desc", "comments", "input" }
local INPUT_HEIGHT = 3

---@param board lanes.BoardView
---@param task lanes.Task
function M.open(board, task)
  M.close()
  local self = setmetatable({
    board = board,
    task = task,
    loading_task = true,
    sending = false,
    wins = {},
    bufs = {},
  }, Detail)
  M.current = self
  self:mount()
  self:load()
  return self
end

function M.close()
  if M.current then
    M.current:destroy()
  end
end

function Detail:layout()
  local d = config.ui.detail
  local total_h = vim.o.lines - vim.o.cmdheight - 1
  local width = util.size(d.width, vim.o.columns)
  local height = math.max(util.size(d.height, total_h), 14)
  local row = math.floor((total_h - height) / 2)
  local col = math.floor((vim.o.columns - width) / 2)
  local title_lines = util.wrap(self.task.name, width - 4, 2)
  local header_h = #title_lines + 2
  local body_row = row + header_h + 2
  local body_h = height - header_h - 2
  local left_w = math.floor(width * d.description_ratio)
  local right_w = width - left_w - 1
  return {
    row = row,
    col = col,
    width = width,
    height = header_h + 2 + body_h,
    header_h = header_h,
    title_lines = title_lines,
    body_row = body_row,
    body_h = body_h,
    left_w = left_w,
    right_w = right_w,
  }
end

---@return table<string, vim.api.keyset.win_config>
function Detail:configs()
  local L = self:layout()
  local border = config.ui.border
  local read_only = config.read_only
  local count = self.comments and (" (" .. #self.comments .. ")") or ""
  local icons = config.ui.icons
  return {
    surface = {
      relative = "editor",
      row = L.row,
      col = L.col,
      width = L.width,
      height = L.height,
      zindex = 59,
      focusable = false,
      border = "none",
    },
    header = {
      relative = "editor",
      row = L.row,
      col = L.col,
      width = L.width - 2,
      height = L.header_h,
      border = border,
      zindex = 60,
      focusable = false,
      title = { { " " .. (self.task.custom_id or ("#" .. self.task.id)) .. " ", "LanesAccent" } },
      title_pos = "left",
    },
    desc = {
      relative = "editor",
      row = L.body_row,
      col = L.col,
      width = L.left_w - 2,
      height = L.body_h - 2,
      border = border,
      zindex = 60,
      title = { { " 󰈙 Description ", "LanesTitle" } },
      title_pos = "left",
    },
    comments = {
      relative = "editor",
      row = L.body_row,
      col = L.col + L.left_w + 1,
      width = L.right_w - 2,
      height = L.body_h - INPUT_HEIGHT - 4,
      border = border,
      zindex = 60,
      title = { { " " .. icons.comment .. " Comments" .. count .. " ", "LanesTitle" } },
      title_pos = "left",
    },
    input = {
      relative = "editor",
      row = L.body_row + L.body_h - INPUT_HEIGHT - 2,
      col = L.col + L.left_w + 1,
      width = L.right_w - 2,
      height = INPUT_HEIGHT,
      border = border,
      zindex = 60,
      title = {
        { read_only and (" " .. icons.lock .. " read-only ") or (" " .. icons.reply .. " Reply "), "LanesTitle" },
      },
      title_pos = "left",
      footer = {
        {
          self.sending and (" " .. icons.loading .. " sending… ") or " <C-s> send · <Tab> switch · q close ",
          "LanesMuted",
        },
      },
      footer_pos = "right",
    },
  }
end

function Detail:mount()
  self.group = api.nvim_create_augroup("lanes.detail", { clear = true })
  self.bufs.header = window.scratch({ filetype = "lanes_detail" })
  self.bufs.desc = window.scratch({ filetype = "markdown" })
  self.bufs.comments = window.scratch({ filetype = "lanes_comments" })
  self.bufs.input = window.scratch({ filetype = "lanes_input", modifiable = not config.read_only })

  local cfgs = self:configs()
  local base = "NormalFloat:LanesNormal,FloatBorder:LanesBorder,EndOfBuffer:LanesNormal,SignColumn:LanesNormal"
  if config.ui.backdrop and config.ui.backdrop < 100 then
    self.backdrop_buf = window.scratch()
    self.backdrop_win = window.open(self.backdrop_buf, {
      row = 0,
      col = 0,
      width = vim.o.columns,
      height = vim.o.lines,
      focusable = false,
      zindex = 55,
      border = "none",
    }, { winhighlight = "Normal:LanesBackdrop,NormalFloat:LanesBackdrop", winblend = config.ui.backdrop })
  end
  -- Opaque surface so the gap between panes doesn't show the board behind.
  self.surface_buf = window.scratch()
  self.surface_win = window.open(self.surface_buf, cfgs.surface, { winhighlight = "NormalFloat:LanesNormal" })
  self.wins.header = window.open(self.bufs.header, cfgs.header, { winhighlight = base })
  self.wins.desc = window.open(self.bufs.desc, cfgs.desc, {
    winhighlight = base,
    wrap = true,
    linebreak = true,
    breakindent = true,
    conceallevel = 2,
    concealcursor = "nc",
    signcolumn = "yes:1",
  })
  self.wins.comments = window.open(self.bufs.comments, cfgs.comments, { winhighlight = base })
  self.wins.input = window.open(self.bufs.input, cfgs.input, {
    winhighlight = base,
    wrap = true,
    linebreak = true,
    signcolumn = "yes:1",
  })

  pcall(vim.treesitter.start, self.bufs.desc, "markdown")
  self:render_header()
  self:render_description()
  self:render_comments()
  self:update_placeholder()
  self:map_keys()

  api.nvim_set_current_win(self.wins.comments)
  self:highlight_focus()

  api.nvim_create_autocmd("WinEnter", {
    group = self.group,
    callback = function()
      self:highlight_focus()
      local win = api.nvim_get_current_win()
      if self:owns(win) then
        self.last_win = win
        return
      end
      -- The task view only closes with `q`: if focus lands on the board or
      -- on a regular window, bring it back.
      if self.board:is_slot(win) or api.nvim_win_get_config(win).relative == "" then
        vim.schedule(function()
          if self:alive() then
            local target = util.win_valid(self.last_win) and self.last_win or self.wins.comments
            api.nvim_set_current_win(target)
          end
        end)
      end
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = self.group,
    callback = function(ev)
      if not self.closing and self:owns(tonumber(ev.match)) then
        vim.schedule(function()
          self:destroy()
        end)
      end
    end,
  })
  api.nvim_create_autocmd("VimResized", {
    group = self.group,
    callback = function()
      self:relayout()
    end,
  })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = self.group,
    buffer = self.bufs.input,
    callback = function()
      self:update_placeholder()
    end,
  })
end

---@param win? integer
function Detail:owns(win)
  for _, w in pairs(self.wins) do
    if w == win then
      return true
    end
  end
  return false
end

function Detail:highlight_focus()
  local cur = api.nvim_get_current_win()
  for name, win in pairs(self.wins) do
    if name ~= "header" and util.win_valid(win) then
      local border = win == cur and "LanesBorderActive" or "LanesBorder"
      window.set_wo(win, {
        winhighlight = "NormalFloat:LanesNormal,FloatBorder:"
          .. border
          .. ",EndOfBuffer:LanesNormal,SignColumn:LanesNormal",
      })
    end
  end
end

function Detail:relayout()
  if self.closing then
    return
  end
  local cfgs = self:configs()
  if util.win_valid(self.backdrop_win) then
    api.nvim_win_set_config(self.backdrop_win, {
      relative = "editor",
      row = 0,
      col = 0,
      width = vim.o.columns,
      height = vim.o.lines,
    })
  end
  if util.win_valid(self.surface_win) then
    api.nvim_win_set_config(self.surface_win, cfgs.surface)
  end
  for name, win in pairs(self.wins) do
    if util.win_valid(win) then
      api.nvim_win_set_config(win, cfgs[name])
    end
  end
  self:render_header()
  self:render_comments()
end

function Detail:alive()
  return M.current == self and not self.closing
end

---@return string?
function Detail:cache_key()
  local key = self.board:cache_key()
  return key and (key .. "-task-" .. self.task.id) or nil
end

function Detail:save_cache()
  cache.set(self:cache_key(), { description = self.task.description, comments = self.comments })
end

--- Show cached description/comments at once, then refresh them unless the
--- cache is fresher than `cache.ttl` (or `force` is set).
---@param opts? { force?: boolean }
function Detail:load(opts)
  if not (opts and opts.force) then
    local entry = cache.get(self:cache_key())
    if entry then
      local data = vim.deepcopy(entry.data)
      if data.description then
        self.task.description = data.description
      end
      self.comments = data.comments or self.comments
      self.loading_task = false
      self:render_description()
      self:relayout()
      if cache.fresh(entry) then
        return
      end
    end
  end
  self.loading_task = self.task.description == nil
  self.board.provider:get_task(self.task.id, function(err, fresh)
    if not self:alive() then
      return
    end
    self.loading_task = false
    if err then
      util.notify("Could not load task: " .. err, vim.log.levels.ERROR)
    elseif fresh then
      if self.board.pending[self.task.id] then
        fresh.status = self.task.status -- a move is still being saved
      end
      local moved = fresh.status ~= self.task.status
      for k, v in pairs(fresh) do
        self.task[k] = v
      end
      self:save_cache()
      if moved then
        self.board:rebuild()
      end
    end
    self:render_header()
    self:render_description()
  end)
  self:load_comments()
end

function Detail:load_comments()
  self.board.provider:get_comments(self.task.id, function(err, comments)
    if not self:alive() then
      return
    end
    self.comments_error = err
    self.comments = comments or self.comments
    if err then
      util.notify("Could not load comments: " .. err, vim.log.levels.ERROR)
    else
      self:save_cache()
    end
    self:relayout()
  end)
end

-- Rendering -------------------------------------------------------------------

function Detail:render_header()
  if not util.buf_valid(self.bufs.header) then
    return
  end
  local L = self:layout()
  local task, icons = self.task, config.ui.icons
  local width = L.width - 2
  local lines = {}
  for _, text in ipairs(L.title_lines) do
    lines[#lines + 1] = util.line():add(" "):add(text, "LanesCardTitle")
  end

  local surface = hl.base()
  local status = self:status_info()
  local meta = util.line():add(" ")
  local status_text = " " .. icons.column .. " " .. vim.fn.toupper(task.status) .. " "
  hl.add_bubble(meta, status_text, status and status.color, surface)
  if task.priority and task.priority.name then
    local name = task.priority.name:gsub("^%l", string.upper)
    meta:add("   "):add(icons.priority .. " " .. name, hl.fg(task.priority.color, "LanesMuted"))
  end
  if task.due then
    local group = util.is_overdue(task.due) and "LanesOverdue" or "LanesMuted"
    meta:add("   "):add(icons.due .. " " .. util.short_date(task.due), group)
  end
  for i, a in ipairs(task.assignees) do
    meta:add(i == 1 and "   " or "  ")
    hl.add_bubble(meta, " " .. util.first_name(a.name) .. " ", a.color, surface, { soft = true })
  end
  lines[#lines + 1] = meta

  local extra = util.line():add(" ")
  for _, tag in ipairs(task.tags) do
    hl.add_bubble(extra, " " .. tag.name .. " ", tag.bg, surface, { soft = true })
    extra:add(" ")
  end
  if task.url then
    local room = width - extra:width() - 4
    if room > 10 then
      extra:add("  "):add(util.truncate(task.url, room), "LanesMuted")
    end
  end
  lines[#lines + 1] = extra
  util.render(self.bufs.header, hl.ns, lines)
end

---@return lanes.Status?
function Detail:status_info()
  local board = self.board.board
  for _, s in ipairs(board and board.statuses or {}) do
    if vim.fn.tolower(s.name) == vim.fn.tolower(self.task.status) then
      return s
    end
  end
end

function Detail:render_description()
  local buf = self.bufs.desc
  if not util.buf_valid(buf) then
    return
  end
  local text = self.task.description
  local lines
  if self.loading_task and (not text or text == "") then
    lines = { "", "  " .. config.ui.icons.loading .. " Loading…" }
  elseif not text or vim.trim(text) == "" then
    lines = { "", "  _No description._" }
  else
    lines = vim.split(text:gsub("\r", ""), "\n", { plain = true })
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

---@param comment lanes.Comment
function Detail:is_mine(comment)
  local me = self.board.me
  return me ~= nil and comment.author.id == me.id
end

function Detail:render_comments()
  local buf, win = self.bufs.comments, self.wins.comments
  if not util.buf_valid(buf) or not util.win_valid(win) then
    return
  end
  local width = api.nvim_win_get_width(win)
  local lines = {}
  local function center(text, group)
    lines[#lines + 1] = util.line():add(util.pad(text, width, "center"), group)
  end

  if not self.comments then
    lines[1] = util.line()
    center(config.ui.icons.loading .. " Loading comments…", "LanesMuted")
  elseif #self.comments == 0 then
    lines[1] = util.line()
    center(self.comments_error and "Could not load comments" or "No comments yet", "LanesMuted")
    center(config.read_only and "" or "press i to write the first one", "LanesMuted")
  else
    local max_bubble = math.max(16, math.floor(width * 0.82))
    for i, c in ipairs(self.comments) do
      local mine = self:is_mine(c)
      local name = mine and "You" or c.author.name
      local when = util.relative_time(c.date)
      local head = util.line()
      if mine then
        local text = when .. " · " .. name
        head:add(string.rep(" ", math.max(0, width - util.width(text) - 1)))
        head:add(when .. " · ", "LanesMuted"):add(name, "LanesAuthor")
      else
        head:add(" "):add(name, hl.fg(c.author.color, "LanesAuthor")):add(" · " .. when, "LanesMuted")
      end
      lines[#lines + 1] = head

      local body = util.wrap(c.text ~= "" and c.text or "(empty)", max_bubble - 2)
      local inner = 0
      for _, l in ipairs(body) do
        inner = math.max(inner, util.width(l))
      end
      for _, l in ipairs(body) do
        local bubble = " " .. util.pad(l, inner) .. " "
        local line = util.line()
        if mine then
          line:add(string.rep(" ", math.max(0, width - util.width(bubble) - 1)))
          line:add(bubble, "LanesBubbleMine")
        else
          line:add(" "):add(bubble, "LanesBubble")
        end
        lines[#lines + 1] = line
      end
      if i < #self.comments then
        lines[#lines + 1] = util.line()
      end
    end
  end
  util.render(buf, hl.ns, lines)
  api.nvim_win_set_cursor(win, { #lines, 0 })
end

function Detail:update_placeholder()
  local buf = self.bufs.input
  if not util.buf_valid(buf) then
    return
  end
  self.placeholder_ns = self.placeholder_ns or api.nvim_create_namespace("lanes.placeholder")
  api.nvim_buf_clear_namespace(buf, self.placeholder_ns, 0, -1)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  if #lines <= 1 and (lines[1] or "") == "" then
    local text = config.read_only and "Comments are disabled in read-only mode" or "Write a comment…"
    api.nvim_buf_set_extmark(buf, self.placeholder_ns, 0, 0, {
      virt_text = { { text, "LanesMuted" } },
      virt_text_pos = "overlay",
    })
  end
end

-- Actions ---------------------------------------------------------------------

function Detail:focus(name)
  local win = self.wins[name]
  if util.win_valid(win) then
    api.nvim_set_current_win(win)
  end
end

---@param delta integer
function Detail:cycle(delta)
  local cur = api.nvim_get_current_win()
  local idx = 1
  for i, name in ipairs(PANES) do
    if self.wins[name] == cur then
      idx = i
    end
  end
  self:focus(PANES[(idx - 1 + delta) % #PANES + 1])
end

function Detail:compose()
  if config.read_only then
    return util.notify("read-only mode: comments are disabled", vim.log.levels.WARN)
  end
  self:focus("input")
  vim.cmd.startinsert({ bang = true })
end

function Detail:send()
  if config.read_only then
    return util.notify("read-only mode: comment not sent", vim.log.levels.WARN)
  end
  if self.sending then
    return
  end
  local buf = self.bufs.input
  local text = vim.trim(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
  if text == "" then
    return
  end
  self.sending = true
  vim.cmd.stopinsert()
  self:relayout()
  self.board.provider:add_comment(self.task.id, text, function(err)
    self.sending = false
    if err then
      util.notify("Could not send comment: " .. err, vim.log.levels.ERROR)
      return self:alive() and self:relayout()
    end
    if not self:alive() then
      return util.notify("Comment sent")
    end
    api.nvim_buf_set_lines(buf, 0, -1, false, {})
    self:update_placeholder()
    self:load_comments()
  end)
end

function Detail:set_status()
  self.board:pick_status(self.task, function(status)
    if not self:alive() then
      return
    end
    self.board:move(self.task, status.name, {
      follow = false,
      on_done = function()
        if self:alive() then
          self:render_header()
        end
      end,
    })
    self:render_header()
    self:focus("comments")
  end)
end

function Detail:map_keys()
  local s = self
  local km = config.keymaps.detail
  local actions = {
    close = function()
      s:destroy()
    end,
    cycle = function()
      s:cycle(1)
    end,
    cycle_back = function()
      s:cycle(-1)
    end,
    compose = function()
      s:compose()
    end,
    set_status = function()
      s:set_status()
    end,
    browser = function()
      require("lanes.ui.board").browse(s.task)
    end,
    yank_url = function()
      require("lanes.ui.board").yank(s.task)
    end,
    refresh = function()
      s:load({ force = true })
    end,
    help = function()
      require("lanes.ui.help").open("lanes · task", km, M.descriptions, M.order)
    end,
  }
  local view_keys = vim.deepcopy(km)
  view_keys.send = nil
  for _, name in ipairs({ "desc", "comments" }) do
    window.map(self.bufs[name], view_keys, actions, M.descriptions)
  end

  -- In the reply box `i`/`a`/`c` keep their usual meaning.
  local input_keys = vim.deepcopy(km)
  input_keys.compose = nil
  input_keys.set_status = nil
  input_keys.browser = nil
  input_keys.yank_url = nil
  input_keys.refresh = nil
  actions.send = function()
    s:send()
  end
  window.map(self.bufs.input, input_keys, actions, M.descriptions, { send = { "n", "i" } })
  vim.keymap.set("n", "<CR>", actions.send, { buffer = self.bufs.input, desc = "lanes: Send comment" })
end

---@param opts? { keep_focus?: boolean }
function Detail:destroy(opts)
  if self.closing then
    return
  end
  self.closing = true
  pcall(api.nvim_del_augroup_by_id, self.group)
  local was_inside = self:owns(api.nvim_get_current_win())
  if was_inside then
    vim.cmd.stopinsert()
  end
  for _, win in pairs(self.wins) do
    window.close(win)
  end
  for _, buf in pairs(self.bufs) do
    window.delete(buf)
  end
  window.close(self.surface_win)
  window.delete(self.surface_buf)
  window.close(self.backdrop_win)
  window.delete(self.backdrop_buf)
  if M.current == self then
    M.current = nil
  end
  if not (opts and opts.keep_focus) and self.board:alive() then
    self.board:render({ focus = true })
  end
end

return M
