if vim.g.loaded_lanes then
  return
end
vim.g.loaded_lanes = true

if vim.fn.has("nvim-0.10") ~= 1 then
  vim.notify("lanes.nvim requires Neovim >= 0.10", vim.log.levels.ERROR)
  return
end

local subcommands = {
  open = function(args)
    require("lanes").open({ list_id = args[1] })
  end,
  demo = function()
    require("lanes").demo()
  end,
  toggle = function(args)
    require("lanes").toggle({ list_id = args[1] })
  end,
  close = function()
    require("lanes").close()
  end,
  refresh = function()
    require("lanes").refresh()
  end,
  ["clear-cache"] = function()
    require("lanes").clear_cache()
  end,
}

vim.api.nvim_create_user_command("Lanes", function(cmd)
  local args = cmd.fargs
  local sub = table.remove(args, 1) or "open"
  local fn = subcommands[sub]
  if not fn then
    -- `:Lanes <list_id>` is a shortcut for `:Lanes open <list_id>`
    return subcommands.open({ sub })
  end
  fn(args)
end, {
  nargs = "*",
  desc = "Open the task board",
  complete = function(arglead, line)
    if #vim.split(line, "%s+", { trimempty = true }) > (arglead == "" and 1 or 2) then
      return {}
    end
    return vim.tbl_filter(function(s)
      return vim.startswith(s, arglead)
    end, vim.tbl_keys(subcommands))
  end,
})

vim.keymap.set("n", "<Plug>(lanes-open)", function()
  require("lanes").open()
end, { desc = "Open the task board" })
vim.keymap.set("n", "<Plug>(lanes-toggle)", function()
  require("lanes").toggle()
end, { desc = "Toggle the task board" })
