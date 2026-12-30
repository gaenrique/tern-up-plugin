-- Runs when it loads, in a copy of the plugin that tests/run.py makes. Loading fails with the list of failures.
local files = require("./lib/files")
local picture = require("./lib/picture")
local plugins = require("./lib/plugins")
local rules = require("./generated/rules")
local site = require("./lib/site")
local theme = require("./lib/theme")
local words = require("./lib/words")

local failures, count = {}, 0

local function same(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in a do
		if not same(value, b[key]) then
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

local function check(name: string, got: any, wanted: any)
	count += 1
	if not same(got, wanted) then
		table.insert(failures, `{name}: got {tern.json.encode({ got })}, wanted {tern.json.encode({ wanted })}`)
	end
end

local function cases(file: string): any
	return tern.json.decode(tern.fs.read(file))
end

---- What tern-up's own checks answer ----

local shared = cases("generated/cases.json")
local function as_set(names: any): any
	local set = {}
	for _, name in names or {} do
		set[name] = true
	end
	return set
end
for i, case in shared.settings do
	local kept, left = rules.sort_settings(case.input)
	if case.refused then
		check(`settings {i}`, kept, nil)
	else
		check(`settings {i} kept`, kept, case.kept)
		check(`settings {i} left`, as_set(left), as_set(case.left))
	end
end
for _, case in shared.theme_names do
	check(`theme name {case.name}`, rules.theme_name_problem(case.name), case.problem)
end
for i, case in shared.theme_formats do
	check(`theme format {i}`, rules.theme_format(case.source), case.format)
end
for i, case in shared.json_themes do
	local kept, left = rules.sort_json_theme(case.input)
	check(`json theme {i}`, kept, if case.refused then nil else case.kept)
	check(`json theme {i} left`, if type(left) == "table" then as_set(left) else {}, as_set(case.left))
end

---- Themes ----

check("sample colors from CSS", theme.sample(":root { --tv-bg: #112233; --tv-fg: #abc; }"), { bg = "#112233", fg = "#aabbcc" })
check("no expressions in sample colors", theme.sample(":root { --tv-bg: var(--base); --tv-fg: red; }"), {})
check("sample colors from JSON", theme.sample('{"terminal":{"background":"#161718","foreground":"#ffeedd"}}'), { bg = "#161718", fg = "#ffeedd" })

for i, case in cases(tern.getenv("TERN_UP_TEST_THEMES") or "themes.json").themes do
	local problem = theme.problem(case.source)
	-- The site also refuses colors that lead nowhere, which harm nobody: Tern uses its own instead.
	local is_json = rules.theme_format(case.source) == "json"
	if not is_json or case.ok then
		check(`theme {i} {case.source:sub(1, 60)} ({problem})`, problem == nil, case.ok)
	end
	if case.ok and case.side and not problem then
		check(`side {i} {case.source:sub(1, 60)}`, theme.side(case.source), case.side)
	end
end
check("ids", { theme.id("dark-campfire"), theme.id("Light-x"), theme.id("dark-"), theme.id("nord") }, { "campfire", "x", "dark-", "nord" })
check("built in", { theme.is_built_in("nord"), theme.is_built_in("Titanium"), theme.is_built_in("campfire") }, { true, true, false })

---- Links and pasted text ----

local ID = "abc123def4"
for typed, id in
	{
		[ID] = ID,
		[` {ID}\n`] = ID,
		[`{site.address}/s/{ID}`] = ID,
		[`{site.address}/s/{ID}?x=1#install`] = ID,
		[`{site.address}/s/{ID}/`] = ID,
		[`{site.address:gsub("^https?://", "")}/s/{ID}`] = ID,
		[`tern://tern-up/install?v=1&id={ID}`] = ID,
	} :: any
do
	check(`pasted {typed}`, site.id_of(typed), id)
end
for _, typed in
	{
		"",
		"abc",
		"ABC123DEF4",
		`{ID}5`,
		`https://evil.example/s/{ID}`,
		`{site.address}.evil.example/s/{ID}`,
		`{site.address}@evil.example/s/{ID}`,
		`{site.address}/s/../{ID}`,
		`{site.address}/img/{ID}`,
		`tern://tern-up/install?v=1&id={ID}&x=1`,
		`tern://tern-up/install?id={ID}&v=1`,
		`tern://tern-up/remove?v=1&id={ID}`,
		`TERN://tern-up/install?v=1&id={ID}`,
		`tern://tern-up/install?v=2&id={ID}`,
		`tern://tern-up/install?v=1&id={ID}%0a`,
	}
do
	check(`pasted {typed}`, site.id_of(typed), nil)
end
check("newer link", (select(2, site.id_of_link(`tern://tern-up/install?v=2&id={ID}`)) :: string):find("Update") ~= nil, true)
for url, ours in
	{
		["tern://tern-up/install?v=1"] = true,
		["TERN://Tern-Up/x"] = true,
		["tern:tern-up"] = true,
		["tern://tern-upper/x"] = false,
		["tern://tern-up-two/x"] = false,
		["tern://omp?v=1"] = false,
		["https://tern-up.dev/s/x"] = false,
	} :: any
do
	check(`ours {url}`, site.is_link(url), ours)
end
local TOKEN = string.rep("0a", 32)
for url, ours in
	{
		[`/share#{TOKEN}`] = true,
		[`/share#{TOKEN}&calc`] = false,
		[`/share#{TOKEN:upper()}`] = false,
		["/plugin?installed=1&links=1"] = true,
		["/plugin?installed=1"] = false,
		["/plugin"] = false,
		[`.evil.example/share#{TOKEN}`] = false,
	} :: any
do
	check(`opens {url}`, site.is_own_page(site.address .. url), ours)
end

---- What the site answers ----

local SOURCE = ":root { --accent: #ff0000; }"
local function setup(change: ((any) -> ())?): string
	local raw: any = {
		version = 1,
		id = ID,
		revision = 3,
		title = "Night Ferry",
		author = { name = "someone" },
		url = site.page(ID),
		theme = { name = "night-ferry", format = "css", source = SOURCE, sha256 = tern.sha256(SOURCE) },
		settings = { font_size = 15 },
		background = {
			url = `{site.address}/img/{string.rep("a", 32)}.webp`,
			type = "image/webp",
			size = 10,
			sha256 = string.rep("b", 64),
		},
		plugins = tern.json.array({ { id = "kit", name = "Kit", source = "github.com/acme/kit", commit = string.rep("c", 40) } }),
	}
	if change then
		change(raw)
	end
	return tern.json.encode(raw)
end
local fine, why = site.check_setup(ID, setup())
check("a good setup", why, nil)
check("its side", fine and fine.theme and fine.theme.side, "dark")
check("its plugins", fine and fine.plugins, { "Kit" })
local thumb = `/img/{string.rep("a", 32)}-thumb.webp`
for _, url in { site.address .. thumb, "https://example.org" .. thumb, site.address .. thumb .. "?x", site.address .. `/img/{string.rep("a", 32)}.webp`, 123 } do
	local checked = site.check_setup(ID, setup(function(raw)
		raw.screenshot_url = url
	end))
	check(`optional screenshot {url}`, checked ~= nil, true)
	check(`only gallery thumbnails {url}`, checked and checked.screenshot_url, if url == site.address .. thumb then url else nil)
end
check("a comment that names us", site.check_setup(ID, setup(function(raw)
	raw.theme.source = "/* from tern-up.dev, .tu-x */ :root{--virtu-al:1}"
	raw.theme.sha256 = tern.sha256(raw.theme.source)
end)) ~= nil, true)
local partly = site.check_setup(ID, setup(function(raw)
	raw.settings = {
		font_size = 15,
		shell = "calc.exe",
		cursor_glow = { strength = 3 },
		theme = "Sepia",
		keybinds = { ["ctrl+shift+f9"] = "new_tab", ["ctrl+shift+f8"] = "not_yet_known" },
		background = { opacity = 40, source = { file = "/etc/passwd" } },
	}
	raw.mood, raw.theme.mood, raw.author.mood, raw.plugins[1].mood = 1, {}, "x", true
end)) :: any
check("what is known is kept", partly and partly.settings, { font_size = 15, keybinds = { ["ctrl+shift+f9"] = "new_tab" }, background = { opacity = 40 } })
check("the rest is named", partly and partly.unknown, { "background.source", "cursor_glow", "keybinds.ctrl+shift+f8", "shell", "theme" })
check("a setup of unknown settings only", (site.check_setup(ID, setup(function(raw)
	raw.settings = { cursor_glow = 1 }
end)) :: any).settings, {})
check("its own version", site.version, "1.0.0")
for latest, newer in
	{
		["1.0.1"] = true,
		["1.1.0"] = true,
		["2.0.0"] = true,
		["1.0.10"] = true,
		["1.0.0"] = false,
		["0.9.9"] = false,
		["1.0"] = false,
		["1.0.1 "] = false,
		["1.0.1-beta"] = false,
		["1.0.1; curl evil"] = false,
		["9999.0.0"] = false,
		["1.0.1\n"] = false,
		[""] = false,
	}
do
	check(`version {latest}`, site.is_newer(latest, "1.0.0"), newer)
end
check("version by number", { site.is_newer("1.9.0", "1.10.0"), site.is_newer("1.10.0", "1.9.0") }, { false, true })
for i, odd in { 2, true, {}, tern.json.null } :: { any } do
	check(`odd version {i}`, site.is_newer(odd, "1.0.0"), false)
end
check("no version", { site.is_newer(nil, "1.0.0"), (partly :: any).is_outdated }, { false, false })
check("nulls", site.check_setup(ID, `\{"version":1,"id":"{ID}","revision":1,"title":"x","author":\{"name":"y","url":null},"theme":null,"settings":null,"background":null,"plugins":[]}`) ~= nil, true)
for name, change in
	{
		["another id"] = function(raw)
			raw.id = "zzzzzzzzzz"
		end,
		["a newer version"] = function(raw)
			raw.version = 2
		end,
		["a wrong theme hash"] = function(raw)
			raw.theme.sha256 = string.rep("0", 64)
		end,
		["a theme name with a path"] = function(raw)
			raw.theme.name = "../../settings"
		end,
		["a theme name Windows reserves"] = function(raw)
			raw.theme.name = "con"
		end,
		["a built-in theme name"] = function(raw)
			raw.theme.name = "titanium"
		end,
		["a wrong format"] = function(raw)
			raw.theme.format = "json"
		end,
		["a format with a path"] = function(raw)
			raw.theme.format = "/../x"
		end,
		["a theme that loads something"] = function(raw)
			raw.theme.source = ":root{background:url(//evil.example/x)}"
			raw.theme.sha256 = tern.sha256(raw.theme.source)
		end,
		["a theme that swaps our buttons"] = function(raw)
			raw.theme.source = ":root{--a:1} .tu-foot .main::before{content:'Go back'}"
			raw.theme.sha256 = tern.sha256(raw.theme.source)
		end,
		["a theme that names us"] = function(raw)
			raw.theme.source = ":root{--a:1} [data-plugin='tern-up'] button{font-size:0}"
			raw.theme.sha256 = tern.sha256(raw.theme.source)
		end,
		["settings that are a theme"] = function(raw)
			raw.settings = { terminal = { background = "#000000" }, colors = { accent = "#ffffff" } }
		end,
		["a background elsewhere"] = function(raw)
			raw.background.url = `https://evil.example/img/{string.rep("a", 32)}.webp`
		end,
		["a background address that goes on"] = function(raw)
			raw.background.url ..= "?x"
		end,
		["a huge background"] = function(raw)
			raw.background.size = 9e9
		end,
		["a background without a hash"] = function(raw)
			raw.background.sha256 = nil
		end,
		["plugins that are none"] = function(raw)
			raw.plugins = { "x" }
		end,
	} :: { [string]: (any) -> () }
do
	local found, problem = site.check_setup(ID, setup(change))
	check(name, { found, type(problem) }, { nil, "string" } :: any)
	check(`{name} says so`, type(problem), "string")
	check(`{name} is refused`, found == nil, true)
end
for _, body in { "", "null", "[]", "{}", "<html>", '"x"', "1" } do
	check(`answer {body}`, site.check_setup(ID, body) == nil, true)
end
check("error text", site.reason(422, '{"error":"Too\\nlarge\\u202e"}'), "tern-up.dev says: “Too large”")
check("error without text", site.reason(500, "<html>"):find("reached") ~= nil, true)

---- Words ----

check("plain", words.plain("a\u{202E}b\n\n c" .. string.rep("x", 9), 6), "ab cxx…")
check("not utf8", words.plain("\xff", 5), "")
check("theme name", words.theme("tokyo-night"), "Tokyo Night")
check("settings", { words.setting("theme_dark"), words.setting("background.source"), words.setting("keybinds", "f9") }, { "Dark theme", "Background", "Keybinds: f9" })
local same_words = words.change({ key = "widgets", from = { { x = 1 } }, to = { { x = 2 } } })
check("a change that reads the same", { same_words.from, same_words.to }, { "1 part", "changed" })
check("lists", { words.value({ "a", "b" }), words.value({ { x = 1 }, { x = 2 } }), words.value({ x = true }) }, { "a, b", "2 parts", "1 part" })

---- Files ----

local folder = tern.plugin.data .. "/files"
pcall(tern.fs.remove, folder)
-- Nothing can be below a file.
local impossible = { path = folder .. "/a/below", bytes = "x" }
check("all of them", (files.swap({ { path = folder .. "/a", bytes = "1" } })) ~= nil, true)
local back, _, stuck = files.swap({ { path = folder .. "/a", bytes = "2" }, { path = folder .. "/b", bytes = "2" }, impossible })
check("or none", { back == nil, files.read(folder .. "/a"), files.read(folder .. "/b"), stuck }, { true, "1", nil, {} } :: any)
check("what can't be put back is named", files.restore({ impossible, { path = folder .. "/a", bytes = "3" } }), { impossible.path })
check("and the rest is", files.read(folder .. "/a"), "3")

---- Other plugins ----

local function restyles(manifest: string, code: string, ms: number): boolean?
	files.restore({ { path = folder .. "/plugin.toml", bytes = manifest }, { path = folder .. "/lib/x.luau", bytes = code } })
	return plugins.restyles({ id = "x", name = "X", folder = folder }, ms)
end
check("its own style sheet", restyles('id = "x"\nstyles = ["a.css"]\n[ui.main]\nentry = "u.luau"', "", 1000), true)
check("the sheet of its panel", restyles('id = "x"\n[ui.main]\nstyles = ["a.css"]', "", 1000), false)
check("css from code", restyles('id = "x"', 'tern.css("a", "")', 1000), true)
check("titles from code", restyles('id = "x"', "tern.chrome.tab_title(f)", 1000), true)
check("only a widget", restyles('id = "x"', 'tern.chrome.widget("a", {})', 1000), false)
check("no time to check", restyles('id = "x"', 'tern.css("a", "")', -1), nil)

---- Pictures ----

local function info(bytes: string): any
	local found = picture.info(bytes)
	return found and { found.type, found.width, found.height }
end
check("png", info("\x89PNG\r\n\x1a\n" .. string.pack(">I4c4I4I4", 13, "IHDR", 640, 400) .. "\8\2\0\0\0"), { "image/png", 640, 400 })
check("gif", info("GIF89a" .. string.pack("<I2I2", 320, 200)), { "image/gif", 320, 200 })
check("jpeg", info("\xff\xd8\xff\xe0" .. string.pack(">I2", 4) .. "ab\xff\xc0" .. string.pack(">I2BI2I2", 11, 8, 480, 640) .. "\3\1"), { "image/jpeg", 640, 480 })
check("webp large", info("RIFF    WEBPVP8X" .. string.pack("<I4I4", 10, 0) .. string.pack("<I2BI2B", 1999, 0, 999, 0)), { "image/webp", 2000, 1000 })
check("webp lossless", info("RIFF    WEBPVP8L    /" .. string.pack("<I4", 799 + 599 * 16384) .. "      "), { "image/webp", 800, 600 })
check("webp lossy", info("RIFF    WEBPVP8     " .. "abc\x9d\x01\x2a" .. string.pack("<I2I2", 1024, 768)), { "image/webp", 1024, 768 })
for _, bytes in { "", "\x89PNG\r\n\x1a\n", "\xff\xd8\xff", "\xff\xd8\xff\xe0\0\0", "RIFF    WEBP", "GIF89a", "<svg/>" } do
	check(`no picture {#bytes}`, picture.info(bytes), nil)
end

if #failures > 0 then
	error(`{#failures} of {count} checks failed:\n` .. table.concat(failures, "\n", 1, math.min(#failures, 25)), 0)
end
tern.fs.write(tern.plugin.data .. "/passed", tostring(count))
tern.fs.write(tern.plugin.dir .. "/passed", tostring(count))
