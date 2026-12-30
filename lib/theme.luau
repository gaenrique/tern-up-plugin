-- Checks a theme before it is written or shared. The site does the same (`src/shared/theme.ts` there), but the plugin
-- doesn't rely on that: a theme that could load something from the network must not get past here.
local rules = require("../generated/rules")
local calm = require("./calm")

local theme = {}

local NO_RESOURCES = "Colors files can't load images, fonts or other files."

-- The id Tern lists theme file `name` under: `dark-campfire` and `light-campfire` are two looks of `campfire`.
function theme.id(name: string): string
	return name:match("^[Dd][Aa][Rr][Kk]%-(.+)$") or name:match("^[Ll][Ii][Gg][Hh][Tt]%-(.+)$") or name
end

-- A theme's text as the site keeps it.
function theme.clean(source: string): string
	return (source:gsub("^\u{FEFF}", ""):gsub("\r\n?", "\n"))
end

function theme.is_built_in(id: string): boolean
	local name, known = id:lower(), rules.theme.built_in
	return name == "classic" or name == "aurora" or known[name] or known["dark-" .. name] or known["light-" .. name] or false
end

-- Past blanks and comments from `at`.
local function skip(css: string, at: number): number
	while true do
		calm.rest()
		at = css:find("%S", at) or #css + 1
		local _, comment = css:find("^/%*.-%*/", at)
		if not comment then
			return at
		end
		at = comment + 1
	end
end

-- Whether a statement is `property: value`. Only custom properties may be empty.
local function is_declaration(text: string): boolean
	local _, name = text:find("^%-%-[^%s:/]+")
	if name then
		return text:sub(skip(text, name + 1)):sub(1, 1) == ":"
	end
	_, name = text:find("^%-?%a[%w_-]*")
	if not name then
		return false
	end
	local colon = skip(text, name + 1)
	return text:sub(colon, colon) == ":" and text:find("%S", colon + 1) ~= nil
end

-- The characters below that mean something; everything between them is skipped in one go.
local SPECIAL = "[][/;{}\\\"'@()!$<=?^`]"
-- What a selector has only inside brackets, except for the % of keyframes.
local NOT_IN_SELECTOR = "[\"'!$/;<=?^`]"
-- Continues an identifier.
local IDENT = "[%w_\x80-\xff-]"

