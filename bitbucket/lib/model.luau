--!nonstrict
-- Turns parsed pull requests from every account into panel sections and bar state.
-- Pure: translations and time come in as arguments.
local M = {}

local RANK = { mine = 1, waiting = 2, reviewed = 3 }

local function participant(pr, uuid)
	for _, p in pr.participants do
		if p.uuid == uuid then
			return p
		end
	end
	return nil
end

function M.myState(pr, uuid)
	if pr.authorUuid == uuid then
		return "author"
	end
	local p = participant(pr, uuid)
	if p and (p.state == "approved" or p.approved) then
		return "approved"
	elseif p and p.state == "changes_requested" then
		return "changes"
	end
	return "none"
end

function M.approvals(pr)
	local a = { approved = 0, total = 0, changes = 0 }
	for _, p in pr.participants do
		if p.role == "REVIEWER" then
			a.total += 1
		end
		if p.state == "approved" or p.approved then
			a.approved += 1
		elseif p.state == "changes_requested" then
			a.changes += 1
		end
	end
	return a
end

local function item(pr, account, state, builds)
	local a = M.approvals(pr)
	return {
		key = pr.key,
		title = pr.title,
		url = pr.url,
		repo = pr.repo,
		author = pr.authorName,
		account = account,
		draft = pr.draft,
		state = state,
		approved = a.approved,
		total = a.total,
		changes = a.changes,
		build = pr.commit and builds[pr.commit] or nil,
		created = pr.created,
		updated = pr.updated,
	}
end

-- results: { { name, uuid, authored = {pr}, reviewing = {pr}, builds = {hash = state} } }
-- A PR seen more than once keeps its best section: mine, then waiting, then reviewed.
function M.merge(results)
	local best = {}
	local function offer(section, it)
		local cur = best[it.key]
		if not cur or RANK[section] < RANK[cur.section] then
			best[it.key] = { section = section, item = it }
		end
	end
	for _, r in results do
		for _, pr in r.authored or {} do
			offer("mine", item(pr, r.name, "author", r.builds or {}))
		end
		for _, pr in r.reviewing or {} do
			local state = M.myState(pr, r.uuid)
			if state ~= "author" then
				offer(state == "none" and "waiting" or "reviewed", item(pr, r.name, state, r.builds or {}))
			end
		end
	end
	local out = { waiting = {}, mine = {}, reviewed = {} }
	for _, e in best do
		table.insert(out[e.section], e.item)
	end
	for _, list in out do
		table.sort(list, function(a, b)
			if (a.updated or "") ~= (b.updated or "") then
				return (a.updated or "") > (b.updated or "")
			end
			return a.key < b.key
		end)
	end
	return out
end

function M.worstBuild(items)
	local running = false
	for _, it in items do
		if it.build == "failed" then
			return "error"
		elseif it.build == "running" then
			running = true
		end
	end
	return running and "tertiary" or nil
end

-- Days from 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's algorithm).
local function daysFromCivil(y, m, d)
	y = m <= 2 and y - 1 or y
	local era = (y >= 0 and y or y - 399) // 400
	local yoe = y - era * 400
	local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
	local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
	return era * 146097 + doe - 719468
end

function M.isoToEpoch(s)
	if type(s) ~= "string" then
		return nil
	end
	local y, mo, d, hh, mi, ss = s:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
	if not y then
		return nil
	end
	local sign, oh, om = s:match("([%+%-])(%d%d):?(%d%d)$")
	local offset = 0
	if sign then
		offset = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == "-" and -1 or 1)
	end
	local days = daysFromCivil(tonumber(y), tonumber(mo), tonumber(d))
	return days * 86400 + tonumber(hh) * 3600 + tonumber(mi) * 60 + tonumber(ss) - offset
end

function M.ageText(nowSec, iso)
	local t = M.isoToEpoch(iso)
	if not t then
		return ""
	end
	local s = math.max(0, nowSec - t)
	if s < 3600 then
		return math.max(1, s // 60) .. "m"
	elseif s < 86400 then
		return s // 3600 .. "h"
	elseif s < 86400 * 14 then
		return s // 86400 .. "d"
	end
	return s // (86400 * 7) .. "w"
end

-- snapshot: { status, counts = {waiting, mine}, worst, partial, errorText, accounts, stretched }
-- opts: { hideWhenZero, updatedText }
function M.barView(snap, opts, tr)
	local counts = snap.counts or { waiting = 0, mine = 0 }
	local view = {
		glyph = "brand-bitbucket",
		text = tostring(counts.waiting),
		visible = true,
		tooltip = {},
	}
	local status = snap.status
	if status == "loading" then
		view.text = "…"
	elseif status == "setup" then
		view.glyph, view.text = "key-off", ""
	elseif status == "error" then
		view.glyph, view.glyphColor, view.text = "alert-triangle", "error", "!"
	elseif status == "offline" then
		view.glyph = "wifi-off"
	else
		-- A build state outranks the waiting highlight.
		view.glyphColor = snap.worst or (counts.waiting > 0 and "primary" or nil)
		if snap.partial then
			view.text ..= "!"
		elseif opts.hideWhenZero and counts.waiting == 0 then
			view.visible = false
		end
	end

	-- Glyph and count read as one item, so they share a color.
	view.textColor = view.glyphColor

	local rows = view.tooltip
	if status == "ok" or status == "offline" then
		table.insert(rows, { tr("tooltip.waiting"), tostring(counts.waiting) })
		table.insert(rows, { tr("tooltip.mine"), tostring(counts.mine) })
	end
	local accounts = snap.accounts or {}
	if #accounts > 1 or (#accounts == 1 and accounts[1].error) then
		for _, a in accounts do
			table.insert(rows, { a.name, a.error and tr(a.error) or `{a.waiting or 0} / {a.mine or 0}` })
		end
	end
	if snap.errorText then
		table.insert(rows, { "", snap.errorText })
	end
	if snap.stretched then
		table.insert(rows, { "", tr("tooltip.stretched", { seconds = snap.stretched }) })
	end
	if opts.updatedText then
		table.insert(rows, { tr("tooltip.updated"), opts.updatedText })
	end
	return view
end

return M
