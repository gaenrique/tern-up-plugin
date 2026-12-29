-- What people can do: the commands, a button and a link. Everything else is in lib/.
local install = require("./lib/install")
local panel = require("./lib/panel")
local programs = require("./lib/programs")
local share = require("./lib/share")
local site = require("./lib/site")
local words = require("./lib/words")

---- The person's browser ----

-- tern-up only shows “Open in Tern” to a browser that was told so here, and only on Linux: elsewhere Tern doesn't handle
-- links without a plugin yet, and people copy a theme's link and paste it.
local LINKS = "Turn on install links"
local function has_links(): boolean
	return tern.runtime.os == "linux"
end

-- Tells the person's browser that links work here. Asked for, never on its own.
local function connect()
	local page = site.address .. "/plugin?installed=1&links=1"
	panel.show({
		title = LINKS .. "?",
		blocks = {
			{
				kind = "text",
				text = "“Open in Tern” on tern-up can open themes here directly. Your browser has to know that: this opens tern-up in it once.",
			},
		},
		buttons = { { id = "close", label = "Not now" }, { id = "open", label = "Open my browser", main = true } },
	}, {
		close = panel.close,
		open = function()
			programs.open(page, function(ok)
				if ok then
					panel.close()
				else
					panel.say("Your browser didn't open", `Open {page} in it.`)
				end
			end)
		end,
	})
end

---- Links ----

-- Any page can send such a link as often as it likes. So one never replaces an open panel, and none counts right after a
-- panel closed. When someone closed two in a row without Apply, links are ignored for a minute.
local QUIET = 60000
local closed = 0
local last_opened, quiet_until = -math.huge, -math.huge
local applied_then = 0

local function may_open(cx: any): boolean
	local now = tern.now()
	if panel.is_open() or share.is_busy() or panel.closed_ago() < 1500 or now < quiet_until then
		return false
	end
	if now - last_opened > 10 * QUIET or install.applied ~= applied_then then
		closed = 0
	elseif last_opened > -math.huge then
		closed += 1
	end
	if closed >= 2 then
		closed, last_opened, quiet_until = 0, -math.huge, now + QUIET
		cx:toast("info", "Links to themes rest for a minute", `You closed two in a row. “{words.INSTALL}” still works.`)
		return false
	end
	last_opened, applied_then = now, install.applied
	return true
end

tern.route.link(function(link, cx)
	if not site.is_link(link.url) then
		return nil
	elseif may_open(cx) then
		local id, problem = site.id_of_link(link.url)
		if id then
			install.start(cx, id)
		else
			panel.say("Nothing was done", problem :: string)
		end
	end
	return { handled = true }
end)

---- Commands ----

tern.command({ id = "share", title = words.SHARE, icon = "image", run = share.start })
tern.command({
	id = "install",
	title = words.INSTALL,
	icon = "download",
	run = function()
		install.ask()
	end,
})
tern.command({ id = "undo", title = words.UNDO, icon = "undo", run = install.undo_last })
tern.command({ id = "links", title = LINKS, icon = "link", available = has_links, run = connect })
-- Keeps a new theme by keyboard while it counts down: the panel for that leaves the keys to the terminal.
tern.command({ id = "keep", title = words.KEEP, icon = "check", available = install.is_counting, run = install.keep })
-- The palette only searches titles. This one is found by the plugin's name and leads to the others.
tern.command({
	id = "menu",
	title = "tern-up: share or install a theme…",
	icon = "image",
	run = function()
		local items = {
			{ id = "share", label = words.SHARE },
			{ id = "install", label = words.INSTALL },
			{ id = "undo", label = words.UNDO },
		}
		if has_links() then
			table.insert(items, { id = "links", label = LINKS })
		end
		panel.show({
			title = "tern-up",
			blocks = { { kind = "buttons", stacked = true, items = items } },
			buttons = { { id = "close", label = "Close" } },
		}, {
			close = panel.close,
			share = function(cx)
				panel.close()
				share.start(cx)
			end,
			install = function()
				install.ask()
			end,
			undo = install.undo_last,
			links = connect,
		})
	end,
})

-- Shown in the Files pane's header, and in the widget bar for people who add it there.
tern.files.button({
	id = "share",
	title = words.SHARE,
	icon = "image",
	run = function(_, cx)
		share.start(cx)
	end,
})
tern.chrome.widget("share", {
	name = words.SHARE,
	description = "Shares how your Tern looks on tern-up.dev",
	icon = "image",
	render = function()
		return { text = "Share", title = words.SHARE, command = "plugin.tern-up.share" }
	end,
})

-- A window that is already open doesn't start again when the plugin is updated.
tern.timer(1000, install.look_after)
tern.on("window_start", function(cx)
	install.look_after(cx)
	-- Once, ever.
	if not tern.kv.get("welcomed") then
		tern.kv.set("welcomed", true)
		cx:toast("info", "tern-up is ready", `In the command palette: “{words.SHARE}” and “{words.INSTALL}”`)
	end
end)
