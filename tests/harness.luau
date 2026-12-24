--!nonstrict
-- Minimal assertion harness for the standalone luau CLI. Every spec requires
-- this file, so they share one counter through the module cache.
local M = {}

local failures, checks, current = 0, 0, "(top level)"

local function show(v)
	if type(v) == "string" then
		return string.format("%q", v)
	end
	return tostring(v)
end

local function fail(label, detail)
	failures += 1
	print(`FAIL  [{current}] {label}: {detail}`)
end

function M.describe(name, fn)
	current = name
	fn()
end

function M.eq(actual, expected, label)
	checks += 1
	if actual ~= expected then
		fail(label, `expected {show(expected)}, got {show(actual)}`)
	end
end

function M.ok(value, label)
	checks += 1
	if not value then
		fail(label, `expected truthy, got {show(value)}`)
	end
end

local function deepEqual(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

function M.deepEq(actual, expected, label)
	checks += 1
	if not deepEqual(actual, expected) then
		fail(label, "tables differ")
	end
end

function M.report()
	if failures == 0 then
		print(`PASS  {checks} checks`)
		return 0
	end
	print(`\n{failures} failure(s) out of {checks} checks`)
	return 1
end

return M
