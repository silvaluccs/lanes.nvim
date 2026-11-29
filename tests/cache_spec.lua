local cache = require("lanes.cache")
local lanes = require("lanes")

local function open()
  lanes.setup({ provider = "demo", cache = { enabled = true, persist = true, ttl = 60 } })
  local board = lanes.open()
  board.provider.latency = 0
  return board
end

describe("cache", function()
  before_each(function()
    lanes.close()
    lanes.setup({ cache = { enabled = true, persist = true, ttl = 60 } })
    cache.clear()
  end)

  it("stores entries on disk with private permissions", function()
    cache.set("k", { a = 1 })
    local file = vim.fs.joinpath(cache.dir(), "k.json")
    eq(1, vim.fn.filereadable(file))
    eq("rw-------", vim.fn.getfperm(file))
    ok(vim.startswith(cache.dir(), vim.env.XDG_CACHE_HOME), "uses the isolated test dir")
  end)

  it("reads back from disk after memory is gone", function()
    cache.set("k", { a = 1 })
    package.loaded["lanes.cache"] = nil
    local fresh_module = require("lanes.cache")
    eq({ a = 1 }, fresh_module.get("k").data)
    package.loaded["lanes.cache"] = cache
  end)

  it("respects the ttl", function()
    ok(cache.fresh({ time = os.time(), data = {} }))
    ok(not cache.fresh({ time = os.time() - 61, data = {} }))
  end)

  it("opens instantly from cache and skips the network while fresh", function()
    local board = open()
    wait_for(function()
      return not board.loading and not board.fetching and board.me ~= nil
    end)
    lanes.close()

    local calls = 0
    local demo = require("lanes.providers.demo")
    local orig = demo.new
    demo.new = function(...)
      local p = orig(...)
      local get_tasks = p.get_tasks
      p.get_tasks = function(self, cb)
        calls = calls + 1
        get_tasks(self, cb)
      end
      return p
    end
    local again = open()
    demo.new = orig
    eq(false, again.loading, "rendered from cache without waiting")
    eq(13, #again.tasks)
    eq(0, calls, "no request while the cache is fresh")
  end)

  it("revalidates stale data in the background", function()
    cache.set("demo", { board = { id = "demo", name = "Old", statuses = { { name = "backlog" } } }, tasks = {} })
    -- make it stale
    local entry = cache.get("demo")
    entry.time = os.time() - 3600
    local board = open()
    eq("Old", board.board.name, "stale data is shown first")
    eq(true, board.fetching)
    wait_for(function()
      return not board.fetching
    end)
    eq("Demo Board", board.board.name)
    eq(13, #board.tasks)
  end)

  it("r forces a refresh", function()
    local board = open()
    wait_for(function()
      return not board.fetching
    end)
    feed("r")
    eq(true, board.fetching)
  end)
end)
