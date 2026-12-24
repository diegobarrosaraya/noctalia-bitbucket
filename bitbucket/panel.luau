--!nonstrict
-- Panel: lists the snapshot's pull requests. No network, no token.
local model = require("./lib/model.luau")

local isOpen = false
local hovered = nil

local BUILD = {
	ok = { glyph = "circle-check", color = "primary" },
	failed = { glyph = "circle-x", color = "error" },
	running = { glyph = "progress", color = "tertiary" },
}
local REVIEW_COLOR = { approved = "primary", changes = "error", none = "on_surface_variant" }

local render

local function openLink(url)
	if not url then
		return
	end
	if noctalia.commandExists("xdg-open") then
		noctalia.runAsync({ "xdg-open", url })
	else
		noctalia.copyToClipboard(url, "text/plain")
		noctalia.notify(noctalia.tr("panel.copied"), noctalia.tr("panel.copied_body"))
	end
	panel.close()
end

local function refresh()
	noctalia.state.set("refresh_requested", (noctalia.state.get("refresh_requested") or 0) + 1)
end

local function small(text, color)
	return ui.label({ text = text, fontSize = 11, color = color or "on_surface_variant", maxLines = 1 })
end

local function row(it, multi, now)
	local meta = it.repo .. " · " .. it.author
	if multi then
		meta ..= " · " .. it.account
	end

	local title = { ui.label({ text = it.title, fontWeight = "medium", maxLines = 1, flexGrow = 1 }) }
	if it.draft then
		table.insert(title, ui.row({ fill = "outline_variant/0.4", radius = 6, paddingH = 6, paddingV = 1 }, {
			small(noctalia.tr("panel.draft"), "on_surface"),
		}))
	end

	local facts = {}
	if it.state ~= "author" then
		table.insert(facts, small(noctalia.tr("review." .. it.state), REVIEW_COLOR[it.state]))
	end
	if it.total > 0 then
		table.insert(facts, small(noctalia.tr("panel.approvals", { approved = it.approved, total = it.total })))
	end
	if it.changes > 0 then
		table.insert(facts, small(noctalia.tr("panel.changes", { count = it.changes }), "error"))
	end
	local b = it.build and BUILD[it.build]
	if b then
		table.insert(facts, ui.glyph({ name = b.glyph, size = 14, color = b.color }))
	end
	table.insert(facts, ui.spacer({ flexGrow = 1 }))
	table.insert(facts, small(model.ageText(now, it.created)))

	return ui.column({
		key = it.key,
		gap = 3,
		padding = 8,
		radius = 8,
		align = "stretch",
		fill = hovered == it.key and "surface_container" or nil,
		onClick = function()
			openLink(it.url)
		end,
		onHover = function(state)
			hovered = state == "true" and it.key or (hovered ~= it.key and hovered or nil)
			render()
		end,
	}, {
		ui.row({ gap = 6, align = "center" }, title),
		small(meta),
		ui.row({ gap = 10, align = "center" }, facts),
	})
end

local function centered(children)
	return ui.column({ gap = 10, padding = 24, align = "center" }, children)
end

local function body(snap)
	local status = snap.status
	if status == "setup" then
		return centered({
			ui.glyph({ name = "key-off", size = 28, color = "on_surface_variant" }),
			ui.label({ text = noctalia.tr("panel.setup"), maxWidth = 420, textAlign = "center" }),
			ui.button({ text = noctalia.tr("panel.open_settings"), variant = "primary", onClick = noctalia.openSettings }),
		})
	elseif status == "loading" then
		return centered({ small(noctalia.tr("panel.loading")) })
	end

	local now, multi = os.time(), snap.multi
	local children, rows = {}, 0
	for _, name in { "waiting", "mine", "reviewed" } do
		local list = (snap.sections or {})[name] or {}
		if #list > 0 then
			table.insert(children, ui.row({ gap = 6, align = "center", paddingH = 8 }, {
				ui.label({ text = noctalia.tr("section." .. name), fontSize = 12, fontWeight = "semibold", color = "on_surface_variant" }),
				small(tostring(#list + (snap.more[name] or 0))),
			}))
			for _, it in list do
				table.insert(children, row(it, multi, now))
				rows += 1
			end
			if (snap.more[name] or 0) > 0 then
				table.insert(children, small(noctalia.tr("panel.more", { count = snap.more[name] })))
			end
		end
	end
	if rows == 0 then
		if status == "ok" then
			return centered({ small(noctalia.tr("panel.empty")) })
		end
		return nil
	end
	-- The panel fits its content up to max_height; the list scrolls past that.
	return ui.scroll({ gap = 4, align = "stretch", height = math.min(500, rows * 74 + 40) }, children)
end

render = function()
	if not isOpen then
		return
	end
	local snap = noctalia.state.get("snapshot") or { status = "loading" }
	local updated = snap.updated and snap.status ~= "loading"
		and noctalia.tr("panel.updated", { time = noctalia.formatTime(noctalia.timeFormat(), snap.updated) })
		or ""

	local children = {
		ui.row({ gap = 8, align = "center" }, {
			ui.glyph({ name = "brand-bitbucket", size = 18, color = "primary" }),
			ui.label({ text = noctalia.tr("panel.title"), fontWeight = "bold" }),
			ui.spacer({ flexGrow = 1 }),
			small(updated),
			ui.button({ glyph = "refresh", variant = "ghost", controlSize = "sm", tooltip = noctalia.tr("panel.refresh"), onClick = refresh }),
			ui.button({ glyph = "settings", variant = "ghost", controlSize = "sm", tooltip = noctalia.tr("panel.settings"), onClick = noctalia.openSettings }),
			ui.button({ glyph = "close", variant = "ghost", controlSize = "sm", tooltip = noctalia.tr("panel.close"), onClick = panel.close }),
		}),
	}

	if snap.errorText then
		table.insert(children, ui.row({ fill = "error_container", radius = 8, padding = 8, gap = 8, align = "center" }, {
			ui.glyph({ name = "alert-triangle", size = 16, color = "on_error_container" }),
			ui.label({ text = snap.errorText, color = "on_error_container", maxLines = 3, flexGrow = 1 }),
			ui.button({ text = noctalia.tr("panel.retry"), variant = "outline", controlSize = "sm", onClick = refresh }),
		}))
	end

	local b = body(snap)
	if b then
		table.insert(children, b)
	end
	panel.render(ui.column({ gap = 10, padding = 12, align = "stretch" }, children))
end

function onOpen()
	isOpen = true
	hovered = nil
	render()
end

function onClose()
	isOpen = false
end

noctalia.state.watch("rev", render)
