--!nonstrict
local h = require("./harness")
local cloud = require("../bitbucket/lib/cloud")
local fx = require("./fixtures/api")

return function()
	h.describe("cloud.encode", function()
		h.eq(cloud.encode('reviewers.uuid="{a-b}"'), "reviewers.uuid%3D%22%7Ba-b%7D%22", "encodes BBQL value")
		h.eq(cloud.encode("acme_team.x-y~z"), "acme_team.x-y~z", "keeps unreserved characters")
		h.eq(cloud.encode("a b+c"), "a%20b%2Bc", "space and plus")
	end)

	h.describe("cloud urls", function()
		h.eq(cloud.userUrl(), "https://api.bitbucket.org/2.0/user?fields=uuid,display_name", "user url")
		local w = cloud.workspacesUrl()
		h.ok(w:find("^https://api.bitbucket.org/2.0/user/workspaces%?") ~= nil, "workspaces path")
		h.ok(w:find("pagelen=100", 1, true) ~= nil, "workspaces pagelen")

		local a = cloud.authoredUrl("acme", fx.ALICE)
		h.ok(a:find("/2.0/workspaces/acme/pullrequests/%7B11111111", 1, true) ~= nil, "authored path encodes uuid braces")
		h.ok(a:find("state=OPEN", 1, true) ~= nil, "authored open only")
		h.ok(a:find("pagelen=50", 1, true) ~= nil, "authored pagelen")
		h.ok(a:find("values.participants.state", 1, true) ~= nil, "authored asks for participants")

		local r = cloud.reviewUrl("acme/web", fx.ALICE)
		h.ok(r:find("/2.0/repositories/acme/web/pullrequests?", 1, true) ~= nil, "review path keeps the slash")
		h.ok(r:find("q=reviewers.uuid%3D%22%7B11111111", 1, true) ~= nil, "review query encoded")

		h.ok(cloud.reposUrl("acme", 25):find("sort=-updated_on", 1, true) ~= nil, "repos sorted by update")
		h.ok(cloud.reposUrl("acme", 500):find("pagelen=100", 1, true) ~= nil, "repos pagelen capped at 100")
		h.ok(cloud.statusesUrl("acme/web", 7):find("/repositories/acme/web/pullrequests/7/statuses?", 1, true) ~= nil, "statuses path")
	end)

	h.describe("cloud.parsePullRequests", function()
		local list = cloud.parsePullRequests(fx.authoredPage1)
		h.eq(#list, 1, "one record")
		local p = list[1]
		h.eq(p.key, "acme/web#7", "key")
		h.eq(p.id, 7, "id")
		h.eq(p.title, "Add login page", "title")
		h.eq(p.url, "https://bitbucket.org/acme/web/pull-requests/7", "url")
		h.eq(p.repo, "acme/web", "repo")
		h.eq(p.authorUuid, fx.ALICE, "author uuid")
		h.eq(p.authorName, "Alice Example", "author name")
		h.eq(p.commit, "abc7", "commit")
		h.eq(p.draft, false, "draft defaults to false")
		h.eq(#p.participants, 2, "participants")
		h.eq(p.participants[1].state, "approved", "participant state")
		h.eq(p.participants[2].state, nil, "null state becomes nil")
		h.eq(cloud.parsePullRequests(fx.authoredPage2)[1].draft, true, "draft read")

		local bare = cloud.parsePullRequests({ values = { { id = 1 } } })
		h.eq(#bare, 0, "record without repo is dropped")
		h.eq(#cloud.parsePullRequests({}), 0, "no values")
		h.eq(#cloud.parsePullRequests(nil), 0, "nil page")
	end)

	h.describe("cloud paging and lists", function()
		h.eq(cloud.nextUrl(fx.authoredPage1), fx.authoredPage1.next, "next")
		h.eq(cloud.nextUrl(fx.authoredPage2), nil, "last page")
		h.deepEq(cloud.parseWorkspaces(fx.workspaces), { "acme", "side-project" }, "workspace slugs")
		h.deepEq(cloud.parseRepos(fx.repos), { "acme/web", "acme/api" }, "repo names")
		h.eq(cloud.parseUser(fx.user), fx.ALICE, "user uuid")
		h.eq(cloud.parseUser({}), nil, "user without uuid")
	end)

	h.describe("cloud.parseStatuses", function()
		h.eq(cloud.parseStatuses(fx.statusesFailed), "failed", "failed wins")
		h.eq(cloud.parseStatuses(fx.statusesRunning), "running", "running over ok")
		h.eq(cloud.parseStatuses(fx.statusesOk), "ok", "ok")
		h.eq(cloud.parseStatuses(fx.statusesStopped), "failed", "stopped counts as failed")
		h.eq(cloud.parseStatuses(fx.statusesNone), nil, "no builds")
	end)

	h.describe("cloud.errorKind", function()
		h.eq(cloud.errorKind(200), nil, "200 is fine")
		h.eq(cloud.errorKind(0), "offline", "no transfer")
		h.eq(cloud.errorKind(-1), "timeout", "watchdog")
		h.eq(cloud.errorKind(401), "auth", "401")
		h.eq(cloud.errorKind(403), "scope", "403")
		h.eq(cloud.errorKind(404), "gone", "404")
		h.eq(cloud.errorKind(410), "gone", "410")
		h.eq(cloud.errorKind(429), "rate", "429")
		h.eq(cloud.errorKind(502), "server", "5xx")
		h.eq(cloud.errorKind(400), "server", "other 4xx")
	end)

	h.describe("cloud.request", function()
		local b = cloud.request("https://x", { token = "t0k", email = "" })
		h.eq(b.url, "https://x", "url")
		h.eq(b.follow_redirects, false, "no redirects")
		h.eq(b.basic_username, nil, "bearer has no basic user")
		local auth = false
		for _, v in b.headers do
			if v == "Authorization: Bearer t0k" then
				auth = true
			end
		end
		h.ok(auth, "bearer header")
		local basic = cloud.request("https://x", { token = "t0k", email = "me@example.com" })
		h.eq(basic.basic_username, "me@example.com", "basic user")
		h.eq(basic.basic_password, "t0k", "basic password")
		for _, v in basic.headers do
			h.ok(v:find("Authorization", 1, true) == nil, "no bearer header with basic")
		end
	end)
end
