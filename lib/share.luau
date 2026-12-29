-- Sharing a setup: collect, show everything, and hand it to tern-up only after a clear yes.
local calm = require("./calm")
local files = require("./files")
local look = require("./look")
local panel = require("./panel")
local picture = require("./picture")
local places = require("./places")
local plugins = require("./plugins")
local programs = require("./programs")
local rules = require("../generated/rules")
local site = require("./site")
local theme = require("./theme")
local words = require("./words")

local share = {}

type Picture = { bytes: string, info: picture.Info, path: string }
-- `kind` is "needed" when the look to share uses it, by its widgets or its theme, "shapes" when it can change how Tern looks,
-- else "other". An `unsure` one is asked about because checking it took too long.
type Used = { plugin: plugins.Plugin, kind: string, on: boolean, unsure: boolean }
type State = {
	shot: Picture?,
	trouble: string?, -- why there is no picture, or why the last one wasn't taken over
	theme: { name: string, source: string }?,
	theme_file: string?, -- the theme's text as it is in its file
	theme_from: plugins.Plugin?, -- whose theme it is, when a plugin brought it
	theme_note: string,
	settings: { [string]: any },
	private: { string },
	settings_note: string?,
	background: Picture?,
	background_note: string?,
	with_background: boolean,
	plugins: { Used }, -- those that could be listed, and those the look needs
	plugins_note: string?,
	was_asked: boolean, -- about the plugins that can change how Tern looks
	others_shown: boolean,
	names_shown: boolean,
}

local function text(value: string, tone: string?)
	return { kind = "text", text = value, tone = tone }
end

---- Collecting ----

local function read_settings(state: State)
	local path = places.config .. "/settings.json"
	local ok, decoded = pcall(tern.json.decode, files.read(path) or if tern.fs.exists(path) then "" else "{}")
	local kept, left = nil, nil
	if ok then
		kept, left = rules.sort_settings(decoded)
	end
	if kept then
		state.settings, state.private = kept, {}
		for _, name in left do
			-- Its picture has a place of its own in the panel.
			if name ~= "background.source" then
				table.insert(state.private, name)
			end
		end
	else
		state.settings, state.private = {}, {}
		state.settings_note = "Your settings.json can't be read, so no settings are shared."
	end
end

-- omp's own choice for `side`, which Tern follows until a theme is chosen in Tern.
local function omp_theme(side: string): string?
	local config = files.read(places.home .. "/.omp/agent/config.yml") or ""
	local block = config:match("^theme:[^\n]*\n([ \t][^\n]*\n?.*)") or config:match("\ntheme:[^\n]*\n([ \t][^\n]*\n?.*)")
	for line in (block or ""):gmatch("[^\r\n]+") do
		local key, value = line:match("^%s+(%a+):%s*[\"']?([%w _-]-)[\"']?%s*$")
		if not line:match("^%s") then
			break
		elseif key == side then
			return value
		end
	end
	return nil
end

