--- Providers turn a remote task tracker into the normalized model used by the UI.

---@class lanes.User
---@field id string
---@field name string
---@field initials? string
---@field color? string

---@class lanes.Tag
---@field name string
---@field bg? string
---@field fg? string

---@class lanes.Status
---@field name string
---@field color? string
---@field type? string "open"|"custom"|"done"|"closed"|...

---@class lanes.Task
---@field id string
---@field custom_id? string
---@field name string
---@field status string
---@field url? string
---@field assignees lanes.User[]
---@field tags lanes.Tag[]
---@field priority? { name: string, color?: string }
---@field due? number epoch ms
---@field description? string markdown
---@field updated? number epoch ms

---@class lanes.Comment
---@field id string
---@field author lanes.User
---@field text string
---@field date number epoch ms

---@class lanes.Board
---@field id string
---@field name string
---@field statuses lanes.Status[]

---@class lanes.Provider
---@field name string
---@field get_board fun(self, cb: fun(err?: string, board?: lanes.Board))
---@field get_tasks fun(self, cb: fun(err?: string, tasks?: lanes.Task[]))
---@field get_task fun(self, id: string, cb: fun(err?: string, task?: lanes.Task))
---@field get_comments fun(self, id: string, cb: fun(err?: string, comments?: lanes.Comment[]))
---@field add_comment fun(self, id: string, text: string, cb: fun(err?: string))
---@field set_status fun(self, id: string, status: string, cb: fun(err?: string))
---@field get_me fun(self, cb: fun(err?: string, me?: lanes.User))
---@field cache_key? fun(self): string? identifies the board in the cache

local M = {}

---@param name string
---@param opts table
---@return lanes.Provider? provider, string? err
function M.create(name, opts)
  local ok, mod = pcall(require, "lanes.providers." .. name)
  if not ok then
    return nil, ("unknown provider %q"):format(name)
  end
  return mod.new(opts)
end

return M
