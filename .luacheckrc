-- Neovim runs LuaJIT; `vim` is its API. Tests are scripts run with `nvim -l`.
std = "luajit"
globals = { "vim" }
max_line_length = 140
files["tests"] = { read_globals = { "arg" } }
exclude_files = { ".claude", "tasks" }
