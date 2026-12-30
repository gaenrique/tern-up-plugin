-- The one panel of this plugin. There is never more than one, whoever asks.
local site = require("./site")
local words = require("./words")

local panel = {}

-- What a button or field does: gets a fresh cx, and the text for fields.
type Handlers = { [string]: (cx: any, value: string) -> () }
export type Model = {
	title: string,
	by: string?,
	note: string?, -- beside the buttons
	blocks: { any },
	buttons: { any },
}

local handlers: Handlers = {}
-- Counts everything that is shown, so that something late can tell whether its panel is still there.
local current = 0
local slot: string? = nil
-- When the last one went, by tern.now().
local closed_at = -math.huge

function panel.is_open(): boolean
	return slot ~= nil
end

function panel.closed_ago(): number
	return tern.now() - closed_at
end

function panel.close()
	current += 1
	if slot then
		tern.ui.unmount("panel")
		slot = nil
		closed_at = tern.now()
	end
	-- Lets go of pictures.
	tern.css("pictures", "")
end

local model_now: any

-- Buttons with `settles` only work once nobody has clicked in the panel for a second: a click may be meant for what the
-- panel came up over, and a page can ask for many quick ones.
local settled_at = -math.huge

local function draw(verb: string, options: any?)
	for _, item in model_now.buttons do
		item.waits = if item.settles and tern.now() < settled_at then true else nil
	end
	if options then
		tern.ui[verb]("panel", options)
	else
		tern.ui[verb]("panel", model_now)
	end
end

local function settle()
	settled_at = tern.now() + 1000
	local mine = settled_at
	tern.timer(1010, function()
		if slot and settled_at == mine then
			draw("update")
		end
	end)
end

local function mount(where: string, model: any, on: Handlers)
	if not slot or model.title ~= model_now.title then
		settle()
	end
	model.modal = where == "overlay.modal"
	model_now = model
	model.test = if site.is_test then `Test site: {site.address}` else nil
	handlers = on
	current += 1
	if slot == where then
		draw("update")
		return
	elseif slot then
		tern.ui.unmount("panel")
	end
	slot = where
	draw("mount", {
		ui = "panel",
		slot = where,
		model = model,
		event = function(ev, cx)
			if ev.key == "touched" then
				if tern.now() < settled_at then
					settle()
				end
				return
			end
			-- Drawn as off, but a press may already be on its way.
			for _, item in model_now.buttons do
				if item.id == ev.key and item.settles and tern.now() < settled_at then
					settle()
					return
				elseif item.id == ev.key and item.off then
					return
				end
			end
			local handler = handlers[if ev.key == "escape" then "close" else ev.key]
			if ev.ev == "press" and handler then
				handler(cx, ev.value)
			end
		end,
		closed = function()
			slot = nil
			closed_at = tern.now()
			tern.css("pictures", "")
		end,
	})
end

-- Over the window, as a dialog. Escape does what its `close` button does. A panel that is open changes in place.
function panel.show(model: Model, on: Handlers)
	mount("overlay.modal", model, on)
end

-- A small card in the corner that leaves the window usable.
-- Returns what `panel.is` knows it by.
function panel.card(model: Model, on: Handlers): number
	mount("overlay.panel", model, on)
	return current
end

-- Whether what `panel.card` returned is still what is shown.
function panel.is(shown: number?): boolean
	return slot ~= nil and shown == current
end

-- Says that something is going on. If nothing else was shown after `ms`, it ends in `late`. `cancel` is what its
-- Cancel button does besides closing; without it there is no such button.
function panel.wait(title: string, ms: number, late: string, cancel: (() -> ())?)
	local function stop()
		if cancel then
			cancel()
		end
		panel.close()
	end
	panel.show({
		title = title,
		blocks = { { kind = "text", text = "This can take a moment." } },
		buttons = if cancel then { { id = "close", label = "Cancel" } } else {},
	}, { close = if cancel then stop else nil } :: any)
	local mine = current
	tern.timer(ms, function()
		if current == mine then
			if cancel then
				cancel()
			end
			panel.say("That took too long", late)
		end
	end)
end

-- Adds a quiet line about a newer version to `blocks`, and a button that copies the command, handled in `on`.
function panel.offer_update(blocks: { any }, on: Handlers)
	table.insert(blocks, { kind = "text", tone = "small", text = `A newer version of this plugin is out. To get it, run: {words.UPDATE}` })
	table.insert(blocks, { kind = "buttons", key = "update", items = { { id = "copy-update", label = "Copy the command" } } })
	on["copy-update"] = function(cx)
		cx:copy(words.UPDATE)
		cx:toast("success", "Command copied", "Run it in a terminal.")
	end
end

-- One sentence and a button to close it.
function panel.say(title: string, text: string)
	panel.show({ title = title, blocks = { { kind = "text", text = text } }, buttons = { { id = "close", label = "Close" } } }, {
		close = panel.close,
	})
end

-- Makes `bytes` the picture that `{ kind = "picture", name = name }` shows.
function panel.pictures(pictures: { { name: string, bytes: string, info: any } })
	local css = {}
	for _, picture in pictures do
		-- Padding goes by the width, so this keeps the picture's shape. Tern's CSS has no `aspect-ratio`.
		local height = if picture.name == "wallpaper" then 0 else math.min(100, picture.info.height / picture.info.width * 100)
		table.insert(
			css,
			`.plugin-mount[data-plugin="tern-up"] .tu-picture[data-name="{picture.name}"] \{ padding-top: {string.format("%.2f", height)}%; `
				.. `background-image: url("data:{picture.info.type};base64,{tern.base64.encode(picture.bytes)}"); }`
		)
	end
	tern.css("pictures", table.concat(css, "\n"))
end

return panel
