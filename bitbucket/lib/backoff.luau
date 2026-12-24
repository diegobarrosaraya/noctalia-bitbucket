--!nonstrict
-- Retry delays and rate budget. noctalia.http hides response headers, so
-- Retry-After is unreadable and these fixed rules stand in for it.
local M = {}

M.MAX = 3600
-- Half of Bitbucket's 1,000 requests per hour per user, leaving room for other tools.
M.HOURLY_BUDGET = 500

-- Seconds to wait before the next attempt after `failures` failures in a row.
function M.delay(failures, kind, interval)
	if failures <= 0 or kind == nil then
		return interval
	end
	local d
	if kind == "rate" then
		d = 900 * 2 ^ (failures - 1)
	else
		d = interval * 2 ^ failures
	end
	return math.clamp(math.floor(d), interval, math.max(M.MAX, interval))
end

-- Interval that keeps `requests` per cycle within the hourly budget.
function M.stretch(requests, interval)
	local needed = math.ceil(requests * 3600 / M.HOURLY_BUDGET)
	return math.min(math.max(interval, needed), math.max(M.MAX, interval))
end

return M
