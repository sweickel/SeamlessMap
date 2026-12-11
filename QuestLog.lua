-- Quest log panel on the right of the map window, like the default map has.
-- Reads the game's own quest log (works with or without a quest addon):
-- click a quest for its details, right-click for track / share / abandon.
local _, ns = ...
local Map, pins = ns.Map, ns.pins
local DB
local WIDTH = 236
local min, max, abs = math.min, math.max, math.abs

local panel = CreateFrame("Frame", nil, Map)
panel:SetPoint("TOPRIGHT", -6, -30)
panel:SetPoint("BOTTOMRIGHT", -6, 22)
panel:SetWidth(WIDTH - 4)
panel:Hide()
local bg = panel:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints()
bg:SetColorTexture(0.06, 0.05, 0.04, 0.92)

local head = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
head:SetPoint("TOPLEFT", 8, -7)
head:SetText("Quests")
local count = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
count:SetPoint("TOPRIGHT", -8, -9)

local scroll = CreateFrame("ScrollFrame", nil, panel)
scroll:SetPoint("TOPLEFT", 4, -26)
scroll:SetPoint("BOTTOMRIGHT", -4, 4)
local child = CreateFrame("Frame", nil, scroll)
child:SetSize(WIDTH - 12, 10)
scroll:SetScrollChild(child)
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
	local top = max(0, child:GetHeight() - self:GetHeight())
	self:SetVerticalScroll(max(0, min(top, self:GetVerticalScroll() - delta * 40)))
end)

local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
empty:SetPoint("TOP", 0, -60)
empty:SetText("No quests in your log.")

