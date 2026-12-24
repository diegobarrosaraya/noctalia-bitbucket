--!nonstrict
-- Bar widget: draws the service's snapshot. No network, no token.
local model = require("./lib/model.luau")

local PANEL = "diegobarrosa/bitbucket:panel"
-- isVertical() is false while the script loads; the real value arrives with update() after layout.
local vertical = false

local function render()
	local snap = noctalia.state.get("snapshot") or { status = "loading" }
	local updatedText = snap.updated and snap.status ~= "loading"
		and noctalia.formatTime(noctalia.timeFormat(), snap.updated)
		or nil
	local view = model.barView(snap, {
		hideWhenZero = noctalia.getConfig("hide_when_zero") == true,
		updatedText = updatedText,
	}, noctalia.tr)

	local children = { ui.glyph({ name = view.glyph, size = 16, color = view.glyphColor }) }
	if view.text ~= "" then
		table.insert(children, ui.label({ text = view.text, color = view.textColor, fontWeight = "semibold" }))
	end
	-- A side bar is only as wide as its thickness: stack glyph and count.
	local container = vertical and ui.column or ui.row
	barWidget.render(container({ gap = 4, align = "center", justify = "center" }, children))
	barWidget.setTooltip(#view.tooltip > 0 and view.tooltip or nil)
	barWidget.setVisible(view.visible)
end

function update()
	if barWidget.isVertical() ~= vertical then
		vertical = not vertical
		render()
	end
end

function onClick()
	noctalia.togglePanel(PANEL)
end

noctalia.state.watch("rev", render)
render()
