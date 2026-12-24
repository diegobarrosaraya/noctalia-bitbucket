--!nonstrict
local h = require("./harness")
local backoff = require("../bitbucket/lib/backoff")

return function()
	h.describe("backoff.delay", function()
		h.eq(backoff.delay(0, nil, 300), 300, "healthy waits the interval")
		h.eq(backoff.delay(1, "server", 300), 600, "first failure doubles")
		h.eq(backoff.delay(2, "offline", 300), 1200, "second failure doubles again")
		h.eq(backoff.delay(5, "server", 300), 3600, "capped at an hour")
		h.eq(backoff.delay(1, "rate", 300), 900, "429 starts at 15 minutes")
		h.eq(backoff.delay(2, "rate", 300), 1800, "429 doubles")
		h.eq(backoff.delay(3, "rate", 300), 3600, "429 capped")
		h.eq(backoff.delay(1, "rate", 1200), 1200, "never shorter than the interval")
	end)

	h.describe("backoff.stretch", function()
		h.eq(backoff.stretch(30, 300), 300, "30 per 5 min is 360/h, fine")
		h.eq(backoff.stretch(100, 300), 720, "100 per 5 min stretched to fit 500/h")
		h.eq(backoff.stretch(0, 300), 300, "nothing sent")
		h.eq(backoff.stretch(5000, 300), 3600, "capped at an hour")
	end)
end
