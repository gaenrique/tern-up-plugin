-- What people can do: the commands, a button and a link. Everything else is in lib/.
local install = require("./lib/install")
local panel = require("./lib/panel")
local programs = require("./lib/programs")
local share = require("./lib/share")
local site = require("./lib/site")

---- The person's browser ----

-- tern-up only uses links that open Tern where this says so. On the others Tern doesn't handle links without a plugin yet.
local LINKS = tern.runtime.os == "linux"
local CONNECT = if LINKS then "Turn on install links" else "Connect my browser to tern-up"

-- Tells the person's browser that this plugin is here. Asked for, never on its own.
local function connect()
	panel.show({
		title = CONNECT .. "?",
		blocks = {
			{
				kind = "text",
				text = if LINKS
					then "“Open in Tern” on tern-up can open setups here directly. Your browser has to know that: this opens tern-up in it once."
					else "“Open in Tern” on tern-up then copies a setup's link, ready to paste into “Install a setup…”. Your browser has to know that you have the plugin: this opens tern-up in it once.",
			},
		},
		buttons = { { id = "close", label = "Not now" }, { id = "open", label = "Open my browser", main = true } },
	}, {
		close = panel.close,
		open = function()
			programs.open(site.address .. "/plugin?installed=1" .. (if LINKS then "&links=1" else ""), function(ok)
				if ok then
					panel.close()
				else
					panel.say("Your browser didn't open", `Open {site.address}/plugin in it and choose “I have installed it”.`)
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
		cx:toast("info", "Links to setups rest for a minute", "You closed two in a row. “Install a setup…” still works.")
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

tern.command({ id = "share", title = "Share my setup", icon = "image", run = share.start })
tern.command({
	id = "install",
	title = "Install a setup…",
	icon = "download",
	run = function()
		install.ask()
	end,
})
tern.command({ id = "undo", title = "Undo the last install", icon = "undo", run = install.undo_last })
tern.command({ id = "links", title = CONNECT, icon = "link", run = connect })
-- Keeps a new theme by keyboard while it counts down: the panel for that leaves the keys to the terminal.
tern.command({ id = "keep", title = "Keep this look", icon = "check", available = install.is_counting, run = install.keep })
-- The palette only searches titles. This one is found by the plugin's name and leads to the others.
tern.command({
	id = "menu",
	title = "tern-up: share or install a setup…",
	icon = "image",
	run = function(cx)
		panel.show({
			title = "tern-up",
			blocks = {
				{
					kind = "buttons",
					stacked = true,
					items = {
						{ id = "share", label = "Share my setup" },
						{ id = "install", label = "Install a setup…" },
						{ id = "undo", label = "Undo the last install" },
						{ id = "links", label = CONNECT },
					},
				},
			},
			buttons = { { id = "close", label = "Close" } },
		}, {
			close = panel.close,
			share = function(cx2)
				panel.close()
				share.start(cx2)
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
	title = "Share my setup",
	icon = "image",
	run = function(_, cx)
		share.start(cx)
	end,
})
tern.chrome.widget("share", {
	name = "Share my setup",
	description = "Shares how your Tern looks on tern-up.dev",
	icon = "image",
	render = function()
		return { text = "Share", title = "Share my setup", command = "plugin.tern-up.share" }
	end,
})

-- A window that is already open doesn't start again when the plugin is updated.
tern.timer(1000, install.look_after)
tern.on("window_start", function(cx)
	install.look_after(cx)
	-- Once, ever.
	if not tern.kv.get("welcomed") then
		tern.kv.set("welcomed", true)
		cx:toast("info", "tern-up is ready", "In the command palette: “Share my setup” and “Install a setup…”")
	end
end)
