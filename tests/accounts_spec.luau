--!nonstrict
local h = require("./harness")
local accounts = require("../bitbucket/lib/accounts")

return function()
	h.describe("accounts.fromSettings", function()
		local list = accounts.fromSettings({
			email = "me@example.com",
			token = "t",
			token_file = "",
			token_command = {},
			workspaces = { "acme" },
			repositories = {},
		})
		h.eq(#list, 1, "one account")
		h.eq(list[1].name, "default", "named default")
		h.eq(list[1].token_env, "BITBUCKET_API_TOKEN", "env var for the single account")
		h.deepEq(list[1].workspaces, { "acme" }, "workspaces")
		h.eq(list[1].email, "me@example.com", "email")
	end)

	h.describe("accounts.fromFile valid", function()
		local list, err = accounts.fromFile({
			{ name = "personal", token_command = { "secret-tool", "lookup", "service", "bitbucket" } },
			{ name = "work", email = "me@example.com", token_file = "/run/secrets/bb", workspaces = { "acme" } },
		})
		h.eq(err, nil, "no error")
		h.eq(#list, 2, "two accounts")
		h.eq(list[2].token_file, "/run/secrets/bb", "file kept")
		h.deepEq(list[1].workspaces, {}, "missing lists default to empty")
		h.deepEq(list[2].repositories, {}, "repositories default")
	end)

	h.describe("accounts.fromFile errors", function()
		local function errOf(v)
			local list, err = accounts.fromFile(v)
			h.eq(list, nil, "no list on error")
			return err or ""
		end
		h.ok(errOf(nil):find("array", 1, true), "not decoded")
		h.ok(errOf({}):find("no accounts", 1, true), "empty")
		h.ok(errOf({ x = 1 }):find("array", 1, true), "object instead of array")
		h.ok(errOf({ { token_file = "/x" } }):find("name", 1, true), "missing name")
		h.ok(errOf({ { name = "a b", token_file = "/x" } }):find("name", 1, true), "bad name")
		h.ok(errOf({ { name = "a", token_file = "/x" }, { name = "a", token_file = "/y" } }):find("duplicate", 1, true), "duplicate")
		h.ok(errOf({ { name = "a", token = "secret" } }):find("token_file or token_command", 1, true), "inline token refused")
		h.ok(errOf({ { name = "a", token_file = "/x", colour = "red" } }):find("colour", 1, true), "unknown key named")
		h.ok(errOf({ { name = "a" } }):find("token source", 1, true), "no token source")
		h.ok(errOf({ { name = "a", token_command = "pass show" } }):find("token_command", 1, true), "command must be a list")
		h.ok(errOf({ { name = "a", token_file = "/x", workspaces = { 1 } } }):find("workspaces", 1, true), "list of strings")
	end)
end
