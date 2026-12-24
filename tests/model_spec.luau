--!nonstrict
local h = require("./harness")
local cloud = require("../bitbucket/lib/cloud")
local model = require("../bitbucket/lib/model")
local fx = require("./fixtures/api")

local function tr(key, subst)
	local s = key
	for k, v in subst or {} do
		s ..= ` {k}={v}`
	end
	return s
end

local function result(name, uuid, authored, reviewing, builds)
	return { name = name, uuid = uuid, authored = authored, reviewing = reviewing, builds = builds or {} }
end

return function()
	local authored = {}
	for _, p in cloud.parsePullRequests(fx.authoredPage1) do
		table.insert(authored, p)
	end
	for _, p in cloud.parsePullRequests(fx.authoredPage2) do
		table.insert(authored, p)
	end
	local reviewing = cloud.parsePullRequests(fx.reviewPage)

	h.describe("model.myState", function()
		h.eq(model.myState(authored[1], fx.ALICE), "author", "author")
		h.eq(model.myState(reviewing[1], fx.ALICE), "none", "reviewer not acted")
		h.eq(model.myState(reviewing[2], fx.ALICE), "changes", "changes requested")
		h.eq(model.myState(authored[1], fx.BOB), "approved", "approved")
	end)

	h.describe("model.approvals", function()
		local a = model.approvals(authored[1])
		h.eq(a.approved, 1, "approved count")
		h.eq(a.total, 2, "reviewer count")
		h.eq(a.changes, 0, "no changes")
		local b = model.approvals(reviewing[2])
		h.eq(b.changes, 1, "changes count")
		h.eq(b.approved, 1, "approved count with changes")
	end)

	h.describe("model.merge one account", function()
		local s = model.merge({ result("default", fx.ALICE, authored, reviewing, { abc7 = "failed" }) })
		h.eq(#s.waiting, 1, "one waiting")
		h.eq(s.waiting[1].key, "acme/api#12", "waiting key")
		h.eq(#s.mine, 2, "two mine")
		h.eq(#s.reviewed, 1, "one reviewed")
		h.eq(s.reviewed[1].state, "changes", "reviewed state")
		local web
		for _, it in s.mine do
			if it.key == "acme/web#7" then
				web = it
			end
		end
		h.eq(web.build, "failed", "build attached by commit")
		h.eq(web.approved, 1, "approvals on item")
		h.eq(web.total, 2, "total on item")
		h.eq(web.account, "default", "account name")
		h.eq(model.worstBuild(s.mine), "error", "failed build colors the glyph")
	end)

	h.describe("model.merge dedupe and own PRs", function()
		-- My own PR returned by the reviewer query must not wait on me.
		local selfReview = cloud.parsePullRequests({ values = { fx.pr(7, "acme/web", "Add login page", fx.ALICE, {
			{ role = "REVIEWER", approved = false, user = { uuid = fx.ALICE } },
		}) } })
		local s = model.merge({ result("default", fx.ALICE, authored, selfReview) })
		h.eq(#s.waiting, 0, "own PR never waits on me")
		h.eq(#s.mine, 2, "still listed as mine once")

		-- Two accounts see the same PR: waiting for one wins over reviewed for the other.
		local bobView = cloud.parsePullRequests({ values = { fx.pr(13, "acme/api", "Rename settings", fx.CAROL, {
			{ role = "REVIEWER", approved = false, user = { uuid = fx.BOB } },
		}) } })
		local two = model.merge({
			result("work", fx.ALICE, {}, reviewing),
			result("other", fx.BOB, {}, bobView),
		})
		h.eq(#two.waiting, 2, "12 for alice and 13 for bob")
		h.eq(#two.reviewed, 0, "13 not also in reviewed")
	end)

	h.describe("model.worstBuild", function()
		h.eq(model.worstBuild({ { build = "ok" }, { build = "running" } }), "tertiary", "running")
		h.eq(model.worstBuild({ { build = "ok" }, {} }), nil, "all fine")
		h.eq(model.worstBuild({}), nil, "empty")
	end)

	h.describe("model time", function()
		h.eq(model.isoToEpoch("1970-01-01T00:00:00+00:00"), 0, "epoch")
		h.eq(model.isoToEpoch("2026-12-24T00:00:00.123456+00:00"), 1798070400, "fractional seconds")
		h.eq(model.isoToEpoch("2026-12-24T02:00:00+02:00"), 1798070400, "offset")
		h.eq(model.isoToEpoch("garbage"), nil, "bad input")
		local now = 1798070400
		h.eq(model.ageText(now, "2026-12-23T23:55:00+00:00"), "5m", "minutes")
		h.eq(model.ageText(now, "2026-12-23T21:00:00+00:00"), "3h", "hours")
		h.eq(model.ageText(now, "2026-12-21T00:00:00+00:00"), "3d", "days")
		h.eq(model.ageText(now, "2026-11-01T00:00:00+00:00"), "7w", "weeks")
		h.eq(model.ageText(now, nil), "", "missing")
	end)

	h.describe("model.barView", function()
		local base = { counts = { waiting = 3, mine = 2 }, accounts = { { name = "default", waiting = 3, mine = 2 } } }
		local function snap(extra)
			local t = table.clone(base)
			for k, v in extra do
				t[k] = v
			end
			return t
		end
		local ok = model.barView(snap({ status = "ok", worst = "error" }), {}, tr)
		h.eq(ok.glyph, "brand-bitbucket", "glyph")
		h.eq(ok.text, "3", "count")
		h.eq(ok.glyphColor, "error", "build color")
		h.eq(ok.textColor, "error", "count matches glyph")
		local clean = model.barView(snap({ status = "ok" }), {}, tr)
		h.eq(clean.glyphColor, "primary", "waiting glyph color")
		h.eq(clean.textColor, "primary", "waiting count color")
		h.ok(ok.visible, "visible")

		local zero = model.barView({ status = "ok", counts = { waiting = 0, mine = 0 }, accounts = {} }, { hideWhenZero = true }, tr)
		h.eq(zero.visible, false, "hidden at zero")
		h.eq(zero.textColor, nil, "default color at zero")
		h.eq(zero.glyphColor, nil, "default glyph at zero")

		local partial = model.barView(snap({ status = "ok", partial = true }), { hideWhenZero = true }, tr)
		h.eq(partial.text, "3!", "partial marker")

		h.eq(model.barView({ status = "loading" }, {}, tr).text, "…", "loading")
		local err = model.barView({ status = "error", errorText = "boom" }, { hideWhenZero = true }, tr)
		h.eq(err.glyph, "alert-triangle", "error glyph")
		h.eq(err.glyphColor, "error", "error color")
		h.eq(err.text, "!", "error text")
		h.eq(err.textColor, "error", "error text color")
		h.ok(err.visible, "errors always show")
		h.eq(model.barView({ status = "setup" }, {}, tr).glyph, "key-off", "setup glyph")
		local off = model.barView(snap({ status = "offline" }), {}, tr)
		h.eq(off.glyph, "wifi-off", "offline glyph")
		h.eq(off.text, "3", "offline keeps count")

		local multi = model.barView(snap({ status = "ok", accounts = {
			{ name = "work", waiting = 3, mine = 2 },
			{ name = "personal", error = "err.auth" },
		} }), {}, tr)
		local names = {}
		for _, row in multi.tooltip do
			names[row[1]] = row[2]
		end
		h.eq(names.work, "3 / 2", "per-account row")
		h.eq(names.personal, "err.auth", "failing account row")
	end)
end
