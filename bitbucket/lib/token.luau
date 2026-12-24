--!nonstrict
-- Which token source an account uses. Reading the source is the service's job;
-- this module only decides and cleans up, so it stays testable.
local M = {}

local function nonEmpty(s)
	return type(s) == "string" and s:match("%S") ~= nil
end

local function argv(list)
	if type(list) ~= "table" or not nonEmpty(list[1]) then
		return nil
	end
	return list
end

-- Order: token_command, token_env, token_file, token (single account only).
function M.pick(account, getenv)
	local cmd = argv(account.token_command)
	if cmd then
		return { kind = "command", argv = cmd }
	end
	if nonEmpty(account.token_env) then
		local v = getenv(account.token_env)
		if nonEmpty(v) then
			return { kind = "env", value = M.clean(v) }
		end
	end
	if nonEmpty(account.token_file) then
		return { kind = "file", path = account.token_file }
	end
	if nonEmpty(account.token) then
		return { kind = "setting", value = M.clean(account.token) }
	end
	return { kind = "none" }
end

-- First non-empty line, trimmed: `pass show` prints extra lines after the secret.
function M.clean(text)
	if type(text) ~= "string" then
		return nil
	end
	for line in text:gmatch("[^\r\n]+") do
		local t = line:match("^%s*(.-)%s*$")
		if t ~= "" then
			return t
		end
	end
	return nil
end

return M