-- Everything after the leading @import. Tern puts the values of var() and light-dark() in as text and reads the result
-- again, so `--a: ur` and `var(--a)l("//host/x")` would make a url(). That is why nothing may touch the end of such a
-- call that could complete a name, and why comments are only allowed where they can't come back to life.
local function check_body(css: string): string?
	local function at(index: number, message: string): string
		local _, breaks = css:sub(1, index - 1):gsub("\n", "")
		return `Line {breaks + 1}: {message}`
	end
	local resource = css:lower():find("url%s*%(")
	if resource then
		return at(resource, NO_RESOURCES)
	end

	local blocks: { { at: number, is_rule: boolean } } = {}
	local open: { string } = {}
	local declares = false
	local stray: number? = nil -- the first text that can't be CSS
	local statement: number? = nil -- where the current declaration, selector or at-rule starts
	local odd: number? = nil -- its first character that no selector has

	local function end_statement(start: number?, last: number, ending: string)
		local problem: number? = nil
		local is_at_rule = start ~= nil and css:sub(start, start) == "@"
		if ending == "{" then
			if not is_at_rule then
				problem = if start then odd else last
			end
			table.insert(blocks, { at = last, is_rule = problem == nil })
		else
			if start and not is_at_rule then
				local block = blocks[#blocks]
				if block and block.is_rule and is_declaration(css:sub(start, last - 1)) then
					declares = true
				else
					problem = start
				end
			end
			if ending == "}" then
				table.remove(blocks)
			end
		end
		stray = stray or problem
	end

	local i = 1
	while true do
		calm.rest()
		local found = css:find("%S", i)
		if not found then
			break
		end
		i = found
		local c = css:sub(i, i)
		if c == "/" and css:sub(i + 1, i + 1) == "*" then
			local close = css:find("*/", i + 2, true)
			if not close then
				return at(i, "This comment is never closed.")
			end
			local inside = css:sub(i + 2, close - 1)
			if #open > 0 then
				return at(i, "Comments aren't allowed inside brackets.")
			elseif statement and (inside:find("[\\\"'()]") or inside:find("/*", 1, true)) then
				return at(i, "This comment holds quotes, brackets or backslashes.")
			elseif css:sub(i - 1, i - 1) == "*" then
				return at(i, "A comment needs a space before it.")
			end
			i = close + 2
			continue
		elseif c == ";" or c == "{" or c == "}" then
			if #open > 0 then
				return at(i, `A bracket is not closed before this {c}`)
			elseif c == "{" and statement and css:sub(statement, statement + 1) == "--" then
				return at(i, "Values can't contain {.")
			end
			end_statement(statement, i, c)
			statement, odd = nil, nil
			i += 1
			continue
		end
		statement = statement or i
		if #open == 0 and not odd and c:find(NOT_IN_SELECTOR) then
			odd = i
		end

		if c == "\\" then
			return at(i, "Backslash escapes are only allowed inside quotes.")
		elseif c == '"' or c == "'" then
			local start = i
			i += 1
			while css:sub(i, i) ~= c do
				i = css:find(`[\\\r\n{c}]`, i) or #css + 1
				if css:sub(i, i) == c then
					break
				elseif css:sub(i, i) == "\\" then
					i += 1
				end
				if i > #css or css:find("^[\r\n]", i) then
					return at(start, "This quote is never closed.")
				end
				i += 1
			end
			local quoted = css:sub(start, i - 1)
			if quoted:find("/*", 1, true) or quoted:find("*/", 1, true) then
				return at(start, "Quoted text can't contain /* or */.")
			end
		elseif c == "@" then
			local name = css:match(`^{IDENT}*`, i + 1)
			if not rules.theme.css_at_rules[name:lower()] then
				return at(i, `@{name} isn't allowed here.`)
			end
			i += #name
		elseif c == "[" then
			table.insert(open, c)
		elseif c == "(" then
			local name = css:sub(math.max(1, i - 80), i - 1):match(`{IDENT}*$`):lower()
			if rules.theme.css_resource_functions[name] then
				return at(i, NO_RESOURCES)
			end
			table.insert(open, name)
		elseif c == "]" then
			if table.remove(open) ~= "[" then
				return at(i, "This ] has no matching [.")
			end
		elseif c == ")" then
			local name = table.remove(open)
			if name == nil or name == "[" then
				return at(i, "This ) has no matching (.")
			elseif (name == "var" or name == "light-dark") and css:find("^[%w_\x80-\xff(-]", i + 1) then
				return at(i, `There must be a space after {name}(…).`)
			end
		elseif not c:find(SPECIAL) then
			-- Plain text up to the next blank or special character.
			i = (css:find("[%s%]%[/;{}\\\"'@()!$<=?^`]", i) or #css + 1) - 1
		end
		i += 1
	end
	if #blocks == 0 and statement then
		end_statement(statement, #css + 1, "")
	end
	if not declares and stray then
		return at(stray, "This isn't CSS.")
	elseif #open > 0 then
		return "A bracket is never closed."
	elseif #blocks > 0 then
		return at(blocks[#blocks].at, "This { is never closed.")
	end
	return if declares then nil else "This colors file sets nothing."
end

-- Unlike with the usual "^%s*(.-)%s*$", a long run of blanks takes no time.
local function trim(text: string): string
	local first = text:find("%S")
	return if first then text:match("^.*%S", first) :: string else ""
end

local function check_css(css: string): string?
	local lead = skip(css, 1)
	if css:sub(lead, lead + 6) ~= "@import" then
		return check_body(css)
	end
	local quote = css:match("^@import%s*([\"'])", lead)
	local _, last, base = css:find(`^@import%s*{quote or '"'}([^\n]-){quote or '"'}%s*;`, lead)
	base = base and trim(base)
	if not quote or not last or not rules.theme.built_in[base:lower()] then
		return "It builds on colors that aren't built into Tern."
	end
	-- Blanks instead, so that line numbers stay right.
	return check_body(css:sub(1, lead - 1) .. css:sub(lead, last):gsub("[^\n]", " ") .. css:sub(last + 1))
end

-- Whether a decoded JSON theme has far more in it than any theme has. Sorting that would take too long.
function theme.is_crowded(decoded: any): boolean
	local count = 0
	for _, section in if type(decoded) == "table" then decoded else {} do
		count += 1
		for _ in if type(section) == "table" then section else {} do
			count += 1
			if count > 1000 then
				return true
			end
		end
	end
	return false
end

local function check_json(source: string): string?
	local ok, decoded = pcall(tern.json.decode, source)
	local _, left = nil, nil
	if ok and not theme.is_crowded(decoded) then
		_, left = rules.sort_json_theme(decoded)
	end
	if type(left) ~= "table" then
		return "This JSON isn't a colors file for Tern."
	elseif #left > 0 then
		return `It has parts that don't belong in a colors file: {table.concat(left, ", ")}.`
	end
	return nil
end

-- In pieces, as this looks at every character.
local function has_hidden(source: string): boolean
	local at = 1
	while at <= #source do
		calm.rest()
		-- Never through the middle of a character.
		local stop = source:find("[^\x80-\xbf]", at + 1000) or #source + 1
		if rules.has_hidden(source:sub(at, stop - 1)) then
			return true
		end
		at = stop
	end
	return false
end

-- The first problem of a theme's text, or nil. Takes long for a long theme: call it in `calm.run`.
function theme.problem(source: string): string?
	if #source > rules.limits.theme then
		return `It is longer than {rules.limits.theme // 1024} KB.`
	elseif has_hidden(source) then
		return "It contains invisible or control characters."
	end
	return if rules.theme_format(source) == "json" then check_json(source) else check_css(source)
end

-- Whether a theme names parts of this plugin's own panels, which could swap the labels of the buttons that ask whether to
-- keep it. No honest theme does. For a theme without a problem.
function theme.reaches_us(source: string): boolean
	local code = source:gsub("/%*.-%*/", " "):lower()
	return code:find("%f[%w]tu%-") ~= nil or code:find("tern-up", 1, true) ~= nil
end

---- Light or dark ----

-- Built-in light looks whose name doesn't say so.
local LIGHT = {}
for name in ("alabaster birch light limestone marble pearl porcelain quartz sandstone"):gmatch("%a+") do
	LIGHT[name] = true
end

local function css_is_light(css: string): boolean
	local code = css:gsub("/%*.-%*/", " ")
	local base = code:match("^%s*@import%s*[\"']%s*([^\"']*)")
	local scheme, depth, root, statement = nil, 0, false, ""
	for text, mark in (code:gsub('"[^"\n]*"', ""):gsub("'[^'\n]*'", "") .. ";"):gmatch("([^{};]*)([{};])") do
		calm.rest()
		statement = trim(text):lower()
		if mark == "{" then
			depth += 1
			root = depth == 1 and statement == ":root"
		else
			scheme = if depth == 1 and root then statement:match("^color%-scheme%s*:(.*)") or scheme else scheme
			depth -= if mark == "}" then 1 else 0
		end
	end
	local light = scheme ~= nil and scheme:find("%f[%w]light%f[%W]") ~= nil
	local dark = scheme ~= nil and scheme:find("%f[%w]dark%f[%W]") ~= nil
	if light ~= dark then
		return light
	end
	base = if base then trim(base):lower() else ""
	return base:sub(1, 6) == "light-" or LIGHT[base] == true
end

local XTERM = ("000000 800000 008000 808000 000080 800080 008080 c0c0c0 808080 ff0000 00ff00 ffff00 0000ff ff00ff 00ffff ffffff"):split(" ")
local CUBE = { 0, 95, 135, 175, 215, 255 }

-- Follows names to a color, as Tern does: at most 8. Nil when it leads nowhere.
local function color(decoded: any, value: any): string?
	for _ = 0, 8 do
		if type(value) == "number" and value >= 0 and value <= 255 and value % 1 == 0 then
			if value < 16 then
				return XTERM[value + 1]
			elseif value >= 232 then
				return string.rep(string.format("%02x", 8 + (value - 232) * 10), 3)
			end
			local cube = value - 16
			return string.format("%02x%02x%02x", CUBE[cube // 36 + 1], CUBE[cube // 6 % 6 + 1], CUBE[cube % 6 + 1])
		elseif type(value) ~= "string" or value == "" then
			return nil
		end
		local hex = value:match("^#(%x+)$")
		if hex then
			return if #hex >= 6 then hex:sub(1, 6) elseif #hex >= 3 then (hex:sub(1, 3):gsub(".", "%0%0")) else nil
		end
		local name = value:gsub("^%$", "")
		value = nil
		for _, part in { decoded.vars or {}, decoded.colors or {} } do
			if value == nil and type(part) == "table" then
				value = part[name]
			end
		end
	end
	return nil
end

-- Only literal colors go into the sample, never an author's CSS or selectors.
function theme.sample(source: string): { [string]: string }
	local bg, fg
	if rules.theme_format(source) == "json" then
		local decoded = tern.json.decode(source)
		local terminal, colors = decoded.terminal or {}, decoded.colors or {}
		bg = color(decoded, terminal.background) or color(decoded, (decoded.export or {}).pageBg) or color(decoded, colors.statusLineBg)
		fg = color(decoded, terminal.foreground) or color(decoded, colors.text)
	else
		local css = source:gsub("/%*.-%*/", " ")
		bg = color({}, css:match("%-%-tv%-bg%s*:%s*(#%x+)"))
		fg = color({}, css:match("%-%-tv%-fg%s*:%s*(#%x+)"))
	end
	return { bg = if bg then "#" .. bg else nil, fg = if fg then "#" .. fg else nil }
end

-- By the lightness of the background in Oklab, where Tern draws the line at 0.6.
local function json_is_light(source: string): boolean
	local decoded = tern.json.decode(source)
	local terminal, export, colors = decoded.terminal or {}, decoded.export or {}, decoded.colors or {}
	local hex = color(decoded, terminal.background) or color(decoded, export.pageBg) or color(decoded, colors.statusLineBg) or "18181e"
	local rgb = {}
	for part in hex:gmatch("%x%x") do
		local c = (tonumber(part, 16) :: number) / 255
		table.insert(rgb, if c <= 0.04045 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4)
	end
	local r, g, b = rgb[1], rgb[2], rgb[3]
	local lightness = 0.2104542553 * (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ^ (1 / 3)
		+ 0.793617785 * (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ^ (1 / 3)
		- 0.0040720468 * (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ^ (1 / 3)
	return lightness >= 0.6
end

-- "light" or "dark": the appearance Tern lists a theme under. For a theme without a problem.
function theme.side(source: string): string
	local light = if rules.theme_format(source) == "json" then json_is_light(source) else css_is_light(source)
	return if light then "light" else "dark"
end

return theme
