--!nonstrict
-- One refresh cycle across all accounts: request fan-out, paging, caches,
-- per-account errors and backoff. The host is passed in, so tests drive it
-- with a fake: { http(req, cb) -> bool, now() -> seconds, decode(body) -> table?, log(msg) }.

-- Noctalia's require needs the .luau suffix and the luau CLI rejects it.
-- Both calls stay literal so Noctalia resolves them relative to this file.
local cloud = if noctalia ~= nil then require("./cloud.luau") else require("./cloud")
local backoff = if noctalia ~= nil then require("./backoff.luau") else require("./backoff")

local M = {}

M.MAX_INFLIGHT = 4
-- noctalia.http has no timeout of its own.
M.TIMEOUT = 30
M.MAX_PAGES = 20
M.CACHE_TTL = 3600

-- These stop the whole account: retrying other requests would fail the same way.
local FATAL = { auth = true, rate = true, offline = true }
-- These wait for a settings change or a manual refresh instead of a timer.
local STUCK = { auth = true, scope = true, gone = true }

local Runner = {}
Runner.__index = Runner

function M.new(host)
	return setmetatable({ host = host, gen = 0, queue = {}, inflight = {}, inflightN = 0, accounts = {} }, Runner)
end

function Runner:state(name)
	local st = self.accounts[name]
	if not st then
		st = { failures = 0, nextAt = 0, repos = {}, builds = {} }
		self.accounts[name] = st
	end
	return st
end

-- Drops queued and in-flight results. Keeps a 429 backoff so a settings
-- change cannot be used to hammer the API.
function Runner:reset()
	self.gen += 1
	self.queue = {}
	local kept = {}
	for name, st in self.accounts do
		if st.kind == "rate" then
			kept[name] = { failures = st.failures, kind = st.kind, nextAt = st.nextAt, repos = {}, builds = {}, last = st.last }
		end
	end
	self.accounts = kept
end

function Runner:busy()
	return self.inflightN > 0 or #self.queue > 0
end

function Runner:pump()
	while self.inflightN < M.MAX_INFLIGHT and #self.queue > 0 do
		local job = table.remove(self.queue, 1)
		if job.gen == self.gen and job.alive() then
			local entry = { deadline = self.host.now() + M.TIMEOUT, done = false }
			self.inflightN += 1
			self.inflight[entry] = true
			-- The callback can fire after http() returned false, or after the
			-- watchdog gave up: only the first completion counts.
			entry.complete = function(status, body)
				if entry.done then
					return
				end
				entry.done = true
				self.inflight[entry] = nil
				self.inflightN -= 1
				if job.gen == self.gen then
					job.cb(status, body)
				end
				self:pump()
			end
			local accepted = self.host.http(job.req, function(resp)
				entry.complete(resp and resp.status or 0, resp and resp.body)
			end)
			if not accepted then
				entry.complete(0, nil)
			end
		end
	end
end

-- Called about once a second by the service; fires the watchdog.
function Runner:tick()
	local now = self.host.now()
	local late = {}
	for entry in self.inflight do
		if now >= entry.deadline then
			table.insert(late, entry)
		end
	end
	for _, entry in late do
		entry.complete(-1, nil)
	end
end

-- alive() is checked before sending, so a failed account stops spending requests.
function Runner:enqueue(req, cb, alive)
	table.insert(self.queue, { gen = self.gen, req = req, cb = cb, alive = alive })
	self:pump()
end

local function prune(builds, prs)
	local keep = {}
	for _, pr in prs do
		if pr.commit and builds[pr.commit] then
			keep[pr.commit] = builds[pr.commit]
		end
	end
	return keep
end

