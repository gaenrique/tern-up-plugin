-- A pane that waits for one dropped file and tells the window half its path. Tern gives a dropped file to a pane as if
-- its path had been pasted.
local ui = tern.ui

local waiting: any = nil

local function answer(value: any)
	if waiting then
		waiting:reply(value)
		waiting = nil
	end
end

tern.on("message", function(ev)
	answer({})
	waiting = ev
	return nil
end)

tern.block.define("drop", {
	init = function()
		return {}
	end,
	view = function()
		return {
			main = ui.node("col", {}, {
				ui.node("empty", {
					variant = "drop",
					icon = "image",
					title = "Drop a picture here",
					text = "Nothing is sent yet. Press Escape to go back.",
				}),
			}),
		}
	end,
	key = function(_, key)
		if key.name == "paste" and key.text ~= "" then
			answer({ text = key.text })
		elseif key.name == "escape" then
			answer({})
		end
		return false
	end,
	unmount = function()
		answer({})
	end,
	title = function()
		return "Drop a picture"
	end,
})
