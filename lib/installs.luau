-- Installing a setup so that it can be taken back, also much later and after other changes.
--
-- Every install gets a record in this plugin's store, which Tern writes in one step, and a folder with copies of the
-- files it replaced. The record is there before anything changes, so even an install that a crash cut short can be
-- undone. Records of the site's install script, in ~/.tern-up/installs, are its own: this never reads or writes them.
local files = require("./files")
local look = require("./look")
local places = require("./places")
local plugins = require("./plugins")
local theme = require("./theme")
local words = require("./words")

local installs = {}

-- `sha256` is of what the install put at `path`, nil when it moved the file there out of the way. `copy` holds what was
-- there before, nil when there was nothing.
-- `taken` says which window is taking the install back, so that no other one does the same meanwhile.
type Taken = { since: number, tern: number }
-- `is_whole` says that the install went through. `back_at` is the time, in Unix seconds, when the install goes back by itself unless someone keeps it before.
export type File = { path: string, sha256: string?, copy: string? }
export type Record = { number: number, id: string, title: string, files: { File }, settings: { look.Change }, back_at: number?, is_whole: boolean?, taken: Taken? }

local function records(): { Record }
	return tern.kv.get("installs") or {}
end

local function save(list: { Record })
	tern.kv.set("installs", tern.json.array(list))
end

