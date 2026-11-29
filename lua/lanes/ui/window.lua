--- Small helpers around floating windows and scratch buffers.
local M = {}

---@param win integer
---@param opts table<string, any>
function M.set_wo(win, opts)
  for k, v in pairs(opts) do
    vim.api.nvim_set_option_value(k, v, { scope = "local", win = win })
  end
end

---@param opts? { filetype?: string, modifiable?: boolean, name?: string }
---@return integer buf
function M.scratch(opts)
  opts = opts or {}
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].undolevels = opts.modifiable and 1000 or -1
  vim.bo[buf].modifiable = opts.modifiable or false
  if opts.filetype then
    vim.bo[buf].filetype = opts.filetype
  end
  return buf
end

M.float_wo = {
  wrap = false,
  number = false,
  relativenumber = false,
  cursorline = false,
  cursorcolumn = false,
  signcolumn = "no",
  foldcolumn = "0",
  foldenable = false,
  spell = false,
  list = false,
  colorcolumn = "",
  statuscolumn = "",
  sidescrolloff = 0,
  scrolloff = 0,
  conceallevel = 0,
}

--- Open a floating window and apply sane options.
---@param buf integer
---@param config vim.api.keyset.win_config
---@param wo? table<string, any>
---@return integer win
function M.open(buf, config, wo)
  local cfg = vim.tbl_extend("force", { relative = "editor", style = "minimal" }, config)
  local enter = cfg.enter or false
  cfg.enter = nil
  local win = vim.api.nvim_open_win(buf, enter, cfg)
  M.set_wo(win, vim.tbl_extend("force", M.float_wo, wo or {}))
  return win
end

---@param win? integer
function M.close(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

---@param buf? integer
function M.delete(buf)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

--- Map every action of `spec` (action -> keys) onto `buf`.
---@param buf integer
---@param spec table<string, lanes.KeySpec>
---@param actions table<string, fun()>
---@param descs table<string, string>
---@param modes? table<string, string[]> per action modes (default normal)
function M.map(buf, spec, actions, descs, modes)
  for action, keys in pairs(spec) do
    local fn = actions[action]
    if keys and fn then
      for _, key in ipairs(type(keys) == "table" and keys or { keys }) do
        vim.keymap.set((modes and modes[action]) or "n", key, fn, {
          buffer = buf,
          nowait = true,
          silent = true,
          desc = "lanes: " .. (descs[action] or action),
        })
      end
    end
  end
end

return M
