-- Pure sorting/planning code. It deliberately contains no game API calls.
RaidAutoSortCore = {}
local Core = RaidAutoSortCore

Core.ROLE_ATTACK = "attack"
Core.ROLE_SUPPORT = "support"
Core.ROLE_NORMAL = "normal"
Core.ROLE_DEFENDER = "defender"
Core.ROLE_HEALER = "healer"

Core.ROLE_LABEL = {
    attack = "공격형",
    support = "보조형",
    normal = "일반형",
    defender = "수비형",
    healer = "힐러",
    unclassified = "미분류"
}

local function copyArray(source)
    local result = {}
    for i = 1, #source do result[i] = source[i] end
    return result
end

local function sortByIndex(list)
    table.sort(list, function(a, b)
        if a.index == b.index then return a.name < b.name end
        return a.index < b.index
    end)
end

function Core.SlotLabel(index)
    local party = math.floor((index - 1) / 5) + 1
    local slot = ((index - 1) % 5) + 1
    return tostring(party) .. "-" .. tostring(slot)
end

function Core.BuildTargetSlots()
    local result = { healers = {}, defenders = {}, general = {} }
    for party = 1, 10 do
        table.insert(result.healers, (party - 1) * 5 + 5)
    end
    for slot = 1, 4 do table.insert(result.defenders, 20 + slot) end
    for party = 1, 10 do
        if party ~= 5 then
            for slot = 1, 4 do
                table.insert(result.general, (party - 1) * 5 + slot)
            end
        end
    end
    return result
end

local function assignWithMinimumMoved(desired, members, slots)
    local byName = {}
    local open = {}
    for i = 1, #members do byName[members[i].name] = members[i] end
    for i = 1, #slots do open[slots[i]] = true end

    -- A member already inside its category's exact slot range stays there.
    for i = 1, #members do
        local member = members[i]
        if open[member.index] then
            desired[member.index] = member.name
            open[member.index] = nil
            byName[member.name] = nil
        end
    end

    local remainingMembers = {}
    for i = 1, #members do
        if byName[members[i].name] then table.insert(remainingMembers, members[i]) end
    end
    sortByIndex(remainingMembers)

    local remainingSlots = {}
    for i = 1, #slots do
        if open[slots[i]] then table.insert(remainingSlots, slots[i]) end
    end
    table.sort(remainingSlots)
    for i = 1, #remainingMembers do
        desired[remainingSlots[i]] = remainingMembers[i].name
    end
end

local function takeFirst(list, count)
    local chosen, overflow = {}, {}
    for i = 1, #list do
        if i <= count then table.insert(chosen, list[i]) else table.insert(overflow, list[i]) end
    end
    return chosen, overflow
end

function Core.BuildPlan(members, rolesByName)
    local targets = Core.BuildTargetSlots()
    local groups = {
        attack = {}, support = {}, normal = {}, defender = {}, healer = {}, unclassified = {}
    }
    local plan = {
        desired = {}, targetByName = {}, preview = {}, blockers = {}, overflow = {},
        counts = {}, targets = targets
    }

    local ordered = copyArray(members)
    sortByIndex(ordered)
    for i = 1, #ordered do
        local member = ordered[i]
        local role = rolesByName[member.name]
        if groups[role] == nil then role = "unclassified" end
        member.role = role
        table.insert(groups[role], member)
    end

    for key, value in pairs(groups) do plan.counts[key] = #value end
    if #groups.unclassified > 0 then
        table.insert(plan.blockers, tostring(#groups.unclassified) .. "명이 미분류 상태입니다.")
    end

    local healers, extraHealers = takeFirst(groups.healer, #targets.healers)
    local defenders, extraDefenders = takeFirst(groups.defender, #targets.defenders)
    for i = 1, #extraHealers do table.insert(plan.overflow, extraHealers[i]) end

    -- Reserved slots are explicitly empty when their role is short.
    for i = #healers + 1, #targets.healers do plan.desired[targets.healers[i]] = false end
    for i = #defenders + 1, #targets.defenders do plan.desired[targets.defenders[i]] = false end

    local healerSlots, defenderSlots = {}, {}
    for i = 1, #healers do healerSlots[i] = targets.healers[i] end
    for i = 1, #defenders do defenderSlots[i] = targets.defenders[i] end
    assignWithMinimumMoved(plan.desired, healers, healerSlots)
    assignWithMinimumMoved(plan.desired, defenders, defenderSlots)

    local generalGroups = {
        copyArray(groups.attack), copyArray(groups.support), copyArray(groups.normal), copyArray(extraDefenders)
    }
    local generalOffset = 1
    for groupIndex = 1, #generalGroups do
        local group = generalGroups[groupIndex]
        local available = #targets.general - generalOffset + 1
        if available < 0 then available = 0 end
        local selected, overflow = takeFirst(group, available)
        local slots = {}
        for i = 1, #selected do slots[i] = targets.general[generalOffset + i - 1] end
        assignWithMinimumMoved(plan.desired, selected, slots)
        generalOffset = generalOffset + #selected
        for i = 1, #overflow do table.insert(plan.overflow, overflow[i]) end
    end

    if #extraHealers > 0 then
        table.insert(plan.blockers, "힐러가 10명을 초과하여 " .. tostring(#extraHealers) .. "명을 미배치합니다.")
    end
    if #plan.overflow > #extraHealers then
        table.insert(plan.blockers, "일반 배치 슬롯이 부족합니다.")
    end

    for index, name in pairs(plan.desired) do
        if type(name) == "string" then plan.targetByName[name] = index end
    end
    for i = 1, #ordered do
        local member = ordered[i]
        local target = plan.targetByName[member.name]
        table.insert(plan.preview, {
            name = member.name,
            role = member.role,
            current = member.index,
            target = target,
            move = target ~= nil and target ~= member.index,
            unplaced = target == nil
        })
    end
    return plan
end

function Core.NameSignature(members)
    local names = {}
    for i = 1, #members do names[i] = members[i].name end
    table.sort(names)
    return table.concat(names, "\031")
end

function Core.BuildRestorePlan(members, snapshot)
    local plan = { desired = {}, targetByName = {}, preview = {}, blockers = {}, overflow = {}, counts = {} }
    local currentNames = {}
    for i = 1, #members do currentNames[members[i].name] = true end
    local snapshotNames = {}
    for index = 1, 50 do
        local name = snapshot[index]
        if type(name) == "string" then
            snapshotNames[name] = true
            plan.desired[index] = name
            plan.targetByName[name] = index
        else
            plan.desired[index] = false
        end
    end
    for name in pairs(currentNames) do
        if not snapshotNames[name] then table.insert(plan.blockers, "현재 명단이 저장된 명단과 다릅니다."); break end
    end
    for name in pairs(snapshotNames) do
        if not currentNames[name] then table.insert(plan.blockers, "현재 명단이 저장된 명단과 다릅니다."); break end
    end
    for i = 1, #members do
        local member = members[i]
        local target = plan.targetByName[member.name]
        table.insert(plan.preview, {
            name = member.name, role = "normal", current = member.index, target = target,
            move = target ~= member.index, unplaced = target == nil
        })
    end
    return plan
end

