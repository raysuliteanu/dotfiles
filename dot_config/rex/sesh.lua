-- sesh-style session and directory switcher for Rex.
-- Loaded as a configuration module, or run by `rex do` for the fzf pane.
local M = {}

local function source_path()
    local source = debug.getinfo(1, "S").source
    if source:sub(1, 2) == "@/" then return source:sub(2) end
    local config = os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")
    return config .. "/rex/sesh.lua"
end

local function trim(s)
    return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function path_env()
    local home = os.getenv("HOME") or ""
    local path = os.getenv("PATH") or ""
    -- GUI-launched Rex may not inherit the shell's PATH.
    for _, dir in ipairs({
        home .. "/bin",
        home .. "/.local/bin",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        home .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS",
    }) do
        if not (":" .. path .. ":"):find(":" .. dir .. ":", 1, true) then
            path = dir .. ":" .. path
        end
    end
    return path
end

local function options_env(opts, ctx, include_host)
    local env = {
        PATH = path_env(),
        PICK_CURRENT = ctx.session_id or "",
    }
    if include_host then env.PICK_HOST = ctx.server or "" end
    if opts.remote_timeout ~= nil then env.REX_SESH_REMOTE_TIMEOUT = tostring(opts.remote_timeout) end
    if opts.configs_dir ~= nil then env.REX_SESH_CONFIGS_DIR = tostring(opts.configs_dir) end
    if opts.find_dir ~= nil then env.REX_SESH_FIND_DIR = tostring(opts.find_dir) end
    if opts.find_depth ~= nil then env.REX_SESH_FIND_DEPTH = tostring(opts.find_depth) end
    return env
end

local function settings(opts, ctx)
    local home = os.getenv("HOME") or ""
    return {
        home = home,
        state_dir = (os.getenv("XDG_STATE_HOME") or (home .. "/.local/state")) .. "/rex",
        timeout = tostring(opts.remote_timeout or os.getenv("REX_SESH_REMOTE_TIMEOUT") or "3s"),
        configs = opts.configs_dir or os.getenv("REX_SESH_CONFIGS_DIR") or os.getenv("XDG_CONFIG_HOME") or (home .. "/.config"),
        find_dir = opts.find_dir or os.getenv("REX_SESH_FIND_DIR") or home,
        find_depth = tostring(opts.find_depth or os.getenv("REX_SESH_FIND_DEPTH") or 2),
        current = ctx.session_id or "",
        -- nil means that the fzf pane must discover the current host.
        current_host = ctx.server,
        env = { PATH = path_env() },
    }
end

local function run(cfg, argv, extra)
    local opts = { env = cfg.env }
    if extra then for k, v in pairs(extra) do opts[k] = v end end
    local res, err = rex.exec(argv, opts)
    if not res then return nil, err end
    if not res.ok then return nil, res.stderr ~= "" and res.stderr or ("command failed: " .. argv[1]) end
    return res
end

local function decode(s)
    local ok, value = pcall(rex.json.decode, s or "")
    if ok and type(value) == "table" then return value end
    return nil
end

