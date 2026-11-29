local lanes = require("lanes")
local Board = require("lanes.ui.board")

local function open(opts)
  lanes.setup(vim.tbl_deep_extend("force", { provider = "demo" }, opts or {}))
  local board = lanes.open()
  board.provider.latency = 0
  wait_for(function()
    return not board.loading
  end, "board loaded")
  return board
end

local function lines(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function column(board, name)
  for _, c in ipairs(board.columns) do
    if c.key == name then
      return c
    end
  end
end

describe("board", function()
  before_each(function()
    lanes.close()
  end)

  it("renders one column per status with its cards", function()
    local board = open()
    eq(8, #board.columns)
    ok(#board.slots >= 1)
    eq(board.slots[1], vim.api.nvim_get_current_win(), "focus is on the first column")
    ok(lines(column(board, "backlog").buf):find("Add dark mode", 1, true))
    eq(3, #column(board, "backlog").tasks)
  end)

  it("moves through cards and columns", function()
    local board = open()
    feed("j")
    eq("102", board:selected().id)
    feed("l")
    eq(2, board.col)
    eq("104", board:selected().id)
    feed("$")
    eq(8, board.col)
    eq(board.slots[#board.slots], vim.api.nvim_get_current_win(), "scrolled to the last column")
  end)

  it("cuts and pastes a card into another status", function()
    local board = open()
    feed("x")
    eq("101", board.clip)
    feed("llp")
    wait_for(function()
      return #board.provider.calls == 1
    end)
    eq({ "status:101:in progress" }, board.provider.calls)
    eq("in progress", board:find_task("101").status)
    eq("101", board:selected().id, "selection follows the card")
    eq(nil, board.clip)
  end)

  it("moves with shift(), when mapped by the user", function()
    local board = open()
    board:shift(1)
    wait_for(function()
      return #board.provider.calls == 1
    end)
    eq("ready", board:find_task("101").status)
  end)

  it("rolls back when the server rejects the change", function()
    local board = open()
    board.provider.fail = "boom"
    local notified
    local orig = vim.notify
    vim.notify = function(msg)
      notified = msg
    end
    board:shift(1)
    wait_for(function()
      return notified ~= nil and notified:find("boom") ~= nil
    end, "error notified")
    vim.notify = orig
    eq("backlog", board:find_task("101").status)
  end)

  it("never writes in read-only mode", function()
    local board = open({ read_only = true })
    local orig = vim.notify
    vim.notify = function() end
    board:shift(1)
    feed("xllp")
    vim.notify = orig
    eq({}, board.provider.calls)
    eq("backlog", board:find_task("101").status)
    lanes.setup({ provider = "demo" })
  end)

  it("filters cards", function()
    local board = open()
    board.filter = "infra"
    board:rebuild()
    eq(1, #column(board, "backlog").tasks)
    eq(3, column(board, "backlog").total)
  end)

  it("hides empty columns while keeping the active one", function()
    local board = open()
    board.filter = "webhook"
    board:rebuild()
    feed("E")
    eq(1, #board:visible())
    eq("blocked", board:active_column().key)
  end)

  it("closes everything", function()
    local board = open()
    local slots = vim.deepcopy(board.slots)
    feed("q")
    eq(nil, Board.current)
    for _, w in ipairs(slots) do
      eq(false, vim.api.nvim_win_is_valid(w))
    end
  end)
end)

describe("board keys", function()
  before_each(function()
    lanes.close()
  end)

  it("<Esc> never closes the board", function()
    local board = open()
    feed("<Esc>")
    eq(board, Board.current)
    feed("x<Esc>")
    eq(nil, board.clip, "<Esc> cancels the cut")
    eq(board, Board.current)
  end)

  it("<C-hjkl> only navigate, never move cards", function()
    local board = open()
    feed("<C-j>")
    eq("102", board:selected().id)
    feed("<C-k>")
    eq("101", board:selected().id)
    feed("<C-l>")
    eq(2, board.col)
    feed("<C-h>")
    eq(1, board.col)
    eq({}, board.provider.calls)
    eq("backlog", board:find_task("101").status)
  end)

  it("takes focus back instead of closing when a regular window is entered", function()
    local board = open()
    local regular
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(w).relative == "" then
        regular = w
      end
    end
    vim.api.nvim_set_current_win(regular)
    wait_for(function()
      return board:is_slot(vim.api.nvim_get_current_win())
    end, "focus returned to the board")
    eq(board, Board.current)
  end)
end)

describe("confirm_move", function()
  before_each(function()
    lanes.close()
  end)

  local function with_answer(answer, fn)
    local select = vim.ui.select
    vim.ui.select = function(items, _, cb)
      cb(answer and items[answer == "Yes" and 1 or 2] or nil)
    end
    fn()
    vim.ui.select = select
  end

  it("moves only after Yes", function()
    local board = open({ confirm_move = true })
    with_answer("No", function()
      feed("xlp")
    end)
    vim.wait(100)
    eq({}, board.provider.calls)
    eq("backlog", board:find_task("101").status)
    eq("ready", board:active_column().key, "still where the paste was attempted")
    with_answer("Yes", function()
      feed("hxlp")
    end)
    wait_for(function()
      return #board.provider.calls == 1
    end)
    eq({ "status:101:ready" }, board.provider.calls)
    eq("101", board:selected().id, "focus follows the card")
    ok(board:is_slot(vim.api.nvim_get_current_win()))
    lanes.setup({ provider = "demo" })
  end)
end)
