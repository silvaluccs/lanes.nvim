# lanes.nvim

A task board for Neovim. Browse your tasks by status, move cards between
columns, read the description and chat in the comments, all without leaving the editor.

```
 󰝘 Demo Board  13 tasks                                                       3/8    ? help
╭  ● BACKLOG  3 ──────────────────╮ ╭  ● READY  2 ────────────────────╮ ╭  ● IN PROGRESS  2 ──────────────╮
│▎ Add dark mode toggle to the    │ │  Investigate flaky integration  │ │  Paginate the activity feed     │
│▎ settings page                  │ │  test on CI                     │ │   You  󰈻 Normal  󰃭 02 Dec       │
│▎ 󰈻 Low                          │ │   Carla  󰈻 Urgent  󰃭 28 Nov     │ │   api                           │
│▎  ui                            │ │   bug                           │ │                                 │
│                                 │ │                                 │ │  Migrate image uploads to       │
│  Rate limit the public search   │ │  Export reports as CSV          │ │  object storage                 │
│  endpoint to avoid abuse from…  │ │   Ana  󰈻 Normal                 │ │   Bruno +1  󰈻 High              │
╰──────────────────────────── 1/3 ╯ ╰─────────────────────────────────╯ ╰─────────────────────────────────╯
```

## Features

- **Looks at home in your theme**: columns are panels tinted with the status
  colour, cards are rounded boxes, tags / statuses / assignees are rounded
  "bubbles", and every colour is derived from your colour scheme

- **Board view**: one column per status (with the status colour), cards show
  title, assignees, priority, due date and tags
- **Move cards**: cut a card with `x`, walk to another column and paste with `p`
  (or `<C-x>` / `<C-v>`), or pick a status with `s`
- **Optimistic updates** with automatic rollback when the server refuses a change
- **Cache**: the board opens instantly with the last known data and refreshes
  in the background (stale-while-revalidate), persisted across sessions
- **Task view**: header with all the metadata, the markdown description on the
  left and the comments on the right as a chat, with a reply box
- Filter by text (`/`), show only your tasks (`m`), hide empty columns (`E`)
- **Read-only mode** for when you only want to look
- No dependencies besides `curl`. The token is passed to curl through stdin,
  so it never shows up in the process list
- A demo provider with fictional data (`:Lanes demo`)

Currently the only remote provider is ClickUp (API v2).

## Requirements

