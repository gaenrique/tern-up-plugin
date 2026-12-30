-- Draws the panel's model and reports presses. It decides nothing and reaches nothing.
local kit = tern.kit
local view = kit.view()

local function press(id: string)
	return function(ui)
		ui.send(id, "press", "")
	end
end

-- The card in the corner also asks whether to keep a new theme, so that theme must not decide how it looks. Colors set
-- here win over those a theme sets for all of Tern. The style sheet does what it can about rules aimed at the card.
local CARD = {
	["--t1"] = "#f2f3f5",
	["--t2"] = "#d5d8de",
	["--t3"] = "#a9aeb8",
	["--bg-6"] = "#1d2027",
	["--l2"] = "#343945",
	["--l3"] = "#4a5060",
	["--fill-2"] = "#3a3f4b",
	["--fill-3"] = "#4a5060",
	["--accent"] = "#4ca6ff",
	["--accent-fill"] = "#0a6fc2",
	["--warn-tint"] = "#4a3a1a",
	["--warn-ink"] = "#ffd58a",
	["--r-panel"] = "12px",
	["--r-ctl"] = "6px",
	["--sans"] = "system-ui, sans-serif",
}

-- Where the keys go when a panel opens. On the panel itself, not on a button: a link can open one while someone types,
-- and their Return must not install anything. Only a field that the person asked for gets them.
local first: string

local function button(parent, item)
	kit.el(parent, item.id, "button", {
		type = "button",
		class = "tu-button" .. (if item.main then " main" else ""),
		text = item.label,
		disabled = item.off or nil,
		["aria-label"] = item.description,
		["aria-expanded"] = if item.expanded ~= nil then tostring(item.expanded) else nil,
		-- Not `disabled`: clicks on it have to be noticed.
		["aria-disabled"] = if item.waits then "true" else nil,
		on = {
			click = function(ui)
				ui.send(item.id, "press", "")
				if item.waits then
					-- The click gave the button the keys, and a Return must not press it later.
					ui.focus(first)
				end
			end,
		},
	})
end

local draw = {}

function draw.text(parent, key, block)
	kit.el(parent, key, "p", { class = `tu-text {block.tone or ""}`, text = block.text })
end

function draw.heading(parent, key, block)
	kit.el(parent, key, "h3", { class = "tu-heading", text = block.text })
end

function draw.picture(parent, key, block)
	kit.el(parent, key, "div", { class = "tu-picture", role = "img", ["data-name"] = block.name, ["aria-label"] = block.label })
end

-- From what to what. The words around the values are for screen readers and for anyone who can't see the arrow.
function draw.change(parent, key, block)
	local row = kit.el(parent, key, "div", { class = "tu-change" })
	kit.el(row, "name", "span", { class = "tu-name", text = block.name })
	local values = kit.el(row, "values", "span", { class = "tu-values" })
	kit.el(values, "from", "span", { class = "tu-from", text = block.from })
	kit.el(values, "arrow", "span", { class = "tu-arrow", text = "→" })
	kit.el(values, "to", "span", { class = "tu-to", text = block.to })
end

function draw.names(parent, key, block)
	local list = kit.el(parent, key, "ul", { class = "tu-list" })
	for i, name in block.names do
		kit.el(list, i, "li", { text = name })
	end
end

function draw.check(parent, key, block)
	kit.el(parent, key, "button", {
		type = "button",
		class = "tu-check",
		role = "checkbox",
		["aria-checked"] = if block.on then "true" else "false",
		text = (if block.on then "☑  " else "☐  ") .. block.label,
		on = { click = press(block.id) },
	})
end