local function remote_argv(cfg, host, ...)
    local argv = { "rex" }
    if host and host ~= "" then
        argv[#argv + 1], argv[#argv + 2], argv[#argv + 3], argv[#argv + 4] = "--timeout", cfg.timeout, "-S", host
    end
    for _, arg in ipairs({ ... }) do argv[#argv + 1] = arg end
    return argv
end

local function cli_json(cfg, host, ...)
    local r, err = run(cfg, remote_argv(cfg, host, ...))
    if not r then return nil, err end
    return decode(r.stdout), "invalid JSON from rex"
end

local function local_call(cfg, method, args, cli_args)
    -- rex.call follows the focused session, which can be on a remote server.
    if cfg.current_host and cfg.current_host ~= "" then
        return cli_json(cfg, "", unpack(cli_args))
    end
    return rex.call(method, args or {})
end

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local value = f:read("*a")
    f:close()
    return value
end

local function write_file(path, value)
    local f, err = io.open(path, "w")
    if not f then error(err, 0) end
    local ok, write_err = f:write(value)
    local closed, close_err = f:close()
    if not ok or not closed then error(write_err or close_err, 0) end
end

local function mkdir(cfg, path)
    local r, err = run(cfg, { "mkdir", "-p", path })
    if not r then error(err, 0) end
end

local function read_last(cfg)
    local raw = read_file(cfg.state_dir .. "/sesh-last")
    if not raw then return "", "" end
    raw = raw:gsub("\n+$", "")
    local host, id = raw:match("^([^\t]*)\t(.*)$")
    return host or "", id or raw
end

local function last_host(cfg, local_sessions, hosts)
    if cfg.current_host ~= nil then return cfg.current_host end
    for _, s in ipairs(local_sessions or {}) do
        if s.session_id == cfg.current then return "" end
    end
    for _, h in ipairs(hosts or {}) do
        for _, s in ipairs(h.sessions or {}) do
            if s.session_id == cfg.current then return h.label end
        end
    end
    return ""
end

local function sessions(cfg)
    local local_result = local_call(cfg, "session.list", {}, { "ls", "--json" }) or {}
    local host_result = local_call(cfg, "hosts.list", {}, { "hosts", "--json" }) or {}
    local status = local_call(cfg, "server.status", {}, { "whoami", "--json" }) or {}
    local hosts = {}
    for _, entry in ipairs(host_result.hosts or {}) do
        local host = entry.host or entry
        if host.label and host.label ~= "" and host.host_id ~= status.host_id then
            local argv = remote_argv(cfg, host.label, "ls", "--json")
            local handle = rex.exec.start(argv, { env = cfg.env })
            hosts[#hosts + 1] = { label = host.label, handle = handle }
        end
    end
    for _, host in ipairs(hosts) do
        local result = host.handle and host.handle:wait()
        local decoded = result and result.ok and decode(result.stdout)
        host.sessions = decoded and decoded.sessions or nil
        host.handle = nil
    end
    local last_h, last_id = read_last(cfg)
    local items = {}
    local function add(list, host)
        for _, s in ipairs(list or {}) do
            if s.session_id ~= cfg.current then
                items[#items + 1] = {
                    kind = "s", title = s.label or s.session_id, value = s.session_id, host = host,
                    last = s.session_id == last_id and host == last_h,
                }
            end
        end
    end
    add(local_result.sessions, "")
    for _, h in ipairs(hosts) do if h.sessions then add(h.sessions, h.label) end end
    -- Stable partition, unlike table.sort with equal keys.
    local ordered = {}
    for _, item in ipairs(items) do if item.last then ordered[#ordered + 1] = item end end
    for _, item in ipairs(items) do if not item.last then ordered[#ordered + 1] = item end end
    for _, h in ipairs(hosts) do
        if not h.sessions then ordered[#ordered + 1] = { kind = "o", title = "(" .. h.label .. " - offline)", value = h.label, host = h.label } end
    end
    return ordered, local_result.sessions or {}, hosts
end

local function directory_items(output, home, host)
    local result = {}
    for dir in (output or ""):gmatch("[^\r\n]+") do
        dir = dir:gsub("/$", "")
        if dir ~= "" then
            local title = dir
            if dir == home then title = "~"
            elseif dir:sub(1, #home + 1) == home .. "/" then title = "~" .. dir:sub(#home + 1) end
            result[#result + 1] = { kind = "d", title = title, value = dir, host = host or "" }
        end
    end
    return result
end

local function remote_directories(cfg, host)
    local sid = cfg.current
    if sid == "" then
        local list = cli_json(cfg, host, "ls", "--json") or {}
        sid = list.sessions and list.sessions[1] and list.sessions[1].session_id or ""
    end
    if sid == "" then return {} end
    local cmd = 'export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"; printf "H:%s\\n" "$HOME"; (command -v zoxide >/dev/null 2>&1 && zoxide query -l || find "$HOME" -maxdepth 2 -mindepth 1 -type d 2>/dev/null) | sed "s/^/D:/"'
    local args = rex.json.encode({ flavor = "com.superlogical.terminal.shell", label = "sesh-dirs", options = { command = { "sh", "-c", cmd }, exit = { on_completion = false } } })
    local block = cli_json(cfg, host, "api", "call", "-s", sid, "session.new_block", args)
    if not block or not block.block_id then return {} end
    local bid = block.block_id
    run(cfg, remote_argv(cfg, host, "wait", "-s", sid, bid, "--for", "4s"))
    local captured = run(cfg, remote_argv(cfg, host, "capture", "-s", sid, "-b", bid, "--trim", "--unwrap"))
    run(cfg, remote_argv(cfg, host, "block", "close", bid))
    local home, dirs = nil, {}
    for line in ((captured and captured.stdout) or ""):gmatch("[^\r\n]+") do
        if not home then home = line:match("^H:(.*)$") end
        local dir = line:match("^D:(.*)$")
        if dir then dirs[#dirs + 1] = dir end
    end
    return home and directory_items(table.concat(dirs, "\n"), home, host) or {}
end

local function directories(cfg, view)
    if view == "zoxide" and cfg.current_host and cfg.current_host ~= "" then return remote_directories(cfg, cfg.current_host) end
    local r
    if view == "zoxide" then
        r = run(cfg, { "zoxide", "query", "-l" })
        if not r then r = run(cfg, { "find", cfg.home, "-maxdepth", "2", "-mindepth", "1", "-type", "d" }) end
    else
        local dir = view == "configs" and cfg.configs or cfg.find_dir
        local depth = view == "configs" and "1" or cfg.find_depth
        r = run(cfg, { "fd", "-H", "-d", depth, "-t", "d", "-E", ".Trash", ".", dir })
            or run(cfg, { "fdfind", "-H", "-d", depth, "-t", "d", "-E", ".Trash", ".", dir })
            or run(cfg, { "find", dir, "-maxdepth", depth, "-mindepth", "1", "-type", "d", "-not", "-path", "*/.Trash*" })
    end
    return directory_items(r and r.stdout, cfg.home, "")
end

local function list(cfg, view)
    if view == "sessions" then return sessions(cfg) end
    if view == "all" then
        local items = sessions(cfg)
        for _, item in ipairs(directories(cfg, "zoxide")) do items[#items + 1] = item end
        return items
    end
    return directories(cfg, view)
end

local function session_list(cfg, host)
    if host == "" then return local_call(cfg, "session.list", {}, { "ls", "--json" }) end
    return cli_json(cfg, host, "ls", "--json")
end

local function directory_session(cfg, path, host)
    if path:sub(1, 1) ~= "/" then error("sesh: expected an absolute directory path", 0) end
    local status
    if host == "" then status = local_call(cfg, "server.status", {}, { "whoami", "--json" })
    else status = cli_json(cfg, host, "whoami", "--json") end
    if not status or not status.host_id or status.host_id == "" then error("sesh: could not identify the Rex host", 0) end
    -- Preserve the existing host-id/path keyed records.
    local hash, hash_err = run(cfg, { "shasum", "-a", "256" }, { stdin = status.host_id .. "\0" .. path })
    if not hash then error(hash_err, 0) end
    local key = hash.stdout:match("^(%x+)")
    if not key then error("sesh: invalid directory state key", 0) end
    local dir = cfg.state_dir .. "/sesh-directories"
    local record = dir .. "/" .. key
    local result = session_list(cfg, host)
    if not result then error("sesh: could not list sessions", 0) end
    local id = read_file(record)
    id = id and id:gsub("\n+$", "")
    local labels = {}
    for _, s in ipairs(result.sessions or {}) do
        if id and s.session_id == id then return id end
        labels[s.label] = true
    end
    local name = path:match("([^/]+)/*$") or "/"
    if name:sub(1, 1) == "-" then name = "_" .. name end
    if labels[name] then
        local parent = path:gsub("/*$", ""):match("^(.*)/[^/]+$") or "/"
        parent = parent:match("([^/]+)/*$") or "/"
        local base = name .. " [" .. parent .. "]"
        name = base
        local n = 2
        while labels[name] do name = base .. " " .. n; n = n + 1 end
    end
    mkdir(cfg, dir)
    local pending, err = run(cfg, { "mktemp", dir .. "/.pending.XXXXXXXX" })
    if not pending then error(err, 0) end
    local tmp = trim(pending.stdout)
    local created, create_err
    if host == "" and (not cfg.current_host or cfg.current_host == "") then
        created, create_err = rex.call("session.create", { label = name, initial_windows = { { layout = { block = { flavor = "com.superlogical.terminal.shell", options = { cwd = path } } } } } })
    else
        created, create_err = cli_json(cfg, host, "new", name, "-c", path, "--json")
    end
    if not created or not created.session_id or created.session_id == "" then
        os.remove(tmp)
        error("sesh: could not create session: " .. tostring(create_err), 0)
    end
    local ok, write_err = pcall(write_file, tmp, created.session_id .. "\n")
    if ok then ok, write_err = os.rename(tmp, record) end
    if not ok then os.remove(tmp); error(write_err, 0) end
    return created.session_id
end

local function select_session(cfg, id, host, client)
    local r, err
    if host == "" and (not cfg.current_host or cfg.current_host == "") then
        r, err = rex.call("client.perform", { client_id = client, action = "session.select", args = { session_id = id } })
    else
        local target = client
        if host ~= "" then
            local clients = cli_json(cfg, "", "client", "ls", "--json") or {}
            for _, c in ipairs(clients.clients or {}) do
                if c.client_id == client and c.info and c.info.label and c.info.label ~= "" then target = c.info.label; break end
            end
            if target == client then
                local remote = cli_json(cfg, host, "client", "ls", "--json") or {}
                for _, c in ipairs(remote.clients or {}) do
                    if c.info and c.info.kind == "app" then target = c.client_id; break end
                end
            end
        end
        local argv = remote_argv(cfg, host, "-C", target, "do", "session.select", "session_id=" .. id)
        r, err = run(cfg, argv)
    end
    if not r then error("sesh: could not select session: " .. tostring(err), 0) end
    if cfg.current ~= "" and id ~= cfg.current then
        local origin = cfg.current_host
        if origin == nil then
            local _, local_sessions, hosts = sessions(cfg)
            origin = last_host(cfg, local_sessions, hosts)
        end
        mkdir(cfg, cfg.state_dir)
        write_file(cfg.state_dir .. "/sesh-last", origin .. "\t" .. cfg.current .. "\n")
    end
end

local function apply(cfg, item, client)
    if not item or item.kind == "o" then return end
    local host = item.host or ""
    local id = item.kind == "d" and directory_session(cfg, item.value, host) or item.value
    if item.kind == "s" or item.kind == "d" then select_session(cfg, id, host, client) end
end

local function fzf_row(item)
    local display = item.title:gsub("[\r\n\t]", " ")
    if item.kind == "s" then
        if item.host ~= "" then display = display .. " (" .. item.host:gsub("[\r\n\t]", " ") .. ")" end
        display = "\27[32m● " .. display .. "\27[0m"
    elseif item.kind == "o" then display = "\27[2m○ " .. display .. "\27[0m"
    else display = "  " .. display end
    return item.kind .. "\t" .. display .. "\t" .. rex.json.encode(item)
end

local function quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function run_script(args)
    local cfg = settings({}, { session_id = os.getenv("PICK_CURRENT") or args.current or "", server = os.getenv("PICK_HOST") })
    local view = args.view or "all"
    if args.mode == "list" then
        for _, item in ipairs(list(cfg, view)) do print(fzf_row(item)) end
    elseif args.mode == "fzf" then
        local rows = {}
        for _, item in ipairs(list(cfg, "all")) do rows[#rows + 1] = fzf_row(item) end
        local function reload(which)
            return quote("rex") .. " do " .. quote(source_path()) .. " mode=list view=" .. quote(which)
        end
        local result = run(cfg, {
            "fzf", "--ansi", "--delimiter=\t", "--with-nth=2", "--no-sort", "--border",
            "--prompt=⚡  ", "--border-label= rex sessions ", "--header=  ^a all ^g configs ^f find",
            "--bind=tab:down,btab:up",
            "--bind=ctrl-a:change-prompt(⚡  )+reload(" .. reload("all") .. ")",
            "--bind=ctrl-g:change-prompt(⚙️  )+reload(" .. reload("configs") .. ")",
            "--bind=ctrl-f:change-prompt(🔎  )+reload(" .. reload("find") .. ")",
        }, { stdin = table.concat(rows, "\n") .. "\n" })
        if result then
            local payload = result.stdout:match("^[^\t]*\t[^\t]*\t([^\r\n]+)")
            apply(cfg, decode(payload), args.client or "")
        end
    else
        error("sesh: unknown script mode", 0)
    end
end

local function local_label(opts, ctx)
    if type(opts.local_label) == "string" and opts.local_label ~= "" then return opts.local_label end
    if ctx.client_id and ctx.client_id ~= "" then
        local ok, info = pcall(rex.call, "client.inspect", { client_id = ctx.client_id })
        local label = ok and info and info.client and info.client.info and info.client.info.label
        if type(label) == "string" and label ~= "" then return label end
    end
    local r = rex.exec({ "hostname", "-s" })
    return r and r.ok and trim(r.stdout) ~= "" and trim(r.stdout) or "local"
end

local function native_picker(opts, ctx)
    local cfg = settings(opts, { session_id = ctx.session_id, server = ctx.server or "" })
    local label = local_label(opts, ctx)
    local items, choices = {}, {}
    for _, item in ipairs(list(cfg, "all")) do
        if #items >= 2000 then break end
        local id = tostring(#items + 1)
        choices[id] = item
        local detail, icon
        if item.kind == "o" then detail, icon = "offline", "server"
        elseif item.kind == "s" then
            detail = item.host ~= "" and item.host or (ctx.server and label or "local")
            icon = item.host == (ctx.server or "") and "terminal" or (item.host ~= "" and "server" or (ctx.server and "server" or "terminal"))
        else
            detail, icon = item.host ~= "" and item.host or (ctx.server and label or "local"), "folder"
        end
        items[#items + 1] = { id = id, title = item.title, detail = detail, icon = icon }
    end
    local choice = rex.ui.pick({ title = "Sessions and Directories…", placeholder = "Filter sessions or directories", items = items })
    if choice then apply(cfg, choices[choice], ctx.client_id or "") end
end

function M.setup(user_opts)
    local opts = {
        key = "ctrl+space>s", last_key = false, script = source_path(),
        bounds = { 0.15, 0.1, 0.7, 0.8 }, picker = "auto",
    }
    if type(user_opts) == "table" then for k, v in pairs(user_opts) do opts[k] = v end end
    rex.action({
        name = "sesh", title = "Sessions and Directories…",
        description = "Switch to a local or remote Rex session, or open a directory as a session",
        run = function(ctx)
            if opts.picker == "native" or (opts.picker == "auto" and ctx.server ~= nil) then
                native_picker(opts, ctx)
            else
                local _, err = rex.session.new_layer({
                    bounds = opts.bounds, focus = true,
                    layout = rex.layout.block({ flavor = "com.superlogical.terminal.shell", options = {
                        command = { "rex", "do", opts.script, "mode=fzf", "client=" .. (ctx.client_id or ""), "current=" .. (ctx.session_id or "") },
                        env = options_env(opts, ctx, false),
                    } }),
                })
                if err then error(err, 0) end
            end
        end,
    })
    rex.action({
        name = "sesh_last", title = "Last Session (sesh)",
        description = "Toggle back to the previous session switched via sesh",
        run = function(ctx)
            local cfg = settings(opts, { session_id = ctx.session_id, server = ctx.server or "" })
            local host, id = read_last(cfg)
            if id ~= "" and id ~= cfg.current then select_session(cfg, id, host, ctx.client_id or "") end
        end,
    })
    if opts.key then rex.bind(opts.key, "sesh") end
    if opts.last_key then rex.bind(opts.last_key, "sesh_last") end
end

if rex.args ~= nil then
    run_script(rex.args)
    return
end
return M
