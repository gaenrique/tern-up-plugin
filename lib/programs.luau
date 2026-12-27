-- The only program this plugin ever starts: the system's opener, to show a page of tern-up in the default browser. With a
-- fixed list of arguments and never through a shell.
local site = require("./site")

local programs = {}

type Done = (ok: boolean, cx: any) -> ()

local function run(argv: { string }, done: Done)
	if site.is_test then
		-- Tests must not open a browser.
		local stand_in = tern.getenv("TERN_UP_TEST_PROGRAM")
		if not stand_in then
			tern.timer(0, function(cx)
				done(false, cx)
			end)
			return
		end
		argv = table.move(argv, 1, #argv, 3, { stand_in, tern.getenv("TERN_UP_TEST_SCRIPT") or "" })
	end
	local started = pcall(tern.process.run, argv, { timeout_ms = 20000 }, function(result, cx)
		done(result.status == 0, cx)
	end)
	if not started then
		tern.timer(0, function(cx)
			done(false, cx)
		end)
	end
end

-- Not with `cx:open`: that shows web pages inside Tern, where people aren't logged in.
function programs.open(url: string, done: Done)
	assert(site.is_own_page(url), "not a page of tern-up")
	local opener = {
		windows = { "rundll32.exe", "url.dll,FileProtocolHandler", url },
		macos = { "/usr/bin/open", url },
		linux = { "xdg-open", url },
	}
	run(opener[tern.runtime.os], done)
end

return programs
