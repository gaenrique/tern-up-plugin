-- Installing a setup from tern-up, step by step for the person: look, apply, keep or undo.
local installs = require("./installs")
local look = require("./look")
local panel = require("./panel")
local plugins = require("./plugins")
local programs = require("./programs")
local site = require("./site")
local words = require("./words")

-- `applied` counts how often someone chose Apply in this window.
local install = { applied = 0 }

local CLOSE = { id = "close", label = "Close" }
local FONTS = { "font_family", "font_family_bold", "font_family_italic", "font_family_bold_italic", "ui_font", "code_font" }

local function text(value: string, tone: string?)
	return { kind = "text", text = value, tone = tone }
end

-- The fonts a setup names, each once.
local function fonts(settings: any): { string }
	local out, seen = {}, {}
	for _, key in FONTS do
		for family in (settings[key] or ""):gmatch("[^,]+") do
			family = family:gsub("[\"']", ""):match("^%s*(.-)%s*$")
			if family ~= "" and not family:match("^monospace$") and not family:match("serif$") and not seen[family:lower()] then
				seen[family:lower()] = true
				table.insert(out, family)
			end
		end
	end
	return out
end

local function undone(cx: any, left: { string }?, problem: string?, copies: string?)
	if problem then
		panel.say("Not undone", problem)
		return
	end
	local blocks = { text("Your look from before that install is back.") }
	if left and #left > 0 then
		table.insert(blocks, text("Left as they are:"))
		local names = {}
		for _, item in left do
			table.insert(names, words.plain(item, 200))
		end
		table.insert(blocks, { kind = "names", names = names })
	end
	if copies then
		table.insert(blocks, text(`Your files from before the install are still in {words.plain(copies, 400)}.`))
	end
	panel.show({ title = "Undone", blocks = blocks, buttons = { CLOSE } }, { close = panel.close })
end

local function undo(cx: any, number: number)
	panel.wait("Undoing…", 40000, `Choose “{words.UNDO}” in the command palette to try again.`)
	installs.undo(cx, number, undone)
end

-- The palette command: what the last install would give back, and a button to do it.
function install.undo_last(cx: any)
	local plan = installs.plan_undo(cx)
	if not plan then
		panel.say("Nothing to undo", "This plugin hasn't installed a theme, or every install is undone already. Installs with the site's command are undone with the undo command on the theme's page.")
		return
	end
	local blocks = {}
	for _, change in plan.settings do
		table.insert(blocks, words.change(change))
	end
	for _, change in plan.files do
		local name = words.plain(change.path:match("[^/]*$"), 80)
		table.insert(blocks, text(if change.bytes then `Your own {name} comes back.` else `{name} from the theme is removed.`))
	end
	if #blocks == 0 then
		table.insert(blocks, text("Nothing of it is left to take back."))
	end
	if #plan.left > 0 then
		table.insert(blocks, { kind = "heading", text = "Stays as it is" })
		local names = {}
		for _, item in plan.left do
			table.insert(names, words.plain(item, 200))
		end
		table.insert(blocks, { kind = "names", names = names })
	end
	panel.show({
		title = `Undo “{plan.record.title}”?`,
		blocks = blocks,
		buttons = { { id = "close", label = "Cancel" }, { id = "undo", label = "Undo", main = true } },
	}, {
		close = panel.close,
		undo = function(cx2)
			undo(cx2, plan.record.number)
		end,
	})
end

local apply: (cx: any, setup: any) -> ()

-- After an install went back by itself.
local function went_back(title: string, left: { string }?, copies: string?, again: { label: string, run: (cx: any) -> () })
	local blocks = { text(`“{title}” wasn't kept in time, so Tern went back.`) }
	for _, item in left or {} do
		table.insert(blocks, text(`Left as it is: {words.plain(item, 200)}.`))
	end
	if copies then
		table.insert(blocks, text(`Your files from before the install are still in {words.plain(copies, 400)}.`))
	end
	panel.show({
		title = "Your old look is back",
		blocks = blocks,
		buttons = { { id = "again", label = again.label }, { id = "close", label = "Close", main = true } },
	}, { close = panel.close, again = again.run })
