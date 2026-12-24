--!nonstrict
-- Invented Bitbucket Cloud responses, decoded, in the shape of the 2.0 API.
-- Workspace "acme", users alice (me) and bob, repos acme/web and acme/api.
local M = {}

M.ALICE = "{11111111-1111-1111-1111-111111111111}"
M.BOB = "{22222222-2222-2222-2222-222222222222}"
M.CAROL = "{33333333-3333-3333-3333-333333333333}"

M.user = { uuid = M.ALICE, account_id = "557058:alice", display_name = "Alice Example", nickname = "alice" }

M.workspaces = {
	pagelen = 100,
	values = {
		{ administrator = false, workspace = { slug = "acme", name = "Acme" } },
		{ administrator = true, workspace = { slug = "side-project", name = "Side" } },
	},
}

local function pr(id, repo, title, author, participants, extra)
	local t = {
		id = id,
		title = title,
		created_on = "2026-12-20T10:00:00.000000+00:00",
		updated_on = "2026-12-22T09:30:00.000000+00:00",
		links = { html = { href = `https://bitbucket.org/{repo}/pull-requests/{id}` } },
		author = { uuid = author, display_name = author == M.ALICE and "Alice Example" or "Bob Example" },
		destination = { repository = { full_name = repo } },
		source = { commit = { hash = "abc" .. id } },
		participants = participants,
	}
	for k, v in extra or {} do
		t[k] = v
	end
	return t
end
M.pr = pr

M.authoredPage1 = {
	pagelen = 50,
	next = "https://api.bitbucket.org/2.0/workspaces/acme/pullrequests/x?page=2",
	values = {
		pr(7, "acme/web", "Add login page", M.ALICE, {
			{ role = "REVIEWER", approved = true, state = "approved", user = { uuid = M.BOB } },
			{ role = "REVIEWER", approved = false, user = { uuid = M.CAROL } },
		}),
	},
}
M.authoredPage2 = {
	pagelen = 50,
	values = {
		pr(3, "acme/api", "Fix token refresh", M.ALICE, {}, { draft = true }),
	},
}

M.reviewPage = {
	pagelen = 50,
	values = {
		pr(12, "acme/api", "Bump dependencies", M.BOB, {
			{ role = "REVIEWER", approved = false, user = { uuid = M.ALICE } },
		}),
		pr(13, "acme/api", "Rename settings", M.BOB, {
			{ role = "REVIEWER", approved = false, state = "changes_requested", user = { uuid = M.ALICE } },
			{ role = "REVIEWER", approved = true, state = "approved", user = { uuid = M.CAROL } },
		}),
	},
}

M.repos = {
	pagelen = 25,
	values = { { full_name = "acme/web" }, { full_name = "acme/api" } },
}

M.statusesFailed = {
	values = { { state = "SUCCESSFUL" }, { state = "FAILED" }, { state = "INPROGRESS" } },
}
M.statusesRunning = { values = { { state = "SUCCESSFUL" }, { state = "INPROGRESS" } } }
M.statusesOk = { values = { { state = "SUCCESSFUL" } } }
M.statusesStopped = { values = { { state = "STOPPED" } } }
M.statusesNone = { values = {} }

M.error401 = '{"type":"error","error":{"message":"Unauthorized"}}'

return M
