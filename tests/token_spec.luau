--!nonstrict
local h = require("./harness")
local token = require("../bitbucket/lib/token")

local function env(t)
	return function(name)
		return t[name]
	end
end

return function()
	h.describe("token.pick order", function()
		local all = { token_command = { "pass", "show", "bb" }, token_env = "BB", token_file = "~/t", token = "inline" }
		local p = token.pick(all, env({ BB = "fromenv" }))
		h.eq(p.kind, "command", "command first")
		h.deepEq(p.argv, { "pass", "show", "bb" }, "argv kept as a list")

		all.token_command = {}
		p = token.pick(all, env({ BB = "fromenv" }))
		h.eq(p.kind, "env", "env second")
		h.eq(p.value, "fromenv", "env value")

		p = token.pick(all, env({ BB = "" }))
		h.eq(p.kind, "file", "empty env is skipped")
		h.eq(p.path, "~/t", "file path")

		all.token_file = ""
		h.eq(token.pick(all, env({})).kind, "setting", "setting last")
		h.eq(token.pick(all, env({})).value, "inline", "setting value")

		h.eq(token.pick({ token = "", token_file = "" }, env({})).kind, "none", "nothing set")
		h.eq(token.pick({ token_command = { "", " " } }, env({})).kind, "none", "blank argv is not a command")
	end)

	h.describe("token.clean", function()
		h.eq(token.clean("abc123\n"), "abc123", "trailing newline")
		h.eq(token.clean("  abc123  "), "abc123", "spaces")
		h.eq(token.clean("\nabc123\nurl: x\n"), "abc123", "first non-empty line, like pass show")
		h.eq(token.clean("\n \n"), nil, "empty")
		h.eq(token.clean(nil), nil, "nil")
	end)
end
