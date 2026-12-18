-- Seamless Map: one draggable, zoomable canvas per continent with every zone's
-- detail art stitched in at its real position.
local ADDON, ns = ...

BINDING_HEADER_SEAMLESSMAP = "Seamless Map"
BINDING_NAME_SEAMLESSMAP_TOGGLE = "Toggle Seamless Map"

local TILE = 256
local MAX_NATIVE = 1.5       -- max zoom: 1.5x the zone art's native resolution
local LABEL_ZOOM_REL = 6     -- hide zone labels past this zoom
local WHEEL_STEP = 1.2
local LABEL_NUDGES = { {0, 0}, {0, -2.2}, {0, 2.2}, {0, -4.4}, {0, 4.4}, {-1, -2.2}, {1, 2.2}, {-1, 2.2}, {1, -2.2} }
local WORLD_MAP = 947
local OVERLAY_DEFAULT_NATIVE = 1 -- overlay starts at the zone art's native resolution
local OVERLAY_ALPHA = 0.45

BINDING_NAME_SEAMLESSMAP_OVERLAY = "Toggle Overlay Map (Diablo style)"
BINDING_NAME_SEAMLESSMAP_OZOOMIN = "Overlay Map Zoom In"
BINDING_NAME_SEAMLESSMAP_OZOOMOUT = "Overlay Map Zoom Out"

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local DB
local PlayerPos, AddWorldSubs
local roots = {}        -- [mapID] = built canvas info
local cur               -- current root info
local dragging
local OVERLAY_ENABLED = false -- the overlay is being reworked; nothing can switch it on
local overlay = false   -- Diablo-style mode: transparent, click-through, fullscreen

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local Map = CreateFrame("Frame", "SeamlessMapFrame", UIParent, "BackdropTemplate")
Map:Hide()
Map:SetSize(900, 620)
Map:SetPoint("CENTER")
Map:SetFrameStrata("HIGH")
Map:SetToplevel(true)
Map:SetClampedToScreen(true)
Map:SetMovable(true)
Map:SetResizable(true)
if Map.SetResizeBounds then Map:SetResizeBounds(420, 300) else Map:SetMinResize(420, 300) end
Map:EnableMouse(true)
Map:SetBackdrop({
	bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
Map:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
Map:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
tinsert(UISpecialFrames, "SeamlessMapFrame")

-- Title bar (drag to move)
local titleBar = CreateFrame("Frame", nil, Map)
titleBar:SetPoint("TOPLEFT", 4, -4)
titleBar:SetPoint("TOPRIGHT", -4, -4)
titleBar:SetHeight(24)
titleBar:EnableMouse(true)
titleBar:RegisterForDrag("LeftButton")
titleBar:SetScript("OnDragStart", function() Map:StartMoving() end)
titleBar:SetScript("OnDragStop", function()
	Map:StopMovingOrSizing()
	local p, _, rp, x, y = Map:GetPoint()
	DB.point = { p, rp, x, y }
end)

local title = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("LEFT", 6, 0)
title:SetText("Seamless Map")

local close = CreateFrame("Button", nil, Map, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", 1, 1)

local contBtn = CreateFrame("Button", nil, titleBar, "UIPanelButtonTemplate")
contBtn:SetSize(150, 20)
contBtn:SetPoint("LEFT", title, "RIGHT", 14, 0)

local centerBtn = CreateFrame("Button", nil, titleBar, "UIPanelButtonTemplate")
centerBtn:SetSize(70, 20)
centerBtn:SetPoint("LEFT", contBtn, "RIGHT", 6, 0)
centerBtn:SetText("Find me")

local followCheck = CreateFrame("CheckButton", nil, titleBar, "UICheckButtonTemplate")
followCheck:SetSize(22, 22)
followCheck:SetPoint("LEFT", centerBtn, "RIGHT", 8, 0)
local followLabel = titleBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
followLabel:SetPoint("LEFT", followCheck, "RIGHT", 0, 1)
followLabel:SetText("Follow")

-- Viewport (clips the canvas)
local viewport = CreateFrame("Frame", nil, Map)
viewport:SetPoint("TOPLEFT", 6, -30)
viewport:SetPoint("BOTTOMRIGHT", -6, 22)
viewport:SetClipsChildren(true)
viewport:EnableMouse(true)
viewport:EnableMouseWheel(true)
local vbg = viewport:CreateTexture(nil, "BACKGROUND")
vbg:SetAllPoints()
vbg:SetColorTexture(0.11, 0.16, 0.22, 1) -- sea-ish fill outside the art

-- Pins sit above the canvas and are NOT scaled with it
local pins = CreateFrame("Frame", nil, viewport)
pins:SetAllPoints()
pins:SetFrameLevel(viewport:GetFrameLevel() + 500) -- above every zone frame

-- Big continent name, shown when zoomed out in the window
local contTitle = pins:CreateFontString(nil, "OVERLAY")
contTitle:SetFont(STANDARD_TEXT_FONT, 26, "THICKOUTLINE")
contTitle:SetTextColor(1, 0.82, 0)
contTitle:SetPoint("TOP", 0, -10)

local footerLeft = Map:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
footerLeft:SetPoint("BOTTOMLEFT", 10, 7)
footerLeft:SetJustifyH("LEFT")
local footerRight = Map:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
footerRight:SetPoint("BOTTOMRIGHT", -24, 7)
footerRight:SetText("Wheel: zoom   Drag: pan   Right-click: zoom out   Alt-click: ping")

-- Resize grip
local grip = CreateFrame("Button", nil, Map)
grip:SetSize(16, 16)
grip:SetPoint("BOTTOMRIGHT", -3, 3)
grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
grip:SetScript("OnMouseDown", function() Map:StartSizing("BOTTOMRIGHT") end)
grip:SetScript("OnMouseUp", function()
	Map:StopMovingOrSizing()
	DB.w, DB.h = Map:GetSize()
	local p, _, rp, x, y = Map:GetPoint()
	DB.point = { p, rp, x, y }
end)

-- Player / group pins
local arrow = pins:CreateTexture(nil, "OVERLAY", nil, 7)
arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
arrow:SetSize(40, 40)
arrow:Hide()
-- a gold ring under the arrow so it stands out from quest icons; it pulses in
-- from large when the map opens or "Find me" is pressed
local halo = pins:CreateTexture(nil, "OVERLAY", nil, 6)
halo:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
halo:SetBlendMode("ADD")
halo:SetVertexColor(1, 0.82, 0.2)
halo:Hide()
local pulseAt = -10
local PULSE_TIME, PULSE_BEATS = 2.4, 3

local groupPins = {}
local function GetGroupPin(i)
	local t = groupPins[i]
	if not t then
		t = pins:CreateTexture(nil, "OVERLAY", nil, 5)
		t:SetTexture("Interface\\WorldMap\\WorldMapPartyIcon")
		t:SetSize(14, 14)
		groupPins[i] = t
	end
	return t
end

---------------------------------------------------------------------------
-- Canvas building
---------------------------------------------------------------------------
local function ArtLayer(mapID)
	local layers = C_Map.GetMapArtLayers(mapID)
	return layers and layers[1]
end

-- Draw one overlay entry {w, h, offX, offY, fid...} for a zone whose 0..zoneW
-- space maps to canvas rect (zx, zy) with scale (sx, sy).
local function DrawOverlay(canvas, e, zx, zy, sx, sy, layer, mask)
	local w, h, ox, oy = e[1], e[2], e[3], e[4]
	local cols, rows = ceil(w / TILE), ceil(h / TILE)
	for j = 1, rows do
		local ph, fh = TILE, TILE
		if j == rows then
			ph = h % TILE; if ph == 0 then ph = TILE end
			fh = 16; while fh < ph do fh = fh * 2 end
		end
		for k = 1, cols do
			local pw, fw = TILE, TILE
			if k == cols then
				pw = w % TILE; if pw == 0 then pw = TILE end
				fw = 16; while fw < pw do fw = fw * 2 end
			end
			local fid = e[4 + (j - 1) * cols + k]
			if fid then
				local t = canvas:CreateTexture(nil, layer or "ARTWORK")
				t:SetTexture(fid, nil, nil, "TRILINEAR")
				t:SetTexCoord(0, pw / fw, 0, ph / fh)
				-- tiny overlap hides hairline seams between tiles when zoomed
				t:SetSize(pw * sx + 0.05, ph * sy + 0.05)
				t:SetPoint("TOPLEFT", canvas, "TOPLEFT",
					zx + (ox + TILE * (k - 1)) * sx, -(zy + (oy + TILE * (j - 1)) * sy))
				if mask then t:AddMaskTexture(mask) end
			end
		end
	end
end

-- All overlays for a zone: full static data, plus anything the client reports
-- as explored that the static data lacks.
local function ZoneOverlays(mapID)
	local list, seen = {}, {}
	for _, e in ipairs(ns.Overlays[mapID] or {}) do
		seen[e[1] .. ":" .. e[2] .. ":" .. e[3] .. ":" .. e[4]] = true
		list[#list + 1] = e
	end
	local explored = C_MapExplorationInfo and C_MapExplorationInfo.GetExploredMapTextures(mapID)
	for _, info in ipairs(explored or {}) do
		local key = info.textureWidth .. ":" .. info.textureHeight .. ":" .. info.offsetX .. ":" .. info.offsetY
		if not seen[key] and not info.isShownByMouseOver then
			seen[key] = true
			list[#list + 1] = { info.textureWidth, info.textureHeight, info.offsetX, info.offsetY, unpack(info.fileDataIDs) }
		end
	end
	return list
end

-- Player/unit position on the map being shown (nil on the built-in dungeon
-- maps, which are pictures rather than real game maps)
function PlayerPos(unit)
	if not cur or cur.virtual then return nil end
	if cur.world then
		for _, s in ipairs(cur.subs) do
			local p = C_Map.GetPlayerMapPosition(s.root.id, unit)
			if p and p.x and p.y and (p.x > 0 or p.y > 0) and p.x <= 1 and p.y <= 1 then
				return { x = s.minX + p.x * (s.maxX - s.minX), y = s.minY + p.y * (s.maxY - s.minY) }
			end
		end
	end
	return C_Map.GetPlayerMapPosition(cur.id, unit)
end

-- Built-in dungeon maps: root ids look like "dm:<dungeon name>:<floor>"
local function BuildDungeonRoot(rootID)
	local name, floorIdx = rootID:match("^dm:(.+):(%d+)$")
	floorIdx = tonumber(floorIdx)
	local def = name and ns.LoadDungeonMaps() and ns.DungeonMaps[name]
	local tiles = def and def.floors[floorIdx]
	if not tiles then return end
	local W, H = 1002, 668
	local canvas = CreateFrame("Frame", nil, viewport)
	canvas:SetSize(W, H)
	canvas:Hide()
	for i, file in ipairs(tiles) do
		local col, row = (i - 1) % 4, floor((i - 1) / 4)
		local x, y = col * TILE, row * TILE
		local w, h = min(TILE, W - x), min(TILE, H - y)
		if w > 0 and h > 0 then
			local t = canvas:CreateTexture(nil, "BACKGROUND")
			t:SetTexture("Interface\\AddOns\\SeamlessMap_Dungeons\\Dungeons\\" .. file .. ".blp", nil, nil, "TRILINEAR")
			t:SetTexCoord(0, w / TILE, 0, h / TILE)
			t:SetSize(w, h)
			t:SetPoint("TOPLEFT", x, -y)
		end
	end
	local r = { id = rootID, virtual = true, dungeon = name, floor = floorIdx, floors = #def.floors,
		name = #def.floors > 1 and ("%s (%d/%d)"):format(name, floorIdx, #def.floors) or name,
		canvas = canvas, W = W, H = H, zones = {}, cities = {}, nativeMed = 1, nativeMax = 1 }
	roots[rootID] = r
	return r
end

local BuildRoot

local function NewZoneLabel(text)
	local label = pins:CreateFontString(nil, "OVERLAY")
	label:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
	label:SetTextColor(1, 0.86, 0.45)
	label:SetText(text)
	label:Hide()
	return label
end

-- The world map holds the continents as sub-maps: each continent's finished
-- canvas (background, stitched zones) is placed on it at its world position.
function AddWorldSubs(r)
	r.world, r.subs = true, {}
	for _, c in ipairs(C_Map.GetMapChildrenInfo(WORLD_MAP, Enum.UIMapType.Continent, false) or {}) do
		local a, b, c0, d = C_Map.GetMapRectOnMap(c.mapID, WORLD_MAP)
		if a and b > a and d > c0 then
			local sub = roots[c.mapID] or BuildRoot(c.mapID)
			if sub then
				r.subs[#r.subs + 1] = { root = sub, minX = a, maxX = b, minY = c0, maxY = d }
				local k = sub.W / ((b - a) * r.W)
				for _, zn in ipairs(sub.zones) do
					r.zones[#r.zones + 1] = { id = zn.id, name = zn.name, label = NewZoneLabel(zn.name),
						minX = a + zn.minX * (b - a), maxX = a + zn.maxX * (b - a),
						minY = c0 + zn.minY * (d - c0), maxY = c0 + zn.maxY * (d - c0),
						area = zn.area * (b - a) * (d - c0), native = zn.native * k }
				end
				for _, ct in ipairs(sub.cities) do
					r.cities[#r.cities + 1] = { id = ct.id, name = ct.name,
						minX = a + ct.minX * (b - a), maxX = a + ct.maxX * (b - a),
						minY = c0 + ct.minY * (d - c0), maxY = c0 + ct.maxY * (d - c0) }
				end
			end
		end
	end
	table.sort(r.zones, function(x, y) return x.area > y.area end)
	local natives = {}
	for i, zn in ipairs(r.zones) do natives[i] = zn.native end
	table.sort(natives)
	r.nativeMed, r.nativeMax = natives[ceil(#natives / 2)] or 1, natives[#natives] or 1
end

-- Generated 512px tiles (Bake.lua): each covers `grid` map-art px; the last
-- row/column are cropped to the image's real size (pxw x pxh).
local function DrawTiles(parent, folder, id, d, u, sub, blend)
	local list, T = {}, 512
	for r = 0, d.rows - 1 do
		local hpx = min(T, d.pxh - r * T)
		for c = 0, d.cols - 1 do
			local wpx = min(T, (d.pxw or d.cols * T) - c * T)
			-- skipped tiles are unchanged from the game's own art, which shows through there
			if hpx > 0 and wpx > 0 and not (d.skip and d.skip[r * d.cols + c]) then
				local t = parent:CreateTexture(nil, "BACKGROUND", nil, sub)
				t:SetTexture("Interface\\AddOns\\SeamlessMap\\" .. folder .. "\\" .. id .. "_" .. r .. "_" .. c .. ".blp", nil, nil, "TRILINEAR")
				t:SetTexCoord(0, wpx / T, 0, hpx / T)
				t:SetSize(d.grid * u * wpx / T + 0.02, d.grid * u * hpx / T + 0.02)
				t:SetPoint("TOPLEFT", parent, "TOPLEFT", (d.x0 + c * d.grid) * u, -(d.y0 + r * d.grid) * u)
				if blend then t:SetBlendMode(blend) end
				list[#list + 1] = t
			end
		end
	end
	return list
end

-- Line-art twin of a continent canvas for the see-through overlay: glowing
-- coastline and zone borders, drawn additively so black is fully transparent.
local function EnsureLines(r)
	if r.lines == nil then
		local d = type(r.id) == "number" and ns.Lines and ns.Lines[r.id]
		if d then
			local f = CreateFrame("Frame", nil, viewport)
			f:SetSize(r.W, r.H)
			f:SetFrameLevel(r.canvas:GetFrameLevel())
			f:Hide()
			DrawTiles(f, "Lines", r.id, d, r.W / 1002, 1, "ADD")
			r.lines = f
		else
			r.lines = false
		end
	end
	return r.lines
end

-- Put the continents onto (or take them back off) the world canvas
local function AttachSubs(r, on)
	for _, s in ipairs(r.subs) do
		local sr = s.root
		local c = sr.canvas
		c:ClearAllPoints()
		if on then
			local sc = (s.maxX - s.minX) * r.W / sr.W
			c:SetParent(r.canvas)
			c:SetScale(sc)
			c:SetPoint("TOPLEFT", r.canvas, "TOPLEFT", s.minX * r.W / sc, -s.minY * r.H / sc)
			c:SetAlpha(1)
			c:Show()
		else
			c:SetParent(viewport)
			c:SetScale(1)
			c:SetPoint("TOPLEFT", viewport, "TOPLEFT")
			c:Hide()
		end
		for i, zf in ipairs(sr.zframes) do zf:SetFrameLevel(c:GetFrameLevel() + i) end
		for _, t in ipairs(sr.baseTex) do t:SetShown(not on) end
		if sr.worldMask then
			for _, t in ipairs(sr.bakeTex) do
				if on then t:AddMaskTexture(sr.worldMask) else t:RemoveMaskTexture(sr.worldMask) end
			end
		end
	end
end

function BuildRoot(rootID)
	if type(rootID) == "string" then return BuildDungeonRoot(rootID) end
	local info = C_Map.GetMapInfo(rootID)
	local L = ArtLayer(rootID)
	local W, H = L and L.layerWidth or 1002, L and L.layerHeight or 668
	local canvas = CreateFrame("Frame", nil, viewport)
	canvas:SetSize(W, H)
	canvas:Hide()
	local baseTex, bakeTex, zframes = {}, {}, {}

	-- Base continent art
	if L then
		local textures = C_Map.GetMapArtLayerTextures(rootID, 1) or {}
		local cols = ceil(W / L.tileWidth)
		for i, fid in ipairs(textures) do
			local col, row = (i - 1) % cols, floor((i - 1) / cols)
			local x, y = col * L.tileWidth, row * L.tileHeight
			local w, h = min(L.tileWidth, W - x), min(L.tileHeight, H - y)
			if w > 0 and h > 0 then
				local t = canvas:CreateTexture(nil, "BACKGROUND")
				t:SetTexture(fid, nil, nil, "TRILINEAR")
				t:SetTexCoord(0, w / L.tileWidth, 0, h / L.tileHeight)
				t:SetSize(w, h)
				t:SetPoint("TOPLEFT", x, -y)
				baseTex[#baseTex + 1] = t
			end
		end
	end

	-- Pre-baked cleaned background over the land: continent lettering removed,
	-- gaps between zones filled, and a softer copy of every zone so the live
	-- zones' faded edges blend into matching art. Live zones draw on top.
	local bake = ns.Bakes and ns.Bakes[rootID]
	if bake then bakeTex = DrawTiles(canvas, "Bake", rootID, bake, W / 1002, 1) end

	-- Root's own overlays (e.g. a standalone island zone used as a root)
	for _, e in ipairs(ZoneOverlays(rootID)) do
		local RL = ArtLayer(rootID)
		DrawOverlay(canvas, e, 0, 0, W / (RL and RL.layerWidth or W), H / (RL and RL.layerHeight or H), "BORDER")
	end

	-- Zones stitched in. Each zone gets its own frame: its own background art
	-- plus all its detail overlays, trimmed to the zone's real outline by a
	-- pre-baked mask (Masks\<mapID>.tga) that also fades out at the zone's
	-- rectangle edges. Bigger zones sit underneath smaller ones.
	local zones, cities = {}, {}
	for _, child in ipairs(C_Map.GetMapChildrenInfo(rootID, Enum.UIMapType.Zone, false) or {}) do
		local minX, maxX, minY, maxY = C_Map.GetMapRectOnMap(child.mapID, rootID)
		if minX and maxX > minX and maxY > minY then
			local overlays = ZoneOverlays(child.mapID)
			if #overlays == 0 then
				-- a city: no stitched art, opened as its own detail map instead
				if ArtLayer(child.mapID) then
					cities[#cities + 1] = { id = child.mapID, name = child.name,
						minX = minX, maxX = maxX, minY = minY, maxY = maxY }
				end
			else
				local ZL = ArtLayer(child.mapID)
				local zw = ZL and ZL.layerWidth or 1002
				local label = NewZoneLabel(child.name)
				zones[#zones + 1] = {
					id = child.mapID, name = child.name, label = label, overlays = overlays, layer = ZL,
					minX = minX, maxX = maxX, minY = minY, maxY = maxY,
					area = (maxX - minX) * (maxY - minY),
					native = zw / ((maxX - minX) * W), -- canvas scale where zone art is 1:1
				}
			end
		end
	end
	-- bigger zones underneath; the custom zones (ids 2000+) sit on top of the
	-- classic zones they overlap, so their own place names are not buried
	table.sort(zones, function(a, b)
		local ca, cb = a.id >= 2000, b.id >= 2000
		if ca ~= cb then return cb end
		return a.area > b.area
	end)

	for i, zn in ipairs(zones) do
		local ZL = zn.layer
		local zw, zh = ZL and ZL.layerWidth or 1002, ZL and ZL.layerHeight or 668
		local zx, zy = zn.minX * W, zn.minY * H
		local rw, rh = (zn.maxX - zn.minX) * W, (zn.maxY - zn.minY) * H
		local sx, sy = rw / zw, rh / zh
		local zf = CreateFrame("Frame", nil, canvas)
		zf:SetAllPoints(canvas)
		zf:SetFrameLevel(canvas:GetFrameLevel() + i)
		zframes[i] = zf

		local mask
		if ns.Masks[zn.id] then
			mask = zf:CreateMaskTexture()
			mask:SetTexture("Interface\\AddOns\\SeamlessMap\\Masks\\" .. zn.id .. ".tga",
				"CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
			mask:SetPoint("TOPLEFT", canvas, "TOPLEFT", zx, -zy)
			mask:SetSize(rw, rh)

			-- (holes between overlays show the pre-baked background underneath,
			-- which has the zone's own parchment with neighbour names removed)
		end
		for _, e in ipairs(zn.overlays) do
			DrawOverlay(zf, e, zx, zy, sx, sy, "ARTWORK", mask)
		end
		zn.overlays, zn.layer = nil, nil
	end

	local natives = {}
	for i, zn in ipairs(zones) do natives[i] = zn.native end
	table.sort(natives)
	local r = { nativeMed = natives[ceil(#natives / 2)] or 1, nativeMax = natives[#natives] or 1, id = rootID, name = info and info.name or tostring(rootID), canvas = canvas, W = W, H = H, zones = zones, cities = cities }
	-- detail maps (cities) remember the continent they belong to
	local parent = info and info.parentMapID and info.parentMapID ~= 0 and C_Map.GetMapInfo(info.parentMapID)
	if parent and parent.mapType > Enum.UIMapType.World then r.parent, r.parentName = parent.mapID, parent.name end
	r.baseTex, r.bakeTex, r.zframes = baseTex, bakeTex, zframes
	if bake and ns.WorldMasks and ns.WorldMasks[rootID] then
		-- on the world map only the land and the sea around it are shown, not
		-- the continent painting's parchment frame
		local wm = canvas:CreateMaskTexture()
		wm:SetTexture("Interface\\AddOns\\SeamlessMap\\Masks\\world_" .. rootID .. ".tga",
			"CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		wm:SetAllPoints(canvas)
		r.worldMask = wm
	end
	roots[rootID] = r
	if rootID == WORLD_MAP then AddWorldSubs(r) end
	return r
end

---------------------------------------------------------------------------
-- View math. View state per root: z (canvas scale), cu/cv (normalized center)
---------------------------------------------------------------------------
local px, py, z = 0, 0, 1

local function FitZoom()
	local vw, vh = viewport:GetSize()
	return min(vw / cur.W, vh / cur.H)
end

-- Physical screen pixels per viewport unit
local function PixelFactor()
	local _, ph = GetPhysicalScreenSize()
	return viewport:GetEffectiveScale() * ((ph and ph > 0) and ph / 768 or 1)
end

-- Canvas scale at which the player's zone art (or a typical zone) is drawn 1:1
local function NativeZoom()
	local best = C_Map.GetBestMapForUnit("player")
	for _, zn in ipairs(cur.zones) do
		if zn.id == best then return zn.native / PixelFactor() end
	end
	return cur.nativeMed / PixelFactor()
end

local function MaxZoom()
	return max(FitZoom(), cur.nativeMax * MAX_NATIVE / PixelFactor())
end

-- Window and overlay keep separate zoom/center per continent
local function View()
	local t = overlay and DB.oviews or DB.views
	if not t[cur.id] then
		t[cur.id] = { cu = 0.5, cv = 0.5, z = overlay and NativeZoom() * OVERLAY_DEFAULT_NATIVE or nil }
	end
	return t[cur.id]
end

local UpdatePins

-- In the overlay the full-colour map is too heavy to see the game through, so
-- (where line art exists) it drops to a faint tint under glowing outlines.
local function ApplyLook()
	if not cur then return end
	local lines = overlay and DB.olines and not cur.world and EnsureLines(cur) or nil
	for _, r in pairs(roots) do
		if r.lines and r.lines ~= lines then r.lines:Hide() end
	end
	if lines then
		lines:SetAlpha(min(1, DB.oalpha + 0.45))
		lines:Show()
	end
	cur.canvas:SetAlpha(overlay and (lines and DB.oalpha * DB.otint or DB.oalpha) or 1)
	ns.lineOverlay = lines and true or false
end

local function Apply()
	if not cur then return end
	local view = View()
	local vw, vh = viewport:GetSize()
	if vw <= 0 or vh <= 0 then return end
	local fit = FitZoom()
	view.z = max(fit, min(MaxZoom(), view.z or fit))
	z = view.z
	local cw, ch = cur.W * z, cur.H * z
	px = vw / 2 - view.cu * cw
	py = vh / 2 - view.cv * ch
	if cw <= vw then px = (vw - cw) / 2 else px = min(0, max(vw - cw, px)) end
	if ch <= vh then py = (vh - ch) / 2 else py = min(0, max(vh - ch, py)) end
	view.cu, view.cv = (vw / 2 - px) / cw, (vh / 2 - py) / ch
	cur.canvas:SetScale(z)
	cur.canvas:ClearAllPoints()
	cur.canvas:SetPoint("TOPLEFT", viewport, "TOPLEFT", px / z, -py / z)
	if cur.lines and cur.lines:IsShown() then
		cur.lines:SetScale(z)
		cur.lines:ClearAllPoints()
		cur.lines:SetPoint("TOPLEFT", viewport, "TOPLEFT", px / z, -py / z)
	end
	UpdatePins()
	if ns.OnApply then ns.OnApply() end
end

local function CursorInViewport()
	local x, y = GetCursorPosition()
	local s = viewport:GetEffectiveScale()
	return x / s - viewport:GetLeft(), viewport:GetTop() - y / s
end

local function ToNormalized(mx, my)
	return (mx - px) / (cur.W * z), (my - py) / (cur.H * z)
end

local function CenterOn(u, v)
	local view = View()
	view.cu, view.cv = u, v
	Apply()
end

---------------------------------------------------------------------------
-- Roots / continents
---------------------------------------------------------------------------
local function RootForMap(mapID)
	local info = mapID and C_Map.GetMapInfo(mapID)
	while info and info.parentMapID and info.parentMapID ~= 0 do
		local parent = C_Map.GetMapInfo(info.parentMapID)
		if not parent or parent.mapType <= Enum.UIMapType.World then break end
		info = parent
	end
	if info and info.mapType > Enum.UIMapType.World then return info.mapID end
end

-- With "one world map" on, continents are shown as part of the world map
local function Home(rootID)
	if rootID and DB and DB.world and not overlay and type(rootID) == "number" then
		local info = C_Map.GetMapInfo(rootID)
		if info and info.mapType == Enum.UIMapType.Continent and info.parentMapID == WORLD_MAP then return WORLD_MAP end
	end
	return rootID
end

local function PlayerRoot()
	return Home(RootForMap(C_Map.GetBestMapForUnit("player")))
end

local function RootList()
	local list, have = { WORLD_MAP }, { [WORLD_MAP] = true }
	for _, c in ipairs(C_Map.GetMapChildrenInfo(WORLD_MAP, Enum.UIMapType.Continent, false) or {}) do
		list[#list + 1] = c.mapID; have[c.mapID] = true
	end
	local pr = PlayerRoot()
	if pr and not have[pr] then list[#list + 1] = pr end
	if cur and not cur.parent and not have[cur.id] and cur.id ~= pr then list[#list + 1] = cur.id end
	table.sort(list)
	return list
end

local function SetRoot(rootID)
	if cur and cur.id == rootID then return end
	local nextRoot = roots[rootID] or BuildRoot(rootID)
	if not nextRoot then return end
	if cur then
		cur.canvas:Hide()
		for _, zn in ipairs(cur.zones) do zn.label:Hide() end
		if cur.world then AttachSubs(cur, false) end
	end
	if nextRoot.virtual and not nextRoot.parent then -- dungeon maps go back to where they were opened from
		local from = cur and (cur.parent and roots[cur.parent] or cur)
		if from and not from.virtual then nextRoot.parent, nextRoot.parentName = from.id, from.name end
		if cur and cur.world then nextRoot.parent, nextRoot.parentName = cur.id, cur.name end
	end
	cur = nextRoot
	if cur.world then AttachSubs(cur, true) end
	cur.canvas:Show()
	ApplyLook()
	DB.root = cur.parent or rootID
	contBtn:SetText(cur.parent and "< Back" or cur.name)
	Apply()
end

-- Leave a city or dungeon map. From a city, land on the zone it sits in,
-- zoomed in on that zone, rather than wherever the bigger map was left.
local function LeaveDetail()
	local from = cur
	SetRoot(Home(cur.parent))
	if not from or from.virtual or cur == from then return end
	for _, c in ipairs(cur.cities) do
		if c.id == from.id then
			local u, v = (c.minX + c.maxX) / 2, (c.minY + c.maxY) / 2
			local best
			for _, zn in ipairs(cur.zones) do
				if u >= zn.minX and u <= zn.maxX and v >= zn.minY and v <= zn.maxY
					and (not best or zn.area < best.area) then best = zn end
			end
			local view = View()
			if best then
				view.z = max(FitZoom(), min(MaxZoom(), FitZoom() * 0.8 / max(best.maxX - best.minX, best.maxY - best.minY)))
				CenterOn((best.minX + best.maxX) / 2, (best.minY + best.maxY) / 2)
			else
				view.z = max(FitZoom(), min(MaxZoom(), FitZoom() * 0.3 / max(c.maxX - c.minX, c.maxY - c.minY)))
				CenterOn(u, v)
			end
			return
		end
	end
end

contBtn:SetScript("OnClick", function()
	if cur and cur.parent then LeaveDetail() return end
	local list = RootList()
	local idx = 1
	for i, id in ipairs(list) do if cur and id == cur.id then idx = i end end
	local nextID = list[idx % #list + 1]
	-- picking the world keeps everything on one map; picking a continent goes back to per-continent maps
	DB.world = nextID == WORLD_MAP
	if nextID ~= PlayerRoot() then -- looking at somewhere you are not: stop following
		DB.follow = false
		followCheck:SetChecked(false)
	end
	SetRoot(nextID)
end)

-- The city the player is standing in, if it has its own map
local function PlayerCity()
	local best = C_Map.GetBestMapForUnit("player")
	local rootID = best and RootForMap(best)
	if not rootID or rootID == best then return end
	local r = roots[rootID] or BuildRoot(rootID)
	for _, c in ipairs(r and r.cities or {}) do
		if c.id == best then return best end
	end
end

local function FindMe()
	local root = PlayerRoot()
	if not root then return end
	pulseAt = GetTime()
	local city = not overlay and PlayerCity()
	if city then -- in a city: its own map, centred on you
		SetRoot(city)
		local pos = PlayerPos("player")
		if pos then CenterOn(pos.x, pos.y) end
		return
	end
	SetRoot(root)
	local pos = PlayerPos("player")
	if pos then
		local view = View()
		-- always the same, readable zoom: about the zone you are in and its neighbours
		view.z = min(MaxZoom(), max(FitZoom() * (cur.world and 8 or 4), NativeZoom() * 0.6))
		CenterOn(pos.x, pos.y)
	end
end

centerBtn:SetScript("OnClick", FindMe)
followCheck:SetScript("OnClick", function(self)
	DB.follow = self:GetChecked() and true or false
	if DB.follow then FindMe() end
end)

---------------------------------------------------------------------------
-- Pins & footer
---------------------------------------------------------------------------
local function PlacePin(region, u, v)
	local x, y = px + u * cur.W * z, py + v * cur.H * z
	local vw, vh = viewport:GetSize()
	if x < -20 or y < -20 or x > vw + 20 or y > vh + 20 then region:Hide() return end
	region.smx, region.smy = x, y -- where it is in the viewport, for hovering
	region:ClearAllPoints()
	region:SetPoint("CENTER", pins, "TOPLEFT", x, -y)
	region:Show()
end

function UpdatePins()
	if not cur then return end
	-- Zone labels: size grows a little with zoom; any label that would collide
	-- with an already-placed (bigger zone's) label is skipped.
	local rel = z / FitZoom()
	local showLabels = rel <= LABEL_ZOOM_REL and not overlay
	local size = floor(min(15, 9 + rel * 1.5))
	contTitle:SetText(cur.name)
	contTitle:SetShown(not overlay and rel < 1.6)
	local placed = {}
	if contTitle:IsShown() then -- zone labels steer clear of the title
		placed[1] = { viewport:GetWidth() / 2, 23, contTitle:GetStringWidth() / 2 + 6, 16 }
	end
	for _, zn in ipairs(cur.zones) do
		local label = zn.label
		if showLabels then
			if label.size ~= size then
				label:SetFont(STANDARD_TEXT_FONT, size, "OUTLINE")
				label.size = size
			end
			local x = px + (zn.minX + zn.maxX) / 2 * cur.W * z
			local y = py + (zn.minY + zn.maxY) / 2 * cur.H * z
			local hw, hh = label:GetStringWidth() / 2 + 2, size / 2 + 1
			-- try the zone centre first, then nudge up/down/sideways inside the
			-- zone before giving up, so far fewer names go missing
			local zoneH, zoneW = (zn.maxY - zn.minY) * cur.H * z, (zn.maxX - zn.minX) * cur.W * z
			local done = false
			for _, o in ipairs(LABEL_NUDGES) do
				local lx, ly = x + o[1] * hw, y + o[2] * hh
				if abs(lx - x) <= zoneW * 0.45 and abs(ly - y) <= zoneH * 0.45 then
					local clear = true
					for _, r in ipairs(placed) do
						if abs(lx - r[1]) < hw + r[3] and abs(ly - r[2]) < hh + r[4] then clear = false; break end
					end
					if clear then
						placed[#placed + 1] = { lx, ly, hw, hh }
						PlacePin(label, (lx - px) / (cur.W * z), (ly - py) / (cur.H * z))
						done = true
						break
					end
				end
			end
			if not done then label:Hide() end
		else
			label:Hide()
		end
	end

	-- player
	local pos = PlayerPos("player")
	if pos then
		PlacePin(arrow, pos.x, pos.y)
		local facing = GetPlayerFacing()
		if facing then arrow:SetRotation(facing) end
		local base = arrow:GetWidth() * 1.9
		local t = GetTime() - pulseAt
		if t < PULSE_TIME and not overlay then
			local f = (t / (PULSE_TIME / PULSE_BEATS)) % 1 -- each beat: a big ring closing in on you
			halo:SetSize(base * (3.4 - 2.4 * f), base * (3.4 - 2.4 * f))
			halo:SetAlpha(0.35 + 0.65 * f)
		else
			halo:SetSize(base, base)
			halo:SetAlpha(overlay and 0.35 or 0.55)
		end
		PlacePin(halo, pos.x, pos.y)
	else
		arrow:Hide()
		halo:Hide()
	end

	-- party / raid
	local n = 0
	local prefix, count = "party", GetNumSubgroupMembers()
	if IsInRaid() then prefix, count = "raid", GetNumGroupMembers() end
	for i = 1, count do
		local unit = prefix .. i
		if not UnitIsUnit(unit, "player") then
			local upos = PlayerPos(unit)
			if upos then
				n = n + 1
				local pin = GetGroupPin(n)
				pin.unit = unit
				local _, class = UnitClass(unit)
				local c = class and RAID_CLASS_COLORS[class]
				if c then pin:SetVertexColor(c.r, c.g, c.b) else pin:SetVertexColor(1, 1, 1) end
				PlacePin(pin, upos.x, upos.y)
			end
		end
	end
	for i = n + 1, #groupPins do groupPins[i]:Hide() end
end

-- Hovering you, a group member or a ping shows who it is. Several under the
-- cursor at once are listed together.
local hoverKey
local function UpdateHoverTip()
	local units, pingList
	if cur and not overlay and not dragging and viewport:IsMouseOver() then
		local mx, my = CursorInViewport()
		local function near(r, rad)
			return r:IsShown() and r.smx and (r.smx - mx) ^ 2 + (r.smy - my) ^ 2 <= rad * rad
		end
		if near(arrow, 10) then units = { "player" } end
		for _, t in ipairs(groupPins) do
			if t.unit and near(t, 9) then
				units = units or {}
				units[#units + 1] = t.unit
			end
		end
		pingList = ns.PingsAt and ns.PingsAt(mx, my)
	end
	local key
	if units or pingList then
		local parts = {}
		for _, u in ipairs(units or {}) do parts[#parts + 1] = u end
		for _, p in ipairs(pingList or {}) do parts[#parts + 1] = tostring(p) end
		key = table.concat(parts, ",")
	end
	if key == hoverKey then return end
	hoverKey = key
	if not key then
		if GameTooltip:GetOwner() == viewport then GameTooltip:Hide() end
		return
	end
	GameTooltip:SetOwner(viewport, "ANCHOR_CURSOR")
	for _, u in ipairs(units or {}) do
		local name = UnitName(u)
		if name then
			local _, class = UnitClass(u)
			local c = class and RAID_CLASS_COLORS[class]
			local dead = UnitIsDeadOrGhost(u) and "  |cff999999(dead)|r" or ""
			GameTooltip:AddLine(name .. dead, c and c.r or 1, c and c.g or 1, c and c.b or 1)
		end
	end
	for _, p in ipairs(pingList or {}) do ns.AddPingLines(GameTooltip, p) end
	GameTooltip:Show()
end

local function UpdateFooter()
	if not cur then return end
	if viewport:IsMouseOver() then
		local u, v = ToNormalized(CursorInViewport())
		if u >= 0 and u <= 1 and v >= 0 and v <= 1 then
			if cur.virtual then
				footerLeft:SetFormattedText("%s  |cff88ccff(%sright-click: back to %s)|r", cur.name,
					cur.floors > 1 and "click: next floor, " or "", cur.parentName or "the map")
				return
			end
			local qid, qu, qv = cur.id, u, v
			if cur.world then
				for _, s in ipairs(cur.subs) do
					if u >= s.minX and u <= s.maxX and v >= s.minY and v <= s.maxY then
						qid, qu, qv = s.root.id, (u - s.minX) / (s.maxX - s.minX), (v - s.minY) / (s.maxY - s.minY)
					end
				end
			end
			local hit = C_Map.GetMapInfoAtPosition(qid, qu, qv)
			if hit and hit.mapID ~= qid then
				u, v = qu, qv
				local minX, maxX, minY, maxY = C_Map.GetMapRectOnMap(hit.mapID, qid)
				if minX and maxX > minX then
					local city = false
					for _, c in ipairs(cur.cities) do if c.id == hit.mapID then city = true end end
					footerLeft:SetFormattedText("%s  |cffffffff%.1f, %.1f|r%s", hit.name,
						(u - minX) / (maxX - minX) * 100, (v - minY) / (maxY - minY) * 100,
						city and "  |cff88ccff(click to open city map)|r" or "")
					return
				end
			end
			if cur.parent then
				footerLeft:SetFormattedText("%s  |cffffffff%.1f, %.1f|r  |cff88ccff(right-click: back to %s)|r",
					cur.name, u * 100, v * 100, cur.parentName)
				return
			end
			footerLeft:SetText(cur.name)
			return
		end
	end
	local best = C_Map.GetBestMapForUnit("player")
	local pos = best and C_Map.GetPlayerMapPosition(best, "player")
	local info = best and C_Map.GetMapInfo(best)
	if pos and info then
		footerLeft:SetFormattedText("|cff00ff00You:|r %s  %.1f, %.1f", info.name, pos.x * 100, pos.y * 100)
	else
		footerLeft:SetText("")
	end
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------
viewport:SetScript("OnMouseWheel", function(_, delta)
	if not cur then return end
	local mx, my = CursorInViewport()
	local u, v = ToNormalized(mx, my)
	local view = View()
	local fit = FitZoom()
	local nz = max(fit, min(MaxZoom(), z * (delta > 0 and WHEEL_STEP or 1 / WHEEL_STEP)))
	-- keep the point under the cursor fixed
	local npx, npy = mx - u * cur.W * nz, my - v * cur.H * nz
	local vw, vh = viewport:GetSize()
	view.z = nz
	view.cu, view.cv = (vw / 2 - npx) / (cur.W * nz), (vh / 2 - npy) / (cur.H * nz)
	Apply()
end)

viewport:SetScript("OnMouseDown", function(_, button)
	if ns.PingMouseDown and ns.PingMouseDown(button) then return end -- Alt-click: ping (Pings.lua)
	if button == "LeftButton" and cur then
		local mx, my = CursorInViewport()
		local view = View()
		dragging = { mx = mx, my = my, cu = view.cu, cv = view.cv, moved = false }
	elseif button == "RightButton" and cur then
		if cur.parent then
			LeaveDetail() -- leave the city / dungeon map
		else
			View().z = FitZoom()
			Apply()
		end
	end
end)

local function OpenDetail(mapID)
	DB.follow = false
	followCheck:SetChecked(false)
	SetRoot(mapID)
	return true
end

viewport:SetScript("OnMouseUp", function(_, button)
	if button ~= "LeftButton" then return end
	local d = dragging
	dragging = nil
	if d and not d.moved and cur then -- a plain click: open the city under the cursor
		if ns.OnMapClick and ns.OnMapClick() then return end -- another addon's pin took it
		if cur.virtual then
			if cur.floors > 1 then
				local parent, parentName = cur.parent, cur.parentName
				SetRoot(("dm:%s:%d"):format(cur.dungeon, cur.floor % cur.floors + 1))
				cur.parent, cur.parentName = parent, parentName
			end
			return
		end
		local u, v = ToNormalized(CursorInViewport())
		for _, c in ipairs(cur.cities) do
			if u >= c.minX and u <= c.maxX and v >= c.minY and v <= c.maxY then
				OpenDetail(c.id)
				return
			end
		end
	end
end)

viewport:SetScript("OnSizeChanged", function() Apply() end)

local elapsedSince = 0
Map:SetScript("OnUpdate", function(_, elapsed)
	if dragging then
		if not IsMouseButtonDown("LeftButton") then
			dragging = nil
		else
			local mx, my = CursorInViewport()
			local dx, dy = mx - dragging.mx, my - dragging.my
			if not dragging.moved and (abs(dx) > 2 or abs(dy) > 2) then
				dragging.moved = true
				if DB.follow then
					DB.follow = false
					followCheck:SetChecked(false)
				end
			end
			if dragging.moved then
				local view = View()
				view.cu = dragging.cu - dx / (cur.W * z)
				view.cv = dragging.cv - dy / (cur.H * z)
				Apply()
			end
		end
	end

	elapsedSince = elapsedSince + elapsed
	if elapsedSince < 0.04 then return end
	elapsedSince = 0

	if (DB.follow or overlay) and not dragging then
		local root = PlayerRoot()
		if root and (not cur or (root ~= cur.id and (overlay or Home(cur.parent) ~= root))) then SetRoot(root) end
		-- following on a city map: go back out when you leave the city
		if root and cur and cur.parent and not cur.virtual and not overlay and C_Map.GetBestMapForUnit("player") ~= cur.id then
			FindMe()
		end
		local pos = cur and PlayerPos("player")
		if pos then
			local view = View()
			view.cu, view.cv = pos.x, pos.y
			Apply()
		else
			UpdatePins()
		end
	else
		UpdatePins()
	end
	UpdateFooter()
	UpdateHoverTip()
end)

Map:SetScript("OnShow", function()
	-- opening the map is the same as pressing "Find me": the city you are in, or you on the world
	if not overlay and PlayerRoot() then FindMe() return end
	local root = ((DB.follow or overlay) and PlayerRoot()) or DB.root or PlayerRoot() or 1415
	root = Home(root)
	if cur and (cur.id == root or (Home(cur.parent) == root and not overlay)) then Apply() else SetRoot(root) end
end)

---------------------------------------------------------------------------
-- Overlay mode (Diablo-style): fullscreen, see-through, click-through,
-- always centered on the player. UI stays drawn on top of it.
---------------------------------------------------------------------------
local chrome = { titleBar, close, footerLeft, footerRight, grip, vbg }

local function SetEscapeCloses(on)
	for i = #UISpecialFrames, 1, -1 do
		if UISpecialFrames[i] == "SeamlessMapFrame" then tremove(UISpecialFrames, i) end
	end
	if on then tinsert(UISpecialFrames, "SeamlessMapFrame") end
end

local sideW = 0 -- room kept free on the right of the window for the quest log panel

local function SetOverlay(on)
	if overlay == on then return end
	overlay = on
	dragging = nil
	for _, r in ipairs(chrome) do r:SetShown(not on) end
	viewport:ClearAllPoints()
	if on then
		Map:SetBackdropColor(0, 0, 0, 0)
		Map:SetBackdropBorderColor(0, 0, 0, 0)
		Map:SetFrameStrata("BACKGROUND")
		Map:EnableMouse(false)
		viewport:EnableMouse(false)
		viewport:EnableMouseWheel(false)
		viewport:SetAllPoints(UIParent)
		arrow:SetSize(40, 40)
	else
		Map:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
		Map:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
		Map:SetFrameStrata("HIGH")
		Map:EnableMouse(true)
		viewport:EnableMouse(true)
		viewport:EnableMouseWheel(true)
		viewport:SetPoint("TOPLEFT", 6, -30)
		viewport:SetPoint("BOTTOMRIGHT", -6 - sideW, 22)
		arrow:SetSize(40, 40)
	end
	if ns.OnOverlay then ns.OnOverlay(on) end
	-- Escape shouldn't be eaten by the overlay (you want it for targets/menus)
	SetEscapeCloses(not on)
	ApplyLook()
end

Map:SetScript("OnHide", function()
	hoverKey = nil
	if overlay then
		SetOverlay(false)
		local root = cur and not cur.parent and Home(cur.id)
		if root and root ~= cur.id then SetRoot(root) end
	end
end)

---------------------------------------------------------------------------
-- Init / toggle
---------------------------------------------------------------------------
function SeamlessMap_Toggle()
	if overlay then
		SetOverlay(false)
		Map:Show()
		local root = cur and Home(cur.parent or cur.id)
		if root and cur.id ~= root and not cur.parent then SetRoot(root) else Apply() end
		return
	end
	Map:SetShown(not Map:IsShown())
end

function SeamlessMap_ToggleOverlay()
	if not OVERLAY_ENABLED then
		print("|cff33ff99Seamless Map|r: the overlay is switched off in this version.")
		return
	end
	if overlay then
		Map:Hide() -- OnHide restores window mode
		return
	end
	SetOverlay(true)
	if Map:IsShown() then
		local root = PlayerRoot() or (cur and Home(cur.parent))
		if root and (not cur or cur.id ~= root) then SetRoot(root) else Apply() end
	else
		Map:Show()
	end
end

function SeamlessMap_OverlayZoom(dir)
	if not overlay or not cur then return end
	local view, fit = View(), FitZoom()
	view.z = max(fit, min(MaxZoom(), (view.z or z) * (dir > 0 and 1.25 or 0.8)))
	Apply()
end

local function Print(msg) print("|cff33ff99Seamless Map|r: " .. msg) end

SLASH_SEAMLESSMAP1 = "/smap"
SLASH_SEAMLESSMAP2 = "/seamlessmap"
SlashCmdList.SEAMLESSMAP = function(msg)
	local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
	if cmd == "reset" then
		DB.point, DB.w, DB.h, DB.views, DB.oviews = nil, nil, nil, {}, {}
		Map:ClearAllPoints(); Map:SetPoint("CENTER"); Map:SetSize(900, 620)
		Apply()
		Print("window reset.")
	elseif cmd == "overlay" or cmd == "o" then
		SeamlessMap_ToggleOverlay()
	elseif not OVERLAY_ENABLED and (cmd == "alpha" or cmd == "lines" or cmd == "tint" or cmd == "zoom") then
		Print("the overlay is switched off in this version.")
	elseif cmd == "alpha" then
		local a = tonumber(arg)
		if a and a > 0 and a <= 1 then
			DB.oalpha = a
			ApplyLook()
			Print(("overlay opacity %.2f"):format(a))
		else
			Print("usage: /smap alpha 0.1-1 (now " .. DB.oalpha .. ")")
		end
	elseif cmd == "lines" then
		DB.olines = not DB.olines
		ApplyLook(); Apply()
		Print("overlay style: " .. (DB.olines and "outlines (see-through)" or "full-colour map"))
	elseif cmd == "tint" then
		local a = tonumber(arg)
		if a and a >= 0 and a <= 1 then
			DB.otint = a
			ApplyLook()
			Print(("map colour under the overlay outlines %.2f"):format(a))
		else
			Print("usage: /smap tint 0-1 (now " .. DB.otint .. "; 0 = outlines only)")
		end
	elseif cmd == "zoom" and (arg == "in" or arg == "out") then
		SeamlessMap_OverlayZoom(arg == "in" and 1 or -1)
	elseif ns.Slash and ns.Slash(cmd, arg) then
		-- handled by Integrations.lua (config, blizz)
	elseif cmd == "help" then
		Print("/smap - open or close the map   /smap blizz - the original map   /smap graves - show or hide graveyards   /smap pings - show or hide group pings   /smap config - options   /smap reset - reset the window")
	else
		SeamlessMap_Toggle()
	end
end

-- Internals for Integrations.lua
ns.Map, ns.viewport, ns.pins = Map, viewport, pins
ns.SetRoot, ns.RootForMap, ns.FitZoom, ns.Apply, ns.Print = SetRoot, RootForMap, FitZoom, Apply, Print
ns.OpenDetail = OpenDetail
-- Dungeon maps live in the companion addon SeamlessMap_Dungeons, loaded the first time one is opened
function SeamlessMap_RegisterDungeonMaps(t) ns.DungeonMaps = t end
function ns.HasDungeonMaps() -- true if the maps are loaded or can be
	if ns.DungeonMaps then return true end
	local info = C_AddOns and C_AddOns.GetAddOnInfo or GetAddOnInfo
	if not info then return false end
	local ok, name, _, _, loadable, reason = pcall(info, "SeamlessMap_Dungeons")
	return ok and name ~= nil and (loadable or reason == "DEMAND_LOADED") and true or false
end
function ns.LoadDungeonMaps()
	if not ns.DungeonMaps then
		local load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
		if load then pcall(load, "SeamlessMap_Dungeons") end
	end
	return ns.DungeonMaps ~= nil
end
function ns.OpenDungeonMap(name, floorIdx) -- built-in dungeon map; returns true if we have one
	local def = ns.LoadDungeonMaps() and ns.DungeonMaps[name]
	if not def then return false end
	return OpenDetail(("dm:%s:%d"):format(name, floorIdx or def.start or 1))
end
function ns.GetView() return cur, px, py, z, overlay end
ns.titleBar, ns.followLabel = titleBar, followLabel
function ns.SetSide(w) -- reserve w px on the right of the window (quest log panel)
	sideW = w
	if not overlay then
		viewport:ClearAllPoints()
		viewport:SetPoint("TOPLEFT", 6, -30)
		viewport:SetPoint("BOTTOMRIGHT", -6 - sideW, 22)
	end
end
function ns.FocusPoint(u, v) -- centre the map on a point of the current map, zoomed in enough to read it
	if not cur then return end
	DB.follow = false
	followCheck:SetChecked(false)
	local view = View()
	view.z = max(view.z or 0, min(MaxZoom(), NativeZoom() * 0.5))
	CenterOn(u, v)
end
function ns.SetFollow(on) DB.follow = on and true or false; followCheck:SetChecked(DB.follow) end
function ns.FocusZone(mapID) -- show a specific zone (used when another addon opens the world map to it)
	local root = Home(RootForMap(mapID))
	if not root then return end
	if cur and cur.id == mapID then return true end
	SetRoot(root)
	for _, c in ipairs(cur.cities) do
		if c.id == mapID then return OpenDetail(mapID) end
	end
	for _, zn in ipairs(cur.zones) do
		if zn.id == mapID then
			local view = View()
			view.z = max(view.z or 0, min(MaxZoom(), FitZoom() * 0.8 / max(zn.maxX - zn.minX, zn.maxY - zn.minY)))
			CenterOn((zn.minX + zn.maxX) / 2, (zn.minY + zn.maxY) / 2)
			return true
		end
	end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(self, _, name)
	if name ~= ADDON then return end
	self:UnregisterEvent("ADDON_LOADED")
	SeamlessMapDB = SeamlessMapDB or {}
	DB = SeamlessMapDB
	DB.views = DB.views or {}
	if (DB.version or 1) < 2 then DB.oviews = nil end -- v2: overlay zoom is now native-resolution based
	DB.version = 2
	DB.oviews = DB.oviews or {}
	DB.oalpha = DB.oalpha or OVERLAY_ALPHA
	if DB.olines == nil then DB.olines = true end
	DB.otint = DB.otint or 0.3
	if DB.follow == nil then DB.follow = true end
	if DB.world == nil then DB.world = true end
	followCheck:SetChecked(DB.follow)
	if DB.w and DB.h then Map:SetSize(DB.w, DB.h) end
	if DB.point then
		Map:ClearAllPoints()
		Map:SetPoint(DB.point[1], UIParent, DB.point[2], DB.point[3], DB.point[4])
	end
	if ns.OnLoaded then ns.OnLoaded(DB) end
end)
