-- Tern's settings: what a setup would change, and changing them in one step.
local files = require("./files")
local places = require("./places")

local look = {}

-- Settings that hold a person's own list by name. Only the names a setup has are changed, one by one.
local MAPS = { keybinds = true, program_icons = true }

-- One value: the setting `key`, or for a map the entry `part` in it. `nil` is Tern's default.
export type Change = { key: string, part: string?, from: any, to: any }

local function is_object(value: any): boolean
	return type(value) == "table" and value ~= tern.json.null and value[1] == nil
end

local function given(value: any): any
	return if value == tern.json.null then nil else value
end

function look.same(a: any, b: any): boolean
	a, b = given(a), given(b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in a do
		if not look.same(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

function look.now(cx: any, key: string, part: string?): any
	local ok, value = pcall(cx.settings.get, cx.settings, key)
	value = if ok then given(value) else nil
	if part then
		return if type(value) == "table" then given(value[part]) else nil
	end
	return value
end

-- What setting `wanted` would change, by name, and the settings that can't be set: those this Tern doesn't have, and new
-- entries in `program_icons`, which Tern takes from nobody but the person.
function look.changes(cx: any, wanted: { [string]: any }): ({ Change }, { string })
	local known = cx.settings:list()
	local changes: { Change }, impossible = {}, {}
	local function add(key: string, part: string?, to: any)
		local from = look.now(cx, key, part)
		if not look.same(from, to) then
			table.insert(changes, { key = key, part = part, from = from, to = to })
		end
	end
	local function walk(key: string, value: any)
		if known[key] ~= nil then
			if MAPS[key] then
				for part, item in value do
					if key == "keybinds" or look.now(cx, key, part) ~= nil then
						add(key, part, item)
					else
						table.insert(impossible, `{key}.{part}`)
					end
				end
			else
				add(key, nil, value)
			end
		elseif is_object(value) and next(value) ~= nil then
			for name, item in value do
				walk(`{key}.{name}`, item)
			end
		else
			table.insert(impossible, key)
		end
	end
	for key, value in wanted do
		walk(key, value)
	end
	table.sort(changes, function(a, b)
		return a.key .. (a.part or "") < b.key .. (b.part or "")
	end)
	table.sort(impossible)
	return changes, impossible
end

-- Sets every change to its `to`, all or nothing. Returns what went wrong, or nil.
function look.set(cx: any, changes: { Change }): string?
	local values = {}
	for _, change in changes do
		if change.part then
			local whole = values[change.key]
			if not whole then
				whole = {}
				for part, item in look.now(cx, change.key) or {} do
					whole[part] = item
				end
				values[change.key] = whole
			end
			whole[change.part] = change.to
		else
			values[change.key] = if change.to == nil then tern.json.null else change.to
		end
	end
	if next(values) == nil then
		return nil
	end
	local ok, problem = pcall(cx.settings.set_many, cx.settings, values)
	return if ok then nil else (tostring(problem):match("^[^\n]*"))
end

-- Whether settings.json says what Tern has for every one of `changes`. Tern leaves out what is as it came.
local function is_saved(cx: any, changes: { Change }): boolean
	local path = places.config .. "/settings.json"
	-- A file that is there but can't be read says nothing.
	local ok, saved = pcall(tern.json.decode, files.read(path) or if tern.fs.exists(path) then "" else "{}")
	if not ok then
		return false
	end
	for _, change in changes do
		local value = saved
		for name in change.key:gmatch("[^.]+") do
			value = if type(value) == "table" then value[name] else nil
		end
		if change.part then
			value = if type(value) == "table" then value[change.part] else nil
		end
		local now = look.now(cx, change.key, change.part)
		if given(value) == nil and now ~= nil then
			local known, about = pcall(cx.settings.describe, cx.settings, change.key)
			value = if known then given(about.default) else nil
			if change.part then
				value = if type(value) == "table" then value[change.part] else nil
			end
		end
		if not look.same(value, now) then
			return false
		end
	end
	return true
end

-- Calls `done(cx, true)` once Tern has written `changes` to settings.json, or `done(cx, false)` after some seconds. Tern writes in the background, and
-- on macOS some ways to quit don't wait for that. So nothing that is needed to undo may go before.
function look.await_saved(changes: { Change }, done: (cx: any, is_saved: boolean) -> ())
	local started = tern.now()
	local function check(cx)
		if is_saved(cx, changes) then
			done(cx, true)
		elseif tern.now() - started > 3000 then
			done(cx, false)
		else
			tern.timer(50, check)
		end
	end
	tern.timer(0, check)
end

-- Whether Tern has a theme `id` for "dark" or "light".
function look.has_theme(cx: any, side: string, id: string): boolean
	local ok, about = pcall(cx.settings.describe, cx.settings, "theme_" .. side)
	for _, name in if ok then about.enum or {} else {} do
		if name:lower() == id:lower() then
			return true
		end
	end
	return false
end

-- Calls `done(cx, true)` once Tern has read the theme's file, or `done(cx, false)` after some seconds.
function look.await_theme(side: string, id: string, done: (cx: any, there: boolean) -> ())
	local started = tern.now()
	local function check(cx)
		if look.has_theme(cx, side, id) then
			done(cx, true)
		elseif tern.now() - started > 10000 then
			done(cx, false)
		else
			tern.timer(100, check)
		end
	end
	tern.timer(0, check)
end

-- Why this Tern is too old for the plugin, or nil.
function look.too_old(cx: any): string?
	local ok = pcall(function()
		assert(cx.settings.set_many and cx.settings.describe and cx.settings.list and tern.ui.mount and tern.sha256 and tern.fetch)
	end)
	return if ok then nil else "This needs a newer Tern. Update Tern, then try again. Nothing was changed."
end

return look
