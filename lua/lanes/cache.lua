--- Small key/value cache: in memory, optionally persisted as JSON files in
--- `stdpath("cache")/lanes` (created with 0600 permissions).
local M = {}

---@class lanes.CacheEntry
---@field time integer epoch seconds
---@field data any

---@type table<string, lanes.CacheEntry>
local memory = {}

local function opts()
  return require("lanes.config").cache or {}
end

function M.dir()
  return vim.fs.joinpath(vim.fn.stdpath("cache") --[[@as string]], "lanes")
end

---@param key string
local function path(key)
  return vim.fs.joinpath(M.dir(), (key:gsub("[^%w%-_.]", "_")) .. ".json")
end

---@param key? string
---@return lanes.CacheEntry?
function M.get(key)
  if not key or not opts().enabled then
    return nil
  end
  if memory[key] then
    return memory[key]
  end
  if not opts().persist then
    return nil
  end
  local fd = io.open(path(key), "r")
  if not fd then
    return nil
  end
  local raw = fd:read("*a")
  fd:close()
  local ok, entry = pcall(vim.json.decode, raw, { luanil = { object = true, array = true } })
  if ok and type(entry) == "table" and entry.time and entry.data ~= nil then
    memory[key] = entry
    return entry
  end
end

---@param key? string
---@param data any
function M.set(key, data)
  if not key or not opts().enabled then
    return
  end
  local entry = { time = os.time(), data = data }
  memory[key] = entry
  if not opts().persist then
    return
  end
  local ok, encoded = pcall(vim.json.encode, entry)
  if not ok then
    return
  end
  vim.fn.mkdir(M.dir(), "p", tonumber("700", 8))
  local file = path(key)
  local tmp = file .. ".tmp"
  local fd = vim.uv.fs_open(tmp, "w", tonumber("600", 8))
  if not fd then
    return
  end
  vim.uv.fs_write(fd, encoded)
  vim.uv.fs_close(fd)
  vim.uv.fs_rename(tmp, file)
end

---@param entry? lanes.CacheEntry
function M.fresh(entry)
  return entry ~= nil and (os.time() - entry.time) < (opts().ttl or 0)
end

--- Drop everything (memory and disk).
function M.clear()
  memory = {}
  if vim.fn.isdirectory(M.dir()) == 0 then
    return
  end
  for name in vim.fs.dir(M.dir()) do
    if name:match("%.json$") then
      os.remove(vim.fs.joinpath(M.dir(), name))
    end
  end
end

return M
