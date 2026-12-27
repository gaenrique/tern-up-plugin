-- For work that can take long. Tern draws on the same thread and stops a plugin's code after 50 ms, so such work calls
-- `calm.rest` now and then, which lets Tern go on and continues a moment later.
local calm = {}

local STRETCH = 10 -- ms
local LIMIT = 10000
local rest_at = math.huge

-- Does nothing outside `calm.run`.
function calm.rest()
	if tern.now() > rest_at then
		coroutine.yield()
	end
end

-- Runs `work` and hands its results to `done`, with a fresh cx. `work` must not use one it got earlier after a rest.
-- When it fails or takes too long, `failed` is called instead.
function calm.run(work: () -> ...any, done: (cx: any, ...any) -> (), failed: (cx: any) -> ())
	local thread = coroutine.create(work)
	local over = false
	-- Set before anything can fail: after a stretch that Tern stopped, nothing more runs in that call.
	tern.timer(LIMIT, function(cx)
		if not over then
			over = true
			failed(cx)
		end
	end)
	local function go(cx: any)
		if over then
			return
		end
		rest_at = tern.now() + STRETCH
		local results = table.pack(coroutine.resume(thread))
		rest_at = math.huge
		if not results[1] then
			error(results[2], 0)
		elseif coroutine.status(thread) == "dead" then
			over = true
			done(cx, table.unpack(results, 2, results.n))
		else
			tern.timer(1, go)
		end
	end
	tern.timer(0, go)
end

return calm
