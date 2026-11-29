local M = {}

function M.check()
  local health = vim.health
  health.start("lanes.nvim")

  if vim.fn.has("nvim-0.10") == 1 then
    health.ok("Neovim " .. tostring(vim.version()))
  else
    health.error("Neovim >= 0.10 is required")
  end

  if vim.fn.executable("curl") == 1 then
    health.ok("curl found")
  else
    health.error("curl not found in $PATH")
  end

  local config = require("lanes.config")
  if not config.configured then
    config.setup()
  end
  local opts = config.options
  health.info("provider: " .. tostring(opts.provider))
  if opts.read_only then
    health.info("read-only mode is ON (no status changes or comments)")
  end

  if opts.provider == "clickup" then
    if opts.clickup.list_id then
      health.ok("clickup.list_id is set")
    else
      health.warn("clickup.list_id is not set", { "Set it in setup() or run `:Lanes open <list_id>`" })
    end
    local token, err = require("lanes.providers.clickup").resolve_token(opts.clickup)
    if token then
      health.ok("API token resolved")
    else
      health.error(err or "API token not found", {
        "Create a personal token in ClickUp: Settings > Apps > API Token",
        "Then `export CLICKUP_API_TOKEN=pk_...` or set `clickup.token_cmd`",
      })
    end
  end

  local has_nerd = vim.g.have_nerd_font
  if has_nerd == false then
    health.warn("vim.g.have_nerd_font is false: override `ui.icons` if glyphs look broken")
  end
end

return M
