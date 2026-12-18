-- Seamless Map integrations: settings panel, replacing the default world map,
-- and showing other addons' pins (Questie & anything else using
-- HereBeDragons-Pins, plus GatherMate2 nodes) on the seamless map.
local ADDON, ns = ...
local DB
local Map, viewport = ns.Map, ns.viewport

local PinMouse
local PIN_ZOOM_REL = 2.5 -- below this zoom only "show on continent" pins / no gather nodes

-- Other addons' pins live here: above the map art, below our own arrow/labels
local ext = CreateFrame("Frame", nil, viewport)
ext:SetAllPoints()
ext:SetFrameLevel(viewport:GetFrameLevel() + 450)

---------------------------------------------------------------------------
-- HereBeDragons pins (Questie, RareScanner, ...). We borrow the very same icon
-- frames those addons put on the default map, so tooltips and clicks work.
---------------------------------------------------------------------------
-- Pin sources: the shared LibStub library, plus Questie's private copy of it
-- (Questie ships HereBeDragons as its own module, not through LibStub).
local sources = {}
local borrowed = {}      -- [icon] = { u, v, showFlag, source }

local function Libs()
	if not sources.lib and LibStub then
		local hbd, hp = LibStub("HereBeDragons-2.0", true), LibStub("HereBeDragons-Pins-2.0", true)
		if hbd and hp and hp.worldmapPins then sources.lib = { hbd = hbd, pins = hp, inst = {} } end
	end
	if not sources.questie and type(QuestieLoader) == "table" and QuestieLoader.ImportModule then
		local ok1, hbd = pcall(QuestieLoader.ImportModule, QuestieLoader, "HBD")
		local ok2, hp = pcall(QuestieLoader.ImportModule, QuestieLoader, "HBDPins")
		if ok1 and ok2 and type(hbd) == "table" and type(hp) == "table" and hp.worldmapPins
			and hbd.GetZoneCoordinatesFromWorld and hbd.GetWorldCoordinatesFromZone then
			sources.questie = { hbd = hbd, pins = hp, inst = {} }
		end
	end
	return next(sources) ~= nil
end

-- Borrowed icons do not reliably get mouse events outside the default map, so
-- the map does the hit-testing itself and runs the icon's own hover/click
-- scripts: whatever tooltip or click action the owning addon gave it still works.
local hoverIcon

local function RunScript(icon, name, ...)
	local fn = icon.GetScript and icon:GetScript(name)
	if fn then pcall(fn, icon, ...) end
end

