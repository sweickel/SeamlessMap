-- Seamless Map pings: Alt-click the map to mark a spot for your party or raid.
-- Hold Alt and drag for a ping type (Attack, Warning, On my way, Assist).
-- Pings travel as hidden addon messages, so group members see them when they
-- run Seamless Map too: on the map, at the map's edge when out of view, and on
-- the minimap.
local ADDON, ns = ...
local Map, viewport = ns.Map, ns.viewport
local min, max, abs, sqrt, floor = math.min, math.max, math.abs, math.sqrt, math.floor
local sin, cos, atan2 = math.sin, math.cos, math.atan2

local PREFIX = "SMapPing"
local LIFE, FADE = 15, 3          -- seconds a ping stays; the last FADE fade out
local SEND_GAP = 0.75             -- your own pings: at most one per this many seconds
local RECV_GAP = 0.4              -- someone else's: extra pings closer than this are dropped
local PER_SENDER, MAX_ACTIVE = 3, 12
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local RING = "Interface\\Buttons\\UI-ActionButton-Border"
local ARROW = "Interface\\Minimap\\MinimapArrow"

-- The game's own ping art is used when the client has it, else a plain icon
local KINDS = {
	look = { name = "Look here", color = { 1, 0.82, 0.1 },
		atlas = { "Ping_Marker_Icon_NonThreat", "Ping_Wheel_Icon_NonThreat" }, icon = "Interface\\Icons\\INV_Misc_Spyglass_03" },
	attack = { name = "Attack", color = { 1, 0.25, 0.2 },
		atlas = { "Ping_Marker_Icon_Attack", "Ping_Wheel_Icon_Attack" }, icon = "Interface\\Icons\\Ability_DualWield" },
	warning = { name = "Warning", color = { 1, 0.55, 0.1 },
		atlas = { "Ping_Marker_Icon_Warning", "Ping_Wheel_Icon_Warning" }, icon = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew", plain = true },
	onmyway = { name = "On my way", color = { 0.3, 0.7, 1 },
		atlas = { "Ping_Marker_Icon_OnMyWay", "Ping_Wheel_Icon_OnMyWay" }, icon = "Interface\\Icons\\Ability_Rogue_Sprint" },
	assist = { name = "Assist", color = { 0.3, 1, 0.4 },
		atlas = { "Ping_Marker_Icon_Assist", "Ping_Wheel_Icon_Assist" }, icon = "Interface\\Icons\\Spell_Holy_HolyBolt" },
}
for _, k in pairs(KINDS) do
	for _, a in ipairs(k.atlas) do
		if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(a) then k.useAtlas = a; break end
	end
end

-- Options are on unless switched off (SeamlessMapDB.<key> == false)
local function Opt(key)
	local db = SeamlessMapDB
	return not db or db[key] ~= false
end

local active = {} -- { kind, key, x, y, who, class, t0 }

---------------------------------------------------------------------------
-- Map maths: a ping is stored as a point on one real map (a continent, a
-- city, the world, or one of the built-in dungeon maps).
---------------------------------------------------------------------------
local function RectOf(child, parent)
	if type(child) ~= "number" or type(parent) ~= "number" then return end
	local a, b, c, d = C_Map.GetMapRectOnMap(child, parent)
	if a and b and b > a and d > c then return a, b, c, d end
end

local function ToMap(key, x, y, target)
	if key == target then return x, y end
	if type(key) ~= "number" or type(target) ~= "number" then return end
	local a, b, c, d = RectOf(key, target)
	if a then return a + x * (b - a), c + y * (d - c) end
	a, b, c, d = RectOf(target, key)
	if a then return (x - a) / (b - a), (y - c) / (d - c) end
	-- two maps on the same continent (a city and a zone)
	local root = ns.RootForMap(key)
	if root and root ~= key and root ~= target and root == ns.RootForMap(target) then
		local u, v = ToMap(key, x, y, root)
		if u then return ToMap(root, u, v, target) end
	end
end

-- Where a ping is on the map being shown (cached per map)
local function Project(p, cur)
	if p.projCur ~= cur then
		p.projCur, p.pu, p.pv = cur, nil, nil
		if cur.world and p.key ~= cur.id then
			for _, s in ipairs(cur.subs) do
				local u, v = ToMap(p.key, p.x, p.y, s.root.id)
				if u then
					p.pu, p.pv = s.minX + u * (s.maxX - s.minX), s.minY + v * (s.maxY - s.minY)
					break
				end
			end
		else
			p.pu, p.pv = ToMap(p.key, p.x, p.y, cur.id)
		end
	end
	return p.pu, p.pv
end

-- The point clicked on the map being shown, as (map, x, y). On the world map a
-- point on a continent is stored on that continent.
local function Anchor(cur, u, v)
	if cur.world then
		for _, s in ipairs(cur.subs) do
			if u >= s.minX and u <= s.maxX and v >= s.minY and v <= s.maxY then
				return s.root.id, (u - s.minX) / (s.maxX - s.minX), (v - s.minY) / (s.maxY - s.minY)
			end
		end
	end
	return cur.id, u, v
end

-- "Elwynn Forest 42, 65" for the chat line
local function Where(key, x, y)
	if type(key) == "string" then return key:match("^dm:(.+):%d+$") or "a dungeon map" end
	local hit = C_Map.GetMapInfoAtPosition(key, x, y)
	if hit and hit.mapID ~= key then
		local u, v = ToMap(key, x, y, hit.mapID)
		if u then return ("%s %d, %d"):format(hit.name, floor(u * 100 + 0.5), floor(v * 100 + 0.5)) end
		return hit.name
	end
	local info = C_Map.GetMapInfo(key)
	return info and ("%s %d, %d"):format(info.name, floor(x * 100 + 0.5), floor(y * 100 + 0.5)) or "the map"
end

---------------------------------------------------------------------------
-- Markers: a coloured disc with the ping's icon, and a pulsing ring
---------------------------------------------------------------------------
local function NewMarker(parent, size, frameType)
	local f = CreateFrame(frameType or "Frame", nil, parent)
	f:SetSize(size, size)
	f.size = size
	f.ring = f:CreateTexture(nil, "BACKGROUND")
	f.ring:SetTexture(RING)
	f.ring:SetBlendMode("ADD")
	f.ring:SetPoint("CENTER")
	f.ring:SetSize(size * 1.9, size * 1.9)
	f.disk = f:CreateTexture(nil, "BORDER")
	f.disk:SetColorTexture(1, 1, 1)
	f.disk:SetPoint("CENTER")
	f.disk:SetSize(size, size)
	local dm = f:CreateMaskTexture()
	dm:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	dm:SetPoint("CENTER")
	dm:SetSize(size, size)
	f.disk:AddMaskTexture(dm)
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetPoint("CENTER")
	f.imask = f:CreateMaskTexture()
	f.imask:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	f.imask:SetPoint("CENTER")
	f.imask:SetSize(size - 4, size - 4)
	f.icon:AddMaskTexture(f.imask)
	return f
end

local function SetKind(f, kind)
	if f.kind == kind then return end
	f.kind = kind
	local k = KINDS[kind]
	local c = k.color
	f.disk:SetVertexColor(c[1], c[2], c[3])
	f.ring:SetVertexColor(c[1], c[2], c[3])
	if k.useAtlas then
		f.icon:SetAtlas(k.useAtlas)
		f.icon:SetTexCoord(0, 1, 0, 1)
		f.icon:SetSize(f.size * 0.72, f.size * 0.72)
	else
		f.icon:SetTexture(k.icon)
		if k.plain then f.icon:SetTexCoord(0, 1, 0, 1) else f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
		f.icon:SetSize(f.size - 4, f.size - 4)
	end
end

-- Fade-out near the end; the ring pulses in three times when a ping lands
local function Animate(f, p, now, dim)
	local age = now - p.t0
	f:SetAlpha(min(1, (LIFE - age) / FADE) * (dim or 1))
	local s = f.size * 1.9
	if age < 1.8 then
		local t = (age / 0.6) % 1
		f.ring:SetSize(s * (2.6 - 1.6 * t), s * (2.6 - 1.6 * t))
		f.ring:SetAlpha(0.3 + 0.7 * t)
	else
		f.ring:SetSize(s, s)
		f.ring:SetAlpha(0.45 + 0.25 * sin(now * 4))
	end
end

local function ClassColor(class)
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if c then return c.r, c.g, c.b end
	return 1, 1, 1
end

-- On the map
local layer = CreateFrame("Frame", nil, viewport)
layer:SetAllPoints()
layer:SetFrameLevel(viewport:GetFrameLevel() + 490) -- over other pins, under your arrow

local mapPool, edgePool, mmPool = {}, {}, {}

local function MapMarker(i)
	local f = mapPool[i]
	if not f then
		f = NewMarker(layer, 22)
		f.label = f:CreateFontString(nil, "OVERLAY")
		f.label:SetFont(STANDARD_TEXT_FONT, 10, "OUTLINE")
		f.label:SetPoint("TOP", f, "BOTTOM", 0, -2)
		mapPool[i] = f
	end
	return f
end

-- Pings outside the view: a small marker at the map's edge, pointing at it.
-- Click it to go to the ping.
local function EdgeMarker(i)
	local b = edgePool[i]
	if not b then
		b = NewMarker(layer, 16, "Button")
		b.arrow = b:CreateTexture(nil, "OVERLAY")
		b.arrow:SetTexture(ARROW)
		b.arrow:SetSize(18, 18)
		b:RegisterForClicks("LeftButtonUp")
		b:SetScript("OnClick", function(self)
			local p = self.p
			local cur = ns.GetView()
			if not (p and cur) then return end
			local u, v = Project(p, cur)
			if u then ns.FocusPoint(u, v) end
		end)
		b:SetScript("OnEnter", function(self)
			local p = self.p
			if not p then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(p.who, ClassColor(p.class))
			local c = KINDS[p.kind].color
			GameTooltip:AddLine(KINDS[p.kind].name, c[1], c[2], c[3])
			GameTooltip:AddLine(Where(p.key, p.x, p.y), 1, 1, 1)
			GameTooltip:AddLine("Click to go there", 0.53, 0.8, 1)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		edgePool[i] = b
	end
	return b
end

local function LayoutMap(now)
	local cur, px, py, z, overlay = ns.GetView()
	local n, e = 0, 0
	if cur and Opt("showPings") and Map:IsShown() and #active > 0 then
		local vw, vh = viewport:GetSize()
		local cx, cy = vw / 2, vh / 2
		for _, p in ipairs(active) do
			local u, v = Project(p, cur)
			if u then
				local x, y = px + u * cur.W * z, py + v * cur.H * z
				if x >= 0 and y >= 0 and x <= vw and y <= vh then
					n = n + 1
					local f = MapMarker(n)
					SetKind(f, p.kind)
					if f.who ~= p.who then
						f.who = p.who
						f.label:SetText(p.who)
						f.label:SetTextColor(ClassColor(p.class))
					end
					Animate(f, p, now)
					f.p, f.smx, f.smy = p, x, y
					f:ClearAllPoints()
					f:SetPoint("CENTER", layer, "TOPLEFT", x, -y)
					f:Show()
				elseif not overlay then
					e = e + 1
					local b = EdgeMarker(e)
					b.p = p
					SetKind(b, p.kind)
					local dx, dy = x - cx, y - cy
					local t = min((cx - 20) / max(abs(dx), 0.001), (cy - 20) / max(abs(dy), 0.001))
					local ex, ey = cx + dx * t, cy + dy * t
					local len = sqrt(dx * dx + dy * dy)
					local ux, uy = dx / len, dy / len
					b.arrow:ClearAllPoints()
					b.arrow:SetPoint("CENTER", b, "CENTER", ux * 13, -uy * 13)
					b.arrow:SetRotation(atan2(-dx, -dy))
					local c = KINDS[p.kind].color
					b.arrow:SetVertexColor(c[1], c[2], c[3])
					Animate(b, p, now, 0.9)
					b:ClearAllPoints()
					b:SetPoint("CENTER", layer, "TOPLEFT", ex, -ey)
					b:Show()
				end
			end
		end
	end
	for i = n + 1, #mapPool do mapPool[i]:Hide() end
	for i = e + 1, #edgePool do edgePool[i]:Hide(); edgePool[i].p = nil end
end

---------------------------------------------------------------------------
-- Minimap: measured in yards from you on your continent
---------------------------------------------------------------------------
local MM_OUT = { 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 } -- minimap width in yards per zoom level
local MM_IN = { 300, 240, 180, 120, 80, 50 }
local yards = {}

local function MapYards(id)
	local s = yards[id]
	if s == nil then
		s = false
		local w, h
		if C_Map.GetMapWorldSize then w, h = C_Map.GetMapWorldSize(id) end
		if not (w and w > 0 and h and h > 0) and C_Map.GetWorldPosFromMapPos and CreateVector2D then
			local _, a = C_Map.GetWorldPosFromMapPos(id, CreateVector2D(0, 0))
			local _, b = C_Map.GetWorldPosFromMapPos(id, CreateVector2D(1, 1))
			if a and b then w, h = abs(a.y - b.y), abs(a.x - b.x) end -- world x runs north, y runs west
		end
		if w and w > 0 and h and h > 0 then s = { w, h } end
		yards[id] = s
	end
	if s then return s[1], s[2] end
end

local function MinimapMarker(i)
	local f = mmPool[i]
	if not f then
		f = NewMarker(Minimap, 14)
		f:SetFrameLevel(Minimap:GetFrameLevel() + 8)
		mmPool[i] = f
	end
	return f
end

local function LayoutMinimap(now)
	local n = 0
	if Minimap and Opt("showPings") and Opt("pingMinimap") and #active > 0 and Minimap:IsVisible() then
		local best = C_Map.GetBestMapForUnit("player")
		local cont = best and ns.RootForMap(best)
		local pp = cont and C_Map.GetPlayerMapPosition(cont, "player")
		local yw, yh
		if pp and pp.x then yw, yh = MapYards(cont) end
		if yw then
			local diam = (IsIndoors and IsIndoors() and MM_IN or MM_OUT)[(Minimap:GetZoom() or 0) + 1] or MM_OUT[1]
			local half = Minimap:GetWidth() / 2
			local k = Minimap:GetWidth() / diam -- minimap px per yard
			local facing = GetCVar("rotateMinimap") == "1" and GetPlayerFacing and GetPlayerFacing()
			local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
			for _, p in ipairs(active) do
				if p.mmCont ~= cont then p.mmCont = cont; p.mu, p.mv = ToMap(p.key, p.x, p.y, cont) end
				if p.mu then
					local sx = (p.mu - pp.x) * yw * k
					local sy = -(p.mv - pp.y) * yh * k -- up is north
					if facing then -- rotating minimap: where you face is up
						local c, s = cos(facing), sin(facing)
						sx, sy = sx * c + sy * s, -sx * s + sy * c
					end
					local edge = half - 7
					local d = square and max(abs(sx), abs(sy)) or sqrt(sx * sx + sy * sy)
					local out = d > edge
					if out then sx, sy = sx * edge / d, sy * edge / d end
					n = n + 1
					local f = MinimapMarker(n)
					SetKind(f, p.kind)
					Animate(f, p, now, out and 0.6 or 1)
					f:ClearAllPoints()
					f:SetPoint("CENTER", Minimap, "CENTER", sx, sy)
					f:Show()
				end
			end
		end
	end
	for i = n + 1, #mmPool do mmPool[i]:Hide() end
end

---------------------------------------------------------------------------
-- Ping list and its clock
---------------------------------------------------------------------------
local drv = CreateFrame("Frame")
drv:Hide()

local function Refresh()
	local now = GetTime()
	LayoutMap(now)
	LayoutMinimap(now)
end

drv:SetScript("OnUpdate", function(self)
	local now = GetTime()
	for i = #active, 1, -1 do
		if now - active[i].t0 >= LIFE then tremove(active, i) end
	end
	Refresh()
	if #active == 0 then self:Hide() end
end)

local function Add(kind, key, x, y, who, class)
	local count = 0
	for i = #active, 1, -1 do -- a sender's oldest pings make room for new ones
		if active[i].who == who then
			count = count + 1
			if count >= PER_SENDER then tremove(active, i) end
		end
	end
	active[#active + 1] = { kind = kind, key = key, x = x, y = y, who = who, class = class, t0 = GetTime() }
	if #active > MAX_ACTIVE then tremove(active, 1) end
	drv:Show()
	Refresh()
end

local function Sound()
	if Opt("pingSound") then pcall(PlaySound, SOUNDKIT and SOUNDKIT.MAP_PING or 3175) end
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) end

local function Channel()
	if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
	if IsInRaid() then return "RAID" end
	if IsInGroup() then return "PARTY" end
end

local lastSend, soloTold, raidTold = -10, false, false

local function SendPing(kind, key, x, y)
	local now = GetTime()
	if now - lastSend < SEND_GAP then return end
	lastSend = now
	local _, class = UnitClass("player")
	Add(kind, key, x, y, UnitName("player"), class)
	Sound()
	local ch = Channel()
	if not ch then
		if not soloTold then
			soloTold = true
			ns.Print("you are not in a group, so only you see this ping.")
		end
		return
	end
	if C_ChatInfo and C_ChatInfo.SendAddonMessage then
		pcall(C_ChatInfo.SendAddonMessage, PREFIX, ("1\t%s\t%s\t%.4f\t%.4f"):format(kind, tostring(key), x, y), ch)
	end
	if ch == "RAID" and not raidTold and not (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then
		raidTold = true
		ns.Print("in a raid, others only see your pings if they allow pings from everyone (they see the leader's and assistants' by default).")
	end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function UnitFor(name)
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			if UnitName("raid" .. i) == name then return "raid" .. i end
		end
	else
		for i = 1, GetNumSubgroupMembers() do
			if UnitName("party" .. i) == name then return "party" .. i end
		end
	end
end

local lastFrom = {}

local function Receive(text, sender)
	if not Opt("showPings") then return end
	local ver, kind, key, x, y = strsplit("\t", text)
	if ver ~= "1" or not KINDS[kind] then return end
	x, y = tonumber(x), tonumber(y)
	if not (x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1) then return end
	key = tonumber(key) or key
	if type(key) == "string" and not key:match("^dm:.+:%d+$") then return end
	local who = Ambiguate(sender, "short")
	if who == UnitName("player") then return end -- your own, already shown
	local unit = UnitFor(who)
	if not unit then return end
	if IsInRaid() and Opt("pingLeaders") and not (UnitIsGroupLeader(unit) or UnitIsGroupAssistant(unit)) then return end
	local now = GetTime()
	if lastFrom[who] and now - lastFrom[who] < RECV_GAP then return end
	lastFrom[who] = now
	local _, class = UnitClass(unit)
	Add(kind, key, x, y, who, class)
	Sound()
	if Opt("pingChat") then
		local function hex(r, g, b) return ("%02x%02x%02x"):format(floor(r * 255), floor(g * 255), floor(b * 255)) end
		local c = KINDS[kind].color
		ns.Print(("|cff%s%s|r: |cff%s%s|r at %s"):format(
			hex(ClassColor(class)), who, hex(c[1], c[2], c[3]), KINDS[kind].name, Where(key, x, y)))
	end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("CHAT_MSG_ADDON")
ev:SetScript("OnEvent", function(_, _, prefix, text, _, sender)
	if prefix == PREFIX and type(text) == "string" and type(sender) == "string" then Receive(text, sender) end
end)

---------------------------------------------------------------------------
-- Alt-click / Alt-drag on the map: the ping wheel
---------------------------------------------------------------------------
local WHEEL = { { "look", 0, 0 }, { "attack", 0, 1 }, { "onmyway", 1, 0 }, { "assist", 0, -1 }, { "warning", -1, 0 } }
local wheel = CreateFrame("Frame", nil, viewport)
wheel:SetSize(130, 130)
wheel:SetFrameLevel(viewport:GetFrameLevel() + 600)
wheel:Hide()
do
	local bg = wheel:CreateTexture(nil, "BACKGROUND")
	bg:SetColorTexture(0, 0, 0, 0.5)
	bg:SetAllPoints()
	local m = wheel:CreateMaskTexture()
	m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	m:SetAllPoints()
	bg:AddMaskTexture(m)
end
wheel.slots = {}
for i, w in ipairs(WHEEL) do
	local f = NewMarker(wheel, 26)
	SetKind(f, w[1])
	f:SetPoint("CENTER", wheel, "CENTER", w[2] * 42, w[3] * 42)
	f.ring:SetAlpha(0)
	wheel.slots[i] = f
end
wheel.label = wheel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
wheel.label:SetPoint("TOP", wheel, "BOTTOM", 0, -2)

local press -- { mx, my, key, x, y, t }

local function CursorInViewport()
	local x, y = GetCursorPosition()
	local s = viewport:GetEffectiveScale()
	return x / s - viewport:GetLeft(), viewport:GetTop() - y / s
end

local function Pick(dx, dy) -- dy: up is positive
	if dx * dx + dy * dy < 16 * 16 then return 1 end
	if abs(dx) > abs(dy) then return dx > 0 and 3 or 5 end
	return dy > 0 and 2 or 4
end

wheel:SetScript("OnUpdate", function(self)
	if not press then self:Hide() return end
	local mx, my = CursorInViewport()
	local dx, dy = mx - press.mx, press.my - my
	local i = Pick(dx, dy)
	for j, f in ipairs(self.slots) do
		f:SetAlpha(j == i and 1 or 0.45)
		f:SetScale(j == i and 1.2 or 1)
	end
	self.label:SetText(KINDS[WHEEL[i][1]].name)
	press.pick = i
end)

local watch = CreateFrame("Frame")
watch:Hide()
watch:SetScript("OnUpdate", function(self)
	if not press then self:Hide() return end
	if IsMouseButtonDown("LeftButton") then
		-- the wheel opens once you hold or drag
		if not wheel:IsShown() then
			local mx, my = CursorInViewport()
			if GetTime() - press.t > 0.2 or abs(mx - press.mx) > 6 or abs(my - press.my) > 6 then
				wheel:ClearAllPoints()
				wheel:SetPoint("CENTER", viewport, "TOPLEFT", press.mx, -press.my)
				wheel:Show()
			end
		end
		return
	end
	local p = press
	press = nil
	self:Hide()
	local shown = wheel:IsShown()
	wheel:Hide()
	SendPing(WHEEL[shown and p.pick or 1][1], p.key, p.x, p.y)
end)

-- Called by the map before its own mouse handling; true = handled here
function ns.PingMouseDown(button)
	if press then
		if button == "RightButton" then -- right-click while choosing: cancel
			press = nil
			wheel:Hide()
			watch:Hide()
		end
		return true
	end
	if not IsAltKeyDown() then return false end
	local cur, px, py, z, overlay = ns.GetView()
	if not cur or overlay then return false end
	if button == "RightButton" then -- Alt-right-click: clear the pings off your map
		wipe(active)
		Refresh()
		return true
	end
	if button ~= "LeftButton" then return false end
	local mx, my = CursorInViewport()
	local u, v = (mx - px) / (cur.W * z), (my - py) / (cur.H * z)
	if u < 0 or u > 1 or v < 0 or v > 1 then return true end
	if not Opt("showPings") then
		ns.Print("pings are switched off (/smap pings).")
		return true
	end
	local key, x, y = Anchor(cur, u, v)
	press = { mx = mx, my = my, key = key, x = x, y = y, t = GetTime(), pick = 1 }
	watch:Show()
	return true
end

function ns.LayoutPings() if #active > 0 then LayoutMap(GetTime()) end end

-- For the map's hover tooltip: the pings under the cursor, and their lines
function ns.PingsAt(mx, my)
	local out
	for _, f in ipairs(mapPool) do
		if f:IsShown() and f.p and f.smx and (f.smx - mx) ^ 2 + (f.smy - my) ^ 2 <= 12 * 12 then
			out = out or {}
			out[#out + 1] = f.p
		end
	end
	return out
end

function ns.AddPingLines(tip, p)
	local k = KINDS[p.kind]
	local r, g, b = ClassColor(p.class)
	tip:AddDoubleLine(p.who, k.name, r, g, b, k.color[1], k.color[2], k.color[3])
	tip:AddLine(Where(p.key, p.x, p.y) .. ("  |cff999999%ds ago|r"):format(floor(GetTime() - p.t0)), 0.85, 0.85, 0.85)
end

function ns.PingsChanged()
	if not Opt("showPings") then wipe(active) end
	Refresh()
end
