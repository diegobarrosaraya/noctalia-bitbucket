--!nonstrict
-- The only entry that touches the network or a token. It reads the settings,
-- gets each account's token, runs refresh cycles through lib/fetch.luau and
-- publishes a plain snapshot that the bar widget and the panel read.
-- Tokens stay in this VM's memory: never logged, never in noctalia.state.

local accounts = require("./lib/accounts.luau")
local token = require("./lib/token.luau")
local fetch = require("./lib/fetch.luau")
local model = require("./lib/model.luau")
local backoff = require("./lib/backoff.luau")

local MAX_ROWS = 50

local function log(msg)
	-- Plugin log lines carry no plugin id, so name it.
	noctalia.log("[bitbucket] " .. msg)
end
local TOKEN_COMMAND_TIMEOUT_MS = 10000
local RESUME_DELAY = 10

local runner = fetch.new({
	http = noctalia.http,
	now = os.time,
	decode = function(body)
		return (noctalia.json.decode(body or ""))
	end,
	log = log,
})

local cfg -- settings read once per load or settings change
local accountList, accountsError
local tokens = {} -- name -> { value = string } | { error = kind }
local retried = {} -- name -> true after a 401 re-read of a command or file token
local lastResults = {} -- name -> latest fetch result
local running = false
local nextRunAt = 0
local effectiveInterval = 300
local rev = 0

local function readConfig()
	cfg = {}
	for _, k in {
		"accounts_file", "email", "token", "token_file", "token_command", "workspaces", "repositories",
		"refresh_interval", "max_repositories", "show_waiting", "show_mine", "show_reviewed", "show_builds",
	} do
		cfg[k] = noctalia.getConfig(k)
	end
	cfg.offline = noctalia.getSetting("shell.offline_mode") == true
	effectiveInterval = cfg.refresh_interval or 300

	accountList, accountsError = nil, nil
	local path = cfg.accounts_file or ""
	if path == "" then
		accountList = accounts.fromSettings(cfg)
		return
	end
	local text, err = noctalia.readFile(noctalia.expandPath(path))
	if not text then
		accountsError = "cannot read " .. path .. ": " .. tostring(err)
		return
	end
	local decoded, decodeErr = noctalia.json.decode(text)
	if decoded == nil then
		accountsError = "invalid JSON: " .. tostring(decodeErr)
		return
	end
	accountList, accountsError = accounts.fromFile(decoded)
end

local function publish(snap)
	rev += 1
	snap.updated = os.time()
	noctalia.state.set("snapshot", snap)
	-- Written last: watchers of "rev" always see a complete snapshot.
	noctalia.state.set("rev", rev)
end

