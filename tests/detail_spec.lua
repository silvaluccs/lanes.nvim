local lanes = require("lanes")
local Detail = require("lanes.ui.detail")

local function open_on(task_id, opts)
  lanes.close()
  lanes.setup(vim.tbl_deep_extend("force", { provider = "demo" }, opts or {}))
  local board = lanes.open()
  board.provider.latency = 0
  wait_for(function()
    return not board.loading and board.me ~= nil
  end)
  local task = board:find_task(task_id)
  board:reveal(task.status, task_id)
  feed("<CR>")
  local detail = Detail.current
  ok(detail, "detail opened")
  wait_for(function()
    return detail.comments ~= nil and not detail.loading_task
  end)
  return board, detail
end

local function text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

describe("detail", function()
  it("shows description and comments", function()
    local _, d = open_on("106")
    ok(text(d.bufs.header):find("Paginate the activity feed", 1, true))
    ok(text(d.bufs.desc):find("Acceptance criteria", 1, true))
    local comments = text(d.bufs.comments)
    ok(comments:find("Ana Costa", 1, true))
    ok(comments:find("You", 1, true), "own comments are labelled")
    eq(d.wins.comments, vim.api.nvim_get_current_win())
  end)

  it("aligns my comments to the right", function()
    local _, d = open_on("106")
    local width = vim.api.nvim_win_get_width(d.wins.comments)
    for _, l in ipairs(vim.api.nvim_buf_get_lines(d.bufs.comments, 0, -1, false)) do
      if l:find("deprecation", 1, true) then
        ok(l:match("^%s+") and #l:match("^%s+") > 2, "bubble is indented")
        ok(vim.api.nvim_strwidth(l) <= width)
      end
    end
  end)

  it("sends a comment", function()
    local board, d = open_on("106")
    feed("i")
    eq(d.wins.input, vim.api.nvim_get_current_win())
    vim.api.nvim_buf_set_lines(d.bufs.input, 0, -1, false, { "Looks good to me" })
    vim.cmd.stopinsert()
    d:send()
    wait_for(function()
      return #board.provider.calls == 1 and #(d.comments or {}) == 4
    end)
    eq({ "comment:106" }, board.provider.calls)
    eq("", text(d.bufs.input))
    ok(text(d.bufs.comments):find("Looks good to me", 1, true))
  end)

  it("does not send in read-only mode", function()
    local board, d = open_on("106", { read_only = true })
    local orig = vim.notify
    vim.notify = function() end
    pcall(vim.api.nvim_buf_set_lines, d.bufs.input, 0, -1, false, { "nope" })
    d:send()
    vim.notify = orig
    eq({}, board.provider.calls)
    lanes.setup({ provider = "demo" })
  end)

  it("cycles panes and closes back to the board", function()
    local board, d = open_on("106")
    feed("<Tab>")
    eq(d.wins.input, vim.api.nvim_get_current_win())
    feed("<Tab>")
    eq(d.wins.desc, vim.api.nvim_get_current_win())
    feed("q")
    eq(nil, Detail.current)
    ok(board:is_slot(vim.api.nvim_get_current_win()), "focus back on the board")
  end)

  it("changes status without stealing focus", function()
    local board, d = open_on("106")
    local select = vim.ui.select
    vim.ui.select = function(items, _, cb)
      cb(items[5]) -- review
    end
    feed("s")
    vim.ui.select = select
    wait_for(function()
      return #board.provider.calls == 1
    end)
    eq("review", d.task.status)
    eq(true, Detail.current ~= nil)
    ok(d:owns(vim.api.nvim_get_current_win()), "focus stays in the detail view")
    ok(text(d.bufs.header):find("REVIEW", 1, true))
  end)
end)

describe("detail focus", function()
  it("only closes with q", function()
    local board, d = open_on("106")
    feed("<Esc>")
    eq(d, Detail.current)
    vim.api.nvim_set_current_win(board.slots[1])
    wait_for(function()
      return d:owns(vim.api.nvim_get_current_win())
    end, "focus returned to the task view")
    eq(d, Detail.current)
    feed("q")
    eq(nil, Detail.current)
  end)
end)
