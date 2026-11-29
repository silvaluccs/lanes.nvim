local clickup = require("lanes.providers.clickup")

describe("clickup.normalize_task", function()
  it("maps the API shape to the board model", function()
    local t = clickup.normalize_task({
      id = "abc",
      custom_id = "DEV-1",
      name = "  Do the thing ",
      status = { status = "in progress", color = "#fff" },
      url = "https://example.com/t/abc",
      assignees = { { id = 7, username = "Jane Doe", color = "#123456", initials = "JD" } },
      tags = { { name = "api", tag_bg = "#3e63dd", tag_fg = "#3e63dd" } },
      priority = { priority = "high", color = "#ffcc00" },
      due_date = "1700000000000",
      markdown_description = "# hi",
    })
    eq("abc", t.id)
    eq("Do the thing", t.name)
    eq("in progress", t.status)
    eq("7", t.assignees[1].id)
    eq("Jane Doe", t.assignees[1].name)
    eq({ name = "api", bg = "#3e63dd", fg = "#3e63dd" }, t.tags[1])
    eq({ name = "high", color = "#ffcc00" }, t.priority)
    eq(1700000000000, t.due)
    eq("# hi", t.description)
  end)

  it("tolerates missing optional fields", function()
    local t = clickup.normalize_task({ id = 1, name = "x", status = { status = "open" } })
    eq({}, t.assignees)
    eq({}, t.tags)
    eq(nil, t.priority)
    eq(nil, t.due)
  end)
end)

describe("clickup.normalize_comment", function()
  it("uses comment_text or joins rich text parts", function()
    eq("hello", clickup.normalize_comment({ id = 1, comment_text = "hello", user = { id = 1 }, date = "1" }).text)
    local c = clickup.normalize_comment({ id = 2, comment = { { text = "a" }, { text = "b" } }, user = { id = 1 } })
    eq("ab", c.text)
  end)
end)

describe("clickup.resolve_token", function()
  it("prefers explicit token, then token_cmd, then env", function()
    eq("t1", (clickup.resolve_token({ token = "t1", token_cmd = "echo t2" })))
    eq("t2", (clickup.resolve_token({ token_cmd = { "echo", "t2" } })))
    vim.env.LANES_TEST_TOKEN = "t3"
    eq("t3", (clickup.resolve_token({ token_env = "LANES_TEST_TOKEN" })))
    vim.env.LANES_TEST_TOKEN = nil
  end)
  it("reports a missing token", function()
    local token, err = clickup.resolve_token({ token_env = "LANES_DOES_NOT_EXIST" })
    eq(nil, token)
    ok(err:find("LANES_DOES_NOT_EXIST"))
  end)
end)

describe("clickup.new", function()
  it("requires a list id", function()
    local p, err = clickup.new({ token = "x" })
    eq(nil, p)
    ok(err:find("list_id"))
  end)
end)

describe("clickup.get_tasks", function()
  local http = require("lanes.http")
  local function capture(opts)
    local seen = {}
    local orig = http.request
    http.request = function(req, cb)
      seen[#seen + 1] = req
      cb(nil, { tasks = {}, last_page = true })
    end
    local p = clickup.new(vim.tbl_extend("force", { token = "x", list_id = "L" }, opts))
    p:get_tasks(function() end)
    http.request = orig
    return seen[1]
  end

  it("reads the list, including tasks shared from other lists", function()
    local req = capture({ include_closed = true })
    ok(req.url:find("/list/L/task$"))
    eq("true", req.query.include_timl)
    eq("true", req.query.include_closed)
    eq("GET", req.method)
  end)

  it("reads through the board view when view_id is set", function()
    local req = capture({ view_id = "V" })
    ok(req.url:find("/view/V/task$"))
    eq(nil, req.query.include_timl)
  end)
end)
