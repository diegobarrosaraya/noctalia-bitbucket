--!nonstrict
local h = require("./harness")
local fetch = require("../bitbucket/lib/fetch")
local fx = require("./fixtures/api")

-- routes: { { pattern, response | function(url) -> response } }, first plain match wins.
local function fakeHost(routes)
	local host = { t = 1000, calls = {}, deferred = {}, defer = false, accept = true, maxInflight = 0, inflight = 0 }
	host.now = function()
		return host.t
	end
	host.decode = function(body)
		return body
	end
	host.log = function() end
	host.http = function(req, cb)
		table.insert(host.calls, req.url)
		local resp = { status = 404, body = nil }
		for _, r in routes do
			if req.url:find(r[1], 1, true) then
				resp = type(r[2]) == "function" and r[2](req.url) or r[2]
				break
			end
		end
		if not host.accept then
			return false
		end
		host.inflight += 1
		host.maxInflight = math.max(host.maxInflight, host.inflight)
		local function reply()
			host.inflight -= 1
			cb(resp)
		end
		if host.defer then
			table.insert(host.deferred, reply)
		else
			reply()
		end
		return true
	end
	host.flush = function()
		while #host.deferred > 0 do
			table.remove(host.deferred, 1)()
		end
	end
	return host
end

local function ok(body)
	return { ok = true, status = 200, body = body }
end

local function count(host, needle)
	local n = 0
	for _, u in host.calls do
		if u:find(needle, 1, true) then
			n += 1
		end
	end
	return n
end

local OPTS = { showMine = true, showReview = true, showBuilds = true, maxRepos = 25, interval = 300 }

local function routes(overrides)
	local base = {
		{ "/2.0/user?", ok(fx.user) },
		{ "/2.0/user/workspaces", ok(fx.workspaces) },
		{ "?page=2", ok(fx.authoredPage2) },
		{ "/workspaces/acme/pullrequests/", ok(fx.authoredPage1) },
		{ "/workspaces/side-project/pullrequests/", ok({ values = {} }) },
		{ "/repositories/acme?", ok(fx.repos) },
		{ "/repositories/side-project?", ok({ values = {} }) },
		{ "/pullrequests/7/statuses", ok(fx.statusesFailed) },
		{ "/pullrequests/3/statuses", ok(fx.statusesRunning) },
		{ "/repositories/acme/api/pullrequests?", ok(fx.reviewPage) },
		{ "/repositories/acme/web/pullrequests?", ok({ values = {} }) },
	}
	for i = #(overrides or {}), 1, -1 do
		table.insert(base, 1, overrides[i])
	end
	return base
end

local ACCT = { name = "default", token = "t", email = "", workspaces = {}, repositories = {} }

local function runOnce(runner, accounts, opts)
	local got, calls = nil, 0
	runner:run(accounts, opts or OPTS, function(results)
		got = results
		calls += 1
	end)
	return function()
		return got, calls
	end
end

