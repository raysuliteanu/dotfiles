-- sesh.lua: sesh-style session and directory switcher for Rex.
--
-- Features:
--   - Fuzzy-finds open sessions across local and remote Rex hosts (with
--     offline host indicators) plus zoxide / ~/.config / fd directories.
--   - Remembers the previous session so you can toggle back and forth.
--   - Hybrid UI ("auto"): opens fzf in a floating layer for local sessions,
--     and Rex's native palette (rex.ui.pick) when focused on a remote host
--     so nothing needs to be installed on remote machines.
--
-- Usage in ~/.config/rex/init.lua:
--   require("sesh").setup({
--     key = "ctrl+space>s", -- set false to only register actions
--   })

local M = {}

local function default_script()
	local src = debug.getinfo(1, "S").source
	if type(src) == "string" and src:sub(1, 1) == "@" then
		local dir = src:sub(2):match("^(.+)/[^/]+$")
		if dir ~= nil then
			return dir .. "/sesh-pick"
		end
	end
	local cfg = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
	return cfg .. "/rex/sesh-pick"
end

local function trim(s)
	return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function build_env(opts, ctx, include_host)
	local env = {
		PICK_CURRENT = (ctx and ctx.session_id) or "",
	}
	if include_host then
		env.PICK_HOST = (ctx and ctx.server) or ""
	end
	if opts.remote_timeout ~= nil then
		env.REX_SESH_REMOTE_TIMEOUT = tostring(opts.remote_timeout)
	end
	if opts.configs_dir ~= nil then
		env.REX_SESH_CONFIGS_DIR = tostring(opts.configs_dir)
	end
	if opts.find_dir ~= nil then
		env.REX_SESH_FIND_DIR = tostring(opts.find_dir)
	end
	if opts.find_depth ~= nil then
		env.REX_SESH_FIND_DEPTH = tostring(opts.find_depth)
	end
	return env
end

local function resolve_local_label(opts, ctx)
	if type(opts.local_label) == "string" and opts.local_label ~= "" then
		return opts.local_label
	end
	if ctx and ctx.client_id and ctx.client_id ~= "" then
		local ok, info = pcall(rex.call, "client.inspect", { client_id = ctx.client_id })
		if
			ok
			and type(info) == "table"
			and info.client
			and info.client.info
			and type(info.client.info.label) == "string"
			and info.client.info.label ~= ""
		then
			return info.client.info.label
		end
	end
	local hr = rex.exec({ "hostname", "-s" })
	if hr and hr.ok then
		local h = trim(hr.stdout)
		if h ~= "" then
			return h
		end
	end
	return "local"
end

local function run_native_picker(opts, ctx)
	local local_label = resolve_local_label(opts, ctx)
	local res, err = rex.exec({ opts.script, "--list", "all" }, {
		env = build_env(opts, ctx, true),
	})
	if res == nil or not res.ok then
		error("sesh-pick --list failed: " .. (err or res and res.stderr or "unknown error"), 0)
	end

	local items, seen = {}, {}
	for line in (res.stdout or ""):gmatch("[^\r\n]+") do
		if #items >= 2000 then
			break
		end
		if not seen[line] then
			seen[line] = true
			local kind, display, _, host = line:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$")
			if kind ~= nil then
				local clean = display:gsub("\27%[[0-9;]*m", ""):gsub("^%s+", "")
				if kind == "s" then
					local label = clean:gsub(" %([^()]+%)$", "")
					if host == "" then
						table.insert(items, {
							id = line,
							title = label,
							detail = ctx.server ~= nil and local_label or "local",
							icon = ctx.server ~= nil and "server" or "terminal",
						})
					elseif host == ctx.server then
						table.insert(items, {
							id = line,
							title = label,
							detail = ctx.server,
							icon = "terminal",
						})
					else
						table.insert(items, {
							id = line,
							title = label,
							detail = host,
							icon = "server",
						})
					end
				elseif kind == "o" then
					table.insert(items, {
						id = line,
						title = clean,
						detail = "offline",
						icon = "server",
					})
				else
					table.insert(items, {
						id = line,
						title = clean,
						detail = (host ~= "" and host) or (ctx.server ~= nil and local_label or "local"),
						icon = "folder",
					})
				end
			end
		end
	end

	local choice = rex.ui.pick({
		title = "Sessions and Directories…",
		placeholder = "Filter sessions or directories",
		items = items,
	})
	if choice == nil then
		return
	end

	local apply_res, apply_err = rex.exec(
		{ opts.script, "--apply", choice, ctx.client_id or "", ctx.session_id or "" },
		{ env = build_env(opts, ctx, true) }
	)
	if apply_res == nil or not apply_res.ok then
		error("sesh-pick --apply failed: " .. (apply_err or apply_res and apply_res.stderr or "unknown error"), 0)
	end
end

local function run_fzf_layer(opts, ctx)
	local _, err = rex.session.new_layer({
		bounds = opts.bounds,
		focus = true,
		layout = rex.layout.block({
			flavor = "com.superlogical.terminal.shell",
			options = {
				command = { opts.script, ctx.client_id or "", ctx.session_id or "" },
				env = build_env(opts, ctx, false),
			},
		}),
	})
	if err ~= nil then
		error(err, 0)
	end
end

function M.setup(user_opts)
	local opts = {
		key = "ctrl+space>s",
		last_key = false,
		script = default_script(),
		bounds = { 0.15, 0.1, 0.7, 0.8 },
		picker = "auto",
		local_label = nil,
		remote_timeout = nil,
		configs_dir = nil,
		find_dir = nil,
		find_depth = nil,
	}
	if type(user_opts) == "table" then
		for k, v in pairs(user_opts) do
			opts[k] = v
		end
	end

	rex.action({
		name = "sesh",
		title = "Sessions and Directories…",
		description = "Switch to a local or remote Rex session, or open a directory as a session",
		run = function(ctx, _)
			local use_native = opts.picker == "native" or (opts.picker == "auto" and ctx.server ~= nil)
			if use_native then
				run_native_picker(opts, ctx)
			else
				run_fzf_layer(opts, ctx)
			end
		end,
	})

	rex.action({
		name = "sesh_last",
		title = "Last Session (sesh)",
		description = "Toggle back to the previous session switched via sesh",
		run = function(ctx, _)
			local res, err = rex.exec(
				{ opts.script, "--last", ctx.client_id or "", ctx.session_id or "" },
				{ env = build_env(opts, ctx, true) }
			)
			if res == nil or not res.ok then
				error("sesh-pick --last failed: " .. (err or res and res.stderr or "unknown error"), 0)
			end
		end,
	})

	if opts.key then
		rex.bind(opts.key, "sesh")
	end
	if opts.last_key then
		rex.bind(opts.last_key, "sesh_last")
	end
end

return M
