-- Changing files so that a failure leaves everything as it was.
local files = {}

-- The file's bytes, or nil when there is none.
function files.read(path: string): string?
	if not tern.fs.exists(path) then
		return nil
	end
	local ok, bytes = pcall(tern.fs.read, path)
	return if ok then bytes else nil
end

function files.list(folder: string): { string }
	local ok, names = pcall(tern.fs.list, folder)
	return if ok then names else {}
end

-- Makes `path` hold `bytes`, or removes it for nil, and looks whether that worked.
local function put(path: string, bytes: string?): string?
	local ok, problem = pcall(function()
		if bytes then
			tern.fs.mkdir(path:match("^(.*)/"))
			tern.fs.write(path, bytes)
			assert(tern.fs.read(path) == bytes, "the file came out different")
		elseif tern.fs.exists(path) then
			tern.fs.remove(path)
		end
	end)
	return if ok then nil else (tostring(problem):match("^[^\n]*"):gsub("^runtime error: ", ""))
end

export type Change = { path: string, bytes: string? }

-- Makes every one of `changes` that it can. Returns the paths that don't have what they should.
function files.restore(changes: { Change }): { string }
	local stuck = {}
	for _, change in changes do
		local there = tern.fs.exists(change.path)
		if (change.bytes ~= nil or there) and (not there or files.read(change.path) ~= change.bytes) and put(change.path, change.bytes) then
			table.insert(stuck, change.path)
		end
	end
	return stuck
end

-- Makes all `changes`, or none. Returns the changes that take them back, or nil, what went wrong and, if even that
-- couldn't be taken back, the paths that are not as they were.
function files.swap(changes: { Change }): ({ Change }?, string?, { string })
	local back: { Change } = {}
	for _, change in changes do
		local before = files.read(change.path)
		if before == nil and tern.fs.exists(change.path) then
			return nil, `can't read {change.path}`, files.restore(back)
		end
		table.insert(back, 1, { path = change.path, bytes = before })
		local problem = put(change.path, change.bytes)
		if problem then
			return nil, problem, files.restore(back)
		end
	end
	return back, nil, {}
end

return files
