-- Everything that goes to or comes from tern-up. What comes back is checked as if a stranger had written it.
local calm = require("./calm")
local picture = require("./picture")
local rules = require("../generated/rules")
local theme = require("./theme")
local words = require("./words")

local site = {}

local ADDRESS = "https://tern-up.dev"

-- For the tests only. It must be set in the environment before Tern starts, so no link or page can do that, it can only
-- be this computer, and every panel says so.
local test = tern.getenv("TERN_UP_TEST_SITE")
site.is_test = test ~= nil and (test:match("^http://127%.0%.0%.1:%d+$") or test:match("^http://localhost:%d+$")) ~= nil
site.address = if site.is_test then test :: string else ADDRESS

local HOST = site.address:gsub("^https?://", "")
local OFFLINE = "tern-up can't be reached right now. Check your connection and try again."
local STRANGE = "tern-up sent something this plugin doesn't accept."
local MAX_ANSWER = 256 * 1024
local TIMEOUT = tonumber(if site.is_test then tern.getenv("TERN_UP_TEST_TIMEOUT") else nil) or 30000

type Failed = string

-- This copy's version. Tern doesn't say it, so it comes from the plugin's own manifest.
site.version = (tern.fs.read(tern.plugin.dir .. "/plugin.toml"):match('\nversion = "([%d.]+)"')) or ""

function site.page(id: string): string
	return `{site.address}/s/{id}`
end

