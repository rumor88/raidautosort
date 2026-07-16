dofile("raidautosort/raid_sorter_core.lua")
local Core = RaidAutoSortCore

local function equal(actual, expected, message)
    if actual ~= expected then
        error((message or "assertion failed") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
    end
end

local slots = Core.BuildTargetSlots()
equal(#slots.healers, 10, "healer slot count")
equal(#slots.defenders, 4, "defender slot count")
equal(#slots.general, 36, "general slot count")
equal(slots.healers[1], 5, "first healer slot")
equal(slots.healers[10], 50, "last healer slot")
equal(slots.defenders[1], 21, "first defender slot")
equal(slots.defenders[4], 24, "last defender slot")
equal(Core.SlotLabel(50), "10-5", "slot label")

local members = {
    { index = 2, name = "RedStay" },
    { index = 10, name = "RedMove" },
    { index = 5, name = "HealStay" },
    { index = 21, name = "DefStay" },
    { index = 6, name = "NormalMove" }
}
local roles = {
    RedStay = "attack", RedMove = "attack", HealStay = "healer",
    DefStay = "defender", NormalMove = "normal"
}
local plan = Core.BuildPlan(members, roles)
equal(#plan.blockers, 0, "valid plan blockers")
equal(plan.targetByName.RedStay, 2, "in-range attacker remains")
equal(plan.targetByName.RedMove, 1, "other attacker fills first hole")
equal(plan.targetByName.HealStay, 5, "healer remains")
equal(plan.targetByName.DefStay, 21, "defender remains")
equal(plan.targetByName.NormalMove, 3, "normal follows attackers")
equal(plan.desired[10], false, "second empty healer seat reserved")
equal(plan.desired[22], false, "empty defender seat reserved")

local missing = Core.BuildPlan({ { index = 1, name = "Unknown" } }, {})
equal(#missing.blockers, 1, "unclassified blocks execution")
equal(missing.preview[1].unplaced, true, "unclassified is unplaced")

local manyHealers, healerRoles = {}, {}
for i = 1, 11 do
    manyHealers[i] = { index = i, name = "Healer" .. tostring(i) }
    healerRoles[manyHealers[i].name] = "healer"
end
local overflow = Core.BuildPlan(manyHealers, healerRoles)
equal(#overflow.overflow, 1, "eleventh healer overflows")
equal(#overflow.blockers, 1, "healer overflow blocks execution")

local snapshot = {}
for i = 1, 50 do snapshot[i] = false end
snapshot[1] = "A"; snapshot[2] = "B"
local restore = Core.BuildRestorePlan({ { index = 2, name = "A" }, { index = 1, name = "B" } }, snapshot)
equal(#restore.blockers, 0, "matching snapshot can restore")
equal(restore.targetByName.A, 1, "restore A")
equal(restore.targetByName.B, 2, "restore B")

print("raid_sorter_core: all tests passed")
