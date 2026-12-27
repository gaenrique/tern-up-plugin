-- Where things are on this computer.
local places = {}

local windows = tern.runtime.os == "windows"

-- With forward slashes, which every system takes.
local function folder(name: string): string?
	local value = tern.getenv(name)
	return if value and value ~= "" then (value:gsub("\\", "/"):gsub("/$", "")) else nil
end

places.home = folder(if windows then "USERPROFILE" else "HOME")

-- Tern's settings folder, found the way Tern finds it.
local function config(): string?
	local own = folder("TERN_CONFIG_DIR")
	if own then
		return own
	elseif windows then
		local roaming = folder("APPDATA")
		return roaming and roaming .. "/Tern"
	elseif not places.home then
		return nil
	elseif tern.runtime.os == "macos" then
		return places.home .. "/Library/Application Support/Tern"
	end
	return (folder("XDG_CONFIG_HOME") or places.home .. "/.config") .. "/tern"
end

places.config = config()
places.data = (tern.plugin.data:gsub("\\", "/"))

-- Tern's own themes first: it prefers them over omp's of the same name.
function places.theme_folders(): { string }
	return { places.config .. "/themes", places.home .. "/.omp/agent/themes" }
end

-- Where Tern saves its screenshots.
function places.screenshots(): string
	local desktop = places.home .. "/Desktop"
	return if tern.fs.exists(desktop) then desktop else places.home
end

return places
