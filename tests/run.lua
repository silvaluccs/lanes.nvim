-- Tiny test runner: `nvim --headless --clean -l tests/run.lua [filter]`
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.o.columns, vim.o.lines = 160, 45
vim.o.termguicolors = true
vim.cmd("runtime plugin/lanes.lua")

-- Isolated cache dir, and caching off unless a test turns it on.
vim.env.XDG_CACHE_HOME = vim.fn.tempname()
vim.g.lanes = { cache = { enabled = false } }

local results = { passed = 0, failed = 0 }
local current = {}

_G.describe = function(name, fn)
  table.insert(current, name)
  fn()
  table.remove(current)
end

local before = {}
_G.before_each = function(fn)
  before[#current] = fn
end

_G.it = function(name, fn)
  for i = 1, #current do
    if before[i] then
      before[i]()
    end
  end
  local full = table.concat(current, " › ") .. " › " .. name
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    results.passed = results.passed + 1
    io.stdout:write("  \27[32m✓\27[0m " .. full .. "\n")
  else
    results.failed = results.failed + 1
    io.stdout:write("  \27[31m✗\27[0m " .. full .. "\n" .. tostring(err) .. "\n")
  end
end

_G.eq = function(expected, actual, msg)
  if not vim.deep_equal(expected, actual) then
    error(("%sexpected %s, got %s"):format(msg and (msg .. ": ") or "", vim.inspect(expected), vim.inspect(actual)), 2)
  end
end

_G.ok = function(value, msg)
  if not value then
    error(msg or "expected truthy value", 2)
  end
end

--- Wait until `fn` returns truthy (processing the event loop).
_G.wait_for = function(fn, msg)
  if not vim.wait(2000, fn, 10) then
    error("timeout: " .. (msg or "condition"), 2)
  end
end

_G.feed = function(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
end

local filter = _G.arg and _G.arg[1]
local files = vim.fn.globpath("tests", "*_spec.lua", false, true)
table.sort(files)
for _, file in ipairs(files) do
  if not filter or file:find(filter, 1, true) then
    io.stdout:write(file .. "\n")
    local ok, err = xpcall(dofile, debug.traceback, file)
    if not ok then
      results.failed = results.failed + 1
      io.stdout:write("  \27[31m✗ error loading file\27[0m\n" .. err .. "\n")
    end
  end
end

io.stdout:write(("\n%d passed, %d failed\n"):format(results.passed, results.failed))
os.exit(results.failed == 0 and 0 or 1)
