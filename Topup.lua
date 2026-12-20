-- Baggie: new items go into the stack you saved to a spot.
-- When more of an item that has a saved spot arrives in your bags, the game tops up whichever stack of it
-- it finds first, which is often not the one you saved. This notices the new items and moves them into the
-- saved stack (until it is full), so the stack in your saved spot is the one that fills up.
-- It only reacts to items that really came in (loot, mail, vendor, a trade); moving stacks around yourself
-- or splitting a stack never triggers it.
local ADDON_NAME, B = ...
B = B or {}

local prevTotals, prevCounts
local want = {}     -- itemID -> { n = units still to move, grew = { ["bag:slot"] = true } }
local running = false

local function MaxStack(link)
    local gi = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if not (gi and link) then return 1 end
    local _, _, _, _, _, _, _, ms = gi(link)
    return tonumber(ms) or 1
end

local function Scan()
    local slots = {}
    for _, bag in ipairs(B.BagIDs()) do
        for s = 1, B.NumSlots(bag) do
            local _, count, locked, _, link, id = B.SlotInfo(bag, s)
            slots[#slots + 1] = { bag = bag, slot = s, itemID = id, link = link, count = tonumber(count) or 1, locked = locked }
        end
    end
    return slots
end

local function Totals(slots)
    local t, c = {}, {}
    for _, s in ipairs(slots) do
        if s.itemID then
            t[s.itemID] = (t[s.itemID] or 0) + s.count
            c[s.bag .. ":" .. s.slot] = s.count
        end
    end
    return t, c
end

local function CursorBusy()
    if _G.CursorHasItem and _G.CursorHasItem() then return true end
    if _G.GetCursorInfo and _G.GetCursorInfo() then return true end
    local now = _G.GetTime and _G.GetTime() or 0
    return B.lastCursor and now - B.lastCursor < 1.5
end

local function Split(bag, slot, n)
    local C = _G.C_Container
    if C and C.SplitContainerItem then return C.SplitContainerItem(bag, slot, n) end
    return _G.SplitContainerItem(bag, slot, n)
end

-- the stack that sits in the saved spot: the first stack of that item in bag order
local function SavedStack(slots, id)
    for _, s in ipairs(slots) do if s.itemID == id then return s end end
end

local function Step()
    running = false
    if not (B.db and B.db.topUpSaved ~= false) then want = {} return end
    if next(want) == nil then return end
    if CursorBusy() then running = true _G.C_Timer.After(0.6, Step) return end
    local slots = Scan()
    local pins = B.Pins()
    for id, w in pairs(want) do
        local dst = pins[id] and SavedStack(slots, id)
        local moved = false
        if dst and not dst.locked and w.n > 0 then
            local room = MaxStack(dst.link) - dst.count
            if room > 0 then
                for _, s in ipairs(slots) do
                    local key = s.bag .. ":" .. s.slot
                    if s.itemID == id and s ~= dst and not s.locked and w.grew[key] then
                        local n = math.min(room, s.count, w.n)
                        if n >= s.count then
                            B.Pickup(s.bag, s.slot) B.Pickup(dst.bag, dst.slot)
                        else
                            Split(s.bag, s.slot, n) B.Pickup(dst.bag, dst.slot)
                        end
                        if _G.CursorHasItem and _G.CursorHasItem() then _G.ClearCursor() else moved = true end
                        w.n = w.n - n
                        w.grew[key] = nil
                        break
                    end
                end
            end
        end
        if not moved then want[id] = nil end
        break   -- one move per step; the next step picks up the rest
    end
    if next(want) then running = true _G.C_Timer.After(0.35, Step) end
end

local function OnBagsChanged()
    if not (B.db and B.db.topUpSaved ~= false) then return end
    if CursorBusy() then
        -- the totals dip while an item is in your hand; look again once it is back down
        if not running then running = true _G.C_Timer.After(0.6, function() running = false OnBagsChanged() end) end
        return
    end
    local slots = Scan()
    local totals, counts = Totals(slots)
    if prevTotals then
        local pins = B.Pins()
        for id in pairs(pins) do
            local delta = (totals[id] or 0) - (prevTotals[id] or 0)
            if delta > 0 then
                local w = want[id] or { n = 0, grew = {} }
                w.n = w.n + delta
                for _, s in ipairs(slots) do
                    if s.itemID == id then
                        local key = s.bag .. ":" .. s.slot
                        if s.count > (prevCounts[key] or 0) then w.grew[key] = true end
                    end
                end
                want[id] = w
            end
        end
    end
    prevTotals, prevCounts = totals, counts
    if next(want) and not running then running = true _G.C_Timer.After(0.4, Step) end
end

local f = _G.CreateFrame("Frame")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- start from what you are carrying, so logging in never counts as new items
        prevTotals, prevCounts = nil, nil
        _G.C_Timer.After(2, function() if B.db then local t, c = Totals(Scan()) prevTotals, prevCounts = t, c end end)
        return
    end
    local ok, err = pcall(OnBagsChanged)
    if not ok and B.Print and not B.topUpErr then B.topUpErr = true B.Print("top-up error: " .. tostring(err)) end
end)