---------------------------------------------------------------------------
-- Quest log data (newer C_QuestLog list API, or the classic global functions)
---------------------------------------------------------------------------
local function Objectives(q)
	local out = {}
	if q.id and C_QuestLog and C_QuestLog.GetQuestObjectives then
		local ok, objs = pcall(C_QuestLog.GetQuestObjectives, q.id)
		if ok and type(objs) == "table" then
			for _, o in ipairs(objs) do
				if o.text and o.text ~= "" then out[#out + 1] = { o.text, o.finished } end
			end
			return out
		end
	end
	if GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
		local ok, n = pcall(GetNumQuestLeaderBoards, q.index)
		for i = 1, ok and n or 0 do
			local text, _, finished = GetQuestLogLeaderBoard(i, q.index)
			if text and text ~= "" then out[#out + 1] = { text, finished } end
		end
	end
	return out
end

local function Gather()
	local list = {}
	if C_QuestLog and C_QuestLog.GetInfo and C_QuestLog.GetNumQuestLogEntries then
		for i = 1, (C_QuestLog.GetNumQuestLogEntries()) do
			local q = C_QuestLog.GetInfo(i)
			if q and q.title and not q.isHidden then
				list[#list + 1] = {
					header = q.isHeader, title = q.title, level = q.level, id = q.questID, index = i,
					done = not q.isHeader and C_QuestLog.IsComplete and C_QuestLog.IsComplete(q.questID),
					failed = not q.isHeader and C_QuestLog.IsFailed and C_QuestLog.IsFailed(q.questID),
				}
			end
		end
	elseif GetNumQuestLogEntries and GetQuestLogTitle then
		for i = 1, (GetNumQuestLogEntries()) do
			local title, level, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(i)
			if title then
				list[#list + 1] = {
					header = isHeader and true or false, title = title, level = level, index = i,
					id = type(questID) == "number" and questID > 0 and questID or nil,
					done = isComplete == 1 or isComplete == true, failed = isComplete == -1,
				}
			end
		end
	end
	return list
end

---------------------------------------------------------------------------
-- A short pulse on the map where the clicked quest is
---------------------------------------------------------------------------
local ping = CreateFrame("Frame", nil, pins)
ping:SetSize(46, 46)
ping:Hide()
ping.tex = ping:CreateTexture(nil, "OVERLAY")
ping.tex:SetAllPoints()
ping.tex:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
ping.tex:SetBlendMode("ADD")
ping.tex:SetVertexColor(1, 0.85, 0.2)
ping:SetScript("OnUpdate", function(self, elapsed)
	self.t = self.t + elapsed
	local cur, px, py, z = ns.GetView()
	if self.t > 4 or not cur or cur.id ~= self.root then self:Hide() return end
	local s = 1 + 0.25 * abs(math.sin(self.t * 5))
	self:SetSize(46 * s, 46 * s)
	self:SetAlpha(min(1, (4 - self.t) * 1.5))
	self:ClearAllPoints()
	self:SetPoint("CENTER", pins, "TOPLEFT", px + self.u * cur.W * z, -(py + self.v * cur.H * z))
end)

local function Focus(q, quiet)
	local cur, px, py, z = ns.GetView()
	if not cur then return end
	local spots = ns.QuestSpots and ns.QuestSpots(q.id) or {}
	if #spots == 0 then
		if quiet then return end
		ns.Print(("no known location for \"%s\" on this map."):format(q.title))
		return
	end
	-- nearest spot to what is on screen now
	local vw, vh = ns.viewport:GetSize()
	local cu, cv = (vw / 2 - px) / (cur.W * z), (vh / 2 - py) / (cur.H * z)
	local best, bd
	for _, s in ipairs(spots) do
		local d = (s[1] - cu) ^ 2 + (s[2] - cv) ^ 2
		if not bd or d < bd then best, bd = s, d end
	end
	ns.FocusPoint(best[1], best[2])
	ping.u, ping.v, ping.t, ping.root = best[1], best[2], 0, ns.GetView().id
	ping:Show()
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local rows = {}
local Refresh, ShowDetail, RefreshDetail, ShowMenu, ToggleTrack
local sel -- the quest whose details are open: { id =, title = }

local function Row(i)
	local b = rows[i]
	if not b then
		b = CreateFrame("Button", nil, child)
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b.hl = b:CreateTexture(nil, "HIGHLIGHT")
		b.hl:SetAllPoints()
		b.hl:SetColorTexture(1, 1, 1, 0.08)
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.text:SetPoint("TOPLEFT", 6, -3)
		b.text:SetWidth(WIDTH - 26)
		b.text:SetJustifyH("LEFT")
		b.text:SetJustifyV("TOP")
		b.text:SetWordWrap(true)
		b:SetScript("OnClick", function(self, button)
			local q = self.q
			if not q then return end
			if q.header then
				DB.qcollapsed[q.title] = not DB.qcollapsed[q.title] or nil
				Refresh()
			elseif button == "RightButton" then
				ShowMenu(q)
			elseif IsShiftKeyDown() then
				ToggleTrack(q)
			else
				Focus(q, true)
				ShowDetail(q)
			end
		end)
		b:SetScript("OnEnter", function(self)
			local q = self.q
			if not q or q.header then return end
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			GameTooltip:SetText(q.title)
			GameTooltip:AddLine("Click: details, and show on the map", 0.7, 0.7, 0.7)
			GameTooltip:AddLine("Right-click: track, share, abandon", 0.7, 0.7, 0.7)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		rows[i] = b
	end
	return b
end

local function Hex(c)
	return ("|cff%02x%02x%02x"):format((c.r or 1) * 255, (c.g or 1) * 255, (c.b or 1) * 255)
end

function Refresh()
	if not panel:IsShown() then return end
	local ok, list = pcall(Gather)
	if not ok then list = {} end
	local n, y, quests, hidden = 0, 0, 0, false
	for _, q in ipairs(list) do
		local text
		if q.header then
			hidden = DB.qcollapsed[q.title] and true or false
			text = (hidden and "|cffffd100+ " or "|cffffd100- ") .. q.title .. "|r"
		else
			quests = quests + 1
			if not hidden then
				local col = GetQuestDifficultyColor and q.level and q.level > 0 and GetQuestDifficultyColor(q.level)
				text = (col and Hex(col) or "|cffffff00") .. (q.level and q.level > 0 and ("[" .. q.level .. "] ") or "") .. q.title .. "|r"
				if q.failed then
					text = text .. " |cffff4040(Failed)|r"
				elseif q.done then
					text = text .. " |cff40ff40(Complete)|r"
				else
					for _, o in ipairs(Objectives(q)) do
						text = text .. "\n   " .. (o[2] and "|cff808080" or "|cffd0d0d0") .. o[1] .. "|r"
					end
				end
			end
		end
		if text then
			n = n + 1
			local b = Row(n)
			b.q = q
			local indent = q.header and 6 or 18 -- quests sit indented under their group
			b.text:ClearAllPoints()
			b.text:SetPoint("TOPLEFT", indent, -3)
			b.text:SetWidth(WIDTH - 20 - indent)
			b.text:SetText(text)
			local h = max(14, b.text:GetStringHeight()) + (q.header and 8 or 6)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
			b:SetSize(WIDTH - 12, h)
			b:Show()
			y = y + h
		end
	end
	for i = n + 1, #rows do rows[i]:Hide(); rows[i].q = nil end
	child:SetHeight(max(10, y))
	scroll:SetVerticalScroll(max(0, min(scroll:GetVerticalScroll(), y - scroll:GetHeight())))
	empty:SetShown(quests == 0 and not sel)
	if sel then RefreshDetail() end
	count:SetText(quests > 0 and (quests .. (MAX_QUESTS and ("/" .. MAX_QUESTS) or "")) or "")
end

---------------------------------------------------------------------------
-- Quest details (description, rewards, track / share / abandon) in the panel
---------------------------------------------------------------------------
local detail = CreateFrame("Frame", nil, panel)
detail:SetPoint("TOPLEFT", 4, -26)
detail:SetPoint("BOTTOMRIGHT", -4, 4)
detail:Hide()
local back = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
back:SetSize(74, 18)
back:SetPoint("TOPLEFT", 2, 0)
back:SetText("< Quests")
local dscroll = CreateFrame("ScrollFrame", nil, detail)
dscroll:SetPoint("TOPLEFT", 0, -22)
dscroll:SetPoint("BOTTOMRIGHT", 0, 26)
local dchild = CreateFrame("Frame", nil, dscroll)
dchild:SetSize(WIDTH - 12, 10)
dscroll:SetScrollChild(dchild)
dscroll:EnableMouseWheel(true)
dscroll:SetScript("OnMouseWheel", function(self, delta)
	local top = max(0, dchild:GetHeight() - self:GetHeight())
	self:SetVerticalScroll(max(0, min(top, self:GetVerticalScroll() - delta * 40)))
end)
local dtext = dchild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dtext:SetPoint("TOPLEFT", 6, -4)
dtext:SetWidth(WIDTH - 28)
dtext:SetJustifyH("LEFT")
dtext:SetJustifyV("TOP")
dtext:SetWordWrap(true)
dtext:SetSpacing(2)

local function DetailButton(label, x)
	local b = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
	b:SetSize(72, 20)
	b:SetPoint("BOTTOMLEFT", x, 2)
	b:SetText(label)
	return b
end
local trackBtn, shareBtn, abandonBtn = DetailButton("Track", 2), DetailButton("Share", 76), DetailButton("Abandon", 150)

local function Find(id, title)
	local ok, list = pcall(Gather)
	if not ok then return end
	for _, q in ipairs(list) do
		if not q.header and ((id and q.id == id) or (not id and q.title == title)) then return q end
	end
end

-- Most quest-log functions act on the quest selected in the game's log
local function SelectInLog(q)
	if SelectQuestLogEntry then pcall(SelectQuestLogEntry, q.index) end
	if q.id and C_QuestLog and C_QuestLog.SetSelectedQuest then pcall(C_QuestLog.SetSelectedQuest, q.id) end
end

local function Watched(q)
	if IsQuestWatched then
		local ok, w = pcall(IsQuestWatched, q.index)
		return ok and w and true or false
	end
	if q.id and C_QuestLog and C_QuestLog.GetQuestWatchType then
		local ok, w = pcall(C_QuestLog.GetQuestWatchType, q.id)
		return ok and w ~= nil
	end
	return false
end

local function Pushable(q)
	if IsInGroup and not IsInGroup() then return false end
	if q.id and C_QuestLog and C_QuestLog.IsPushableQuest then
		local ok, p = pcall(C_QuestLog.IsPushableQuest, q.id)
		if ok then return p and true or false end
	end
	if GetQuestLogPushable then
		local ok, p = pcall(GetQuestLogPushable)
		return ok and p and true or false
	end
	return false
end

local function Money(copper)
	local out = {}
	local function coin(n, icon)
		out[#out + 1] = ("%d|TInterface\\MoneyFrame\\UI-%sIcon:13:13:2:0|t"):format(n, icon)
	end
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	if g > 0 then coin(g, "Gold") end
	if s > 0 then coin(s, "Silver") end
	if c > 0 or #out == 0 then coin(c, "Copper") end
	return table.concat(out, "  ")
end

local function Call(fn, ...)
	if type(fn) ~= "function" then return end
	local r = { pcall(fn, ...) }
	if r[1] then return unpack(r, 2) end
end

local GOLD = "|cffffd100"
local function DetailText(q)
	SelectInLog(q)
	local L = {}
	local col = GetQuestDifficultyColor and q.level and q.level > 0 and GetQuestDifficultyColor(q.level)
	L[#L + 1] = (col and Hex(col) or "|cffffff00") .. q.title .. "|r"
	if q.level and q.level > 0 then L[#L + 1] = "|cff909090Level " .. q.level .. "|r" end
	if q.failed then L[#L + 1] = "|cffff4040Failed|r" elseif q.done then L[#L + 1] = "|cff40ff40Complete - ready to turn in|r" end
	local desc, goal = Call(GetQuestLogQuestText)
	L[#L + 1] = "\n" .. GOLD .. "Objectives|r"
	if goal and goal ~= "" then L[#L + 1] = goal end
	for _, o in ipairs(Objectives(q)) do
		L[#L + 1] = (o[2] and "|cff808080 - " or "|cffffffff - ") .. o[1] .. "|r"
	end
	if desc and desc ~= "" then
		L[#L + 1] = "\n" .. GOLD .. "Description|r"
		L[#L + 1] = desc
	end
	return table.concat(L, "\n")
end

---------------------------------------------------------------------------
-- Rewards block under the quest text: item buttons with tooltips, money, XP
---------------------------------------------------------------------------
local RW = WIDTH - 24
local rew = CreateFrame("Frame", nil, dchild)
rew:SetPoint("TOPLEFT", dtext, "BOTTOMLEFT", -2, -12)
rew:SetSize(RW, 10)
local rewHead = rew:CreateFontString(nil, "OVERLAY", "GameFontNormal")
rewHead:SetPoint("TOPLEFT", 2, 0)
rewHead:SetText("Rewards")
local rewRule = rew:CreateTexture(nil, "ARTWORK")
rewRule:SetPoint("TOPLEFT", 0, -17)
rewRule:SetSize(RW, 1)
rewRule:SetColorTexture(0.55, 0.48, 0.3, 0.7)

local rLabels, rItems, rStats = {}, {}, {}
local function RewLabel(i)
	local f = rLabels[i]
	if not f then
		f = rew:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		f:SetJustifyH("LEFT")
		rLabels[i] = f
	end
	return f
end

local function RewItem(i)
	local b = rItems[i]
	if not b then
		b = CreateFrame("Button", nil, rew)
		b:SetSize(RW, 36)
		b.bg = b:CreateTexture(nil, "BACKGROUND")
		b.bg:SetAllPoints()
		b.bg:SetColorTexture(1, 1, 1, 0.05)
		b.edge = b:CreateTexture(nil, "BORDER")
		b.edge:SetSize(32, 32)
		b.edge:SetPoint("LEFT", 2, 0)
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetSize(30, 30)
		b.icon:SetPoint("CENTER", b.edge)
		b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		b.count:SetPoint("BOTTOMRIGHT", b.icon, -1, 1)
		b.name = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.name:SetPoint("LEFT", b.edge, "RIGHT", 7, 0)
		b.name:SetPoint("RIGHT", -4, 0)
		b.name:SetJustifyH("LEFT")
		b.name:SetWordWrap(true)
		if b.name.SetMaxLines then b.name:SetMaxLines(2) end
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.1)
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			local shown = false
			if self.q and GameTooltip.SetQuestLogItem then
				SelectInLog(self.q)
				shown = pcall(GameTooltip.SetQuestLogItem, GameTooltip, self.kind, self.idx) and GameTooltip:NumLines() > 0
			end
			if not shown and self.link then shown = pcall(GameTooltip.SetHyperlink, GameTooltip, self.link) end
			if not shown then GameTooltip:SetText(self.name:GetText() or "") end
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		b:SetScript("OnClick", function(self)
			if self.link and HandleModifiedItemClick then HandleModifiedItemClick(self.link) end
		end)
		rItems[i] = b
	end
	return b
end

local function RewStat(i)
	local s = rStats[i]
	if not s then
		s = CreateFrame("Frame", nil, rew)
		s:SetSize(RW, 22)
		local bg = s:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(1, 1, 1, 0.05)
		s.label = s:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		s.label:SetPoint("LEFT", 6, 0)
		s.value = s:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		s.value:SetPoint("RIGHT", -6, 0)
		rStats[i] = s
	end
	return s
end

local function QualityColor(quality)
	local c = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
	if c then return c.r, c.g, c.b end
	return 1, 1, 1
end

-- Lays the rewards out and returns the height used (0 when the quest gives nothing)
local function Rewards(q)
	SelectInLog(q)
	local y, nl, ni, ns_ = 24, 0, 0, 0
	local rw = rew:GetWidth()
	rewRule:SetWidth(rw)
	local function label(text)
		nl = nl + 1
		local f = RewLabel(nl)
		f:SetText(text)
		f:ClearAllPoints()
		f:SetPoint("TOPLEFT", 2, -y)
		f:Show()
		y = y + 16
	end
	local function items(kind, n, info)
		for i = 1, n do
			local name, tex, num, quality, usable = Call(info, i)
			if not name and not tex and q.id then name, tex, num, quality, usable = Call(info, i, q.id) end
			local link = Call(GetQuestLogItemLink, kind, i) or (q.id and Call(GetQuestLogItemLink, kind, i, q.id))
			if not name and link then name = link:match("%[(.-)%]") end
			if not tex and link and GetItemIcon then tex = Call(GetItemIcon, link) end
			if (not quality or quality < 0) and link and GetItemInfo then quality = select(3, GetItemInfo(link)) end
			ni = ni + 1
			local b = RewItem(ni)
			b.q, b.kind, b.idx, b.link = q, kind, i, link
			b.icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
			if usable == false then b.icon:SetVertexColor(0.9, 0.25, 0.25) else b.icon:SetVertexColor(1, 1, 1) end
			local r, g, bl = QualityColor(quality)
			b.edge:SetColorTexture(r * 0.8, g * 0.8, bl * 0.8, 1)
			b.name:SetText(name or "Retrieving item...")
			b.name:SetTextColor(r, g, bl)
			b.count:SetText(num and num > 1 and num or "")
			b:SetWidth(rw)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", 0, -y)
			b:Show()
			y = y + 38
		end
	end
	local function stat(name, value)
		ns_ = ns_ + 1
		local s = RewStat(ns_)
		s.label:SetText(name)
		s.value:SetText(value)
		s:SetWidth(rw)
		s:ClearAllPoints()
		s:SetPoint("TOPLEFT", 0, -y)
		s:Show()
		y = y + 24
	end

	-- these read the quest selected in the log; some clients want the quest id instead, so ask both ways
	local function num(fn)
		return max(tonumber((Call(fn))) or 0, q.id and tonumber((Call(fn, q.id))) or 0)
	end
	local nChoice, nItem = num(GetNumQuestLogChoices), num(GetNumQuestLogRewards)
	local money, xp = num(GetQuestLogRewardMoney), num(GetQuestLogRewardXP)
	if nChoice > 0 then
		label(nChoice > 1 and "Choose one of these:" or "You will receive:")
		items("choice", nChoice, GetQuestLogChoiceInfo)
		y = y + 4
	end
	if nItem > 0 or money > 0 or xp > 0 then
		label(nChoice > 1 and "You will also receive:" or (nChoice == 1 and "And also:" or "You will receive:"))
		items("reward", nItem, GetQuestLogRewardInfo)
		if money > 0 then stat("Money", Money(money)) end
		if xp > 0 then stat("Experience", (BreakUpLargeNumbers and BreakUpLargeNumbers(xp) or xp) .. " XP") end
	end
	for i = nl + 1, #rLabels do rLabels[i]:Hide() end
	for i = ni + 1, #rItems do rItems[i]:Hide(); rItems[i].q = nil end
	for i = ns_ + 1, #rStats do rStats[i]:Hide() end
	local any = (nChoice + nItem) > 0 or money > 0 or xp > 0
	rew:SetShown(any)
	if not any then return 0 end
	rew:SetHeight(y)
	return y + 12
end

local function CloseDetail()
	sel = nil
	detail:Hide()
	scroll:Show()
end

function RefreshDetail()
	if not sel then return end
	local q = Find(sel.id, sel.title)
	if not q then CloseDetail() return end -- turned in or abandoned
	local w = dscroll:GetWidth()
	if w and w > 80 then
		dchild:SetWidth(w)
		dtext:SetWidth(w - 16)
		rew:SetWidth(w - 12)
	end
	local ok, text = pcall(DetailText, q)
	dtext:SetText(ok and text or q.title)
	local okR, rh = pcall(Rewards, q)
	if not okR then
		rew:Hide()
		if not ns.rewardErr then ns.rewardErr = true; ns.Print("could not show quest rewards: " .. tostring(rh)) end
	end
	dchild:SetHeight(max(10, dtext:GetStringHeight() + 12 + (okR and rh or 0)))
	dscroll:SetVerticalScroll(max(0, min(dscroll:GetVerticalScroll(), dchild:GetHeight() - dscroll:GetHeight())))
	trackBtn:SetText(Watched(q) and "Untrack" or "Track")
	shareBtn:SetEnabled(Pushable(q))
end

function ShowDetail(q)
	sel = { id = q.id, title = q.title }
	empty:Hide()
	scroll:Hide()
	detail:Show()
	dscroll:SetVerticalScroll(0)
	RefreshDetail()
	if C_Timer and C_Timer.After then C_Timer.After(0, function() if sel then RefreshDetail() end end) end -- once the panel has its size
end

back:SetScript("OnClick", function() CloseDetail(); Refresh() end)

function ToggleTrack(q)
	local on = Watched(q)
	if IsQuestWatched and AddQuestWatch and RemoveQuestWatch then
		pcall(on and RemoveQuestWatch or AddQuestWatch, q.index)
		if QuestWatch_Update then pcall(QuestWatch_Update) end
	elseif q.id and C_QuestLog then
		if on then
			pcall(C_QuestLog.RemoveQuestWatch, q.id)
		else
			pcall(C_QuestLog.AddQuestWatch, q.id, Enum and Enum.QuestWatchType and Enum.QuestWatchType.Manual)
		end
	end
	RefreshDetail()
end

local function Share(q)
	if not QuestLogPushQuest then return end
	SelectInLog(q)
	pcall(QuestLogPushQuest)
end

StaticPopupDialogs["SEAMLESSMAP_ABANDON"] = {
	text = "Abandon \"%s\"?",
	button1 = YES, button2 = NO,
	OnAccept = function()
		if AbandonQuest then AbandonQuest() elseif C_QuestLog and C_QuestLog.AbandonQuest then C_QuestLog.AbandonQuest() end
	end,
	timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}
local function Abandon(q)
	SelectInLog(q)
	if SetAbandonQuest then SetAbandonQuest() elseif C_QuestLog and C_QuestLog.SetAbandonQuest then C_QuestLog.SetAbandonQuest() end
	StaticPopup_Show("SEAMLESSMAP_ABANDON", q.title)
end

local function Selected() return sel and Find(sel.id, sel.title) end
trackBtn:SetScript("OnClick", function() local q = Selected(); if q then ToggleTrack(q) end end)
shareBtn:SetScript("OnClick", function() local q = Selected(); if q then Share(q) end end)
abandonBtn:SetScript("OnClick", function() local q = Selected(); if q then Abandon(q) end end)

---------------------------------------------------------------------------
-- Right-click menu on a quest in the list
---------------------------------------------------------------------------
local menu = CreateFrame("Frame", "SeamlessMapQuestMenu", UIParent)
menu:SetFrameStrata("FULLSCREEN_DIALOG")
menu:SetClampedToScreen(true)
menu:EnableMouse(true)
menu:Hide()
tinsert(UISpecialFrames, "SeamlessMapQuestMenu") -- Escape closes it
local mEdge = menu:CreateTexture(nil, "BACKGROUND", nil, -1)
mEdge:SetPoint("TOPLEFT", -1, 1)
mEdge:SetPoint("BOTTOMRIGHT", 1, -1)
mEdge:SetColorTexture(0.55, 0.48, 0.3, 1)
local mBg = menu:CreateTexture(nil, "BACKGROUND")
mBg:SetAllPoints()
mBg:SetColorTexture(0.07, 0.06, 0.05, 1)
local mTitle = menu:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
mTitle:SetPoint("TOPLEFT", 8, -7)
mTitle:SetWidth(144)
mTitle:SetJustifyH("LEFT")
mTitle:SetWordWrap(false)
local mItems = {}
local function MenuItem(i)
	local b = mItems[i]
	if not b then
		b = CreateFrame("Button", nil, menu)
		b:SetSize(156, 18)
		b:SetPoint("TOPLEFT", 2, -6 - i * 18)
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.12)
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.text:SetPoint("LEFT", 8, 0)
		b:SetScript("OnClick", function(self)
			menu:Hide()
			if self.fn then self.fn() end
		end)
		mItems[i] = b
	end
	return b
end
menu:SetScript("OnUpdate", function(self)
	-- a click anywhere else closes it
	if GetTime() - self.at > 0.2 and IsMouseButtonDown() and not self:IsMouseOver() then self:Hide() end
end)
panel:HookScript("OnHide", function() menu:Hide() end)

function ShowMenu(q)
	SelectInLog(q)
	local entries = {
		{ "Details", function() ShowDetail(q) end },
		{ "Show on the map", function() Focus(q) end },
		{ Watched(q) and "Stop tracking" or "Track", function() ToggleTrack(q) end },
		{ "Share with group", function() Share(q) end, Pushable(q) },
		{ "|cffff6060Abandon|r", function() Abandon(q) end },
		{ "Cancel" },
	}
	mTitle:SetText(q.title)
	for i, e in ipairs(entries) do
		local b = MenuItem(i)
		b.fn = e[2]
		local on = e[3] ~= false
		b.text:SetText(on and e[1] or ("|cff707070" .. e[1] .. "|r"))
		b:SetEnabled(on)
		b:Show()
	end
	for i = #entries + 1, #mItems do mItems[i]:Hide() end
	menu:SetSize(160, 14 + (#entries + 1) * 18)
	local x, y = GetCursorPosition()
	local s = UIParent:GetEffectiveScale()
	menu:ClearAllPoints()
	menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / s + 2, y / s - 2)
	menu.at = GetTime()
	menu:Show()
end

-- Opens a quest from elsewhere (a quest icon clicked on the map); false if it is not in the log
function ns.ShowQuest(id)
	local q = id and DB and Find(id)
	local _, _, _, _, overlay = ns.GetView()
	if not q or overlay then return false end
	if not DB.questPanel then
		DB.questPanel = true
		panel:Show()
		ns.SetSide(WIDTH)
	end
	ShowDetail(q)
	return true
end

---------------------------------------------------------------------------
-- Show / hide, toggle button, updates
---------------------------------------------------------------------------
local toggle = CreateFrame("Button", nil, ns.titleBar, "UIPanelButtonTemplate")
toggle:SetSize(64, 20)
toggle:SetPoint("LEFT", ns.followLabel, "RIGHT", 12, 0)
toggle:SetText("Quests")

local function Update()
	local _, _, _, _, overlay = ns.GetView()
	local show = DB and DB.questPanel and not overlay
	panel:SetShown(show and true or false)
	ns.SetSide(show and WIDTH or 0)
	if show then Refresh() end
end

toggle:SetScript("OnClick", function()
	DB.questPanel = not DB.questPanel
	Update()
end)

function ns.OnOverlay() Update() end

-- The quest log key and other addons' "open quest" calls end up here
function ns.QuestPanelShown() return panel:IsShown() end
function ns.ShowQuestPanel(id)
	if not DB then return end
	DB.questPanel = true
	Update()
	local q = id and Find(id)
	if q then ShowDetail(q) end
end

local dirty = false
local ev = CreateFrame("Frame", nil, panel)
for _, e in ipairs({ "QUEST_LOG_UPDATE", "UNIT_QUEST_LOG_CHANGED", "QUEST_WATCH_LIST_CHANGED", "PLAYER_LEVEL_UP", "GET_ITEM_INFO_RECEIVED" }) do
	pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function() dirty = true end)
ev:SetScript("OnUpdate", function() -- only runs while the panel is shown
	if dirty then dirty = false; Refresh() end
end)
panel:SetScript("OnShow", function() dirty = true end)

local prevLoaded = ns.OnLoaded
function ns.OnLoaded(db)
	if prevLoaded then prevLoaded(db) end
	DB = db
	if DB.questPanel == nil then DB.questPanel = true end
	DB.qcollapsed = DB.qcollapsed or {}
	Update()
end