-- Questie builds an icon's tooltip from the pins on the default world map, which
-- is closed here, so its own hover handler comes up empty. Its tooltip function
-- also accepts an explicit list of icons: give it the hovered icon and the ones
-- stacked around it.
local function QuestieHover(icon)
	local rec = borrowed[icon]
	local src = sources.questie
	if not (rec and src and rec[4] == src) then return false end
	if not src.tip then
		local ok, mod = pcall(QuestieLoader.ImportModule, QuestieLoader, "MapIconTooltip")
		src.tip = ok and type(mod) == "table" and mod.ShowOnTooltip or false
	end
	if not src.tip then return false end
	local cur, _, _, z = ns.GetView()
	local list = {}
	if cur then
		local r = 12 / (cur.W * z) -- icons within ~12 px count as the same spot
		local ry = 12 / (cur.H * z)
		for other, orec in pairs(borrowed) do
			if orec[4] == src and other:IsShown() and other.data
				and abs(orec[1] - rec[1]) <= r and abs(orec[2] - rec[2]) <= ry then
				list[#list + 1] = other
			end
		end
	end
	if #list == 0 then list[1] = icon end
	return pcall(src.tip, icon, GameTooltip, nil, list)
end

local function SetHover(icon)
	if hoverIcon == icon then return end
	if hoverIcon then RunScript(hoverIcon, "OnLeave") end
	hoverIcon = icon
	if icon and not QuestieHover(icon) then RunScript(icon, "OnEnter") end
end

-- Questie redraws its tooltip with the extra detail when Shift is pressed, but
-- only while the mouse is over the default map. Do the same for our map.
local modWatch = CreateFrame("Frame")
modWatch:RegisterEvent("MODIFIER_STATE_CHANGED")
modWatch:SetScript("OnEvent", function(_, _, key)
	if (key == "LSHIFT" or key == "RSHIFT") and hoverIcon and Map:IsShown() and borrowed[hoverIcon] then
		QuestieHover(hoverIcon)
	end
end)

local function Release(icon)
	if hoverIcon == icon then SetHover(nil) end
	if icon.smMouseOff then
		icon.smMouseOff = nil
		pcall(icon.EnableMouse, icon, true)
	end
	if icon:GetParent() == ext then
		icon:Hide()
		icon:SetParent(UIParent)
	end
	borrowed[icon] = nil
end

local function MouseOnMap()
	if GetMouseFoci then
		local foci = GetMouseFoci()
		return foci and foci[1] == viewport
	end
	return GetMouseFocus and GetMouseFocus() == viewport
end

local function UpdateHover()
	local best
	if next(borrowed) and not IsMouseButtonDown("LeftButton") and MouseOnMap() then
		local cx, cy = GetCursorPosition()
		local bestD
		for icon in pairs(borrowed) do
			if icon:IsShown() and icon:GetParent() == ext then
				local es = icon:GetEffectiveScale()
				local ix, iy = icon:GetCenter()
				if ix then
					local dx, dy = ix * es - cx, iy * es - cy
					local r = max(icon:GetWidth() * es * 0.5, 7 * es)
					local d = dx * dx + dy * dy
					if d <= r * r and (not bestD or d < bestD) then best, bestD = icon, d end
				end
			end
		end
	elseif hoverIcon and IsMouseButtonDown("LeftButton") and MouseOnMap() then
		best = hoverIcon -- keep it through the click
	end
	SetHover(best)
end

function ns.OnMapClick()
	local icon = hoverIcon
	if icon and borrowed[icon] then
		-- a quest icon of a quest in your log: open that quest in the quest panel
		local id = borrowed[icon][4] == sources.questie and not IsModifierKeyDown()
			and type(icon.data) == "table" and icon.data.Id
		if id and ns.ShowQuest and ns.ShowQuest(id) then return true end
		RunScript(icon, "OnClick", "LeftButton", false)
		return true
	end
end

local function LayoutHBD()
	local cur, px, py, z = ns.GetView()
	if not cur then return end
	local vw, vh = viewport:GetSize()
	local zoomedOut = z < ns.FitZoom() * PIN_ZOOM_REL
	for icon, rec in pairs(borrowed) do
		local x, y = px + rec[1] * cur.W * z, py + rec[2] * cur.H * z
		if x < 0 or y < 0 or x > vw or y > vh or (zoomedOut and rec[3] < 2) then
			if icon:GetParent() == ext then icon:Hide() end
		else
			if icon:GetParent() ~= ext then icon:SetParent(ext) end
			if not icon.smMouseOff and icon.IsMouseEnabled and icon:IsMouseEnabled() and pcall(icon.EnableMouse, icon, false) then
				icon.smMouseOff = true
			end
			icon:ClearAllPoints()
			icon:SetPoint("CENTER", ext, "TOPLEFT", x, -y)
			icon:Show()
		end
	end
end

local function RefreshHBD()
	local cur, _, _, _, overlay = ns.GetView()
	local want = DB.showPins and Map:IsShown() and cur and Libs()
	for icon, rec in pairs(borrowed) do
		if not want or not rec[4].pins.worldmapPins[icon] then Release(icon) end
	end
	if not want then return end

	-- one map, or (on the world map) each continent placed on it
	local parts = cur.subs or { { root = cur, minX = 0, maxX = 1, minY = 0, maxY = 1 } }
	local seen = {}
	for _, src in pairs(sources) do
		for _, part in ipairs(parts) do
			local id = part.root.id
			local inst = src.inst[id]
			if inst == nil then
				local ok, _, _, i = pcall(src.hbd.GetWorldCoordinatesFromZone, src.hbd, 0.5, 0.5, id)
				inst = ok and i or false
				src.inst[id] = inst
			end
			if inst then
				for icon, data in pairs(src.pins.worldmapPins) do
					if data.instanceID == inst and data.x and data.y then
						local ok, u, v = pcall(src.hbd.GetZoneCoordinatesFromWorld, src.hbd, data.x, data.y, id)
						if ok and u and v then
							local rec = borrowed[icon]
							if not rec then rec = {}; borrowed[icon] = rec end
							rec[1] = part.minX + u * (part.maxX - part.minX)
							rec[2] = part.minY + v * (part.maxY - part.minY)
							rec[3], rec[4] = data.worldMapShowFlag or 0, src
							seen[icon] = true
						end
					end
				end
			end
		end
	end
	for icon in pairs(borrowed) do
		if not seen[icon] then Release(icon) end
	end
	LayoutHBD()
end

---------------------------------------------------------------------------
-- GatherMate2 nodes: read straight from its database, drawn as plain icons
-- when zoomed in (there are far too many to show on a whole continent).
---------------------------------------------------------------------------
local GM
local gmNodes, gmRoot = {}, nil
local gmPool, gmHover = {}, nil
local GM_MAX = 800

local function GetGM()
	if GM == nil then
		local AA = LibStub and LibStub("AceAddon-3.0", true)
		GM = AA and AA:GetAddon("GatherMate2", true) or false
	end
	return GM
end

local function BuildGM()
	wipe(gmNodes)
	local cur = ns.GetView()
	gmRoot = cur and cur.id
	local gm = GetGM()
	if not (DB.showNodes and cur and gm and gm.db_types and gm.Visible and gm.nodeTextures) then return end
	for _, zn in ipairs(cur.zones) do
		local id = gm.phasing and gm.phasing[zn.id] or zn.id
		for _, t in pairs(gm.db_types) do
			if gm.Visible[t] and gm.nodeTextures[t] then
				for coord, nodeID in gm:GetNodesForZone(id, t) do
					local x, y = gm:DecodeLoc(coord)
					nodeID = gm.nodeIDReplacementMap and gm.nodeIDReplacementMap[nodeID] or nodeID
					local tex = gm.nodeTextures[t][nodeID]
					if tex then
						gmNodes[#gmNodes + 1] = {
							zn.minX + x * (zn.maxX - zn.minX), zn.minY + y * (zn.maxY - zn.minY), tex, t, nodeID,
						}
					end
				end
			end
		end
	end
end

-- In the click-through overlay nothing of ours may catch the mouse
function PinMouse(f, overlay)
	if f.smOverlay ~= overlay then
		f.smOverlay = overlay
		if overlay then
			f:EnableMouse(false)
		elseif f.smCanMouse ~= false then
			f:EnableMouse(true)
		end
	end
end

local function GMPin(i)
	local f = gmPool[i]
	if not f then
		f = CreateFrame("Frame", nil, ext)
		f.tex = f:CreateTexture(nil, "ARTWORK")
		f.tex:SetAllPoints()
		f:SetScript("OnEnter", function(self)
			local gm = GetGM()
			local name = gm and gm.GetNameForNode and gm:GetNameForNode(self.nodeType, self.nodeID)
			if name then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(name)
				GameTooltip:Show()
			end
		end)
		f:SetScript("OnLeave", function() GameTooltip:Hide() end)
		-- let drags / wheel fall through to the map
		-- (these calls are refused in combat; then the pin is simply not hoverable)
		local ok = f.SetPropagateMouseClicks and pcall(f.SetPropagateMouseClicks, f, true)
		if not ok then f:EnableMouse(false); f.smCanMouse = false end
		f:EnableMouseWheel(false)
		gmPool[i] = f
	end
	return f
end

local function LayoutGM()
	local cur, px, py, z, overlay = ns.GetView()
	local n = 0
	if cur and DB.showNodes and #gmNodes > 0 and z >= ns.FitZoom() * PIN_ZOOM_REL then
		local gm = GetGM()
		local prof = gm and gm.db and gm.db.profile
		local size, alpha = 12 * (prof and prof.scale or 1), prof and prof.alpha or 1
		local vw, vh = viewport:GetSize()
		local cw, ch = cur.W * z, cur.H * z
		for i = 1, #gmNodes do
			local nd = gmNodes[i]
			local x, y = px + nd[1] * cw, py + nd[2] * ch
			if x >= 0 and y >= 0 and x <= vw and y <= vh then
				n = n + 1
				local f = GMPin(n)
				f.nodeType, f.nodeID = nd[4], nd[5]
				PinMouse(f, overlay)
				f.tex:SetTexture(nd[3])
				f:SetSize(size, size)
				f:SetAlpha(alpha)
				f:ClearAllPoints()
				f:SetPoint("CENTER", ext, "TOPLEFT", x, -y)
				f:Show()
				if n >= GM_MAX then break end
			end
		end
	end
	for i = n + 1, #gmPool do gmPool[i]:Hide() end
end

---------------------------------------------------------------------------
-- Markers: cities (click to open the city map) and dungeon entrances from
-- ForeverDungeonJournal (click to open the journal on that dungeon's map).
---------------------------------------------------------------------------
local mk = CreateFrame("Frame", nil, viewport)
mk:SetAllPoints()
mk:SetFrameLevel(viewport:GetFrameLevel() + 470)
local markers, mkRoot, mkPool = {}, nil, {}
local hasDungeonAtlas = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("Dungeon") and true or false

local function Journal()
	local fdj = _G.ForeverDungeonJournal_NS
	return type(fdj) == "table" and type(fdj.DB) == "table" and fdj or nil
end

local function OpenDungeon(name)
	local fdj = Journal()
	if not fdj then return end
	local journal = _G.ForeverDungeonJournalFrame
	if fdj.ToggleJournal and not (journal and journal:IsShown()) then pcall(fdj.ToggleJournal) end
	if fdj.IsDungeonLocked and fdj.IsDungeonLocked(name) then return end
	if fdj.OpenDungeonMap then pcall(fdj.OpenDungeonMap, name) end
end

-- where a zone-relative point sits on the map being shown
local function RectOn(cur, mapID)
	if mapID == cur.id then return 0, 1, 0, 1 end
	if cur.parent then return end
	for _, list in ipairs({ cur.zones, cur.cities }) do
		for _, zn in ipairs(list) do
			if zn.id == mapID then return zn.minX, zn.maxX, zn.minY, zn.maxY end
		end
	end
	local a, b, c, d = C_Map.GetMapRectOnMap(mapID, cur.id)
	if a and b > a and d > c and a > -0.5 and b < 1.5 then return a, b, c, d end
end

-- Dungeon entrances: from ForeverDungeonJournal when it is installed (then a
-- click opens its map), otherwise from the built-in list (tooltip only).
local function DungeonList()
	local list = {}
	local fdj = Journal()
	if fdj then
		for name, entry in pairs(fdj.DB) do
			local e = type(entry) == "table" and entry.entrance
			if type(e) == "table" and e.mapID and e.x and e.y then
				list[#list + 1] = { name = name, e = e,
					openable = not (entry.previewOnly and not (fdj.DUNGEON_MAPS and fdj.DUNGEON_MAPS[name])) }
			end
		end
	end
	if #list == 0 and ns.Dungeons then
		local horde = UnitFactionGroup("player") == "Horde"
		for _, d in ipairs(ns.Dungeons) do
			local detail = (horde and d.detailHorde) or (not horde and d.detailAlliance) or d.detail
			list[#list + 1] = { name = d.name, openable = false,
				e = { mapID = d.mapID, x = d.x, y = d.y, detail = detail ~= "" and detail or nil } }
		end
	end
	return list
end

local function BuildMarkers()
	wipe(markers)
	local cur = ns.GetView()
	mkRoot = cur and cur.id
	if not cur then return end
	for _, c in ipairs(cur.cities) do
		markers[#markers + 1] = { u = (c.minX + c.maxX) / 2, v = (c.minY + c.maxY) / 2, city = c.id, name = c.name }
	end
	if DB.showDungeons then
		for _, d in ipairs(DungeonList()) do
			local a, b, c, e2 = RectOn(cur, d.e.mapID)
			if a then
				markers[#markers + 1] = { u = a + d.e.x * (b - a), v = c + d.e.y * (e2 - c),
					dungeon = d.name, e = d.e, openable = d.openable }
			end
		end
	end
	table.sort(markers, function(x, y) return (x.dungeon or x.name) < (y.dungeon or y.name) end)
end

local function MarkerButton(i)
	local b = mkPool[i]
	if b then return b end
	b = CreateFrame("Button", nil, mk)
	b.tex = b:CreateTexture(nil, "ARTWORK")
	b.tex:SetAllPoints()
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
	hl:SetBlendMode("ADD")
	b:RegisterForClicks("LeftButtonUp")
	b:SetScript("OnEnter", function(self)
		local m = self.m
		if not m then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if m.city then
			GameTooltip:SetText(m.name)
			GameTooltip:AddLine("Click to open the city map", 0.53, 0.8, 1)
		else
			GameTooltip:SetText(m.dungeon)
			if m.e.label and m.e.label ~= m.dungeon then GameTooltip:AddLine(m.e.label, 1, 1, 1) end
			if m.e.detail then GameTooltip:AddLine(m.e.detail, 0.8, 0.8, 0.8, true) end
			local own = ns.DungeonMaps and ns.DungeonMaps[m.dungeon] or (not ns.DungeonMaps and ns.HasDungeonMaps())
			if m.openable then
				GameTooltip:AddLine("Click to open in the Dungeon Journal", 0.53, 0.8, 1)
				if own then GameTooltip:AddLine("Shift-click for the built-in dungeon map", 0.53, 0.8, 1) end
			elseif own then
				GameTooltip:AddLine("Click to open the dungeon map", 0.53, 0.8, 1)
			end
		end
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	b:SetScript("OnClick", function(self)
		local m = self.m
		if not m then return end
		GameTooltip:Hide()
		if m.city then
			ns.OpenDetail(m.city)
		elseif m.openable and not IsShiftKeyDown() then
			OpenDungeon(m.dungeon)
		elseif not ns.OpenDungeonMap(m.dungeon) and ns.HasDungeonMaps() then
			ns.Print("no map for " .. m.dungeon .. ".")
		end
	end)
	mkPool[i] = b
	return b
end

local function LayoutMarkers()
	local cur, px, py, z, overlay = ns.GetView()
	local n = 0
	if cur then
		local vw, vh = viewport:GetSize()
		local cw, ch = cur.W * z, cur.H * z
		local size = z < ns.FitZoom() * PIN_ZOOM_REL and 15 or 20
		local placed = {}
		for i = 1, #markers do
			local m = markers[i]
			local x, y = px + m.u * cw, py + m.v * ch
			if x >= 0 and y >= 0 and x <= vw and y <= vh then
				-- entrances sharing a spot (e.g. dungeon wings) are fanned out in a row
				local tries = 0
				repeat
					local clash = false
					for _, q in ipairs(placed) do
						if abs(q[1] - x) < size * 0.8 and abs(q[2] - y) < size * 0.8 then clash = true; break end
					end
					if clash then x = x + size * 0.9; tries = tries + 1 end
				until not clash or tries > 8
				placed[#placed + 1] = { x, y }
				n = n + 1
				local b = MarkerButton(n)
				if b.m ~= m then
					b.m = m
					if m.city then
						b.tex:SetTexture("Interface\\WorldMap\\WorldMap-MagnifyingGlass")
						b.tex:SetTexCoord(0, 1, 0, 1)
					elseif hasDungeonAtlas then
						b.tex:SetTexCoord(0, 1, 0, 1)
						b.tex:SetAtlas("Dungeon")
					else
						b.tex:SetTexture("Interface\\Icons\\INV_Misc_Key_03")
						b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
					end
				end
				PinMouse(b, overlay)
				b:SetSize(size, size)
				b:ClearAllPoints()
				b:SetPoint("CENTER", mk, "TOPLEFT", x, -y)
				b:Show()
			end
		end
	end
	for i = n + 1, #mkPool do mkPool[i]:Hide(); mkPool[i].m = nil end
end

---------------------------------------------------------------------------
-- Built-in quest pins from the game's own quest log, for when no quest addon
-- is drawing them (skipped while Questie is loaded, to avoid doubles).
---------------------------------------------------------------------------
local bq, bqRoot, bqPool = {}, nil, {}

local function BuildBQ()
	wipe(bq)
	local cur = ns.GetView()
	bqRoot = cur and cur.id
	Libs()
	if not (cur and DB.showQuests and not sources.questie and C_QuestLog and C_QuestLog.GetQuestsOnMap) then return end
	local seen = {}
	local function add(mapID, a, b, c, d)
		local ok, list = pcall(C_QuestLog.GetQuestsOnMap, mapID)
		if not ok or type(list) ~= "table" then return end
		for _, q in ipairs(list) do
			if q.questID and q.x and q.y and not seen[q.questID] then
				seen[q.questID] = true
				bq[#bq + 1] = { u = a + q.x * (b - a), v = c + q.y * (d - c), id = q.questID }
			end
		end
	end
	if #cur.zones == 0 and #cur.cities == 0 then
		add(cur.id, 0, 1, 0, 1)
	else
		for _, list in ipairs({ cur.cities, cur.zones }) do
			for _, zn in ipairs(list) do add(zn.id, zn.minX, zn.maxX, zn.minY, zn.maxY) end
		end
	end
end

local function QuestTitle(id)
	if C_QuestLog.GetTitleForQuestID then
		local t = C_QuestLog.GetTitleForQuestID(id)
		if t then return t end
	end
	if C_QuestLog.GetQuestInfo then
		local t = C_QuestLog.GetQuestInfo(id)
		if type(t) == "string" then return t end
	end
	return "Quest " .. id
end

local function QuestDone(id)
	if C_QuestLog.IsComplete then return C_QuestLog.IsComplete(id) end
	if IsQuestComplete then return IsQuestComplete(id) end
end

local function BQPin(i)
	local f = bqPool[i]
	if not f then
		f = CreateFrame("Frame", nil, ext)
		f.tex = f:CreateTexture(nil, "ARTWORK")
		f.tex:SetAllPoints()
		f:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(QuestTitle(self.id))
			local ok, objs = pcall(C_QuestLog.GetQuestObjectives, self.id)
			if ok and type(objs) == "table" then
				for _, o in ipairs(objs) do
					if o.text and o.text ~= "" then
						if o.finished then GameTooltip:AddLine(o.text, 0.5, 0.5, 0.5) else GameTooltip:AddLine(o.text, 1, 1, 1) end
					end
				end
			end
			if QuestDone(self.id) then GameTooltip:AddLine(QUEST_WATCH_QUEST_READY or "Ready for turn-in", 0.2, 1, 0.2) end
			GameTooltip:Show()
		end)
		f:SetScript("OnLeave", function() GameTooltip:Hide() end)
		local ok = f.SetPropagateMouseClicks and pcall(f.SetPropagateMouseClicks, f, true)
		if not ok then f:EnableMouse(false); f.smCanMouse = false end
		f:EnableMouseWheel(false)
		bqPool[i] = f
	end
	return f
end

local function LayoutBQ()
	local cur, px, py, z, overlay = ns.GetView()
	local n = 0
	if cur and #bq > 0 then
		local vw, vh = viewport:GetSize()
		local cw, ch = cur.W * z, cur.H * z
		for i = 1, #bq do
			local q = bq[i]
			local x, y = px + q.u * cw, py + q.v * ch
			if x >= 0 and y >= 0 and x <= vw and y <= vh then
				n = n + 1
				local f = BQPin(n)
				f.id = q.id
				PinMouse(f, overlay)
				f.tex:SetTexture(QuestDone(q.id) and "Interface\\GossipFrame\\ActiveQuestIcon" or "Interface\\GossipFrame\\IncompleteQuestIcon")
				f:SetSize(18, 18)
				f:ClearAllPoints()
				f:SetPoint("CENTER", ext, "TOPLEFT", x, -y)
				f:Show()
			end
		end
	end
	for i = n + 1, #bqPool do bqPool[i]:Hide() end
end

-- Where a quest is on the current map: {u, v} pairs, from Questie's pins when
-- it is loaded, else from the game's own quest positions.
function ns.QuestSpots(id)
	local out = {}
	if not id then return out end
	for icon, rec in pairs(borrowed) do
		local d = icon.data
		if type(d) == "table" and d.Id == id then out[#out + 1] = { rec[1], rec[2] } end
	end
	if #out == 0 then
		if #bq == 0 then BuildBQ() end
		for _, q in ipairs(bq) do
			if q.id == id then out[#out + 1] = { q.u, q.v } end
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Graveyards / spirit healers: from the game's own graveyard list, plus the
-- spirit healer positions in Questie's database when Questie is loaded.
---------------------------------------------------------------------------
local gy, gyRoot, gyPool = {}, nil, {}
local GY_ICON = "Interface\\Minimap\\POIIcons"
-- Zones new to this game version that no database covers. Zone-map fractions.
-- Positions as published by a guide and by the SpiritSpawn addon's data.
local GY_BUILTIN = {
	{ map = 2482, x = 0.856, y = 0.688 }, -- Mount Hyjal
	{ map = 2482, x = 0.812, y = 0.405 },
	{ map = 2482, x = 0.095, y = 0.470 },
	{ map = 2548, x = 0.608, y = 0.456 }, -- Riverglades
	{ map = 2548, x = 0.620, y = 0.835 },
	{ map = 2548, x = 0.759, y = 0.545 },
}

local function BuildGY()
	wipe(gy)
	local cur = ns.GetView()
	gyRoot = cur and cur.id
	if not (cur and DB and DB.showGraves ~= false) then return end
	local function push(u, v, name, tex)
		if not (u and v and u >= 0 and u <= 1 and v >= 0 and v <= 1) then return end
		for _, g in ipairs(gy) do -- the same graveyard from both sources
			if math.abs(g.u - u) * cur.W < cur.W * 0.006 and math.abs(g.v - v) * cur.H < cur.H * 0.009 then
				g.name = g.name or name
				return
			end
		end
		gy[#gy + 1] = { u = u, v = v, name = name, tex = tex }
	end
	-- 1) the game's graveyard list for every zone on this map
	if C_DeathInfo and C_DeathInfo.GetGraveyardsForMap then
		local function add(mapID, a, b, c, d)
			local ok, list = pcall(C_DeathInfo.GetGraveyardsForMap, mapID)
			if not ok or type(list) ~= "table" then return end
			for _, g in ipairs(list) do
				local p = g.position
				if type(p) == "table" and p.x and p.y then
					push(a + p.x * (b - a), c + p.y * (d - c), g.name ~= "" and g.name or nil, g.textureIndex)
				end
			end
		end
		if #cur.zones == 0 and #cur.cities == 0 then
			add(cur.id, 0, 1, 0, 1)
		else
			for _, list in ipairs({ cur.cities, cur.zones }) do
				for _, zn in ipairs(list) do add(zn.id, zn.minX, zn.maxX, zn.minY, zn.maxY) end
			end
		end
	end
	-- 2) spirit healers known to Questie
	if type(QuestieLoader) == "table" and QuestieLoader.ImportModule then
		local ok1, QDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
		local ok2, ZDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "ZoneDB")
		if ok1 and ok2 and type(QDB) == "table" and type(ZDB) == "table" and QDB.QueryNPCSingle and ZDB.GetUiMapIdByAreaId then
			local ids = { 6491 }
			local tf = type(Questie) == "table" and Questie.db and Questie.db.char and Questie.db.char.townsfolk
			if type(tf) == "table" and type(tf["Spirit Healer"]) == "table" and #tf["Spirit Healer"] > 0 then ids = tf["Spirit Healer"] end
			local rects = {}
			for _, npc in ipairs(ids) do
				local ok, spawns = pcall(QDB.QueryNPCSingle, npc, "spawns")
				if ok and type(spawns) == "table" then
					for area, pts in pairs(spawns) do
						local r = rects[area]
						if r == nil then
							r = false
							local ok3, mapID = pcall(ZDB.GetUiMapIdByAreaId, ZDB, area)
							if ok3 and type(mapID) == "number" then
								local a, b, c, d = RectOn(cur, mapID)
								if a then r = { a, b, c, d } end
							end
							rects[area] = r
						end
						if r and type(pts) == "table" then
							for _, pt in ipairs(pts) do
								local x, y = pt[1], pt[2]
								if type(x) == "number" and type(y) == "number" and x >= 0 and y >= 0 then
									push(r[1] + x / 100 * (r[2] - r[1]), r[3] + y / 100 * (r[4] - r[3]))
								end
							end
						end
					end
				end
			end
		end
	end
	-- 3) the built-in list for zones no database covers
	for _, g in ipairs(GY_BUILTIN) do
		local a, b, c, d = RectOn(cur, g.map)
		if a then push(a + g.x * (b - a), c + g.y * (d - c), g.name) end
	end
end

local function GYPin(i)
	local f = gyPool[i]
	if not f then
		f = CreateFrame("Frame", nil, ext)
		f.tex = f:CreateTexture(nil, "ARTWORK")
		f.tex:SetAllPoints()
		f:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.name or "Graveyard")
			GameTooltip:AddLine(self.name and "Graveyard - Spirit Healer" or "Spirit Healer", 0.7, 0.85, 1)
			GameTooltip:Show()
		end)
		f:SetScript("OnLeave", function() GameTooltip:Hide() end)
		local ok = f.SetPropagateMouseClicks and pcall(f.SetPropagateMouseClicks, f, true)
		if not ok then f:EnableMouse(false); f.smCanMouse = false end
		f:EnableMouseWheel(false)
		gyPool[i] = f
	end
	return f
end

local function GYTexture(tex, index)
	local fn = (C_Minimap and C_Minimap.GetPOITextureCoords) or GetPOITextureCoords
	local ok, l, r, t, b
	if fn then ok, l, r, t, b = pcall(fn, index or 8) end
	if ok and l and r and r > l then
		tex:SetTexture(GY_ICON)
		tex:SetTexCoord(l, r, t, b)
	else
		tex:SetTexture("Interface\\Icons\\INV_Misc_Bone_HumanSkull_01")
		tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	end
end

local function LayoutGY()
	local cur, px, py, z, overlay = ns.GetView()
	local n = 0
	-- on a continent or the world they only show once zoomed in on a zone
	local close = cur and ((#cur.zones == 0 and #cur.cities == 0) or z >= ns.FitZoom() * (cur.world and 5 or 2.4))
	if cur and close and #gy > 0 then
		local vw, vh = viewport:GetSize()
		local cw, ch = cur.W * z, cur.H * z
		for i = 1, #gy do
			local g = gy[i]
			local x, y = px + g.u * cw, py + g.v * ch
			if x >= 0 and y >= 0 and x <= vw and y <= vh then
				n = n + 1
				local f = GYPin(n)
				f.name = g.name
				PinMouse(f, overlay)
				GYTexture(f.tex, g.tex)
				f:SetSize(18, 18)
				f:ClearAllPoints()
				f:SetPoint("CENTER", ext, "TOPLEFT", x, -y)
				f:Show()
			end
		end
	end
	for i = n + 1, #gyPool do gyPool[i]:Hide() end
end

---------------------------------------------------------------------------
-- Refresh plumbing
---------------------------------------------------------------------------
function ns.OnApply()
	local cur, _, _, _, overlay = ns.GetView()
	-- in the see-through overlay the pins are a little see-through too
	local a = overlay and min(1, (DB.oalpha or 0.45) + 0.35) or 1
	ext:SetAlpha(a); mk:SetAlpha(a)
	if cur and cur.id ~= gmRoot then BuildGM() end
	if cur and cur.id ~= mkRoot then BuildMarkers() end
	if cur and cur.id ~= bqRoot then BuildBQ() end
	if cur and cur.id ~= gyRoot then BuildGY() end
	LayoutHBD()
	LayoutGM()
	LayoutMarkers()
	LayoutBQ()
	LayoutGY()
	if ns.LayoutPings then ns.LayoutPings() end
end

local ticker, sinceGM, sinceBQ, sinceGY = 0, 0, 0, 0
local driver = CreateFrame("Frame", nil, Map)
driver:SetScript("OnUpdate", function(_, elapsed)
	UpdateHover()
	ticker = ticker + elapsed
	if ticker < 1 then return end
	sinceGM = sinceGM + ticker
	sinceBQ = sinceBQ + ticker
	ticker = 0
	RefreshHBD()
	if sinceGM > 15 then sinceGM = 0; BuildGM(); LayoutGM() end
	if sinceBQ > 4 then sinceBQ = 0; BuildBQ(); LayoutBQ() end
	sinceGY = sinceGY + 1
	if sinceGY > 20 then sinceGY = 0; BuildGY(); LayoutGY() end -- picks up Questie's data once it has loaded
end)
Map:HookScript("OnShow", function() ticker = 1; gmRoot = nil; mkRoot = nil; bqRoot = nil; gyRoot = nil end)
Map:HookScript("OnHide", function()
	SetHover(nil)
	for icon in pairs(borrowed) do Release(icon) end
	-- have the default map re-place the pins we borrowed next time it opens
	for _, src in pairs(sources) do
		local prov = src.pins.worldmapProvider
		if prov and prov.forceUpdate ~= nil then prov.forceUpdate = true end
	end
end)

---------------------------------------------------------------------------
-- Replace the default world map
---------------------------------------------------------------------------
local bypass = false
-- On this client the quest log is the quest panel of the default map window, so
-- opening the quest log shows WorldMapFrame too. Those opens go to our own
-- quest panel instead (and to a specific quest when one was asked for).
local questAt, questWant = -10, nil
local function QuestIntent(id)
	if WorldMapFrame and WorldMapFrame:IsShown() then
		questAt, questWant = GetTime(), type(id) == "number" and id or nil
	end
end

local function HookWorldMap()
	if not WorldMapFrame or WorldMapFrame.seamlessHooked then return end
	WorldMapFrame.seamlessHooked = true
	for _, fn in ipairs({ "ToggleQuestLog", "OpenQuestLog", "QuestMapFrame_OpenToQuestDetails", "QuestMapFrame_ShowQuestDetails" }) do
		if type(_G[fn]) == "function" then
			local details = fn:find("Details") ~= nil
			hooksecurefunc(fn, function(a) QuestIntent(details and a or nil) end)
		end
	end
	if type(WorldMapFrame.HandleUserActionToggleQuestLog) == "function" then
		hooksecurefunc(WorldMapFrame, "HandleUserActionToggleQuestLog", function() QuestIntent() end)
	end
	WorldMapFrame:HookScript("OnShow", function(self)
		if bypass then return end
		self:SetAlpha(0) -- no flash while we swap
		C_Timer.After(0, function()
			if GetTime() - questAt < 0.5 and ns.ShowQuestPanel then -- opened as the quest log
				local id = questWant
				questAt, questWant = -10, nil
				if not pcall(HideUIPanel, self) or self:IsShown() then self:Hide() end
				self:SetAlpha(1)
				local _, _, _, _, ov = ns.GetView()
				if Map:IsShown() and not ov and not id and ns.QuestPanelShown() then
					Map:Hide() -- the quest log key toggles
				else
					if ov or not Map:IsShown() then SeamlessMap_Toggle() end
					ns.ShowQuestPanel(id)
				end
				return
			end
			local mapID = self:GetMapID()
			if not pcall(HideUIPanel, self) or self:IsShown() then self:Hide() end
			self:SetAlpha(1)
			local _, _, _, _, overlay = ns.GetView()
			if Map:IsShown() and not overlay then
				Map:Hide()
			else
				if overlay or not Map:IsShown() then SeamlessMap_Toggle() end
				-- another addon asked for a specific zone ("show on map")
				if mapID and mapID ~= C_Map.GetBestMapForUnit("player") then
					if ns.SetFollow then ns.SetFollow(false) end
					ns.FocusZone(mapID)
				end
			end
		end)
	end)
	WorldMapFrame:HookScript("OnHide", function() bypass = false end)
end

function ns.OpenBlizzardMap()
	bypass = true
	ToggleWorldMap()
end

---------------------------------------------------------------------------
-- Slash commands handled here
---------------------------------------------------------------------------
function ns.Slash(cmd)
	if cmd == "blizz" or cmd == "default" then
		ns.OpenBlizzardMap()
		return true
	end
	if cmd == "config" or cmd == "options" then
		ns.OpenOptions()
		return true
	end
	if cmd == "graves" or cmd == "graveyards" then
		DB.showGraves = DB.showGraves == false
		ns.Print("graveyards and spirit healers " .. (DB.showGraves and "shown." or "hidden."))
		BuildGY(); LayoutGY()
		return true
	end
	if cmd == "pings" or cmd == "ping" then
		DB.showPings = DB.showPings == false
		ns.Print("group pings " .. (DB.showPings and "on (Alt-click the map to ping)." or "off."))
		if ns.PingsChanged then ns.PingsChanged() end
		return true
	end
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
function ns.OnLoaded(db)
	DB = db
	DB.replace = nil -- Seamless Map always stands in for the world map now (/smap blizz opens the original)
	DB.showPins = true
	DB.showNodes = true
	DB.showDungeons = true
	DB.showQuests = true
	HookWorldMap()
end

local late = CreateFrame("Frame")
late:RegisterEvent("ADDON_LOADED")
late:SetScript("OnEvent", function(_, _, name)
	if name == "Blizzard_WorldMap" and DB then HookWorldMap() end
end)

---------------------------------------------------------------------------
-- Options panel (game menu > Options > AddOns): the same switches as the
-- /smap commands
---------------------------------------------------------------------------
local function BuildOptions()
	local p = CreateFrame("Frame", "SeamlessMapOptions", UIParent)
	p.name = "Seamless Map"
	local title = p:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Seamless Map")
	local sub = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	sub:SetText("These are the same switches as the /smap chat commands.")

	local checks, y = {}, -70
	local function Check(label, tip, get, set)
		local c = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
		c:SetSize(26, 26)
		c:SetPoint("TOPLEFT", 14, y)
		local t = c:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		t:SetPoint("LEFT", c, "RIGHT", 4, 1)
		t:SetText(label)
		local d = p:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		d:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -2)
		d:SetText(tip)
		c:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
		c.get = get
		checks[#checks + 1] = c
		y = y - 46
	end
	local function Button(label, tip, fn)
		local b = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
		b:SetSize(170, 24)
		b:SetPoint("TOPLEFT", 18, y)
		b:SetText(label)
		b:SetScript("OnClick", fn)
		local d = p:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
		d:SetPoint("LEFT", b, "RIGHT", 10, 0)
		d:SetText(tip)
		y = y - 34
	end

	Check("Show graveyards and spirit healers", "Markers appear once you zoom in on a zone.  (/smap graves)",
		function() return DB.showGraves ~= false end,
		function(on) DB.showGraves = on; BuildGY(); LayoutGY() end)
	Check("Follow my character", "Keeps the map centred on you while you move.",
		function() return DB.follow and true or false end,
		function(on) ns.SetFollow(on) end)
	local function PingCheck(key, label, tip)
		Check(label, tip, function() return DB[key] ~= false end,
			function(on) DB[key] = on; if ns.PingsChanged then ns.PingsChanged() end end)
	end
	PingCheck("showPings", "Group pings",
		"Alt-click the map to ping your party or raid; hold Alt and drag to pick Attack, Warning, On my way or Assist.  (/smap pings)")
	PingCheck("pingMinimap", "Show pings on the minimap", "Pings on your continent also appear on the minimap, or at its edge.")
	PingCheck("pingSound", "Play a sound for pings", "")
	PingCheck("pingChat", "Write pings in chat", "Who pinged, what kind, and where.")
	PingCheck("pingLeaders", "In raids, only show pings from the leader and assistants",
		"Untick to see pings from everyone in the raid.")
	y = y - 10
	Button("Open or close the map", "/smap", function() if SeamlessMap_Toggle then SeamlessMap_Toggle() end end)
	Button("Open the original map", "/smap blizz", function() ns.OpenBlizzardMap() end)
	Button("Reset the map window", "Size and position back to default.  (/smap reset)", function()
		local fn = SlashCmdList and SlashCmdList["SEAMLESSMAP"]
		if fn then fn("reset") end
	end)

	local function Sync()
		if not DB then return end
		for _, c in ipairs(checks) do c:SetChecked(c.get()) end
	end
	p:SetScript("OnShow", Sync)
	p.refresh = Sync

	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local cat = Settings.RegisterCanvasLayoutCategory(p, p.name)
		Settings.RegisterAddOnCategory(cat)
		ns.optionsCategory = cat
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(p)
	end
	ns.optionsPanel = p
end

function ns.OpenOptions()
	local cat, p = ns.optionsCategory, ns.optionsPanel
	if cat and Settings and Settings.OpenToCategory then
		pcall(Settings.OpenToCategory, cat.GetID and cat:GetID() or cat.ID)
	elseif p and InterfaceOptionsFrame_OpenToCategory then
		InterfaceOptionsFrame_OpenToCategory(p); InterfaceOptionsFrame_OpenToCategory(p)
	end
end

do
	local ok, err = pcall(BuildOptions)
	if not ok then ns.optionsErr = err end
end