function installs.last(): Record?
	local list = records()
	return list[#list]
end

local function forget(number: number)
	local list = records()
	for i, record in list do
		if record.number == number then
			table.remove(list, i)
		end
	end
	save(list)
end

---- Planning ----

export type Plan = {
	setup: any,
	writes: { files.Change },
	settings: { look.Change },
	impossible: { string }, -- settings that are left out
	dead_widgets: { [string]: number }, -- how many are left out of each plugin that isn't on here
	replaced: { string }, -- names of the person's own theme files that make way
	rival: string?, -- a theme file that Tern could show instead
	theme: { side: string, id: string }?,
	new_theme: boolean?, -- its file isn't there yet
}

local function background_path(setup: any): string
	return `{places.home}/.tern-up/plugin/{setup.id}-{setup.background.sha256:sub(1, 8)}.webp`
end

-- What installing `setup` changes on this computer now. `setup.plugins_on` has the ids of the plugins that are on, which
-- matters for its widgets. `background` is the picture's bytes, or nil before it is there.
function installs.plan(cx: any, setup: any, background: string?): Plan
	local plan: Plan = { setup = setup, writes = {}, settings = {}, impossible = {}, dead_widgets = {}, replaced = {} }
	local wanted = {}
	for key, value in setup.settings do
		wanted[key] = value
	end
	-- Someone else's own themes aren't part of the setup; naming one would only hide this person's.
	for _, key in { "theme_dark", "theme_light" } do
		if wanted[key] and not theme.is_built_in(theme.id(wanted[key])) then
			wanted[key] = nil
		end
	end

	if wanted.widgets then
		local on = setup.plugins_on or {}
		wanted.widgets, plan.dead_widgets = plugins.sort_widgets(wanted.widgets, function(id)
			return on[id] == true or id == tern.plugin.id
		end)
	end

	if setup.theme then
		local folder = places.config .. "/themes"
		local name, id = setup.theme.name, theme.id(setup.theme.name)
		local file = `{name}.{setup.theme.format}`
		plan.theme = { side = setup.theme.side, id = id }
		wanted.theme = if setup.theme.side == "light" then "Light" else "Dark"
		wanted["theme_" .. setup.theme.side] = id
		local before = files.read(`{folder}/{file}`)
		if before ~= setup.theme.source then
			plan.new_theme = true
			table.insert(plan.writes, { path = `{folder}/{file}`, bytes = setup.theme.source })
			if before then
				table.insert(plan.replaced, file)
			end
		end
		for _, other in files.list(folder) do
			local stem, ext = other:match("^(.*)%.(%a+)$")
			if not stem or other:lower() == file:lower() or theme.id(stem):lower() ~= id:lower() then
				continue
			elseif stem:lower() == name:lower() and ext:lower() == "css" then
				-- Of two files with the same name Tern only reads the CSS one.
				table.insert(plan.writes, { path = `{folder}/{other}` })
				table.insert(plan.replaced, other)
			elseif stem:lower() ~= name:lower() and (ext:lower() == "css" or ext:lower() == "json") then
				plan.rival = other
			end
		end
	end

	if setup.skip_background then
		wanted.background = nil
	elseif setup.background then
		local path = background_path(setup)
		local own = table.clone(wanted.background or {})
		if setup.opacity then
			own.opacity = setup.opacity
		end
		own.source = { file = path }
		wanted.background = own
		if background and files.read(path) ~= background then
			table.insert(plan.writes, { path = path, bytes = background })
		end
	end

	if setup.takes_off_background and not setup.background then
		local own = table.clone(wanted.background or {})
		own.source = tern.json.null
		wanted.background = own
	end

	plan.settings, plan.impossible = look.changes(cx, wanted)
	return plan
end

---- Applying ----

-- Copies what `writes` replace and returns the record's files, or nil and why that failed.
local function keep_copies(number: number, writes: { files.Change }): ({ File }?, string?)
	local kept: { File } = {}
	for i, write in writes do
		local file: File = { path = write.path, sha256 = write.bytes and tern.sha256(write.bytes) }
		local before = files.read(write.path)
		if before then
			file.copy = `{places.data}/installs/{number}/{i}-{write.path:match("[^/]*$")}`
			local _, problem = files.swap({ { path = file.copy :: string, bytes = before } })
			if problem then
				return nil, problem
			end
		elseif tern.fs.exists(write.path) then
			return nil, `can't read {write.path}`
		end
		table.insert(kept, file)
	end
	return kept, nil
end

local SAFE = "Nothing was changed."
-- How long someone has to say that they can still see and use Tern, in seconds.
installs.TO_DECIDE = 30

local function folder_of(number: number): string
	return `{places.data}/installs/{number}`
end

-- What to say when `paths` couldn't be put back.
local function stuck_note(number: number, paths: { string }): string
	return `These couldn't be put back: {table.concat(paths, ", ")}. What was there before is in {folder_of(number)}. “{words.UNDO}” tries again.`
end

-- Changes the stored record `number`, read again just before: another window may have written the list meanwhile.
-- False when it is gone.
local function change_record(number: number, change: (record: Record) -> ()): boolean
	local list = records()
	for _, record in list do
		if record.number == number then
			change(record)
			save(list)
			return true
		end
	end
	return false
end

-- Installs `plan`. `done` gets the record, or nil and what went wrong.
function installs.apply(cx: any, plan: Plan, done: (cx: any, record: Record?, problem: string?) -> ())
	local number = (tern.kv.get("next_install") or 1) :: number
	tern.kv.set("next_install", number + 1)
	local setup = plan.setup

	-- Tern lists themes by name only. Where one of this name is there already, a copy under a new name shows first that
	-- Tern can read the new file, before it takes the old one's place.
	local writes, trial = table.clone(plan.writes), nil
	if plan.new_theme and plan.theme and look.has_theme(cx, plan.theme.side, plan.theme.id) then
		-- With the `dark-` or `light-` of the name, if it has one.
		local name = setup.theme.name:sub(1, #setup.theme.name - #plan.theme.id) .. `tern-up-trial-{number}`
		trial = { id = theme.id(name), path = `{places.config}/themes/{name}.{setup.theme.format}` }
		table.insert(writes, 1, { path = trial.path, bytes = setup.theme.source })
	end

	local copies, problem = keep_copies(number, writes)
	if not copies then
		tern.timer(0, function(cx2)
			done(cx2, nil, `Your files couldn't be copied first. {SAFE} ({problem})`)
		end)
		return
	end
	local list = records()
	table.insert(list, {
		number = number,
		id = setup.id,
		title = setup.title,
		files = copies,
		settings = plan.settings,
		-- If Tern ends before this is through, the next start takes it back.
		back_at = os.time() + installs.TO_DECIDE + 15,
	})
	save(list)

	local back: { files.Change } = {}
	local function fail(cx2: any, what: string, stuck: { string }?)
		stuck = stuck or {}
		for _, path in files.restore(back) do
			table.insert(stuck :: { string }, path)
		end
		if #stuck :: { string } > 0 then
			change_record(number, function(record)
				record.back_at = nil
			end)
			done(cx2, nil, `{what} {stuck_note(number, stuck :: { string })}`)
		else
			forget(number)
			done(cx2, nil, `{what} {SAFE}`)
		end
	end
	-- Whether all `changes` were made. If not, everything is taken back and `done` called.
	local function write(cx2: any, changes: { files.Change }): boolean
		local undo, why, stuck = files.swap(changes)
		if not undo then
			fail(cx2, `The files couldn't be written. ({why})`, stuck)
			return false
		end
		-- The latest first.
		back = table.move(back, 1, #back, #undo + 1, undo)
		return true
	end

	local function set(cx2: any)
		local refused = look.set(cx2, plan.settings)
		if refused then
			fail(cx2, `Tern didn't take the settings: {refused}`)
			return
		end
		-- Tern may have rounded a value. Undo compares with what it made of it.
		local made = {}
		for i, change in plan.settings do
			made[i] = look.now(cx2, change.key, change.part)
		end
		look.await_saved(plan.settings, function(cx3)
			local installed: Record?
			change_record(number, function(record)
				for i, change in record.settings do
					change.to = made[i]
				end
				record.is_whole = true
				record.back_at = if setup.theme then os.time() + installs.TO_DECIDE else nil
				installed = record
			end)
			if installed then
				done(cx3, installed, nil)
			else
				done(cx3, nil, "Another window undid this install while it was going on. Look at your colors and settings, and install it again if you want it.")
			end
		end)
	end
	local function await(cx2: any, id: string, go_on: (cx: any) -> ())
		look.await_theme((plan.theme :: any).side, id, function(cx3, there)
			if there then
				go_on(cx3)
			else
				fail(cx3, "Tern couldn't read the theme's colors file.")
			end
		end)
	end
	tern.timer(0, function(cx2)
		if trial then
			if write(cx2, { writes[1] }) then
				await(cx2, trial.id, function(cx3)
					if write(cx3, table.move(plan.writes, 1, #plan.writes, 2, { { path = trial.path } } :: { files.Change })) then
						set(cx3)
					end
				end)
			end
		elseif write(cx2, writes) then
			if plan.theme then
				await(cx2, plan.theme.id, set)
			else
				set(cx2)
			end
		end
	end)
end

-- The person can see and use what the last install made.
function installs.keep(number: number)
	change_record(number, function(record)
		record.back_at = nil
	end)
end

---- Undoing ----

-- Longer than an undo takes. After that another try is right.
local TAKEN_MS = 20000

-- When this Tern started, about: what an earlier one was doing no longer counts.
local function this_tern(): number
	return os.time() * 1000 - tern.now()
end

-- Whether a window of this Tern is taking `record` back now.
function installs.is_taken(record: Record): boolean
	local taken = record.taken
	return taken ~= nil and math.abs(taken.tern - this_tern()) < 1500 and tern.now() - taken.since < TAKEN_MS
end

export type Undo = {
	record: Record,
	files: { files.Change },
	settings: { look.Change },
	left: { string }, -- what stays as it is, and why
}

local function is_used(path: string, except: number): boolean
	for _, record in records() do
		for _, change in record.settings do
			if record.number ~= except and change.key == "background.source" then
				local source = change.to
				if type(source) == "table" and source.file == path then
					return true
				end
			end
		end
	end
	return false
end

-- What undoing the last install would do now. Only what is still as the install left it goes back.
function installs.plan_undo(cx: any): Undo?
	local record = installs.last()
	if not record then
		return nil
	end
	local undo: Undo = { record = record, files = {}, settings = {}, left = {} }
	for _, change in record.settings do
		local now = look.now(cx, change.key, change.part)
		if look.same(now, change.to) then
			table.insert(undo.settings, { key = change.key, part = change.part, from = now, to = change.from })
		elseif not look.same(now, change.from) then
			table.insert(undo.left, `{words.setting(change.key, change.part)}, which you changed since`)
		end
	end
	for _, file in record.files do
		local name = file.path:match("[^/]*$")
		local now = files.read(file.path)
		local before = file.copy and files.read(file.copy)
		if now == before and (before or not file.copy) then
			continue -- already as it was
		elseif now and tern.sha256(now) ~= file.sha256 then
			table.insert(undo.left, `{name}, which changed since`)
		elseif file.copy and not before then
			table.insert(undo.left, `{name}, because its copy is gone`)
		elseif now and not before and is_used(file.path, record.number) then
			table.insert(undo.left, `{name}, which another install uses`)
		else
			table.insert(undo.files, { path = file.path, bytes = before })
		end
	end
	return undo
end

-- The theme the settings go back to, when they do.
local function former_theme(undo: Undo): (string?, string?)
	for _, change in undo.settings do
		local side = change.key:match("^theme_(%a+)$")
		if side and change.to and not theme.is_built_in(change.to) then
			return side, change.to
		end
	end
	return nil, nil
end

-- Takes install `number` back, if it is still the last one: another window may have undone or added some since the person
-- was asked. `done` gets what was left as it is and, if there are any then, where the copies of the
-- files from before are; or nil and what went wrong.
function installs.undo(
	cx: any,
	number: number,
	done: (cx: any, left: { string }?, problem: string?, copies: string?) -> ()
)
	local undo = installs.plan_undo(cx)
	if not undo or undo.record.number ~= number then
		done(cx, nil, `Your installs changed in another window meanwhile. {SAFE}`)
		return
	elseif installs.is_taken(undo.record) then
		done(cx, nil, "Another window is taking it back already.")
		return
	end
	local function take(taken: Taken?)
		change_record(number, function(record)
			record.taken = taken
		end)
	end
	take({ since = tern.now(), tern = this_tern() })
	-- The person's files come back first and ours go last, so that no setting ever names a theme that isn't there.
	local first, last = {}, {}
	for _, change in undo.files do
		table.insert(if change.bytes then first else last, change)
	end
	local back, problem, stuck = files.swap(first)
	if not back then
		take(nil)
		done(cx, nil, `A file couldn't be put back. ({problem}) {if #stuck > 0 then stuck_note(number, stuck) else SAFE}`)
		return
	end

	local function finish(cx2: any)
		-- All of them again, also those that went back before but couldn't be saved.
		local all = table.clone(undo.settings)
		for _, change in undo.record.settings do
			if look.same(look.now(cx2, change.key, change.part), change.from) then
				table.insert(all, { key = change.key, part = change.part, from = change.from, to = change.from })
			end
		end
		local refused = look.set(cx2, all)
		if refused then
			local not_back = files.restore(back)
			take(nil)
			done(cx2, nil, `Tern didn't take the settings back: {refused} {if #not_back > 0 then stuck_note(number, not_back) else SAFE}`)
			return
		end
		-- Until the settings are saved, the record and our files stay: if Tern ends before that, undo works again.
		look.await_saved(undo.record.settings, function(cx3, is_saved)
			if not is_saved then
				take(nil)
				done(cx3, nil, `Your old look is back, but Tern couldn't save that, so it may be gone when Tern starts again. Check that settings.json isn't write-protected. Then “{words.UNDO}” finishes it.`)
				return
			end
			for _, path in files.restore(last) do
				table.insert(undo.left, `{path}, which couldn't be removed`)
			end
			forget(number)
			-- With something left, the copies stay too: they may be the only ones of what was there before.
			if #undo.left == 0 then
				pcall(tern.fs.remove, folder_of(number))
			end
			done(cx3, undo.left, nil, if #undo.left > 0 and #files.list(folder_of(number)) > 0 then folder_of(number) else nil)
		end)
	end

	local side, id = former_theme(undo)
	if not side then
		finish(cx)
		return
	end
	look.await_theme(side, id :: string, function(cx2, there)
		if not there then
			for _, change in undo.settings do
				if change.key == "theme_" .. side then
					change.to = nil
					table.insert(undo.left, `your earlier colors {id}, because their file is gone`)
				end
			end
		end
		finish(cx2)
	end)
end

return installs
