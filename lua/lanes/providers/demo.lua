--- In-memory provider with fictional data. Handy to try the UI without an
--- account, and used by the test-suite. Nothing ever leaves the editor.
local M = {}

local DAY = 86400 * 1000

---@class lanes.DemoProvider: lanes.Provider
---@field board lanes.Board
---@field tasks lanes.Task[]
---@field comments table<string, lanes.Comment[]>
---@field me lanes.User
---@field latency integer
---@field fail? string force every call to fail with this message
---@field calls string[] log of write calls
local P = {}
P.__index = P

local users = {
  me = { id = "1", name = "You", initials = "YO", color = "#7aa2f7" },
  ana = { id = "2", name = "Ana Costa", initials = "AC", color = "#bb9af7" },
  bruno = { id = "3", name = "Bruno Lima", initials = "BL", color = "#9ece6a" },
  carla = { id = "4", name = "Carla Dias", initials = "CD", color = "#e0af68" },
}

local tags = {
  api = { name = "api", bg = "#3e63dd" },
  ui = { name = "ui", bg = "#ab4aba" },
  infra = { name = "infra", bg = "#f76808" },
  bug = { name = "bug", bg = "#e5484d" },
  docs = { name = "docs", bg = "#46a758" },
}

local prio = {
  urgent = { name = "urgent", color = "#f50000" },
  high = { name = "high", color = "#ffcc00" },
  normal = { name = "normal", color = "#6fddff" },
  low = { name = "low", color = "#d8d8d8" },
}

local function fixtures()
  local now = os.time() * 1000
  local statuses = {
    { name = "backlog", color = "#87909e", type = "open" },
    { name = "ready", color = "#ab4aba", type = "custom" },
    { name = "in progress", color = "#046938", type = "custom" },
    { name = "blocked", color = "#ffc197", type = "custom" },
    { name = "review", color = "#3e63dd", type = "custom" },
    { name = "testing", color = "#ffc53d", type = "custom" },
    { name = "released", color = "#44fff9", type = "done" },
    { name = "archived", color = "#008844", type = "closed" },
  }
  local function task(id, name, status, opts)
    opts = opts or {}
    return {
      id = id,
      custom_id = "DEMO-" .. id,
      name = name,
      status = status,
      url = "https://example.com/task/" .. id,
      assignees = opts.assignees or {},
      tags = opts.tags or {},
      priority = opts.priority,
      due = opts.due,
      description = opts.description,
      updated = now,
    }
  end
  local tasks = {
    task("101", "Add dark mode toggle to the settings page", "backlog", {
      tags = { tags.ui },
      priority = prio.low,
    }),
    task("102", "Rate limit the public search endpoint to avoid abuse from crawlers", "backlog", {
      tags = { tags.api, tags.infra },
      priority = prio.high,
      assignees = { users.bruno },
    }),
    task("103", "Write onboarding guide for new contributors", "backlog", { tags = { tags.docs } }),
    task("104", "Investigate flaky integration test on CI", "ready", {
      tags = { tags.bug },
      priority = prio.urgent,
      due = now - DAY,
      assignees = { users.carla },
    }),
    task("105", "Export reports as CSV", "ready", { priority = prio.normal, assignees = { users.ana } }),
    task("106", "Paginate the activity feed", "in progress", {
      tags = { tags.api },
      priority = prio.normal,
      assignees = { users.me },
      due = now + 3 * DAY,
      description = table.concat({
        "## Context",
        "",
        "The activity feed loads **every** event at once and gets slow for big projects.",
        "",
        "## Acceptance criteria",
        "",
        "- [ ] Cursor based pagination on `GET /activity`",
        "- [ ] Infinite scroll on the client",
        "- [x] Index on `(project_id, created_at)`",
        "",
        "```sql",
        "create index activity_project_created on activity (project_id, created_at desc);",
        "```",
      }, "\n"),
    }),
    task("107", "Migrate image uploads to object storage", "in progress", {
      tags = { tags.infra },
      priority = prio.high,
      assignees = { users.bruno, users.me },
    }),
    task("108", "Third-party webhook keeps timing out", "blocked", {
      tags = { tags.bug, tags.api },
      priority = prio.high,
      due = now + DAY,
      assignees = { users.ana },
    }),
    task("109", "Keyboard shortcuts cheat sheet", "review", {
      tags = { tags.ui, tags.docs },
      assignees = { users.carla },
    }),
    task("110", "Cache user avatars on the CDN", "review", { tags = { tags.infra }, priority = prio.low }),
    task("111", "Two-factor authentication via TOTP", "testing", {
      tags = { tags.api, tags.ui },
      priority = prio.urgent,
      assignees = { users.me, users.ana },
    }),
    task("112", "Empty state illustrations", "released", { tags = { tags.ui }, assignees = { users.carla } }),
    task("113", "Bump runtime to the latest LTS", "archived", { tags = { tags.infra }, assignees = { users.bruno } }),
  }
  local comments = {
    ["106"] = {
      { id = "c1", author = users.ana, text = "Do we keep the old endpoint for the mobile app?", date = now - 2 * DAY },
      {
        id = "c2",
        author = users.me,
        text = "Yes, for one release. I'll add a deprecation header so we can track who still calls it.",
        date = now - 2 * DAY + 3600 * 1000,
      },
      { id = "c3", author = users.bruno, text = "The index is live on staging 🚀", date = now - 5 * 3600 * 1000 },
    },
  }
  return { id = "demo", name = "Demo Board", statuses = statuses }, tasks, comments
end

---@param opts? { latency?: integer }
---@return lanes.Provider
function M.new(opts)
  opts = opts or {}
  local board, tasks, comments = fixtures()
  return setmetatable({
    name = "demo",
    board = board,
    tasks = tasks,
    comments = comments,
    me = users.me,
    latency = opts.latency or 120,
    calls = {},
  }, P)
end

function P:_reply(cb, ...)
  local args = vim.F.pack_len(...)
  local fail = self.fail
  local function run()
    if fail then
      return cb(fail)
    end
    cb(vim.F.unpack_len(args))
  end
  if self.latency > 0 then
    vim.defer_fn(run, self.latency)
  else
    vim.schedule(run)
  end
end

function P:_find(id)
  for _, t in ipairs(self.tasks) do
    if t.id == id then
      return t
    end
  end
end

function P:cache_key()
  return "demo"
end

function P:get_board(cb)
  self:_reply(cb, nil, vim.deepcopy(self.board))
end

function P:get_tasks(cb)
  self:_reply(cb, nil, vim.deepcopy(self.tasks))
end

function P:get_task(id, cb)
  local t = self:_find(id)
  if not t then
    return self:_reply(cb, "task not found: " .. id)
  end
  self:_reply(cb, nil, vim.deepcopy(t))
end

function P:get_comments(id, cb)
  self:_reply(cb, nil, vim.deepcopy(self.comments[id] or {}))
end

function P:add_comment(id, text, cb)
  self.calls[#self.calls + 1] = "comment:" .. id
  if not self.fail then
    self.comments[id] = self.comments[id] or {}
    table.insert(self.comments[id], {
      id = tostring(vim.uv.hrtime()),
      author = self.me,
      text = text,
      date = os.time() * 1000,
    })
  end
  self:_reply(cb, nil)
end

function P:set_status(id, status, cb)
  self.calls[#self.calls + 1] = "status:" .. id .. ":" .. status
  local t = self:_find(id)
  if t and not self.fail then
    t.status = status
  end
  self:_reply(cb, nil)
end

function P:get_me(cb)
  self:_reply(cb, nil, vim.deepcopy(self.me))
end

return M
