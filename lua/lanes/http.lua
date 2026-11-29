--- Minimal async HTTP client on top of curl.
---
--- Options (including the auth header) are sent through curl's stdin config
--- (`curl -K -`) so secrets never show up in the process list.
local M = {}

---@param s string
---@return string
function M.quote(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
  return '"' .. s .. '"'
end

---@class lanes.HttpRequest
---@field method? "GET"|"POST"|"PUT"|"DELETE"
---@field url string
---@field headers? table<string, string>
---@field query? table<string, string|number|boolean>
---@field body? table
---@field timeout? integer seconds

---@param query? table<string, string|number|boolean>
local function encode_query(query)
  if not query or vim.tbl_isempty(query) then
    return ""
  end
  local parts = {}
  for k, v in pairs(query) do
    parts[#parts + 1] = k .. "=" .. vim.uri_encode(tostring(v), "rfc3986")
  end
  table.sort(parts)
  return "?" .. table.concat(parts, "&")
end

--- Build the curl config file for a request.
---@param req lanes.HttpRequest
---@return string
function M.build_config(req)
  local lines = {
    "url = " .. M.quote(req.url .. encode_query(req.query)),
    "request = " .. M.quote(req.method or "GET"),
    "silent",
    "show-error",
    "compressed",
    "max-time = " .. (req.timeout or 30),
    'write-out = "\\n%{http_code}"',
  }
  local headers = vim.tbl_extend("force", { Accept = "application/json" }, req.headers or {})
  if req.body then
    headers["Content-Type"] = "application/json"
  end
  local names = vim.tbl_keys(headers)
  table.sort(names)
  for _, name in ipairs(names) do
    lines[#lines + 1] = "header = " .. M.quote(name .. ": " .. headers[name])
  end
  if req.body then
    lines[#lines + 1] = "data-binary = " .. M.quote(vim.json.encode(req.body))
  end
  return table.concat(lines, "\n") .. "\n"
end

--- Split curl stdout into body and status code.
---@param stdout string
---@return string body, integer? status
function M.parse_output(stdout)
  local body, code = (stdout or ""):match("^(.*)\n(%d%d%d)%s*$")
  if not code then
    return stdout or "", nil
  end
  return body, tonumber(code)
end

---@alias lanes.Callback fun(err?: string, result?: any)

---@param req lanes.HttpRequest
---@param cb lanes.Callback called on the main loop
function M.request(req, cb)
  local ok, err = pcall(vim.system, { "curl", "-K", "-" }, { stdin = M.build_config(req), text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        return cb(("curl failed (%d): %s"):format(res.code, vim.trim(res.stderr or "")))
      end
      local body, status = M.parse_output(res.stdout)
      local decoded
      if body ~= "" then
        local okj, val = pcall(vim.json.decode, body, { luanil = { object = true, array = true } })
        decoded = okj and val or nil
      end
      if not status or status >= 400 then
        local msg = type(decoded) == "table" and (decoded.err or decoded.error or decoded.message) or body
        return cb(("HTTP %s: %s"):format(status or "?", vim.trim(tostring(msg or ""))))
      end
      cb(nil, decoded)
    end)
  end)
  if not ok then
    vim.schedule(function()
      cb("could not start curl: " .. tostring(err))
    end)
  end
end

return M