-- The file of theme `id` for `side`: its name without the extension, and its text.
local function theme_file(id: string, side: string): (string?, string?)
	for _, folder in places.theme_folders() do
		for _, ext in { "css", "json" } do
			for _, file in files.list(folder) do
				local name = file:match("^(.*)%.(%a+)$")
				if name and file:lower():sub(-#ext - 1) == "." .. ext and theme.id(name):lower() == theme.id(id):lower() then
					local source = files.read(`{folder}/{file}`)
					source = source and theme.clean(source)
					if source and (theme.problem(source) or theme.side(source) == side) then
						return name, source
					end
				end
			end
		end
	end
	return nil, nil
end

-- `chosen` has the settings `theme`, `theme_dark` and `theme_light`.
local function read_theme(chosen: { [string]: any }, state: State)
	local appearance = chosen.theme
	-- With "System" the window can be either. The first one with a file of its own counts.
	local sides = if appearance == "Light" then { "light" } elseif appearance == "Dark" then { "dark" } else { "dark", "light" }
	state.theme_note = "Tern's standard colors"
	for i, side in sides do
		local id = chosen["theme_" .. side] or omp_theme(side)
		if not id then
			continue
		end
		local name, source = theme_file(id, side)
		if name and source then
			state.theme_file = source
			-- An omp theme can hold parts that Tern ignores. They stay here.
			if rules.theme_format(source) == "json" then
				local ok, decoded = pcall(tern.json.decode, source)
				local kept = if ok and not theme.is_crowded(decoded) then rules.sort_json_theme(decoded) else nil
				source = if kept then tern.json.encode(kept, true) .. "\n" else source
			end
			local problem = theme.problem(source)
			local taken = rules.theme_name_problem(name)
			if problem or taken then
				state.theme_note = `{words.theme(id)} can't be shared, so it is left out. {problem or "Its file needs another name."}`
			else
				state.theme = { name = name, source = source }
				state.theme_note = `{words.theme(id)}, your own colors file {name}`
			end
			return
		elseif i == 1 or theme.is_built_in(id) then
			state.theme_note = if theme.is_built_in(id) then `{words.theme(id)}, which every Tern has` else `{words.theme(id)}, whose file wasn't found`
		end
	end
end

local function read_background(cx: any, state: State)
	local source = look.now(cx, "background.source")
	if type(source) ~= "table" then
		return
	elseif type(source.file) ~= "string" then
		state.background_note = "Your background is a folder of pictures. Only a single picture can be shared, so it is left out."
		return
	end
	local path = source.file:gsub("^~", function()
		return places.home
	end)
	local ok, bytes = pcall(tern.fs.read, path, rules.limits.image_bytes)
	local info = if ok then picture.info(bytes) else nil
	if info then
		state.background = { bytes = bytes, info = info, path = path }
	else
		state.background_note = "Your background can't be shared, so it is left out. It must be a PNG, JPEG, WebP or GIF of at most 8 MB."
	end
end

-- Whether plugin `plugin` brought the theme with this text.
local function brings(plugin: plugins.Plugin, source: string): boolean
	for i, file in files.list(plugin.folder .. "/themes") do
		calm.rest()
		if i > 100 then
			break
		end
		local ok, bytes = pcall(tern.fs.read, `{plugin.folder}/themes/{file}`, 2 * rules.limits.theme)
		if ok and theme.clean(bytes) == source then
			return true
		end
	end
	return false
end

-- What the look needs is listed unless the person says no. Of anything else only they can know, so it is off.
-- `restyles` has nothing about those that weren't checked to the end.
local function sort_plugins(state: State, on: { plugins.Plugin }, restyles: { [string]: boolean })
	local widgets = {}
	for _, widget in state.settings.widgets or {} do
		widgets[plugins.of_widget(widget) or ""] = true
	end
	for _, plugin in on do
		local needed = widgets[plugin.id] or plugin == state.theme_from
		local kind = if needed then "needed" elseif restyles[plugin.id] ~= false then "shapes" else "other"
		if plugin.source or kind ~= "other" then
			table.insert(state.plugins, { plugin = plugin, kind = kind, on = needed and plugin.source ~= nil, unsure = restyles[plugin.id] == nil })
		end
	end
end

-- The settings can name a theme for the other side, maybe one of a plugin that isn't listed. Such names stay here.
local function keep_theme_names(state: State)
	for _, key in { "theme_dark", "theme_light" } do
		local id = state.settings[key]
		local is_shared = id and state.theme and theme.id(state.theme.name):lower() == theme.id(id):lower()
		if id and not is_shared and not theme.is_built_in(theme.id(id)) then
			state.settings[key] = nil
			table.insert(state.private, key)
		end
	end
end

-- How long checking one plugin may take, and all of them.
local ONE_PLUGIN, ALL_PLUGINS = 1000, 5000 -- ms

local function collect_plugins(cx: any, state: State, done: (cx: any) -> ())
	plugins.on(cx, function(cx2, on)
		if not on then
			state.plugins_note = "Finding your plugins takes too long, so none is listed."
			done(cx2)
			return
		end
		local restyles = {}
		local function finish(cx3: any)
			sort_plugins(state, on, restyles)
			done(cx3)
		end
		calm.run(function()
			for _, plugin in if state.theme then on else {} do
				if brings(plugin, state.theme_file :: string) then
					state.theme_from = plugin
					break
				end
			end
			local ends = tern.now() + ALL_PLUGINS
			for _, plugin in on do
				restyles[plugin.id] = plugins.restyles(plugin, math.min(ONE_PLUGIN, ends - tern.now()))
			end
		end, finish, finish)
	end)
end

-- Everything but the picture.
local function collect(cx: any, done: (cx: any, state: State) -> ())
	local state: State = {
		theme_note = "",
		settings = {},
		private = {},
		with_background = true,
		plugins = {},
		was_asked = false,
		others_shown = false,
		names_shown = false,
	}
	read_settings(state)
	read_background(cx, state)
	local chosen = {}
	for _, key in { "theme", "theme_dark", "theme_light" } do
		chosen[key] = look.now(cx, key)
	end
	local function go_on(cx2: any)
		keep_theme_names(state)
		collect_plugins(cx2, state, function(cx3)
			done(cx3, state)
		end)
	end
	calm.run(function()
		read_theme(chosen, state)
	end, go_on, function(cx2)
		state.theme = nil
		state.theme_note = "Your colors file takes too long to check, so it is left out."
		go_on(cx2)
	end)
end

---- The picture ----

-- When Tern last took one.
local last_shot = -math.huge

-- Tern's messages at the edge of the window would be in the picture. They stay where they are, only unseen meanwhile.
local function hide_messages(hidden: boolean)
	tern.css("quiet", if hidden then ".toast, .toasts { visibility: hidden !important; }" else "")
end

local function screenshots(): { [string]: boolean }
	local found = {}
	for _, name in files.list(places.screenshots()) do
		if name:match("^Tern %d%d%d%d%-%d%d%-%d%d at %d%d%.%d%d%.%d%d%.png$") then
			found[name] = true
		end
	end
	return found
end

-- Has Tern take its picture and finds the file: one with Tern's name for it that wasn't there before. `done` gets nil
-- when none came.
local function take(done: (cx: any, bytes: string?, path: string?) -> ())
	hide_messages(true)
	tern.timer(20000, function()
		hide_messages(false)
	end)
	-- The palette is still fading when its command runs. And Tern names pictures by the second: of two within one, the
	-- second would replace the first.
	tern.timer(math.max(600, last_shot + 2000 - tern.now()), function(cx)
		last_shot = tern.now()
		local folder, before = places.screenshots(), screenshots()
		local started = tern.now()
		cx:command("screenshot")
		local function check(cx2)
			for name in screenshots() do
				local bytes = not before[name] and files.read(`{folder}/{name}`)
				if bytes and bytes:sub(-8, -5) == "IEND" then
					hide_messages(false)
					done(cx2, bytes, `{folder}/{name}`)
					return
				end
			end
			if tern.now() - started > 15000 then
				hide_messages(false)
				done(cx2, nil, nil)
			else
				tern.timer(100, check)
			end
		end
		tern.timer(100, check)
	end)
end

-- Until when we are between two panels: a picture is being taken, or a file is about to be dropped. Nothing else may
-- open one then. A time, so that it ends whatever goes wrong.
local between_until = -math.huge

function share.is_busy(): boolean
	return tern.now() < between_until
end

local function between(ms: number)
	between_until = tern.now() + ms
end

local review: (cx: any, state: State) -> ()
local send: (state: State) -> ()

-- Takes `bytes` over as the picture, or says why not and keeps the one before.
local function use(cx: any, state: State, bytes: string, path: string)
	local problem = picture.problem(bytes, true)
	if problem then
		state.trouble = `{words.plain(path:match("[^/\\]*$"), 60)} can't be used. {problem}`
	else
		state.trouble = nil
		state.shot = { bytes = bytes, info = picture.info(bytes) :: any, path = path }
	end
	review(cx, state)
end

local function shoot(state: State)
	between(30000)
	take(function(cx, bytes, path)
		between(0)
		if bytes then
			use(cx, state, bytes, path :: string)
		else
			state.trouble = "Tern didn't save a picture. Try again, or use your own."
			review(cx, state)
		end
	end)
end

local function retake(state: State)
	panel.card({
		title = "Arrange your window",
		blocks = { text("This card won't be in the picture.") },
		buttons = { { id = "back", label = "Back" }, { id = "take", label = "Take the picture", main = true } },
	}, {
		back = function(cx)
			review(cx, state)
		end,
		take = function()
			panel.close()
			shoot(state)
		end,
	})
end

---- A picture of one's own ----

-- The path in what Tern pastes for a dropped file, or in what someone typed: as it is, or as a shell would read it.
function share.path_in(typed: string): string
	typed = typed:match("^%s*(.-)%s*$")
	local plain = typed:match('^"([^"]*)"$') or typed:match("^'([^']*)'$") or typed
	if tern.fs.exists(plain) then
		return plain
	end
	local out, quote, i = {}, nil, 1
	while i <= #plain do
		local c = plain:sub(i, i)
		if c == "\\" and quote ~= "'" then
			i += 1
			table.insert(out, plain:sub(i, i))
		elseif quote then
			if c == quote then
				quote = nil
			else
				table.insert(out, c)
			end
		elseif c == "'" or c == '"' then
			quote = c
		elseif c == " " then
			break
		else
			table.insert(out, c)
		end
		i += 1
	end
	return table.concat(out)
end

local choose: (cx: any, state: State, typed: string?, problem: string?) -> ()

local function use_file(cx: any, state: State, typed: string)
	local path = share.path_in((typed:gsub("^~", function()
		return places.home
	end)))
	local ok, bytes = pcall(tern.fs.read, path, 64 * 1024 * 1024)
	if ok then
		use(cx, state, bytes, path)
	else
		choose(cx, state, typed, if path == "" then "Type the path of a picture first." else `{words.plain(path, 120)} can't be opened.`)
	end
end

-- Pictures in the usual places, those that look like the newest screenshots first.
local function nearby(): { { name: string, folder: string, path: string } }
	local found = {}
	for _, folder in { "Desktop", "Pictures/Screenshots", "Pictures", "Downloads" } do
		for _, name in files.list(`{places.home}/{folder}`) do
			local ext = name:lower():match("%.(%a+)$")
			if ext == "png" or ext == "jpg" or ext == "jpeg" or ext == "webp" then
				table.insert(found, { name = name, folder = folder, path = `{places.home}/{folder}/{name}` })
			end
		end
	end
	-- Tern can't tell how old a file is, but screenshots have their date in their name.
	local function date(name: string): string
		return name:match("%d%d%d%d[-_. ]?%d%d[-_. ]?%d%d.*") or ""
	end
	table.sort(found, function(a, b)
		local x, y = date(a.name), date(b.name)
		return if x ~= y then x > y else a.path < b.path
	end)
	return found
end

local function drop(cx: any, state: State)
	panel.close()
	local pane = cx:new_block("tern-up.drop", nil, "tab")
	if not pane then
		state.trouble = "Tern couldn't open the place to drop a file. Type its path instead."
		review(cx, state)
		return
	end
	between(600000)
	cx.hosts:send("local", {}, { timeout_ms = 600000 }):next(function(answer, _, cx2)
		between(0)
		pcall(cx2.layout.close, cx2.layout, pane)
		if type(answer) == "table" and type(answer.text) == "string" then
			use_file(cx2, state, answer.text)
		else
			review(cx2, state)
		end
	end)
end

-- `typed` is a path that didn't work, and `problem` why.
function choose(cx: any, state: State, before: string?, problem: string?)
	local typed = before or ""
	local blocks: { any } = {}
	local function back(cx2: any)
		review(cx2, state)
	end
	local on: any = {
		back = back,
		close = back,
		path = function(cx2, value)
			use_file(cx2, state, if value ~= "" then value else typed)
		end,
		["path-typed"] = function(_, value)
			typed = value
		end,
		go = function(cx2)
			use_file(cx2, state, typed)
		end,
		drop = function(cx2)
			drop(cx2, state)
		end,
	}
	local items = {}
	for i, file in nearby() do
		if i > 6 then
			break
		end
		local id = `file{i}`
		table.insert(items, { id = id, label = `{words.plain(file.name, 60)}, in {file.folder}` })
		on[id] = function(cx2)
			use_file(cx2, state, file.path)
		end
	end
	if #items > 0 then
		table.insert(blocks, { kind = "buttons", stacked = true, items = items })
	end
	-- Dropped files reach a pane on this computer only.
	local ok, host = pcall(function()
		return cx.hosts:current()
	end)
	if ok and host and (host.id == 0 or host["local"] or host.name == "local") or not ok then
		table.insert(blocks, { kind = "buttons", items = { { id = "drop", label = "Drop a file…" } } })
	end
	table.insert(blocks, { kind = "field", key = "path", id = "path", label = "Path of the picture", value = before, placeholder = "Or type the path of a picture" })
	if problem then
		table.insert(blocks, text(problem, "bad"))
	end
	panel.show({
		title = "Use your own picture",
		blocks = blocks,
		buttons = { { id = "back", label = "Back" }, { id = "go", label = "Use it", main = true } },
	}, on)
end

---- Showing and sending ----

-- As the site counts them: `background` is one, whatever is in it.
local function count(settings: { [string]: any }): number
	local n = 0
	for _ in settings do
		n += 1
	end
	return n
end

-- The shared settings with their values, one per line.
local function setting_lines(settings: any): { string }
	local lines = {}
	local function walk(key: string, value: any)
		if type(value) == "table" and value[1] == nil and next(value) ~= nil then
			for name, item in value do
				walk(if key == "" then name else `{key}.{name}`, item)
			end
		else
			table.insert(lines, `{words.setting(key)}: {words.value(value)}`)
		end
	end
	walk("", settings)
	table.sort(lines)
	return lines
end

-- The settings as they would be sent, without widgets of plugins that aren't listed: for others those would be dead
-- entries. And how many were left out of each plugin.
local function outgoing(state: State): ({ [string]: any }, { [string]: number })
	if not state.settings.widgets then
		return state.settings, {}
	end
	local listed = {}
	for _, used in state.plugins do
		listed[used.plugin.id] = used.on
	end
	local settings, left = table.clone(state.settings), nil
	settings.widgets, left = plugins.sort_widgets(state.settings.widgets, function(id)
		return listed[id] == true
	end)
	return settings, left
end

local function listed_sources(state: State): { string }
	local sources = {}
	for _, used in state.plugins do
		if used.on then
			table.insert(sources, used.plugin.source :: string)
		end
	end
	return sources
end

function share.parts(state: State): { site.Part }
	local parts: { site.Part } = { { name = "os", value = tern.runtime.os } }
	local version = files.read(places.data:gsub("/plugin%-data/[^/]*$", "") .. "/last-version")
	version = version and version:match("^%s*(%d+%.%d+%.%d+)%s*$")
	if version then
		table.insert(parts, { name = "ternVersion", value = version })
	end
	if state.shot then
		table.insert(parts, { name = "image", value = state.shot.bytes, is_file = true })
	end
	if state.theme then
		table.insert(parts, { name = "themeName", value = state.theme.name })
		table.insert(parts, { name = "themeCss", value = state.theme.source })
	end
	local settings = outgoing(state)
	if next(settings) ~= nil then
		table.insert(parts, { name = "settingsJson", value = tern.json.encode(settings) })
	end
	if state.background and state.with_background then
		table.insert(parts, { name = "background", value = state.background.bytes, is_file = true })
	end
	local sources = listed_sources(state)
	if #sources > 0 then
		table.insert(parts, { name = "plugins", value = table.concat(sources, "\n") })
	end
	return parts
end

local function finished(cx: any, url: string, left_out: { string }, is_outdated: boolean?)
	local blocks = {
		text("Your browser opens tern-up with everything filled in. Log in there, add a title and post."),
		text("Nothing is public yet. Without you it is deleted in 30 minutes."),
	}
	if #left_out > 0 then
		table.insert(blocks, text(`tern-up.dev says it left these out: “{table.concat(left_out, "”, “")}”.`))
	end
	local on: any = {
		close = panel.close,
		copy = function(cx2)
			cx2:copy(url)
			cx2:toast("success", "Link copied")
		end,
	}
	if is_outdated then
		panel.offer_update(blocks, on)
	end
	local function show(opened: boolean)
		local now = table.clone(blocks)
		if not opened then
			now[1] = text("Your browser didn't open. Copy the link and open it yourself. Don't give it to anyone: whoever opens it first gets your draft.", "warn")
		end
		panel.show({
			title = "Go on in your browser",
			blocks = now,
			buttons = { { id = "copy", label = "Copy link" }, { id = "close", label = "Close", main = true } },
		}, on)
	end
	show(true)
	programs.open(url, function(ok)
		if not ok and panel.is_open() then
			show(false)
		end
	end)
end

function send(state: State)
	local cancelled = false
	panel.wait("Handing it to tern-up…", 200000, `tern-up didn't answer in time. Choose “{words.SHARE}” in the command palette to try again.`, function()
		cancelled = true
	end)
	site.draft(share.parts(state), function(cx, url, problem, left_out, is_outdated)
		if cancelled then
			-- What has arrived there is deleted by itself, and nobody has its link.
			return
		elseif url then
			finished(cx, url, left_out, is_outdated)
		else
			state.trouble = `Not sent. {problem}`
			review(cx, state)
		end
	end)
end

local REVIEWED = "A theme with plugins is reviewed before it is public."

-- The plugins of a kind: a box for each that can be listed, and a line for those that can't.
local function plugin_boxes(state: State, kind: string, blocks: { any }, on: any, redraw: (cx: any, state: State) -> ())
	for i, used in state.plugins do
		if used.kind ~= kind then
			continue
		elseif not used.plugin.source then
			table.insert(blocks, text(`“{used.plugin.name}” didn't come from GitHub, so it can't be listed.`))
			continue
		end
		local id = `plugin{i}`
		table.insert(blocks, { kind = "check", key = id, id = id, on = used.on, label = `“{used.plugin.name}”, {used.plugin.source}{if kind == "shapes" and used.unsure then " (couldn't be checked)" else ""}` })
		on[id] = function(cx)
			state.trouble = nil
			if not used.on and #listed_sources(state) >= rules.limits.plugins then
				state.trouble = `tern-up lists at most {rules.limits.plugins} plugins.`
			else
				used.on = not used.on
			end
			-- Someone who ticks here has seen the question.
			state.was_asked = state.was_asked or kind == "shapes"
			redraw(cx, state)
		end
	end
end

local function count_plugins(state: State, kind: string): number
	local n = 0
	for _, used in state.plugins do
		n += if used.kind == kind then 1 else 0
	end
	return n
end

-- Before sending, once: only the person knows whether a plugin that can change how Tern looks is part of theirs.
local function ask_about_shapes(_: any, state: State)
	local blocks: { any } = {
		text("Tick those that belong to your look, so that others know what it needs."),
	}
	local on: any = {
		close = function(cx)
			review(cx, state)
		end,
		send = function()
			state.was_asked = true
			send(state)
		end,
	}
	plugin_boxes(state, "shapes", blocks, on, ask_about_shapes)
	if state.trouble then
		table.insert(blocks, text(state.trouble, "bad"))
	end
	table.insert(blocks, text(`{REVIEWED} It installs no plugin for anyone.`))
	panel.show({
		title = if count_plugins(state, "shapes") == 1 then "This plugin can change how Tern looks. Is it part of yours?" else "These plugins can change how Tern looks. Are they part of yours?",
		blocks = blocks,
		buttons = { { id = "close", label = "Back" }, { id = "send", label = "Continue", main = true } },
	}, on)
end

local function has_open_question(state: State): boolean
	for _, used in state.plugins do
		if used.kind == "shapes" and used.plugin.source and not state.was_asked then
			return true
		end
	end
	return false
end

-- Why widgets are left out, one sentence for each plugin.
local function left_widgets(state: State, left: { [string]: number }): { string }
	local lines = {}
	for id, n in left do
		local name, why = words.plain(id, 40), if state.plugins_note then "your plugins couldn't be checked" else "that plugin isn't on"
		for _, used in state.plugins do
			if used.plugin.id == id then
				name, why = used.plugin.name, if used.plugin.source then "it isn't listed" else "it didn't come from GitHub"
			end
		end
		table.insert(lines, `Left out: {words.count(n, "widget")} of “{name}”, because {if id == tern.plugin.id then "that is this plugin" else why}.`)
	end
	table.sort(lines)
	return lines
end

function review(cx: any, state: State)
	local blocks: { any } = {}
	local on: any = {}
	local shown = {}
	local shot = state.shot
	if state.trouble then
		table.insert(blocks, text(state.trouble, "bad"))
	end
	if shot and picture.can_show(shot.info) then
		table.insert(shown, { name = "shot", bytes = shot.bytes, info = shot.info })
		table.insert(blocks, { kind = "picture", name = "shot", label = "The picture that would be sent" })
	elseif shot then
		table.insert(blocks, text(`Your picture is too large to show here ({shot.info.width} × {shot.info.height}). Open it to check it.`))
	end
	local choices = { { id = "retake", label = "Retake" }, { id = "own", label = "Use my own picture…" } }
	if shot then
		table.insert(blocks, text("Look closely: names, folders, open files and your account picture can be in it. Everyone will see it.", "warn"))
		table.insert(choices, { id = "open", label = "Open it" })
	end
	table.insert(blocks, { kind = "buttons", items = choices })
	table.insert(blocks, text("Taking a picture also puts it on your clipboard, and its file stays on your Desktop.", "small"))

	table.insert(blocks, { kind = "heading", text = "Colors" })
	table.insert(blocks, text(state.theme_note))
	local from = state.theme_from
	if from then
		table.insert(blocks, text(`These colors come from “{from.name}”{if from.author then ` by “{from.author}”` else ""}. If you share them, say whose work they are.`, "warn"))
	end

	if #state.plugins > 0 then
		table.insert(blocks, { kind = "heading", text = "Plugins" })
		if count_plugins(state, "needed") > 0 then
			table.insert(blocks, text("Your look uses this:"))
			plugin_boxes(state, "needed", blocks, on, review)
			table.insert(blocks, text("Others can only get it if its repository is public.", "small"))
		end
		if count_plugins(state, "shapes") > 0 then
			table.insert(blocks, text("Can change how Tern looks. Is it part of yours?"))
			plugin_boxes(state, "shapes", blocks, on, review)
		end
		local others = count_plugins(state, "other")
		if others > 0 then
			if state.others_shown then
				plugin_boxes(state, "other", blocks, on, review)
			end
			local listed = 0
			for _, used in state.plugins do
				listed += if used.kind == "other" and used.on then 1 else 0
			end
			local label = if state.others_shown then "Hide the others"
				else `{words.count(others, "other plugin")}, {if listed == 0 then "not" else listed} listed`
			table.insert(blocks, { kind = "buttons", key = "others", items = { { id = "others", label = label } } })
		end
		table.insert(blocks, text(REVIEWED, "small"))
	end

	if state.plugins_note then
		table.insert(blocks, { kind = "heading", text = "Plugins" })
		table.insert(blocks, text(state.plugins_note))
	end

	table.insert(blocks, { kind = "heading", text = "Settings" })
	local settings, left = outgoing(state)
	local shared = count(settings)
	table.insert(blocks, text(
		state.settings_note
			or `{if shared == 0 then "None" else words.count(shared, "setting")} about looks and keys. {words.count(#state.private, "other setting")} {if #state.private == 1 then "stays" else "stay"} on this computer.`
	))
	for _, line in left_widgets(state, left) do
		table.insert(blocks, text(line))
	end
	if shared + #state.private > 0 then
		if state.names_shown then
			if shared > 0 then
				table.insert(blocks, { kind = "names", key = "shared", names = setting_lines(settings) })
			end
			if #state.private > 0 then
				local names = {}
				for _, name in state.private do
					table.insert(names, words.setting(name))
				end
				table.insert(blocks, text("These stay here:"))
				table.insert(blocks, { kind = "names", key = "private", names = names })
			end
		end
		table.insert(blocks, { kind = "buttons", key = "more", items = { { id = "names", label = if state.names_shown then "Hide the list" else "Show each one" } } })
	end

	if state.background then
		local background = state.background
		table.insert(blocks, { kind = "heading", text = "Background" })
		if picture.can_show(background.info) then
			table.insert(shown, { name = "background", bytes = background.bytes, info = background.info })
			table.insert(blocks, { kind = "picture", name = "background", label = "Your terminal background" })
		end
		table.insert(blocks, {
			kind = "check",
			key = "background",
			id = "background",
			on = state.with_background,
			label = `Send {words.plain(background.path:match("[^/\\]*$"), 60)}`,
		})
	elseif state.background_note then
		table.insert(blocks, { kind = "heading", text = "Background" })
		table.insert(blocks, text(state.background_note))
	end

	local sources = listed_sources(state)
	local empty = not state.theme
		and shared == 0
		and not (state.background and state.with_background)
		and #sources == 0
	if empty then
		table.insert(blocks, 1, text("There is nothing to share yet: your Tern still looks the way it came.", "warn"))
	end
	-- Said at the top, as the rest may be below the panel's edge.
	local goes = { "the picture" }
	local function add(does: any, what: string)
		if does then
			table.insert(goes, what)
		end
	end
	add(state.theme, "your colors file")
	add(shared > 0, words.count(shared, "setting"))
	add(state.background and state.with_background, "your background")
	add(#sources > 0, words.count(#sources, "plugin"))
	local summary = table.concat(goes, ", "):gsub(", ([^,]*)$", " and %1")

	local missing = if empty then "Nothing to share yet" elseif not shot then "No picture yet" else nil
	local buttons = {
		{ id = "close", label = "Cancel" },
		{ id = "send", label = "Continue", main = true, off = if missing then true else nil },
	}
	for id, handler in {
		close = panel.close,
		send = function()
			state.trouble = nil
			if has_open_question(state) then
				ask_about_shapes(nil, state)
			else
				send(state)
			end
		end,
		retake = function()
			retake(state)
		end,
		own = function(cx2)
			choose(cx2, state)
		end,
		open = function(cx2)
			panel.card({
				title = "Your picture is open",
				blocks = {},
				buttons = { { id = "back", label = "Back to sharing", main = true } },
			}, {
				back = function(cx3)
					review(cx3, state)
				end,
			})
			cx2:open((shot :: Picture).path, "tab")
		end,
		others = function(cx2)
			state.others_shown = not state.others_shown
			review(cx2, state)
		end,
		names = function(cx2)
			state.names_shown = not state.names_shown
			review(cx2, state)
		end,
		background = function(cx2)
			state.with_background = not state.with_background
			review(cx2, state)
		end,
	} :: any do
		on[id] = handler
	end
	panel.pictures(shown)
	panel.show({
		title = "Share my theme",
		by = if missing then "Until you choose Continue, nothing leaves this computer."
			else `Continue sends {summary} to {site.address:gsub("^https?://", "")}, together with your system and Tern version. Until then nothing leaves this computer.`,
		note = missing,
		blocks = blocks,
		buttons = buttons,
	}, on)
end

-- "Share my theme". Takes the picture first, so that nothing of ours is in it.
function share.start(cx: any)
	local problem = look.too_old(cx)
	if problem then
		cx:toast("error", "tern-up", problem)
		return
	elseif share.is_busy() or panel.is_open() then
		return
	end
	between(45000)
	take(function(cx2, bytes, path)
		collect(cx2, function(cx3, state)
			between(0)
			if bytes then
				use(cx3, state, bytes, path :: string)
			else
				state.trouble = "Tern didn't save a picture. Try again, or use your own."
				review(cx3, state)
			end
		end)
	end)
end

return share
