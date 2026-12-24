--!nonstrict
-- Bitbucket Cloud REST 2.0: URLs, request tables and response parsing.
-- Pure: no noctalia.* calls, so the standalone luau CLI can test it.
-- Endpoint choices and their sources are in docs/research.md.
local M = {}

M.BASE = "https://api.bitbucket.org/2.0"
M.SCOPES = { "read:user:bitbucket", "read:workspace:bitbucket", "read:repository:bitbucket", "read:pullrequest:bitbucket" }

-- List responses leave participants out unless fields asks for them.
local PR_FIELDS = table.concat({
	"next",
	"values.id",
	"values.title",
	"values.draft",
	"values.created_on",
	"values.updated_on",
	"values.links.html.href",
	"values.author.uuid",
	"values.author.display_name",
	"values.destination.repository.full_name",
	"values.source.commit.hash",
	"values.participants.role",
	"values.participants.approved",
	"values.participants.state",
	"values.participants.user.uuid",
}, ",")

-- RFC 3986 unreserved characters stay; everything else is percent-encoded.
function M.encode(s)
	return (tostring(s):gsub("[^%w%-%._~]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

-- "workspace/repo" keeps its slash; each part is encoded on its own.
local function repoPath(fullName)
	local ws, repo = fullName:match("^([^/]+)/([^/]+)$")
	if not ws then
		return M.encode(fullName)
	end
	return M.encode(ws) .. "/" .. M.encode(repo)
end

function M.userUrl()
	return M.BASE .. "/user?fields=uuid,display_name"
end

function M.workspacesUrl()
	return M.BASE .. "/user/workspaces?pagelen=100&fields=next,values.workspace.slug"
end

function M.authoredUrl(workspace, uuid)
	return `{M.BASE}/workspaces/{M.encode(workspace)}/pullrequests/{M.encode(uuid)}?state=OPEN&pagelen=50&fields={PR_FIELDS}`
end

function M.reposUrl(workspace, limit)
	local n = math.clamp(limit or 25, 10, 100)
	return `{M.BASE}/repositories/{M.encode(workspace)}?sort=-updated_on&pagelen={n}&fields=next,values.full_name`
end

function M.reviewUrl(fullName, uuid)
	local q = M.encode(`reviewers.uuid="{uuid}"`)
	return `{M.BASE}/repositories/{repoPath(fullName)}/pullrequests?state=OPEN&pagelen=50&q={q}&fields={PR_FIELDS}`
end

function M.statusesUrl(fullName, id)
	return `{M.BASE}/repositories/{repoPath(fullName)}/pullrequests/{id}/statuses?pagelen=50&fields=next,values.state`
end

-- With an email the token goes as Basic auth, without one as Bearer (both documented).
-- The token stays in the request table only, never in a URL or a command line.
function M.request(url, account)
	local headers = { "Accept: application/json" }
	local req = { url = url, method = "GET", headers = headers, follow_redirects = false }
	if account.email and account.email ~= "" then
		req.basic_username = account.email
		req.basic_password = account.token
	else
		table.insert(headers, "Authorization: Bearer " .. account.token)
	end
	return req
end

-- status 0: no transfer; -1: our watchdog fired.
function M.errorKind(status)
	if status >= 200 and status < 300 then
		return nil
	elseif status == 0 then
		return "offline"
	elseif status == -1 then
		return "timeout"
	elseif status == 401 then
		return "auth"
	elseif status == 403 then
		return "scope"
	elseif status == 404 or status == 410 then
		return "gone"
	elseif status == 429 then
		return "rate"
	end
	return "server"
end

-- JSON null may decode to a sentinel, so only real strings count.
local function str(v)
	return type(v) == "string" and v or nil
end

local function values(page)
	return type(page) == "table" and type(page.values) == "table" and page.values or {}
end

function M.nextUrl(page)
	return type(page) == "table" and str(page.next) or nil
end

function M.parseUser(body)
	return type(body) == "table" and str(body.uuid) or nil
end

function M.parseWorkspaces(page)
	local out = {}
	for _, v in values(page) do
		local slug = type(v) == "table" and type(v.workspace) == "table" and str(v.workspace.slug)
		if slug then
			table.insert(out, slug)
		end
	end
	return out
end

function M.parseRepos(page)
	local out = {}
	for _, v in values(page) do
		local name = type(v) == "table" and str(v.full_name)
		if name then
			table.insert(out, name)
		end
	end
	return out
end

local function field(t, ...)
	for _, k in { ... } do
		if type(t) ~= "table" then
			return nil
		end
		t = t[k]
	end
	return t
end

function M.parsePullRequests(page)
	local out = {}
	for _, v in values(page) do
		local repo = str(field(v, "destination", "repository", "full_name"))
		if type(v) == "table" and type(v.id) == "number" and repo then
			local participants = {}
			for _, p in (type(v.participants) == "table" and v.participants or {}) do
				local uuid = str(field(p, "user", "uuid"))
				if uuid then
					table.insert(participants, {
						uuid = uuid,
						role = str(p.role),
						approved = p.approved == true,
						state = str(p.state),
					})
				end
			end
			table.insert(out, {
				key = repo .. "#" .. v.id,
				id = v.id,
				title = str(v.title) or "",
				url = str(field(v, "links", "html", "href")),
				repo = repo,
				authorUuid = str(field(v, "author", "uuid")),
				authorName = str(field(v, "author", "display_name")) or "",
				created = str(v.created_on),
				updated = str(v.updated_on),
				draft = v.draft == true,
				commit = str(field(v, "source", "commit", "hash")),
				participants = participants,
			})
		end
	end
	return out
end

-- One state for the PR: failed beats running beats ok. STOPPED counts as failed.
function M.parseStatuses(page)
	local seen = {}
	for _, v in values(page) do
		local s = type(v) == "table" and str(v.state)
		if s then
			seen[s] = true
		end
	end
	if seen.FAILED or seen.STOPPED then
		return "failed"
	elseif seen.INPROGRESS then
		return "running"
	elseif seen.SUCCESSFUL then
		return "ok"
	end
	return nil
end

return M
