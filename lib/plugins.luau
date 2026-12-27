-- The person's other plugins: which are on, what a look needs of them, and where they came from.
local calm = require("./calm")
local files = require("./files")
local look = require("./look")
local places = require("./places")
local words = require("./words")

local plugins = {}

-- `source` is where `tern plugin install` got it, as tern-up takes it: only GitHub, else nil.
export type Plugin = { id: string, name: string, folder: string, source: string?, author: string? }

-- A plugin's folder, for an entry in Tern's plugins folder: that folder, or for a linked one what its `.path` file names.
local function folder_of(entry: string): string
	local path = `{places.config}/plugins/{entry}`
	if entry:match("%.path$") then
		return ((files.read(path) or ""):match("^%s*(.*%S)") or ""):gsub("\\", "/")
	end
	return path
end

local function source_of(folder: string): (string?, string?)
	local ok, origin = pcall(tern.json.decode, files.read(folder .. "/.tern-origin.json") or "null")
	if not ok or type(origin) ~= "table" or type(origin.url) ~= "string" then
		return nil, nil
	end
	local owner, repository = origin.url:gsub("%.git$", ""):match("^https://github%.com/([%w_.-]+)/([%w_.-]+)$")
	local path = if type(origin.path) == "string" and origin.path ~= "" then "/" .. origin.path else ""
	if owner and path:match("^[%w_./-]*$") then
		return `github.com/{owner}/{repository}{path}`, owner
	end
	return nil, nil
end

-- Those but `off` and this one.
local function find(off: { [string]: boolean }): { Plugin }
	local found: { Plugin } = {}
	for _, entry in files.list(places.config .. "/plugins") do
		calm.rest()
		local folder = folder_of(entry)
		local manifest = "\n" .. (files.read(folder .. "/plugin.toml") or "")
		local id = manifest:match('\nid%s*=%s*"([%w-]+)"')
		if id and not off[id] and id ~= tern.plugin.id then
			calm.rest()
			local source, author = source_of(folder)
			local name = words.plain(manifest:match('\nname%s*=%s*"([^"\n]*)"'), 64)
			table.insert(found, { id = id, name = if name ~= "" then name else id, folder = folder, source = source, author = author })
		end
	end
	return found
end

-- Calls `done` with the plugins that are on, but this one, or with nil when finding them took too long.
function plugins.on(cx: any, done: (cx: any, on: { Plugin }?) -> ())
	if look.now(cx, "plugins") == false then
		done(cx, {})
		return
	end
	local off = {}
	for _, id in look.now(cx, "plugins_disabled") or {} do
		off[id] = true
	end
	calm.run(function()
		return find(off)
	end, done, function(cx2)
		done(cx2, nil)
	end)
end

-- What in a plugin's code changes more than its own panes and panels: global style sheets, and how titles, the status line
-- and program icons read. Adding a widget doesn't count: that shows in the settings.
local RESTYLES = { "tern%.css%f[^%w_]", "tern%.chrome%.tab_title", "tern%.chrome%.window_title", "tern%.chrome%.status", "tern%.chrome%.program_icon" }

-- Whether a plugin can change how Tern itself looks, or nil when that can't be told within `ms`. Call it in `calm.run`.
function plugins.restyles(plugin: Plugin, ms: number): boolean?
	-- `styles` further down belongs to one of its own panels.
	local manifest = "\n" .. (files.read(plugin.folder .. "/plugin.toml") or "")
	local top = manifest:match("^(.-)\n%s*%[%[?%a") or manifest
	if top:find("\nstyles%s*=%s*%[%s*[\"']") then
		return true
	end
	local ends = tern.now() + ms
	local unsure = false
	local function search(folder: string, depth: number): boolean
		for _, name in files.list(folder) do
			calm.rest()
			if tern.now() > ends then
				unsure = true
				return false
			end
			local path = `{folder}/{name}`
			if name:match("%.luau?$") then
				local ok, code = pcall(tern.fs.read, path, 1048576)
				unsure = unsure or not ok
				for _, pattern in if ok then RESTYLES else {} do
					if code:find(pattern) then
						return true
					end
				end
			elseif depth > 0 and not name:find(".", 1, true) and search(path, depth - 1) then
				return true
			end
		end
		return false
	end
	return if search(plugin.folder, 2) then true elseif unsure then nil else false
end

-- The plugin that a widget of the widget bar belongs to, or nil for Tern's own.
function plugins.of_widget(widget: any): string?
	return if type(widget) == "table" and type(widget.id) == "string" then widget.id:match("^([^/]+)/") else nil
end

-- `widgets` without those of plugins that `stays` says no to, and how many were left out of each plugin. Nil when none is
-- left: an empty list would turn the widget bar off.
function plugins.sort_widgets(widgets: { any }, stays: (id: string) -> boolean): ({ any }?, { [string]: number })
	local kept, left = {}, {}
	for _, widget in widgets do
		local id = plugins.of_widget(widget)
		if id and not stays(id) then
			left[id] = (left[id] or 0) + 1
		else
			table.insert(kept, widget)
		end
	end
	return if #kept > 0 or #widgets == 0 then tern.json.array(kept) else nil, left
end

return plugins
