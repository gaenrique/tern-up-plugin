-- Turning untrusted values into short, plain text for a panel.
local rules = require("../generated/rules")

local words = {}

-- One line without invisible characters, at most `max` characters long.
function words.plain(text: any, max: number): string
	if type(text) ~= "string" or not utf8.len(text) then
		return ""
	end
	local out, looked_at = {}, 0
	for _, code in utf8.codes(text) do
		looked_at += 1
		if looked_at > max * 10 then
			break
		end
		local char = utf8.char(code)
		if char:find("%s") then
			char = if out[#out] == " " or #out == 0 then "" else " "
		elseif rules.has_hidden(char) then
			char = ""
		end
		if char ~= "" then
			if #out == max then
				table.insert(out, "…")
				break
			end
			table.insert(out, char)
		end
	end
	return (table.concat(out):gsub(" $", ""))
end

-- A setting's value.
function words.value(value: any): string
	if value == nil or value == tern.json.null then
		return "default"
	elseif type(value) == "boolean" then
		return if value then "on" else "off"
	elseif type(value) == "table" and type(value.file or value.folder) == "string" then
		return words.plain((value.file or value.folder):match("[^/\\]*$"), 40)
	elseif type(value) == "string" then
		return if value == "" then "default" else words.plain(value, 40)
	elseif type(value) == "table" then
		-- A list of words as it is; anything deeper would only be a piece of JSON.
		local count, names = 0, {}
		for _, item in value do
			count += 1
			table.insert(names, if type(item) == "table" then nil else tostring(item))
		end
		return if value[1] ~= nil and #names == count then words.plain(table.concat(names, ", "), 40) else words.count(count, "part")
	end
	return words.plain(tostring(value), 40)
end

-- The commands' titles in Tern's palette, which texts quote.
words.SHARE = "Share my theme"
words.INSTALL = "Install a theme"
words.UNDO = "Undo the last install"
words.KEEP = "Keep this look"

-- Names that Tern itself shows differently than their keys.
local NAMES = { theme = "Light or dark", theme_dark = "Dark theme", theme_light = "Light theme", ["background.source"] = "Background" }

-- A setting's name: `prompt_parts.shape` reads "Prompt parts, shape".
function words.setting(key: string, part: string?): string
	if NAMES[key] then
		return NAMES[key]
	end
	local name = words.plain(if part then `{key}: {part}` else key, 80):gsub("%.", ", "):gsub("_", " ")
	return name:sub(1, 1):upper() .. name:sub(2)
end

-- From what to what a change goes, as a panel's row.
function words.change(change: any): any
	local function value(of: any): string
		if change.key == "theme_dark" or change.key == "theme_light" then
			return words.theme(of)
		elseif change.key == "background.source" and (of == nil or of == tern.json.null) then
			return "none"
		end
		return words.value(of)
	end
	local from, to = value(change.from), value(change.to)
	-- Short forms of two different values can read the same.
	return { kind = "change", name = words.setting(change.key, change.part), from = from, to = if from == to then "changed" else to }
end

-- Never from the site: whatever it sends, this is the only command the plugin ever shows.
words.UPDATE = "tern plugin install github.com/gaenrique/tern-up-plugin --force"

-- "1 setting", "3 settings"
function words.count(n: number, one: string): string
	return if n == 1 then `1 {one}` else `{n} {one}s`
end

-- The name Tern's theme picker shows.
function words.theme(id: string?): string
	if not id or id == "" then
		return "Tern's choice"
	end
	return (words.plain(id, 64):gsub("[-_ ]+", " "):gsub("%f[%w]%l", string.upper))
end

return words