-- Whether `url` is exactly one of the pages the plugin opens.
function site.is_own_page(url: string): boolean
	if url:sub(1, #site.address) ~= site.address then
		return false
	end
	local rest = url:sub(#site.address + 1)
	return rest == "/plugin?installed=1&links=1"
		or (#rest == 71 and rest:match("^/share#[0-9a-f]+$") ~= nil)
		or site.id_of(url) ~= nil
end

---- Which setup ----

local function is_id(text: string): boolean
	return #text == 10 and text:match("^[a-z0-9]+$") ~= nil
end

-- The setup a person means by what they pasted: an id, its page or its link.
function site.id_of(text: string): string?
	text = text:match("^%s*(.-)%s*$")
	local id = site.id_of_link(text)
	-- Some browsers copy addresses without it.
	if text:sub(1, #HOST + 1) == HOST .. "/" then
		text = site.address .. text:sub(#HOST + 1)
	end
	if not id and text:sub(1, #site.address + 3) == site.address .. "/s/" then
		id = text:sub(#site.address + 4):match("^([^/?#]+)[/?#]?.*$")
	end
	id = id or text
	return if is_id(id) then id else nil
end

function site.is_link(url: string): boolean
	return url:lower():match("^tern:/*tern%-up%f[^%w-]") ~= nil
end

-- The setup in `tern://tern-up/install?v=1&id=…`, in exactly this form. Otherwise nil and why.
function site.id_of_link(url: string): (string?, string?)
	local version, id = url:match("^tern://tern%-up/install%?v=(%d+)&id=([^&]*)$")
	if version and version ~= tostring(rules.api_version) then
		return nil, "This link is for a newer version of the tern-up plugin. Update the plugin, then try again."
	elseif not id or not is_id(id) then
		return nil, "This link isn't one tern-up makes, so nothing was done."
	end
	return id, nil
end

---- Getting ----

-- Asks for `url` and takes at most `max` bytes. `done` gets the status and the answer, or nil and what went wrong.
local function ask(url: string, max: number, options: any, done: (cx: any, status: number?, body: string) -> ())
	local parts, size = {}, 0
	options.timeout_ms = options.timeout_ms or TIMEOUT
	options.stream = function(chunk)
		size += #chunk
		if size > max then
			return false
		end
		table.insert(parts, chunk)
		return nil
	end
	tern.fetch(url, options, function(result, cx)
		if size > max then
			done(cx, nil, STRANGE)
		elseif result.error then
			done(cx, nil, OFFLINE)
		else
			done(cx, result.status, table.concat(parts))
		end
	end)
end

-- Downloads at most `max` bytes. `done` gets them, or nil and what went wrong.
local function get(url: string, max: number, done: (cx: any, body: string?, problem: Failed?) -> ())
	ask(url, max, {}, function(cx, status, body)
		if status == 200 then
			done(cx, body, nil)
		else
			done(cx, nil, if status then site.reason(status, body) else body)
		end
	end)
end

-- What an error answer says, else something for its status.
function site.reason(status: number, body: string): string
	local ok, answer = pcall(tern.json.decode, body)
	local said = if ok and type(answer) == "table" then words.plain(answer.error, 300) else ""
	-- Marked as theirs: it must not read as if the plugin or Tern said it.
	said = if said ~= "" then `tern-up.dev says: “{said}”` else ""
	if status == 404 then
		return "This theme isn't on tern-up. It may be waiting for review, or was removed."
	elseif said ~= "" then
		return said
	end
	return if status == 429 then "That was a lot in a short time. Try again in an hour." else OFFLINE
end

export type Setup = {
	id: string,
	revision: number,
	title: string,
	author: string,
	screenshot_url: string?,
	theme: { name: string, format: string, source: string, side: string }?,
	settings: { [string]: any },
	background: { url: string, size: number, sha256: string, preview_url: string? }?,
	sample: { [string]: string }?,
	plugins: { string },
	plugin_names: { [string]: string }, -- the same by their ids
	unknown: { string }, -- settings, or values of settings, that this copy doesn't know: left out
	is_outdated: boolean, -- a newer version of this plugin is out
}

local function is_sha256(value: any): boolean
	return type(value) == "string" and #value == 64 and value:match("^[0-9a-f]+$") ~= nil
end

-- Whether `latest`, as the site says it, is a newer version than `own`. False for anything but a plain version.
function site.is_newer(latest: any, own: string): boolean
	local function numbers(version: any): { number }?
		local a, b, c = (if type(version) == "string" then version else ""):match("^(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)$")
		return if a then { tonumber(a) :: number, tonumber(b) :: number, tonumber(c) :: number } else nil
	end
	local theirs, ours = numbers(latest), numbers(own)
	if theirs and ours then
		for i = 1, 3 do
			if theirs[i] ~= ours[i] then
				return theirs[i] > ours[i]
			end
		end
	end
	return false
end

-- A setup that passed every check, or nil and why not. `id` is the one that was asked for.
function site.check_setup(id: string, body: string): (Setup?, Failed?)
	local ok, raw = pcall(tern.json.decode, body)
	if not ok or type(raw) ~= "table" or raw.id ~= id or type(raw.revision) ~= "number" then
		return nil, STRANGE
	elseif raw.version ~= rules.api_version then
		return nil, "tern-up speaks a newer language than this plugin. Update the plugin, then try again."
	end
	local function part(value: any): any
		return if type(value) == "table" and value ~= tern.json.null then value else nil
	end
	local setup: Setup = {
		id = id,
		revision = raw.revision,
		title = words.plain(raw.title, 80),
		author = words.plain(part(raw.author) and raw.author.name, 40),
		settings = {},
		plugins = {},
		plugin_names = {},
		unknown = {},
		is_outdated = site.is_newer(raw.latest_plugin, site.version),
	}

	-- Never fetch the full picture (or another site's URL) as a preview.
	local url = raw.screenshot_url
	local prefix = site.address .. "/img/"
	if type(url) == "string" and url:sub(1, #prefix) == prefix then
		local key = url:sub(#prefix + 1):match("^([0-9a-f]+)%-thumb%.webp$")
		if key and #key == 32 then
			setup.screenshot_url = url
		end
	end
	local found = part(raw.theme)
	if found then
		local source = found.source
		if type(source) ~= "string" or tern.sha256(source) ~= found.sha256 then
			return nil, "The theme's colors file arrived damaged, so nothing was changed. Try again."
		elseif rules.theme_name_problem(found.name) or found.format ~= rules.theme_format(source) then
			return nil, STRANGE
		end
		local problem = theme.problem(source)
		if problem then
			return nil, `This theme's colors file isn't safe to install, so nothing was changed. {problem}`
		elseif found.format == "css" and theme.reaches_us(source) then
			return nil, "This theme's colors file changes this plugin's own panels, so nothing was changed."
		end
		setup.theme = { name = found.name, format = found.format, source = source, side = theme.side(source) }
	end

	if part(raw.settings) then
		if #tern.json.encode(raw.settings) > 2 * rules.limits.settings then
			return nil, STRANGE
		end
		-- What is left may be newer than this copy, or not be a setup's business at all. Either way it is never applied.
		local kept, left = rules.sort_settings(raw.settings)
		if not kept then
			return nil, STRANGE
		end
		setup.settings, setup.unknown = kept, left
	end

	found = part(raw.background)
	if found then
		local url = found.url
		local key = type(url) == "string" and url:sub(1, #site.address + 5) == site.address .. "/img/" and url:sub(#site.address + 6)
		if
			not key
			or #key ~= 37
			or not key:match("^[0-9a-f]+%.webp$")
			or not is_sha256(found.sha256)
			or type(found.size) ~= "number"
			or found.size > rules.limits.image_bytes
		then
			return nil, STRANGE
		end
		local preview = url:sub(1, -6) .. "-thumb.webp"
		setup.background = {
			url = url, size = found.size, sha256 = found.sha256,
			preview_url = if found.preview_url == preview then preview else nil,
		}
		if found.preview_url == preview and setup.theme then
			setup.sample = theme.sample(setup.theme.source)
		end
	end

	for i, plugin in part(raw.plugins) or {} do
		local name = if type(plugin) == "table" then words.plain(plugin.name, 64) else ""
		if type(i) ~= "number" or i > rules.limits.plugins or name == "" then
			return nil, STRANGE
		end
		table.insert(setup.plugins, name)
		if type(plugin.id) == "string" then
			setup.plugin_names[plugin.id] = name
		end
	end
	return setup, nil
end

function site.setup(id: string, done: (cx: any, setup: Setup?, problem: Failed?) -> ())
	get(`{site.address}/api/s/{id}?v={rules.api_version}`, MAX_ANSWER, function(cx, body, problem)
		if not body then
			done(cx, nil, problem)
			return
		end
		calm.run(function()
			return site.check_setup(id, body)
		end, done, function(cx2)
			done(cx2, nil, "This theme takes too long to check, so nothing was changed.")
		end)
	end)
end

-- Fetch both thumbnails in parallel. A missing or slow picture never prevents installation.
function site.previews(cx: any, setup: Setup, done: (cx: any, images: { any }) -> ())
	local urls = { screenshot = setup.screenshot_url, wallpaper = setup.background and setup.background.preview_url }
	local images = {}
	if not next(urls) then
		done(cx, images)
		return
	end
	local pending = if urls.screenshot and urls.wallpaper then 2 else 1
	for name, url in urls do
		ask(url, 512 * 1024, { timeout_ms = math.min(TIMEOUT, 3000) }, function(cx2, status, bytes)
			local info = if status == 200 then picture.info(bytes) else nil
			if info and info.type == "image/webp" and info.width <= 640 and picture.can_show(info)
				and string.unpack("<I4", bytes, 5) == #bytes - 8 then
				table.insert(images, { name = name, bytes = bytes, info = info })
			end
			pending -= 1
			if pending == 0 then
				done(cx2, images)
			end
		end)
	end
end

-- The setup's background picture, checked against what the setup said.
function site.background(setup: Setup, done: (cx: any, bytes: string?, problem: Failed?) -> ())
	local wanted = setup.background :: any
	get(wanted.url, rules.limits.image_bytes, function(cx, bytes, problem)
		local info = bytes and picture.info(bytes)
		if not bytes then
			done(cx, nil, problem)
		elseif #bytes ~= wanted.size or tern.sha256(bytes) ~= wanted.sha256 or not info or info.type ~= "image/webp" then
			done(cx, nil, "The background arrived damaged, so nothing was changed. Try again.")
		else
			done(cx, bytes, nil)
		end
	end)
end

---- Sending ----

export type Part = { name: string, value: string, is_file: boolean? }

function site.multipart(parts: { Part }): (string, string)
	local seed = tostring(tern.now())
	for _, part in parts do
		seed ..= tern.sha256(part.value)
	end
	-- At most 70 characters are allowed.
	local boundary = "tern-up-" .. tern.sha256(seed):sub(1, 40)
	local out = {}
	for _, part in parts do
		local file = if part.is_file then `; filename="{part.name}"\r\nContent-Type: application/octet-stream` else ""
		table.insert(out, `--{boundary}\r\nContent-Disposition: form-data; name="{part.name}"{file}\r\n\r\n`)
		table.insert(out, part.value)
		table.insert(out, "\r\n")
	end
	table.insert(out, `--{boundary}--\r\n`)
	return table.concat(out), boundary
end

-- Hands the parts to tern-up as a draft. `done` gets the address where the person finishes it, what the site left out, and
-- whether a newer version of this plugin is out.
function site.draft(
	parts: { Part },
	done: (cx: any, url: string?, problem: Failed?, left_out: { string }, is_outdated: boolean?) -> ()
)
	local body, boundary = site.multipart(parts)
	ask(`{site.address}/api/drafts?v={rules.api_version}`, MAX_ANSWER, {
		method = "POST",
		headers = { ["Content-Type"] = `multipart/form-data; boundary={boundary}` },
		body = body,
		timeout_ms = math.max(TIMEOUT, if site.is_test then 0 else 180000),
	}, function(cx, status, said)
		if not status then
			done(cx, nil, said, {})
			return
		end
		local ok, answer = pcall(tern.json.decode, said)
		if not ok or type(answer) ~= "table" then
			answer = {}
		end
		if status ~= 201 then
			local why = { site.reason(status, said) }
			local looked_at = 0
			for _, message in if type(answer.fields) == "table" then answer.fields else {} do
				looked_at += 1
				if looked_at > 4 then
					break
				end
				local text = words.plain(message, 300)
				if text ~= "" then
					table.insert(why, `“{text}”`)
				end
			end
			done(cx, nil, table.concat(why, " "), {})
		elseif type(answer.url) ~= "string" or not answer.url:find("/share#", 1, true) or not site.is_own_page(answer.url) then
			done(cx, nil, "tern-up sent an answer this plugin doesn't accept.", {})
		else
			local left_out = {}
			for _, names in if type(answer.left_out) == "table" then answer.left_out else {} do
				for _, name in if type(names) == "table" then names else {} do
					if #left_out == 50 then
						break
					end
					table.insert(left_out, words.plain(name, 80))
				end
			end
			done(cx, answer.url, nil, left_out, site.is_newer(answer.latest_plugin, site.version))
		end
	end)
end

return site