end

-- A theme can restyle all of Tern and make it unusable. So an install with one goes back unless the person keeps it in
-- time. That doesn't depend on the panel, which the theme may have hidden.
local counting: installs.Record?
-- The card that asks, as `panel.is` knows it.
local card: number? = nil

function install.is_counting(): boolean
	return counting ~= nil
end

function install.keep()
	if counting then
		installs.keep(counting.number)
		counting = nil
		panel.close()
	end
end

-- The last install that this window tried to take back by itself: only once, as it says why when that fails.
local tried: number? = nil

-- Takes an install back that nobody kept in time. `again` is the button of the panel after that.
local function take_back(cx: any, record: installs.Record, again: { label: string, run: (cx: any) -> () })
	tried = record.number
	installs.undo(cx, record.number, function(cx2, stays, problem, copies)
		if problem then
			undone(cx2, nil, problem)
		elseif panel.is_open() and not panel.is(card) then
			cx2:toast("info", "Your old look is back", `“{record.title}” wasn't kept.`)
		else
			went_back(record.title, stays, copies, again)
		end
	end)
end

-- `again` is the button of the panel after it went back. `grace` lets another window that asks the same go first.
local function ask_to_keep(record: installs.Record, again: { label: string, run: (cx: any) -> () }, grace: number)
	counting = record
	local answered = false
	card = nil
	-- Worked out once and then counted by a clock that nobody can set.
	local ends = tern.now() + math.min((record.back_at :: number) - os.time(), installs.TO_DECIDE) * 1000
	local function decided(): boolean
		local last = installs.last()
		return answered or not last or last.number ~= record.number or not last.back_at
	end
	local function tick(cx: any)
		if decided() then
			counting = if counting == record then nil else counting
			-- Another window decided.
			if panel.is(card) then
				panel.close()
			end
			return
		end
		local left = math.ceil((ends - tern.now()) / 1000)
		if left <= -grace and not installs.is_taken(installs.last() :: installs.Record) then
			counting = nil
			take_back(cx, record, again)
			return
		end
		-- In the corner, without the keys: they stay with the terminal, so that nobody keeps a theme that hides everything
		-- by typing on.
		card = panel.card({
			title = "Keep this look?",
			blocks = {
				text(`Tern now wears “{record.title}”.`),
				text(`Going back in {math.max(0, left)} s unless you keep it.`, "warn"),
				text(`By keyboard: “{words.KEEP}” in the command palette. Undo works later too.`, "small"),
			},
			buttons = { { id = "close", label = "Go back" }, { id = "keep", label = "Keep it", main = true, settles = true } },
		}, {
			close = function(cx2)
				-- The card can be a moment behind what another window decided.
				if decided() or installs.is_taken(installs.last() :: installs.Record) then
					panel.close()
					return
				end
				answered, counting = true, nil
				undo(cx2, record.number)
			end,
			keep = install.keep,
		})
		tern.timer(1000, tick)
	end
	tern.timer(0, tick)
end

-- How often each window looks for an install that nobody answers any more, in ms. One look at the store costs nearly
-- nothing, as Tern reads the file again only when it changed.
local LOOK_EVERY = 10000
local looked = false
-- The install without an answer that this window came across last, and when.
local seen: { number: number, at: number }? = nil

local function show_again(record: installs.Record)
	return {
		label = "Show it again",
		run = function(cx: any)
			install.start(cx, record.id)
		end,
	}
end