local function cut(list)
	local out = {}
	for i = 1, math.min(#list, MAX_ROWS) do
		out[i] = list[i]
	end
	return out, math.max(0, #list - MAX_ROWS)
end

local function errText(kind, detail)
	return noctalia.tr("err." .. kind, { detail = detail or "" })
end

local function publishResults()
	local merged, rows, status = {}, {}, "ok"
	local failed, fine, offline = 0, 0, 0
	for _, acct in accountList do
		local t = tokens[acct.name]
		local res = lastResults[acct.name]
		local err = (t and t.error) or (res and res.error)
		if res and not (t and t.error) then
			table.insert(merged, res)
		end
		local row = { name = acct.name, error = err and ("err." .. err) or nil }
		if err then
			failed += 1
			if err == "offline" or err == "timeout" then
				offline += 1
			end
		else
			fine += 1
		end
		table.insert(rows, row)
	end
	local sections = model.merge(merged)
	-- One reviewer query feeds both sections, so a hidden one is dropped here.
	if not cfg.show_waiting then
		sections.waiting = {}
	end
	if not cfg.show_reviewed then
		sections.reviewed = {}
	end
	-- Per-account counts for the tooltip.
	for _, row in rows do
		row.waiting, row.mine = 0, 0
		for _, it in sections.waiting do
			row.waiting += it.account == row.name and 1 or 0
		end
		for _, it in sections.mine do
			row.mine += it.account == row.name and 1 or 0
		end
	end

	local firstError
	for _, row in rows do
		firstError = firstError or row.error
	end
	if fine == 0 and failed > 0 then
		status = offline == failed and "offline" or "error"
	end

	local snap = {
		status = status,
		partial = fine > 0 and failed > 0,
		errorText = firstError and noctalia.tr(firstError) or nil,
		accounts = rows,
		multi = #accountList > 1,
		counts = { waiting = #sections.waiting, mine = #sections.mine },
		worst = model.worstBuild(sections.mine),
		more = {},
		sections = {},
		stretched = effectiveInterval > (cfg.refresh_interval or 300) and effectiveInterval or nil,
	}
	for _, name in { "waiting", "mine", "reviewed" } do
		snap.sections[name], snap.more[name] = cut(sections[name])
	end
	publish(snap)
end

-- done(): every account in `names` has tokens[name] set.
local function loadTokens(names, done)
	local left = 0
	local function finishOne()
		left -= 1
		if left == 0 then
			done()
		end
	end
	left = 1
	for _, acct in accountList do
		if names[acct.name] and tokens[acct.name] == nil then
			local pick = token.pick(acct, noctalia.getenv)
			if pick.kind == "command" then
				left += 1
				local started = noctalia.runAsync(pick.argv, function(r)
					local value = r.exitCode == 0 and not r.timedOut and token.clean(r.stdout)
					if value then
						tokens[acct.name] = { value = value }
					else
						tokens[acct.name] = { error = "token_command" }
						local line = (r.stderr or ""):match("[^\n]+") or ""
						log(`account {acct.name}: token command failed (exit {r.exitCode}): {line:sub(1, 120)}`)
					end
					finishOne()
				end, TOKEN_COMMAND_TIMEOUT_MS)
				if not started then
					tokens[acct.name] = { error = "token_command" }
					finishOne()
				end
			elseif pick.kind == "file" then
				local value = token.clean(noctalia.readFile(noctalia.expandPath(pick.path)))
				tokens[acct.name] = value and { value = value } or { error = "token_file" }
			elseif pick.kind == "none" then
				tokens[acct.name] = { error = "no_token" }
			else
				tokens[acct.name] = { value = pick.value }
			end
		end
	end
	finishOne()
end

local startCycle

local function onResults(results)
	running = false
	local maxRequests, retry = 0, {}
	for _, res in results do
		lastResults[res.name] = res
		maxRequests = math.max(maxRequests, res.requests or 0)
		if res.error == "auth" and not retried[res.name] then
			local acct
			for _, a in accountList do
				if a.name == res.name then
					acct = a
				end
			end
			local kind = token.pick(acct, noctalia.getenv).kind
			if kind == "command" or kind == "file" then
				retried[res.name] = true
				tokens[res.name] = nil
				retry[res.name] = true
			end
		elseif not res.error and not res.stale then
			retried[res.name] = nil
		end
		for _, w in res.warnings or {} do
			log(`account {res.name}: {w.kind} on {w.what}`)
		end
	end
	local base = cfg.refresh_interval or 300
	effectiveInterval = backoff.stretch(maxRequests, base)
	if effectiveInterval > base then
		log(`refresh slowed to {effectiveInterval}s: {maxRequests} requests in one cycle`)
	end
	nextRunAt = os.time() + effectiveInterval
	publishResults()
	if next(retry) then
		-- The token may have been rotated since it was read: read it once more.
		startCycle(true, retry)
	end
end

startCycle = function(manual, only)
	if running then
		return
	end
	nextRunAt = os.time() + effectiveInterval
	if accountsError then
		publish({ status = "error", errorText = errText("accounts", accountsError), accounts = {} })
		return
	end
	if cfg.offline then
		publish({ status = "offline", errorText = errText("shell_offline"), accounts = {} })
		return
	end
	local showReview = cfg.show_waiting or cfg.show_reviewed
	if not (cfg.show_mine or showReview) then
		publish({ status = "ok", counts = { waiting = 0, mine = 0 }, accounts = {}, sections = {}, more = {} })
		return
	end

	local names = {}
	for _, a in accountList do
		if not only or only[a.name] then
			names[a.name] = true
		end
	end
	running = true
	loadTokens(names, function()
		local ready, setupOnly = {}, true
		for _, a in accountList do
			local t = tokens[a.name]
			if t.error ~= "no_token" then
				setupOnly = false
			end
			if names[a.name] and t.value then
				table.insert(ready, {
					name = a.name,
					token = t.value,
					email = a.email,
					workspaces = a.workspaces,
					repositories = a.repositories,
				})
			end
		end
		if setupOnly then
			running = false
			publish({ status = "setup", accounts = {} })
			return
		end
		runner:run(ready, {
			showMine = cfg.show_mine,
			showReview = showReview,
			showBuilds = cfg.show_builds,
			maxRepos = cfg.max_repositories or 25,
			interval = effectiveInterval,
			manual = manual,
			only = only,
		}, onResults)
	end)
end

local function restart()
	runner:reset()
	running = false
	tokens, retried, lastResults = {}, {}, {}
	readConfig()
	nextRunAt = 0
end

function update()
	runner:tick()
	if not running and os.time() >= nextRunAt then
		startCycle(false)
	end
end

function onConfigChanged()
	restart()
end

function onResume()
	-- The network may still be coming up; the backoff handles a failure.
	nextRunAt = os.time() + RESUME_DELAY
end

function onIpc(event)
	if event == "refresh" then
		startCycle(true)
	elseif event == "dump" then
		-- The snapshot holds no token, so it is safe to log.
		log(noctalia.json.encode(noctalia.state.get("snapshot")))
	end
end

noctalia.state.watch("refresh_requested", function()
	startCycle(true)
end)

readConfig()
publish({ status = "loading", accounts = {} })
noctalia.setUpdateInterval(1000)
