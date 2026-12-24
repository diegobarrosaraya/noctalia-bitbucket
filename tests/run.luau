--!nonstrict
-- Runs every spec. From the repo root: luau tests/run.luau
local h = require("./harness")

for _, name in { "cloud", "model", "backoff", "token", "accounts", "fetch" } do
	local ok, spec = pcall(require, "./" .. name .. "_spec")
	if ok then
		spec()
	else
		h.describe(name, function()
			h.ok(false, "spec failed to load: " .. tostring(spec))
		end)
	end
end

if h.report() ~= 0 then
	error("test suite failed", 0)
end