-- Takes back what no window counts down any more: the one that asked was closed, or Tern ended during an install. The
-- window that asks has a few seconds to do it first.
local function look_around(cx: any)
	tern.timer(LOOK_EVERY, look_around)
	local last = installs.last()
	if not last or not last.back_at or counting or tried == last.number then
		return
	end
	if not seen or seen.number ~= last.number then
		seen = { number = last.number, at = tern.now() }
	end
	-- No time ends that far away. The clock was set back, so what counts is how long this window has known of it.
	local is_over = if last.back_at - os.time() > 60 then tern.now() - seen.at > 35000 else os.time() >= last.back_at + 5
	if is_over and not installs.is_taken(last) then
		take_back(cx, last, show_again(last))
	end
end

-- When a window opens or the plugin is loaded again: asks about an install that nobody answered yet, and looks around from
-- then on.
function install.look_after(_: any)
	if looked then
		return
	end
	looked = true
	tern.timer(LOOK_EVERY, look_around)
	local last = installs.last()
	if last and last.back_at and last.is_whole and not panel.is_open() then
		ask_to_keep(last, show_again(last), 3)
	end
end

local function installed(plan: installs.Plan, record: installs.Record?, problem: string?)
	if not record then
		panel.say("Not installed", problem :: string)
		return
	elseif record.back_at then
		ask_to_keep(record, {
			label = "Apply it again",
			run = function(cx)
				apply(cx, plan.setup)
			end,
		}, 0)
		return
	end
	local blocks = { text(`Tern now wears “{plan.setup.title}”.`), text(`To undo it later, choose “{words.UNDO}” in the command palette.`) }
	panel.show({
		title = "Installed",
		blocks = blocks,
		buttons = { { id = "undo", label = "Undo" }, { id = "close", label = "Keep it", main = true } },
	}, {
		close = panel.close,
		undo = function(cx)
			undo(cx, (record :: installs.Record).number)
		end,
	})
end

-- Notes in `setup` which plugins are on: that decides which of its widgets work here.
local function look_at_plugins(cx: any, setup: any, done: (cx: any) -> ())
	if not setup.settings.widgets then
		done(cx)
		return
	end
	plugins.on(cx, function(cx2, on)
		setup.plugins_on = {}
		for _, plugin in on or {} do
			setup.plugins_on[plugin.id] = true
		end
		done(cx2)
	end)
end

function apply(cx: any, setup: any)
	install.applied += 1
	panel.wait("Installing…", 70000, `Choose “{words.UNDO}” in the command palette to go back.`)
	local function go(cx2: any, background: string?, problem: string?)
		if problem then
			panel.say("Not installed", problem)
			return
		end
		-- Planned again: the person may have changed something while the panel was open.
		look_at_plugins(cx2, setup, function(cx3)
			local plan = installs.plan(cx3, setup, background)
			installs.apply(cx3, plan, function(_, record, failed)
				installed(plan, record, failed)
			end)
		end)
	end
	if setup.background and not setup.skip_background then
		site.background(setup, go)
	else
		go(cx, nil, nil)
	end
end

-- The names of settings that were left out, each once, and only the first ones of very many.
local function unknown_names(paths: { string }): string
	local names, seen = {}, {}
	for _, path in paths do
		if #names == 10 then
			table.insert(names, "and more")
			break
		end
		-- Which entry of a list it was means nothing to people.
		local name = words.setting((path:gsub("%[%d+%]", "")))
		if not seen[name] then
			seen[name] = true
			table.insert(names, name)
		end
	end
	return table.concat(names, "; ")
end

local preview: (cx: any, setup: any) -> ()