function draw.opacity(parent, key, block)
	local box = kit.el(parent, key, "div", { class = "tu-opacity" })
	local wallpaper
	if block.sample then
		local sample = kit.el(box, "sample", "div", {
			class = "tu-sample",
			["--tu-paper"] = block.sample.bg or (if block.light then "#fafafa" else "#18181e"),
			["--tu-ink"] = block.sample.fg or (if block.light then "#222222" else "#eeeeee"),
		})
		wallpaper = kit.el(sample, "picture", "div", {
			class = "tu-picture", ["data-name"] = "wallpaper", ["--tu-alpha"] = tostring(block.value / 100),
		})
		kit.el(sample, "line", "span", { class = "tu-line", text = "~/projects  main" })
		kit.el(sample, "prompt", "span", { class = "tu-line", text = "❯ Sample terminal text" })
	end
	local row = kit.el(box, "controls", "div", { class = "tu-row" })
	kit.el(row, "label", "span", { class = "tu-text", text = if kit.slider then "Opacity" else `Opacity  {block.value}%` })
	button(row, { id = "lighter", label = "−", description = "Decrease background opacity", off = block.value == 0 })
	if kit.slider then
		kit.el(row, "slider", "div", {
			class = "tu-slider",
			slider = { label = "Background opacity", min = 0, max = 100, step = 1, value = block.value, unit = "%" },
			on = {
				-- Keep dragging on the drawing thread. Rebuild the install plan only on release.
				step = function(ui, ev)
					if wallpaper then
						ui.attr(wallpaper.key, "--tu-alpha", tostring(tonumber(ev.value) / 100))
					end
				end,
				change = function(ui, ev)
					ui.send("opacity", "press", tostring(ev.value))
				end,
			},
		})
	end
	button(row, { id = "stronger", label = "+", description = "Increase background opacity", off = block.value == 100 })
end

function draw.field(parent, key, block)
	local field = kit.el(parent, key, "input", {
		type = "text",
		class = "tu-field",
		value = block.value or "",
		placeholder = block.placeholder,
		["aria-label"] = block.label,
		autocomplete = "off",
		spellcheck = "false",
		on = {
			input = function(ui, ev)
				ui.send(block.id .. "-typed", "press", ev.value)
			end,
			submit = function(ui, ev)
				ui.send(block.id, "press", ev.value)
			end,
		},
	})
	if block.focus then
		first = field.key
	end
end

-- Buttons in the text, one below the other for a choice.
function draw.buttons(parent, key, block)
	local row = kit.el(parent, key, "div", { class = if block.stacked then "tu-choices" else "tu-row" })
	for _, item in block.items do
		button(row, item)
	end
end

local layer: string
local shown: string

local function render(ui, model)
	view.render(ui, "", nil, function(root)
		local back = kit.el(root, "back", "div", { class = "tu-back", on = { dismiss = press("escape"), pointerdown = press("touched") } })
		layer = back.key
		local box: any = { class = "tu-box", role = "dialog", ["aria-label"] = model.title, tabindex = "-1" }
		for name, value in if model.modal then {} else CARD do
			box[name] = value
		end
		local panel = kit.el(back, "box", "div", box)
		first = panel.key
		if model.test then
			kit.el(panel, "test", "p", { class = "tu-test", text = model.test })
		end
		local head = kit.el(panel, "head", "header", { class = "tu-head" })
		kit.el(head, "title", "h2", { class = "tu-title", text = model.title })
		if model.by then
			kit.el(head, "by", "p", { class = "tu-by", text = model.by })
		end
		local body = kit.el(panel, "body", "div", { class = "tu-body" })
		for i, block in model.blocks do
			draw[block.kind](body, block.key or `{block.kind}{i}`, block)
		end
		local foot = kit.el(panel, "foot", "footer", { class = "tu-foot" })
		-- The style sheet shows it while there is something below.
		kit.el(foot, "more", "span", { class = "tu-more", ["aria-hidden"] = "true", text = "More below ↓" })
		if model.note then
			kit.el(foot, "note", "p", { class = "tu-note", text = model.note })
		end
		for _, item in model.buttons do
			button(foot, item)
		end
	end)
end

return {
	mount = function(ui, model)
		render(ui, model)
		shown = model.title
		if model.modal then
			ui.layer(layer, "modal", { focus = first })
		end
	end,
	update = function(ui, model)
		render(ui, model)
		if model.modal and model.title ~= shown then
			ui.focus(first)
		end
		shown = model.title
	end,
	event = function(ui, ev)
		view.event(ui, ev)
	end,
}