-- One account's cycle. finish(res) runs exactly once.
function Runner:flow(acct, st, opts, finish)
	local host = self.host
	local res = { name = acct.name, authored = {}, reviewing = {}, builds = st.builds, warnings = {}, requests = 0 }
	local dead, pending = false, 0

	local function fatal(kind)
		if not dead then
			dead = true
			res.error = kind
			finish(res)
		end
	end
	local function begin()
		pending += 1
	end
	local function done()
		pending -= 1
		if pending == 0 and not dead then
			dead = true
			finish(res)
		end
	end

	-- onBody(decoded) on success, onBody(nil) after a warning; nothing after a fatal error.
	local function get(url, core, what, onBody)
		self:enqueue(cloud.request(url, acct), function(status, body)
			res.requests += 1
			if dead then
				return
			end
			local kind = cloud.errorKind(status)
			local decoded
			if not kind then
				decoded = host.decode(body)
				if type(decoded) ~= "table" then
					kind = "decode"
				end
			end
			if kind and (core or FATAL[kind]) then
				fatal(kind)
			elseif kind then
				table.insert(res.warnings, { kind = kind, what = what })
				onBody(nil)
			else
				onBody(decoded)
			end
		end, function()
			return not dead
		end)
	end

	-- onDone(pages); pages is empty when the first page failed.
	local function getAll(url, core, what, onDone)
		local pages = {}
		local function step(u)
			get(u, core, what, function(page)
				if page then
					table.insert(pages, page)
					local nextUrl = cloud.nextUrl(page)
					if nextUrl and #pages < M.MAX_PAGES then
						step(nextUrl)
						return
					end
				end
				onDone(pages)
			end)
		end
		step(url)
	end

	local function fetchBuild(pr)
		local cached = st.builds[pr.commit]
		if cached == "ok" or cached == "failed" then
			return
		end
		begin()
		getAll(cloud.statusesUrl(pr.repo, pr.id), false, pr.key, function(pages)
			local all = {}
			for _, page in pages do
				for _, v in page.values or {} do
					table.insert(all, v)
				end
			end
			if #pages > 0 then
				st.builds[pr.commit] = cloud.parseStatuses({ values = all })
			end
			done()
		end)
	end

	local function withRepos(workspaces, cb)
		if #acct.repositories > 0 then
			cb(acct.repositories)
			return
		end
		local now, left, lists = host.now(), #workspaces, {}
		local function joinOne()
			left -= 1
			if left > 0 then
				return
			end
			local out = {}
			for _, ws in workspaces do
				for _, r in lists[ws] or {} do
					if #out < opts.maxRepos then
						table.insert(out, r)
					end
				end
			end
			cb(out)
		end
		if left == 0 then
			cb({})
			return
		end
		for _, ws in workspaces do
			local c = st.repos[ws]
			if c and c.at + M.CACHE_TTL > now then
				lists[ws] = c.list
				joinOne()
			else
				get(cloud.reposUrl(ws, opts.maxRepos), false, ws, function(page)
					if page then
						lists[ws] = cloud.parseRepos(page)
						st.repos[ws] = { at = host.now(), list = lists[ws] }
					end
					joinOne()
				end)
			end
		end
	end

	local function withWorkspaces(cb)
		if #acct.workspaces > 0 then
			cb(acct.workspaces)
			return
		end
		local c = st.workspaces
		if c and c.at + M.CACHE_TTL > host.now() then
			cb(c.list)
			return
		end
		getAll(cloud.workspacesUrl(), true, "workspaces", function(pages)
			local list = {}
			for _, page in pages do
				for _, slug in cloud.parseWorkspaces(page) do
					table.insert(list, slug)
				end
			end
			st.workspaces = { at = host.now(), list = list }
			cb(list)
		end)
	end

	local function withUser(cb)
		if st.uuid and st.uuidToken == acct.token then
			cb(st.uuid)
			return
		end
		get(cloud.userUrl(), true, "user", function(body)
			local uuid = cloud.parseUser(body)
			if not uuid then
				fatal("decode")
				return
			end
			st.uuid, st.uuidToken = uuid, acct.token
			cb(uuid)
		end)
	end

	begin()
	withUser(function(uuid)
		res.uuid = uuid
		withWorkspaces(function(workspaces)
			if opts.showMine then
				for _, ws in workspaces do
					begin()
					getAll(cloud.authoredUrl(ws, uuid), false, ws, function(pages)
						for _, page in pages do
							for _, pr in cloud.parsePullRequests(page) do
								table.insert(res.authored, pr)
								if opts.showBuilds and pr.commit then
									fetchBuild(pr)
								end
							end
						end
						done()
					end)
				end
			end
			if opts.showReview then
				begin()
				withRepos(workspaces, function(repos)
					for _, repo in repos do
						begin()
						getAll(cloud.reviewUrl(repo, uuid), false, repo, function(pages)
							for _, page in pages do
								for _, pr in cloud.parsePullRequests(page) do
									table.insert(res.reviewing, pr)
								end
							end
							done()
						end)
					end
					done()
				end)
			end
			done()
		end)
	end)
end

-- accounts: { { name, token, email, workspaces, repositories } }
-- opts: { showMine, showReview, showBuilds, maxRepos, interval, manual, only = {name = true}? }
-- onDone(results) gets one result per account, in input order, unless a reset dropped the cycle.
function Runner:run(accounts, opts, onDone)
	self.gen += 1
	local now = self.host.now()
	local results, left = {}, #accounts

	local function settle(i, res)
		results[i] = res
		left -= 1
		if left == 0 then
			onDone(results)
		end
	end

	local function fromLast(st, name)
		local last = st.last or {}
		return {
			name = name,
			uuid = last.uuid,
			authored = last.authored or {},
			reviewing = last.reviewing or {},
			builds = st.builds,
			warnings = {},
			requests = 0,
			error = st.kind,
			stale = true,
		}
	end

	if left == 0 then
		onDone(results)
		return
	end
	for i, acct in accounts do
		local st = self:state(acct.name)
		local skip = (opts.only and not opts.only[acct.name])
			or (st.nextAt > now and not (opts.manual and st.kind ~= "rate"))
		if skip then
			settle(i, fromLast(st, acct.name))
		else
			self:flow(acct, st, opts, function(res)
				if res.error then
					st.failures += 1
					st.kind = res.error
					st.nextAt = STUCK[res.error] and math.huge
						or self.host.now() + backoff.delay(st.failures, res.error, opts.interval)
					local keep = fromLast(st, acct.name)
					keep.stale, keep.requests, keep.warnings = false, res.requests, res.warnings
					settle(i, keep)
				else
					st.failures, st.kind, st.nextAt = 0, nil, 0
					st.builds = prune(st.builds, res.authored)
					res.builds = st.builds
					st.last = res
					settle(i, res)
				end
			end)
		end
	end
end

return M
