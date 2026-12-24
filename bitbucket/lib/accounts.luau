--!nonstrict
-- Accounts come from the single-account settings or from a JSON accounts file.
-- The file never holds a token, so it can live in the Nix store or a dotfiles repo.
local M = {}

local KEYS = {
	name = "string",
	email = "string",
	token_command = "list",
	token_env = "string",
	token_file = "string",
	workspaces = "list",
	repositories = "list",
}

local function strings(v)
	if type(v) ~= "table" then
		return false
	end
	for _, s in v do
		if type(s) ~= "string" then
			return false
		end
	end
	return true
end

local function copyList(v)
	return type(v) == "table" and table.clone(v) or {}
end

function M.fromSettings(cfg)
	return {
		{
			name = "default",
			email = cfg.email or "",
			token_command = copyList(cfg.token_command),
			token_env = "BITBUCKET_API_TOKEN",
			token_file = cfg.token_file or "",
			token = cfg.token or "",
			workspaces = copyList(cfg.workspaces),
			repositories = copyList(cfg.repositories),
		},
	}
end

local function isArray(t)
	if type(t) ~= "table" then
		return false
	end
	local n = 0
	for _ in t do
		n += 1
	end
	return n == #t
end

-- Returns the account list, or nil and a message naming the account and key.
function M.fromFile(decoded)
	if not isArray(decoded) then
		return nil, "expected a JSON array of accounts"
	end
	if #decoded == 0 then
		return nil, "no accounts in the file"
	end
	local out, seen = {}, {}
	for i, a in decoded do
		local where = `account {i}`
		if type(a) ~= "table" then
			return nil, `{where}: expected an object`
		end
		if type(a.name) ~= "string" or not a.name:match("^[%w._-]+$") then
			return nil, `{where}: name must be letters, digits, dot, dash or underscore`
		end
		where = `account "{a.name}"`
		if seen[a.name] then
			return nil, `{where}: duplicate name`
		end
		seen[a.name] = true
		for k, v in a do
			if k == "token" then
				return nil, `{where}: put the token in token_file or token_command, not in this file`
			end
			local want = KEYS[k]
			if not want then
				return nil, `{where}: unknown key {k}`
			end
			if (want == "string" and type(v) ~= "string") or (want == "list" and not strings(v)) then
				return nil, `{where}: {k} must be a {want == "list" and "list of strings" or "string"}`
			end
		end
		local hasSource = (a.token_command and #a.token_command > 0) or (a.token_env or "") ~= "" or (a.token_file or "") ~= ""
		if not hasSource then
			return nil, `{where}: needs a token source (token_command, token_env or token_file)`
		end
		table.insert(out, {
			name = a.name,
			email = a.email or "",
			token_command = copyList(a.token_command),
			token_env = a.token_env or "",
			token_file = a.token_file or "",
			token = "",
			workspaces = copyList(a.workspaces),
			repositories = copyList(a.repositories),
		})
	end
	return out
end

return M