- Neovim >= 0.10
- `curl`
- A [Nerd Font](https://www.nerdfonts.com/) (or override `ui.icons`)

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "silvaluccs/lanes.nvim",
  cmd = "Lanes",
  keys = {
    { "<leader>tb", "<cmd>Lanes<cr>", desc = "Task board" },
  },
  opts = {
    clickup = {
      list_id = "123456789", -- the list behind your board (its statuses become columns)
      view_id = nil, -- optional: a board view id, to load exactly what that view shows
      -- token_cmd = "security find-generic-password -s clickup -w",
    },
  },
}
```

Calling `setup()` is optional: the plugin also reads `vim.g.lanes`.

### Token

Create a personal token in ClickUp under *Settings → Apps → API Token*, then either:

- export it: `export CLICKUP_API_TOKEN=pk_...`, or
- keep it in a password manager and set `clickup.token_cmd` to the command that prints it.

Avoid putting the token in your (possibly public) dotfiles.

### Finding the list id

Open the list in ClickUp and look at the URL: `.../v/li/<list_id>`. Or pass it
when opening: `:Lanes open <list_id>`.

A board view URL looks like `.../v/b/<view_id>`. Setting `view_id` loads the
tasks through the view, so saved filters and tasks that also live in other
lists match what you see in the browser.

## Usage

| Command                | Description                              |
| ---------------------- | ---------------------------------------- |
| `:Lanes`               | Open the board                           |
| `:Lanes open [list]`   | Open the board (optionally another list) |
| `:Lanes demo`          | Open with fictional data                 |
| `:Lanes toggle`        | Toggle the board                         |
| `:Lanes refresh`       | Reload (bypasses the cache)              |
| `:Lanes clear-cache`   | Forget cached boards and tasks           |
| `:Lanes close`         | Close                                    |

`<Plug>(lanes-open)` and `<Plug>(lanes-toggle)` are available for mappings.

### Board keys

| Key                   | Action                                   |
| --------------------- | ---------------------------------------- |
| `j` / `k`, `<C-j>` / `<C-k>` | Next / previous card              |
| `h` / `l`, `<C-h>` / `<C-l>` | Previous / next column            |
| `gg` / `G`            | First / last card                        |
| `0` / `$`             | First / last column                      |
| `<CR>`                | Open the task (description + comments)   |
| `x` / `<C-x>`         | Cut the card (press again to cancel)     |
| `p` / `<C-v>`         | Paste: move the cut card to this column  |
| `s`                   | Pick a status                            |
| `/`                   | Filter by title, tag or assignee         |
| `m`                   | Only my tasks                            |
| `E`                   | Show / hide empty columns                |
| `r`                   | Reload from the server                   |
| `o` / `y`             | Open in the browser / copy URL           |
| `<Esc>`               | Cancel the cut                           |
| `q`                   | Close (the only key that closes the board) |
| `?`                   | Help                                     |

### Task keys

| Key                   | Action                                   |
| --------------------- | ---------------------------------------- |
| `<Tab>` / `<S-Tab>`   | Cycle description, comments, reply box   |
| `i` / `a` / `c`       | Write a comment                          |
| `<C-s>` (or `<CR>` in normal mode in the reply box) | Send |
| `s`                   | Change status                            |
| `o` / `y`             | Open in the browser / copy URL           |
| `r`                   | Reload from the server                   |
| `q`                   | Back to the board                        |

## Configuration

Defaults:

```lua
require("lanes").setup({
  provider = "clickup", -- or "demo"
  clickup = {
    token = nil, -- prefer token_cmd / token_env
    token_cmd = nil, -- string or list, e.g. { "pass", "show", "clickup" }
    token_env = "CLICKUP_API_TOKEN",
    list_id = nil,
    view_id = nil, -- load tasks through a board view
    include_closed = true, -- list mode only
    subtasks = false,
  },
  read_only = false, -- block every write (status changes and comments)
  confirm_move = false, -- ask before changing a status
  notify_all = false, -- notify watchers when you comment
  cache = {
    enabled = true, -- show cached data at once, refresh in the background
    persist = true, -- keep it in stdpath("cache")/lanes (files are 0600)
    ttl = 60, -- seconds during which cached data is not even revalidated
  },
  ui = {
    width = 0.96, -- fraction of the editor (or absolute columns)
    height = 0.92,
    column_width = 34, -- minimum; columns grow to fill the width
    max_title_lines = 2,
    border = "rounded",
    backdrop = 60, -- 0-100, false to disable
    hide_cursor = true,
    hide_empty = false,
    detail = { width = 0.88, height = 0.86, description_ratio = 0.56 },
    icons = { --[[ see lua/lanes/config.lua ]] },
  },
  keymaps = {
    board = { --[[ action = { keys } or false ]] },
    detail = {},
  },
})
```

Every key can be remapped or disabled, e.g. `keymaps = { board = { cut = { "d" }, mine = false } }`.

### Highlights

All groups are defined with `default = true` and derived from your colour scheme:
`LanesNormal`, `LanesBorder`, `LanesBorderActive`, `LanesCard`, `LanesCardSelected`,
`LanesCardCut`, `LanesCardTitle`, `LanesMuted`, `LanesAccent`, `LanesBubble`,
`LanesBubbleMine`, `LanesBackdrop`, `LanesOverdue`, `LanesSurface`, `LanesHeader`…
Column, card, tag and avatar colours are generated from the status / tag / user colours.

The rounded bubble ends use Nerd Font glyphs; set `ui.icons.pill_left` / `pill_right` to `""`
for square pills.

## Health

`:checkhealth lanes` checks curl, the token and the configuration.

## Development

```sh
make test   # nvim --headless --clean -l tests/run.lua
make lint   # stylua --check
```

Tests run against the in-memory demo provider, so they never touch a real account.

## License

MIT
