--- ClickUp API v2 provider.
local http = require("lanes.http")

local BASE = "https://api.clickup.com/api/v2"
local MAX_TASK_PAGES = 30
local MAX_COMMENT_PAGES = 8

---@class lanes.ClickUpProvider: lanes.Provider
---@field opts lanes.ClickUpConfig
---@field list_id string
---@field token string
local P = {}
P.__index = P

local M = {}

--- Resolve the API token from config, a command or the environment.
---@param opts lanes.ClickUpConfig
---@return string? token, string? err
function M.resolve_token(opts)
  if opts.token and opts.token ~= "" then
    return opts.token
  end
  if opts.token_cmd then
    local cmd = opts.token_cmd
    if type(cmd) == "string" then
      cmd = { vim.o.shell, vim.o.shellcmdflag, cmd }
    end
    local ok, res = pcall(function()
      return vim.system(cmd, { text = true }):wait(10000)
    end)
    if not ok or res.code ~= 0 then
      return nil, "token_cmd failed: " .. (ok and vim.trim(res.stderr or "") or tostring(res))
    end
    local token = vim.trim(res.stdout or "")
    if token ~= "" then
      return token
    end
  end
  local env = opts.token_env and vim.env[opts.token_env]
  if env and env ~= "" then
    return env
  end
  return nil, ("no API token: set `clickup.token_cmd` or $%s"):format(opts.token_env or "CLICKUP_API_TOKEN")
end

---@param u table?
---@return lanes.User
local function user(u)
  u = u or {}
  local name = u.username or u.email or "Unknown"
  return { id = tostring(u.id or ""), name = name, initials = u.initials, color = u.color }
end

--- Convert an API task into the normalized model.
---@param t table
---@return lanes.Task
function M.normalize_task(t)
  local assignees, tags = {}, {}
  for _, a in ipairs(t.assignees or {}) do
    assignees[#assignees + 1] = user(a)
  end
  for _, tag in ipairs(t.tags or {}) do
    tags[#tags + 1] = { name = tag.name, bg = tag.tag_bg, fg = tag.tag_fg }
  end
  local status = type(t.status) == "table" and t.status.status or t.status or ""
  return {
    id = tostring(t.id),
    custom_id = t.custom_id,
    name = vim.trim(t.name or ""),
    status = status,
    url = t.url,
    assignees = assignees,
    tags = tags,
    priority = t.priority and { name = t.priority.priority, color = t.priority.color } or nil,
    due = tonumber(t.due_date),
    description = t.markdown_description or t.text_content or t.description,
    updated = tonumber(t.date_updated),
  }
end

---@param c table
---@return lanes.Comment
function M.normalize_comment(c)
  local text = c.comment_text
  if (not text or text == "") and type(c.comment) == "table" then
    local parts = {}
    for _, part in ipairs(c.comment) do
      parts[#parts + 1] = part.text or ""
    end
    text = table.concat(parts)
  end
  return { id = tostring(c.id), author = user(c.user), text = vim.trim(text or ""), date = tonumber(c.date) or 0 }
end

---@param opts lanes.ClickUpConfig
---@return lanes.Provider? provider, string? err
function M.new(opts)
  if not opts.list_id or opts.list_id == "" then
    return nil, "missing `clickup.list_id` (or pass it: `:Lanes open <list_id>`)"
  end
  local token, err = M.resolve_token(opts)
  if not token then
    return nil, err
  end
  return setmetatable({ name = "clickup", opts = opts, list_id = tostring(opts.list_id), token = token }, P)
end

---@param method "GET"|"POST"|"PUT"
---@param path string
---@param params? { query?: table, body?: table }
---@param cb lanes.Callback
function P:call(method, path, params, cb)
  params = params or {}
  http.request({
    method = method,
    url = BASE .. path,
    headers = { Authorization = self.token },
    query = params.query,
    body = params.body,
  }, cb)
end

function P:cache_key()
  return ("clickup-%s-%s"):format(self.list_id, self.opts.view_id or "list")
end

function P:get_board(cb)
  self:call("GET", "/list/" .. self.list_id, nil, function(err, res)
    if err then
      return cb(err)
    end
    local statuses = {}
    for _, s in ipairs(res.statuses or {}) do
      statuses[#statuses + 1] = { name = s.status, color = s.color, type = s.type, order = tonumber(s.orderindex) }
    end
    table.sort(statuses, function(a, b)
      return (a.order or 0) < (b.order or 0)
    end)
    cb(nil, { id = tostring(res.id), name = res.name or "Board", statuses = statuses })
  end)
end

--- Tasks come from the view when `view_id` is set (exactly what the board in
--- the web app shows, saved filters included), otherwise from the list.
function P:get_tasks(cb)
  local tasks = {}
  local view = self.opts.view_id
  local path = view and ("/view/" .. view .. "/task") or ("/list/" .. self.list_id .. "/task")
  local function page(n)
    local query = { page = n }
    if not view then
      query.include_closed = self.opts.include_closed and "true" or "false"
      query.subtasks = self.opts.subtasks and "true" or "false"
      query.include_timl = "true" -- tasks that also live in other lists
    end
    self:call("GET", path, { query = query }, function(err, res)
      if err then
        return cb(err)
      end
      local batch = res.tasks or {}
      for _, t in ipairs(batch) do
        tasks[#tasks + 1] = M.normalize_task(t)
      end
      if res.last_page == false and #batch > 0 and n + 1 < MAX_TASK_PAGES then
        return page(n + 1)
      end
      cb(nil, tasks)
    end)
  end
  page(0)
end

function P:get_task(id, cb)
  self:call("GET", "/task/" .. id, { query = { include_markdown_description = "true" } }, function(err, res)
    if err then
      return cb(err)
    end
    cb(nil, M.normalize_task(res))
  end)
end

function P:get_comments(id, cb)
  local all, seen = {}, {}
  local function fetch(n, start, start_id)
    local query = start and { start = start, start_id = start_id } or nil
    self:call("GET", "/task/" .. id .. "/comment", { query = query }, function(err, res)
      if err then
        return cb(err)
      end
      local batch = res.comments or {} -- newest first
      for _, c in ipairs(batch) do
        if not seen[c.id] then
          seen[c.id] = true
          all[#all + 1] = M.normalize_comment(c)
        end
      end
      local oldest = batch[#batch]
      if #batch >= 25 and oldest and n + 1 < MAX_COMMENT_PAGES then
        return fetch(n + 1, oldest.date, oldest.id)
      end
      table.sort(all, function(a, b)
        return a.date < b.date
      end)
      cb(nil, all)
    end)
  end
  fetch(0)
end

function P:add_comment(id, text, cb)
  local body = { comment_text = text, notify_all = require("lanes.config").notify_all and true or false }
  self:call("POST", "/task/" .. id .. "/comment", { body = body }, function(err)
    cb(err)
  end)
end

function P:set_status(id, status, cb)
  self:call("PUT", "/task/" .. id, { body = { status = status } }, function(err)
    cb(err)
  end)
end

function P:get_me(cb)
  self:call("GET", "/user", nil, function(err, res)
    if err then
      return cb(err)
    end
    cb(nil, user(res.user))
  end)
end

return M