return function()
	h.describe("fetch happy path", function()
		local host = fakeHost(routes())
		local runner = fetch.new(host)
		local res, n = runOnce(runner, { ACCT })()
		h.eq(n, 1, "onDone once")
		local r = res[1]
		h.eq(r.error, nil, "no error")
		h.eq(r.uuid, fx.ALICE, "uuid")
		h.eq(#r.authored, 2, "authored across two pages")
		h.eq(#r.reviewing, 2, "reviewing from acme/api")
		h.eq(r.builds.abc7, "failed", "build of #7")
		h.eq(r.builds.abc3, "running", "build of #3")
		h.eq(#r.warnings, 0, "no warnings")
		h.eq(r.requests, #host.calls, "requests counted")
		h.eq(count(host, "/2.0/user?"), 1, "user once")
		h.ok(host.calls[1]:find("Authorization", 1, true) == nil, "token never in a URL")

		-- Second cycle: user, workspaces and repos are cached; the failed build is final.
		local before = #host.calls
		local res2 = runOnce(runner, { ACCT })()
		local second = #host.calls - before
		h.eq(res2[1].error, nil, "second cycle fine")
		h.ok(second < before, "second cycle sends fewer requests")
		h.eq(count(host, "/2.0/user?"), 1, "user cached")
		h.eq(count(host, "/user/workspaces"), 1, "workspaces cached")
		h.eq(count(host, "/pullrequests/7/statuses"), 1, "final build not refetched")
		h.eq(count(host, "/pullrequests/3/statuses"), 2, "running build refetched")
	end)

	h.describe("fetch workspace and repo settings skip discovery", function()
		local host = fakeHost(routes())
		local runner = fetch.new(host)
		local acct = table.clone(ACCT)
		acct.workspaces = { "acme" }
		acct.repositories = { "acme/api" }
		local res = runOnce(runner, { acct })()
		h.eq(res[1].error, nil, "fine")
		h.eq(count(host, "/user/workspaces"), 0, "no workspace listing")
		h.eq(count(host, "/repositories/acme?"), 0, "no repo listing")
		h.eq(count(host, "/repositories/acme/web/pullrequests?"), 0, "only listed repos scanned")
	end)

	h.describe("fetch 401", function()
		local host = fakeHost(routes({ { "/2.0/user?", { status = 401, body = fx.error401 } } }))
		local runner = fetch.new(host)
		local res = runOnce(runner, { ACCT })()
		h.eq(res[1].error, "auth", "auth error")
		h.eq(#host.calls, 1, "nothing after the 401")
		local before = #host.calls
		local again = runOnce(runner, { ACCT })()
		h.eq(#host.calls, before, "timer cycle does not retry a rejected token")
		h.eq(again[1].error, "auth", "still auth")
		h.ok(again[1].stale, "marked stale")
		local manual = table.clone(OPTS)
		manual.manual = true
		runOnce(runner, { ACCT }, manual)
		h.eq(#host.calls, before + 1, "manual refresh retries")
	end)

	h.describe("fetch 403 on one repo", function()
		local host = fakeHost(routes({ { "/repositories/acme/web/pullrequests?", { status = 403 } } }))
		local res = runOnce(fetch.new(host), { ACCT })()
		h.eq(res[1].error, nil, "not fatal")
		h.eq(#res[1].warnings, 1, "one warning")
		h.eq(res[1].warnings[1].what, "acme/web", "names the repo")
		h.eq(#res[1].reviewing, 2, "other repo still read")
	end)

	h.describe("fetch 429", function()
		local host = fakeHost(routes({ { "/workspaces/acme/pullrequests/", { status = 429 } } }))
		local runner = fetch.new(host)
		local res = runOnce(runner, { ACCT })()
		h.eq(res[1].error, "rate", "rate error")
		local st = runner.accounts.default
		h.eq(st.nextAt, 1000 + 900, "15 minute backoff")
		local before = #host.calls
		local manual = table.clone(OPTS)
		manual.manual = true
		runOnce(runner, { ACCT }, manual)
		h.eq(#host.calls, before, "manual refresh respects a 429")
		host.t += 901
		runOnce(runner, { ACCT })
		h.ok(#host.calls > before, "retries after the backoff")
		h.eq(runner.accounts.default.failures, 2, "second failure")
		h.eq(runner.accounts.default.nextAt, host.t + 1800, "backoff doubled")
	end)

	h.describe("fetch offline", function()
		local host = fakeHost(routes())
		host.accept = false
		local runner = fetch.new(host)
		local res = runOnce(runner, { ACCT })()
		h.eq(res[1].error, "offline", "http() refused")
		h.eq(runner.accounts.default.nextAt, 1000 + 600, "doubled interval")
		local zero = fakeHost(routes({ { "/2.0/user?", { ok = false, status = 0 } } }))
		h.eq(runOnce(fetch.new(zero), { ACCT })()[1].error, "offline", "status 0")
	end)

	h.describe("fetch watchdog and late callback", function()
		local host = fakeHost(routes())
		host.defer = true
		local runner = fetch.new(host)
		local done = runOnce(runner, { ACCT })
		host.t += 31
		runner:tick()
		local res, n = done()
		h.eq(n, 1, "finished by the watchdog")
		h.eq(res[1].error, "timeout", "timeout on a core request")
		host.flush()
		local _, n2 = done()
		h.eq(n2, 1, "late callback ignored")
		h.eq(runner.inflightN, 0, "nothing left in flight")
	end)

	h.describe("fetch reset drops a running cycle", function()
		local host = fakeHost(routes())
		host.defer = true
		local runner = fetch.new(host)
		local done = runOnce(runner, { ACCT })
		runner:reset()
		host.flush()
		local _, n = done()
		h.eq(n, 0, "stale generation never reports")
	end)

	-- Eight listed repos queue more requests than the limit allows at once.
	local MANY = { "acme/r1", "acme/r2", "acme/r3", "acme/r4", "acme/r5", "acme/r6", "acme/r7", "acme/r8" }
	local function manyAcct()
		local a = table.clone(ACCT)
		a.workspaces, a.repositories = { "acme" }, MANY
		return a
	end
	local function drain(host)
		for _ = 1, 100 do
			if #host.deferred == 0 then
				return
			end
			table.remove(host.deferred, 1)()
		end
	end

	h.describe("fetch concurrency", function()
		local host = fakeHost(routes({ { "/repositories/acme/r", ok({ values = {} }) } }))
		host.defer = true
		local runner = fetch.new(host)
		local done = runOnce(runner, { manyAcct() })
		drain(host)
		local _, n = done()
		h.eq(n, 1, "cycle completes")
		h.eq(count(host, "/repositories/acme/r"), 8, "every repo scanned")
		h.eq(host.maxInflight, 4, "never more than 4 in flight")
	end)

	h.describe("fetch two accounts, one rate limited", function()
		local host = fakeHost(routes({
			{
				"/2.0/user?",
				function()
					return ok(fx.user)
				end,
			},
		}))
		local http = host.http
		host.http = function(req, cb)
			if req.headers[2] == "Authorization: Bearer bad" then
				table.insert(host.calls, req.url)
				cb({ status = 429 })
				return true
			end
			return http(req, cb)
		end
		local runner = fetch.new(host)
		local other = table.clone(ACCT)
		other.name, other.token = "other", "bad"
		local res = runOnce(runner, { ACCT, other })()
		h.eq(res[1].error, nil, "first account fine")
		h.eq(#res[1].authored, 2, "first account data")
		h.eq(res[2].error, "rate", "second account limited")
		h.eq(runner.accounts.default.nextAt, 0, "first account not backing off")
	end)

	h.describe("fetch fatal stops queued requests", function()
		local host = fakeHost(routes({
			{ "/workspaces/acme/pullrequests/", { status = 429 } },
			{ "/repositories/acme/r", ok({ values = {} }) },
		}))
		host.defer = true
		runOnce(fetch.new(host), { manyAcct() })
		drain(host)
		h.ok(count(host, "/repositories/acme/r") < 8, "queued repo scans dropped after the 429")
	end)

	h.describe("fetch with no accounts", function()
		local _, n = runOnce(fetch.new(fakeHost({})), {})()
		h.eq(n, 1, "reports right away")
	end)
end
