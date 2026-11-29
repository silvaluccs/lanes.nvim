---@mod lanes A task board for Neovim
local M = {}

--- Configure lanes. Calling it is optional: `vim.g.lanes` is read as well.
---@param opts? lanes.Config
function M.setup(opts)
  require("lanes.config").setup(opts)
end

local function ensure_config()
  local config = require("lanes.config")
  if not config.configured then
    config.setup()
  end
end

---@class lanes.OpenOpts
---@field provider? "clickup"|"demo"
---@field list_id? string
---@field view_id? string

--- Open the board.
---@param opts? lanes.OpenOpts
function M.open(opts)
  ensure_config()
  opts = opts or {}
  local config = require("lanes.config")
  local name = opts.provider or config.provider
  local provider_opts = {}
  if name == "clickup" then
    provider_opts = vim.deepcopy(config.clickup)
    if opts.list_id then
      -- another list: the configured view belongs to the default list
      provider_opts.list_id, provider_opts.view_id = opts.list_id, opts.view_id
    end
  end
  local provider, err = require("lanes.providers").create(name, provider_opts)
  if not provider then
    return require("lanes.util").notify(err or "could not create provider", vim.log.levels.ERROR)
  end
  return require("lanes.ui.board").open(provider)
end

--- Open the board with fictional data (no account needed).
function M.demo()
  return M.open({ provider = "demo" })
end

function M.close()
  local board = require("lanes.ui.board").current
  if board then
    board:close()
  end
end

function M.toggle(opts)
  if require("lanes.ui.board").current then
    return M.close()
  end
  M.open(opts)
end

function M.refresh()
  local board = require("lanes.ui.board").current
  if board then
    board:load({ force = true })
  end
end

--- Forget every cached board and task.
function M.clear_cache()
  require("lanes.cache").clear()
  require("lanes.util").notify("Cache cleared")
end

return M
