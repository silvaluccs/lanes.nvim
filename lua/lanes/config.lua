---@mod lanes.config Configuration

---@alias lanes.KeySpec string|string[]|false

---@class lanes.ClickUpConfig
---@field token? string Personal API token (prefer `token_cmd` or `token_env`)
---@field token_cmd? string|string[] Command whose stdout is the token (e.g. a password manager)
---@field token_env? string Environment variable holding the token
---@field list_id? string List whose statuses become the columns
---@field view_id? string Optional board view: load exactly the tasks it shows
---@field include_closed? boolean Load tasks in "closed" statuses
---@field subtasks? boolean Load subtasks as cards

---@class lanes.UiConfig
---@field width? number Board width (0-1 = fraction of the editor)
---@field height? number Board height (0-1 = fraction of the editor)
---@field column_width? integer Minimum width of a column
---@field max_title_lines? integer Lines a card title may wrap to
---@field border? string|string[]
---@field backdrop? integer|false Backdrop opacity (0-100), false to disable
---@field hide_cursor? boolean Hide the cursor while the board is focused
---@field hide_empty? boolean Start with empty columns hidden
---@field detail? { width?: number, height?: number, description_ratio?: number }
---@field icons? table<string, string>

---@class lanes.CacheConfig
---@field enabled? boolean Show cached data instantly and refresh in the background
---@field persist? boolean Keep the cache on disk (stdpath("cache")/lanes) across sessions
---@field ttl? integer Seconds during which cached data is not even revalidated

---@class lanes.Config
---@field provider? "clickup"|"demo"
---@field clickup? lanes.ClickUpConfig
---@field read_only? boolean Never write anything (moves and comments are blocked)
---@field confirm_move? boolean Ask before changing a task status
---@field notify_all? boolean Notify every watcher when commenting
---@field cache? lanes.CacheConfig
---@field ui? lanes.UiConfig
---@field keymaps? { board?: table<string, lanes.KeySpec>, detail?: table<string, lanes.KeySpec> }

local M = {}

---@type lanes.Config
M.defaults = {
  provider = "clickup",
  clickup = {
    token = nil,
    token_cmd = nil,
    token_env = "CLICKUP_API_TOKEN",
    list_id = nil,
    view_id = nil,
    include_closed = true,
    subtasks = false,
  },
  read_only = false,
  confirm_move = false,
  notify_all = false,
  cache = {
    enabled = true,
    persist = true,
    ttl = 60,
  },
  ui = {
    width = 0.96,
    height = 0.92,
    column_width = 34,
    max_title_lines = 2,
    border = "rounded",
    backdrop = 60,
    hide_cursor = true,
    hide_empty = false,
    detail = { width = 0.88, height = 0.86, description_ratio = 0.56 },
    icons = {
      app = "󰝘",
      column = "●",
      user = "\u{f007}",
      users = "\u{f0c0}",
      priority = "󰈻",
      due = "󰃭",
      tag = "󰓹",
      cut = "\u{f0c4}",
      selected = "▎",
      comment = "󰆉",
      left = "\u{f053}",
      right = "\u{f054}",
      filter = "\u{f0b0}",
      mine = "\u{f005}",
      lock = "\u{f023}",
      error = "\u{f06a}",
      reply = "\u{f040}",
      loading = "󰔟",
      sync = "󰑓",
      empty = "󰄱",
      -- rounded ends of the "bubbles" (Nerd Font powerline glyphs); set to "" for square pills
      pill_left = "\u{e0b6}",
      pill_right = "\u{e0b4}",
    },
  },
  keymaps = {
    board = {
      close = { "q" },
      cancel = { "<Esc>" },
      down = { "j", "<Down>", "<C-j>" },
      up = { "k", "<Up>", "<C-k>" },
      left = { "h", "<Left>", "<C-h>", "<S-Tab>" },
      right = { "l", "<Right>", "<C-l>", "<Tab>" },
      first_card = { "gg" },
      last_card = { "G" },
      first_column = { "0", "^" },
      last_column = { "$" },
      open = { "<CR>" },
      cut = { "x", "<C-x>" },
      paste = { "p", "<C-v>" },
      -- off by default: cut (x) and paste (p) is the way to move cards
      move_left = false,
      move_right = false,
      set_status = { "s" },
      filter = { "/" },
      mine = { "m" },
      toggle_empty = { "E" },
      refresh = { "r", "R" },
      browser = { "o" },
      yank_url = { "y" },
      help = { "?", "g?" },
    },
    detail = {
      close = { "q" },
      cycle = { "<Tab>" },
      cycle_back = { "<S-Tab>" },
      compose = { "i", "a", "c" },
      send = { "<C-s>" },
      set_status = { "s" },
      browser = { "o" },
      yank_url = { "y" },
      refresh = { "r" },
      help = { "?", "g?" },
    },
  },
}

---@type lanes.Config
M.options = vim.deepcopy(M.defaults)

---@param opts? lanes.Config
function M.setup(opts)
  local user = vim.tbl_deep_extend("force", {}, vim.g.lanes or {}, opts or {})
  -- Key lists must replace (not merge index-by-index) the defaults.
  local merged = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), user)
  for _, scope in ipairs({ "board", "detail" }) do
    local km = user.keymaps and user.keymaps[scope]
    if km then
      for action, keys in pairs(km) do
        merged.keymaps[scope][action] = keys
      end
    end
  end
  M.options = merged
  M.configured = true
  return M.options
end

return setmetatable(M, {
  __index = function(_, k)
    return M.options[k]
  end,
})