function preview(cx: any, setup: any)
	local plan = installs.plan(cx, setup, nil)
	local blocks = {}
	if setup.has_screenshot then
		table.insert(blocks, { kind = "picture", name = "screenshot", label = "Author's screenshot" })
		table.insert(blocks, text("Author’s screenshot · Your choices take effect on Apply.", "small"))
	elseif setup.screenshot_url then
		table.insert(blocks, text("Screenshot unavailable.", "small"))
	end
	local on: any = {}
	if setup.background then
		table.insert(blocks, { kind = "check", key = "use-background", id = "use-background", on = not setup.skip_background, label = "Use this background" })
		on["use-background"] = function(cx2)
			setup.skip_background = not setup.skip_background
			preview(cx2, setup)
		end
		if setup.skip_background then
			table.insert(blocks, text("Your background and its settings stay as they are.", "small"))
		else
			local opacity = setup.opacity or (setup.settings.background and setup.settings.background.opacity) or look.now(cx, "background.opacity")
			if opacity then
				table.insert(blocks, {
					kind = "opacity", key = "opacity", value = opacity,
					sample = if setup.has_wallpaper then setup.sample or {} else nil,
					light = setup.theme and setup.theme.side == "light",
				})
				on.opacity = function(cx2, value)
					setup.opacity = math.clamp(tonumber(value) :: number, 0, 100)
					preview(cx2, setup)
				end
				local function adjust(step: number)
					return function(cx2)
						setup.opacity = math.clamp(opacity + step, 0, 100)
						preview(cx2, setup)
					end
				end
				on.lighter = adjust(-5)
				on.stronger = adjust(5)
			end
		end
	end
	local nothing = #plan.settings == 0 and #plan.writes == 0
	if #plan.settings == 0 and not nothing then
		table.insert(blocks, text("Only the colors file changes. Your settings already fit."))
	elseif nothing and (#setup.unknown > 0 or next(plan.dead_widgets) ~= nil) then
		table.insert(blocks, text("Apart from what is left out, there is nothing to install."))
	elseif nothing then
		table.insert(blocks, text("You already have all of this. There is nothing to install."))
	end
	for _, name in plan.replaced do
		table.insert(blocks, text(`It takes the place of your colors file {words.plain(name, 80)}. Undo brings yours back.`, "warn"))
	end
	if plan.rival then
		table.insert(blocks, text(`You also have {words.plain(plan.rival, 80)}. Tern may show that instead.`, "warn"))
	end
	if not setup.background and look.now(cx, "background.source") then
		if not setup.takes_off_background then
			table.insert(blocks, text("Your background picture stays: this theme has none."))
		end
		table.insert(blocks, { kind = "check", key = "take-off", id = "take-off", on = setup.takes_off_background == true, label = "Take it off too" })
	end
	local used = fonts(setup.settings)
	if #used > 0 then
		table.insert(blocks, text(`Fonts it uses: {table.concat(used, ", ")}. Install them yourself; without them Tern uses its own.`))
	end
	if #setup.unknown > 0 then
		table.insert(blocks, text(`Left out, this plugin doesn't know it yet: {unknown_names(setup.unknown)}.`))
	end
	local dead = {}
	for id, n in plan.dead_widgets do
		table.insert(dead, `Left out: {words.count(n, "widget")} that {if n == 1 then "needs" else "need"} the plugin “{setup.plugin_names[id] or words.plain(id, 40)}”. It isn't installed here, or it is off.`)
	end
	table.sort(dead)
	for _, line in dead do
		table.insert(blocks, text(line))
	end
	if #plan.impossible > 0 then
		local names = {}
		for _, key in plan.impossible do
			table.insert(names, words.setting(key))
		end
		table.insert(blocks, text(`Left out, because Tern doesn't let a plugin set them: {table.concat(names, "; ")}. The command on the theme's page can.`))
	end
	if #setup.plugins > 0 then
		table.insert(blocks, { kind = "heading", text = "Plugins are not installed" })
		table.insert(blocks, text("The author also uses plugins with these names:"))
		local names = {}
		for _, name in setup.plugins do
			table.insert(names, `“{name}”`)
		end
		table.insert(blocks, { kind = "names", names = names })
		table.insert(blocks, text(
			"Plugins can be malicious: they are other people's programs, and they run with your access to this computer. tern-up doesn't guarantee that they are safe. Read their code first. The theme's page says where.",
			"warn"
		))
	end
	if #plan.settings > 0 then
		table.insert(blocks, { kind = "buttons", key = "changes", items = {
			{ id = "details", label = if setup.expanded then "Hide changes" else "View changes", expanded = setup.expanded == true },
		} })
		on.details = function(cx2)
			setup.expanded = not setup.expanded
			preview(cx2, setup)
		end
		if setup.expanded then
			for _, change in plan.settings do
				local row = words.change(change)
				if change.key == "background.source" and setup.background then
					row.to = "the theme's picture"
				end
				table.insert(blocks, row)
			end
		end
	end
	on.close = panel.close
	on.apply = function(cx2)
		apply(cx2, setup)
	end
	on["take-off"] = function(cx2)
		setup.takes_off_background = not setup.takes_off_background
		preview(cx2, setup)
	end
	on.page = function(cx2)
		programs.open(site.page(setup.id), function(ok, cx3)
			if not ok then
				cx3:copy(site.page(setup.id))
				cx3:toast("info", "Your browser didn't open", "The page's address is copied.")
			end
		end)
	end
	if setup.is_outdated then
		panel.offer_update(blocks, on)
	end
	local buttons = { { id = "page", label = "Show the page" }, { id = "close", label = if nothing then "Close" else "Cancel" } }
	if not nothing then
		table.insert(buttons, { id = "apply", label = "Apply", main = true, settles = true })
	end
	panel.show({
		title = if nothing then `“{setup.title}”` else `Install “{setup.title}”?`,
		by = if setup.author ~= "" then `by {setup.author} · {setup.id}` else setup.id,
		blocks = blocks,
		buttons = buttons,
	}, on)
end

function install.start(cx: any, id: string)
	local problem = look.too_old(cx)
	if problem then
		cx:toast("error", "tern-up", problem)
		return
	end
	local waiting = true
	panel.wait("Getting the theme…", 45000, "Nothing was changed. Try again.", function()
		waiting = false
	end)
	site.setup(id, function(cx2, setup, failed)
		if not waiting then
			return
		elseif setup then
			look_at_plugins(cx2, setup, function(cx3)
				if not waiting then
					return
				end
				site.previews(cx3, setup, function(cx4, images)
					if not waiting then
						return
					end
					if #images > 0 then
						panel.pictures(images)
						for _, image in images do
							setup["has_" .. image.name] = true
						end
					end
					preview(cx4, setup)
				end)
			end)
		else
			panel.say("Nothing was changed", failed :: string)
		end
	end)
end

-- "Install a theme": takes a pasted link or id.
function install.ask(problem: string?)
	local typed = ""
	local function go(cx: any, value: string)
		value = if value ~= "" then value else typed
		local id = site.id_of(value)
		if id then
			install.start(cx, id)
		else
			local _, why = site.id_of_link(value)
			typed = value
			install.ask(if site.is_link(value) then why else "That is no theme's link or id. Choose “Copy link” on a theme's page on tern-up.")
		end
	end
	local blocks: { any } = {
		text("Paste the link of a theme from tern-up, or its id. You see what would change before anything does."),
		{ kind = "field", key = "setup", id = "setup", focus = true, label = "Link or id of the theme", placeholder = `{site.address}/s/…` },
	}
	if problem then
		table.insert(blocks, text(problem, "bad"))
	end
	panel.show({
		title = "Install a theme",
		blocks = blocks,
		buttons = { { id = "close", label = "Cancel" }, { id = "go", label = "Continue", main = true } },
	}, {
		close = panel.close,
		setup = go,
		["setup-typed"] = function(cx, value)
			typed = value
			-- A whole link was pasted: there is nothing left to say.
			if value:find("/", 1, true) and site.id_of(value) then
				go(cx, value)
			end
		end,
		go = function(cx)
			go(cx, typed)
		end,
	})
end

return install
