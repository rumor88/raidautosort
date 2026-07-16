-- ArcheRage raid auto sorter. All game API names in this file are present in
-- the supplied 10.5 apitypes/API documents or the supplied original UI scripts.
ADDON:ImportObject(OBJECT_TYPE.TEXT_STYLE)
ADDON:ImportObject(OBJECT_TYPE.DRAWABLE)
ADDON:ImportObject(OBJECT_TYPE.COLOR_DRAWABLE)
ADDON:ImportObject(OBJECT_TYPE.WINDOW)
ADDON:ImportObject(OBJECT_TYPE.LABEL)
ADDON:ImportObject(OBJECT_TYPE.BUTTON)

ADDON:ImportAPI(API_TYPE.CHAT.id)
ADDON:ImportAPI(API_TYPE.PLAYER.id)
ADDON:ImportAPI(API_TYPE.TEAM.id)
ADDON:ImportAPI(API_TYPE.UNIT.id)

local Core = RaidAutoSortCore
local SAVE_KEY = "raid_auto_sort_v1"
local MOVE_DELAY = 1.15
local EVENT_TIMEOUT = 3.0
local MAX_RETRIES = 2
local ROWS_PER_PAGE = 12

local saved = ADDON:LoadData(SAVE_KEY) or {}
saved.roles = saved.roles or {}
saved.position = saved.position or { x = 380, y = 170 }
local state = {
    members = {}, plan = nil, previewPage = 1, rolePage = 1, view = "main",
    job = nil, status = "대기 중", snapshot = saved.snapshot
}

local wnd, toggleButton, statusLabel, countLabel, executeButton
local mainControls, roleControls, previewControls = {}, {}, {}
local roleRows, previewRows = {}, {}
local rolePageLabel, previewPageLabel

local function save()
    saved.snapshot = state.snapshot
    ADDON:SaveData(SAVE_KEY, saved)
end

local function chat(message)
    X2Chat:DispatchChatMessage(CMF_SYSTEM, "[공격대 자동 정렬] " .. message)
end

local function setStatus(message)
    state.status = message
    if statusLabel then statusLabel:SetText("상태: " .. message) end
end

local function readMembers()
    local result = {}
    for index = 1, 50 do
        local name = X2Unit:UnitName("team" .. tostring(index))
        if name ~= nil and name ~= "" then
            table.insert(result, { index = index, name = name })
        end
    end
    return result
end

local function layoutMap(members)
    local result = {}
    for i = 1, #members do result[members[i].index] = members[i].name end
    return result
end

local function findIndexByName(members, name)
    for i = 1, #members do
        if members[i].name == name then return members[i].index end
    end
    return nil
end

local function authorityAllowsMove()
    local authority = X2Unit:UnitTeamAuthority("player")
    return authority == "leader" or authority == "subleader"
        or authority == "jointleader" or authority == "jointsubleader"
        or authority == "siegeRaidleader" or authority == "siegeRaidsubleader"
end

local function roleLabel(role)
    return Core.ROLE_LABEL[role] or Core.ROLE_LABEL.unclassified
end

local function roleColor(role)
    if role == Core.ROLE_ATTACK then return 1, 0.3, 0.3, 1 end
    if role == Core.ROLE_SUPPORT then return 0.75, 0.45, 1, 1 end
    if role == Core.ROLE_DEFENDER then return 0.35, 1, 0.45, 1 end
    if role == Core.ROLE_HEALER then return 0.35, 0.85, 1, 1 end
    if role == Core.ROLE_NORMAL then return 1, 1, 1, 1 end
    return 1, 0.75, 0.2, 1
end

local function showGroup(group, visible)
    for i = 1, #group do group[i]:Show(visible) end
end

local function refreshCounts()
    state.members = readMembers()
    local unclassified = 0
    for i = 1, #state.members do
        if saved.roles[state.members[i].name] == nil then unclassified = unclassified + 1 end
    end
    countLabel:SetText("공격대원 " .. tostring(#state.members) .. "명  |  미분류 " .. tostring(unclassified) .. "명")
end

local function switchView(view)
    state.view = view
    showGroup(mainControls, view == "main")
    showGroup(roleControls, view == "roles")
    showGroup(previewControls, view == "preview")
end

local function refreshRoleRows()
    refreshCounts()
    local pages = math.max(1, math.ceil(#state.members / ROWS_PER_PAGE))
    if state.rolePage > pages then state.rolePage = pages end
    if state.rolePage < 1 then state.rolePage = 1 end
    rolePageLabel:SetText(tostring(state.rolePage) .. "/" .. tostring(pages))
    local first = (state.rolePage - 1) * ROWS_PER_PAGE + 1
    for rowIndex = 1, ROWS_PER_PAGE do
        local row = roleRows[rowIndex]
        local member = state.members[first + rowIndex - 1]
        if member then
            local role = saved.roles[member.name] or "unclassified"
            row.member = member
            row.slot:SetText(Core.SlotLabel(member.index))
            row.name:SetText(member.name)
            row.role:SetText(roleLabel(role))
            row.role.style:SetColor(roleColor(role))
            row.slot:Show(true); row.name:Show(true); row.role:Show(true); row.change:Show(true)
        else
            row.member = nil
            row.slot:Show(false); row.name:Show(false); row.role:Show(false); row.change:Show(false)
        end
    end
end

local roleCycle = { "attack", "support", "normal", "defender", "healer", "unclassified" }
local function nextRole(current)
    for i = 1, #roleCycle do
        if roleCycle[i] == current then return roleCycle[(i % #roleCycle) + 1] end
    end
    return roleCycle[1]
end

local function buildPreview(restore)
    refreshCounts()
    if restore then
        if type(state.snapshot) ~= "table" then
            setStatus("복원할 저장 배치가 없습니다.")
            return
        end
        state.plan = Core.BuildRestorePlan(state.members, state.snapshot)
    else
        state.plan = Core.BuildPlan(state.members, saved.roles)
    end
    state.previewPage = 1
    executeButton:Enable(#state.plan.blockers == 0 and state.job == nil)
    switchView("preview")
end

local function refreshPreviewRows()
    local preview = state.plan and state.plan.preview or {}
    local pages = math.max(1, math.ceil(#preview / ROWS_PER_PAGE))
    if state.previewPage > pages then state.previewPage = pages end
    if state.previewPage < 1 then state.previewPage = 1 end
    previewPageLabel:SetText(tostring(state.previewPage) .. "/" .. tostring(pages))
    local first = (state.previewPage - 1) * ROWS_PER_PAGE + 1
    for rowIndex = 1, ROWS_PER_PAGE do
        local row = previewRows[rowIndex]
        local item = preview[first + rowIndex - 1]
        if item then
            row.current:SetText(Core.SlotLabel(item.current))
            row.target:SetText(item.target and Core.SlotLabel(item.target) or "미배치")
            row.name:SetText(item.name)
            row.role:SetText(roleLabel(item.role))
            row.move:SetText(item.unplaced and "불가" or (item.move and "이동" or "유지"))
            row.role.style:SetColor(roleColor(item.role))
            row.current:Show(true); row.target:Show(true); row.name:Show(true); row.role:Show(true); row.move:Show(true)
        else
            row.current:Show(false); row.target:Show(false); row.name:Show(false); row.role:Show(false); row.move:Show(false)
        end
    end
    if state.plan then
        if #state.plan.blockers > 0 then
            setStatus("실행 불가: " .. table.concat(state.plan.blockers, " / "))
        else
            local moves = 0
            for i = 1, #preview do if preview[i].move then moves = moves + 1 end end
            setStatus("미리보기 완료: " .. tostring(moves) .. "명 위치 변경")
        end
    end
end

local function stopJob(reason)
    state.job = nil
    executeButton:Enable(state.plan ~= nil and #state.plan.blockers == 0)
    setStatus(reason or "사용자가 정렬을 중지했습니다.")
end

local function snapshotCurrent()
    local map = layoutMap(state.members)
    local snapshot = {}
    for index = 1, 50 do snapshot[index] = map[index] or false end
    state.snapshot = snapshot
    save()
end

local function beginExecution()
    if state.job ~= nil or state.plan == nil then return end
    if #state.plan.blockers > 0 then setStatus("미리보기 오류를 먼저 해결하세요."); return end
    if X2Player:PlayerInCombat() then setStatus("전투 중에는 실행할 수 없습니다."); return end
    if not authorityAllowsMove() then setStatus("공격대장/부공격대장 권한이 필요합니다."); return end

    state.members = readMembers()
    snapshotCurrent()
    state.job = {
        desired = state.plan.desired,
        signature = Core.NameSignature(state.members),
        pending = nil, cooldown = 0, completed = 0
    }
    executeButton:Enable(false)
    setStatus("정렬 시작: 서버 갱신을 기다리며 한 명씩 이동합니다.")
end

local function findEmptyNonReserved(map, desired)
    for index = 1, 50 do
        if map[index] == nil and desired[index] ~= false then return index end
    end
    return nil
end

local function nextOperation(members, desired)
    local map = layoutMap(members)
    -- Empty reserved healer/defender seats first.
    for target = 1, 50 do
        if desired[target] == false and map[target] ~= nil then
            local empty = findEmptyNonReserved(map, desired)
            if empty == nil then return nil, "전용 슬롯을 비울 빈 슬롯이 없습니다." end
            return { name = map[target], from = target, to = empty }
        end
    end
    -- Then place every assigned name. A move onto an occupied slot is a safe swap.
    for target = 1, 50 do
        local wanted = desired[target]
        if type(wanted) == "string" and map[target] ~= wanted then
            local source = findIndexByName(members, wanted)
            if source == nil then return nil, "이동 대상 " .. wanted .. "을(를) 찾을 수 없습니다." end
            return { name = wanted, from = source, to = target }
        end
    end
    return nil, nil
end

local function verifyPending(job, members)
    if job.pending == nil then return true end
    local actual = findIndexByName(members, job.pending.name)
    if actual == job.pending.to then
        job.completed = job.completed + 1
        job.pending = nil
        return true
    end
    if job.pending.retries >= MAX_RETRIES then
        stopJob(job.pending.name .. " 이동 실패: 최대 재시도 횟수 초과")
        return false
    end
    job.pending.from = actual
    job.pending.retryReady = true
    job.pending.waiting = false
    job.cooldown = MOVE_DELAY
    setStatus(job.pending.name .. " 이동 응답 불일치: 재시도 대기")
    return false
end

local function processJob(dt)
    local job = state.job
    if job == nil then return end
    if X2Player:PlayerInCombat() then stopJob("전투 진입으로 정렬을 중단했습니다."); return end
    job.cooldown = math.max(0, job.cooldown - dt)

    if job.pending and job.pending.waiting then
        job.pending.elapsed = job.pending.elapsed + dt
        if job.pending.elapsed < EVENT_TIMEOUT then return end
        local members = readMembers()
        if Core.NameSignature(members) ~= job.signature then
            stopJob("공격대 입장/퇴장 감지: 명단을 다시 읽었습니다.")
            refreshCounts()
            return
        end
        job.pending.waiting = false
        job.cooldown = MOVE_DELAY
        verifyPending(job, members)
        return
    end
    if job.cooldown > 0 then return end

    if job.pending and job.pending.retryReady then
        local retryMembers = readMembers()
        if Core.NameSignature(retryMembers) ~= job.signature then
            stopJob("공격대 입장/퇴장 감지: 재시도를 취소했습니다.")
            refreshCounts()
            return
        end
        local actual = findIndexByName(retryMembers, job.pending.name)
        if actual == nil then stopJob(job.pending.name .. "을(를) 다시 찾을 수 없습니다."); return end
        job.pending.from = actual
        job.pending.retries = job.pending.retries + 1
        job.pending.retryReady = false
        job.pending.waiting = true
        job.pending.elapsed = 0
        setStatus(job.pending.name .. " 이동 재시도 " .. tostring(job.pending.retries) .. "/" .. tostring(MAX_RETRIES))
        X2Team:MoveTeamMember(job.pending.from, job.pending.to)
        return
    end

    local members = readMembers()
    if Core.NameSignature(members) ~= job.signature then
        stopJob("공격대 입장/퇴장 감지: 명단을 다시 읽었습니다.")
        refreshCounts()
        return
    end
    if job.pending and not verifyPending(job, members) then return end
    if state.job == nil then return end

    local operation, err = nextOperation(members, job.desired)
    if err then stopJob(err); return end
    if operation == nil then
        state.job = nil
        refreshCounts()
        executeButton:Enable(false)
        setStatus("정렬 완료: " .. tostring(job.completed) .. "회 이동")
        chat("정렬이 완료되었습니다.")
        return
    end

    job.pending = {
        name = operation.name, from = operation.from, to = operation.to,
        retries = 0, retryReady = false, waiting = true, elapsed = 0
    }
    setStatus(operation.name .. "  " .. Core.SlotLabel(operation.from) .. " → " .. Core.SlotLabel(operation.to))
    X2Team:MoveTeamMember(operation.from, operation.to)
end

local function makeLabel(parent, id, x, y, width, height, text, align)
    local label = parent:CreateChildWidget("label", id, 0, true)
    label:SetExtent(width, height)
    label:AddAnchor("TOPLEFT", parent, x, y)
    label:SetText(text or "")
    label.style:SetFontSize(13)
    label.style:SetAlign(align or ALIGN_LEFT)
    return label
end

local function makeButton(parent, id, x, y, width, height, text, handler)
    local button = parent:CreateChildWidget("button", id, 0, true)
    button:SetStyle("text_default")
    button:SetExtent(width, height)
    button:AddAnchor("TOPLEFT", parent, x, y)
    button:SetText(text)
    button:SetHandler("OnClick", handler)
    return button
end

local function createWindow()
    wnd = CreateEmptyWindow("raidAutoSortWindow", "UIParent")
    wnd:SetUILayer("system")
    wnd:SetExtent(680, 480)
    wnd:AddAnchor("TOPLEFT", "UIParent", saved.position.x, saved.position.y)
    wnd:Enable(true); wnd:EnableDrag(true)
    wnd:SetHandler("OnDragStart", function(self) self:StartMoving(); return true end)
    wnd:SetHandler("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local x, y = self:GetOffset()
        saved.position = { x = x or saved.position.x, y = y or saved.position.y }
        save()
    end)
    local bg = wnd:CreateColorDrawable(0.04, 0.05, 0.08, 0.96, "background")
    bg:AddAnchor("TOPLEFT", wnd, 0, 0); bg:AddAnchor("BOTTOMRIGHT", wnd, 0, 0)
    makeLabel(wnd, "rasTitle", 16, 12, 400, 24, "공격대 자동 정렬", ALIGN_LEFT).style:SetFontSize(17)
    makeButton(wnd, "rasClose", 638, 10, 28, 24, "X", function() wnd:Show(false) end)
    statusLabel = makeLabel(wnd, "rasStatus", 16, 43, 648, 22, "상태: 대기 중", ALIGN_LEFT)
    countLabel = makeLabel(wnd, "rasCounts", 16, 66, 648, 22, "", ALIGN_LEFT)

    local previewButton = makeButton(wnd, "rasPreview", 20, 112, 150, 30, "정렬 미리보기", function()
        buildPreview(false); refreshPreviewRows()
    end)
    local autoButton = makeButton(wnd, "rasAuto", 180, 112, 150, 30, "공격대 자동 정렬", function()
        buildPreview(false); refreshPreviewRows()
    end)
    local rolesButton = makeButton(wnd, "rasRoles", 340, 112, 130, 30, "역할 설정", function()
        switchView("roles"); refreshRoleRows()
    end)
    local restoreButton = makeButton(wnd, "rasRestore", 480, 112, 150, 30, "원래 배치 복원", function()
        buildPreview(true); refreshPreviewRows()
    end)
    local stopButton = makeButton(wnd, "rasStop", 20, 153, 150, 30, "정렬 중지", function()
        if state.job then stopJob("사용자가 정렬을 중지했습니다.") else setStatus("실행 중인 정렬이 없습니다.") end
    end)
    table.insert(mainControls, previewButton); table.insert(mainControls, autoButton)
    table.insert(mainControls, rolesButton); table.insert(mainControls, restoreButton); table.insert(mainControls, stopButton)
    local help = makeLabel(wnd, "rasHelp", 20, 205, 630, 100,
        "1) 역할 설정에서 모든 인원을 분류합니다.\n2) 정렬 미리보기에서 현재/예정 슬롯을 확인합니다.\n3) 실행 버튼을 눌러 실제 이동을 시작합니다.\n\n힐러 1-5~10-5, 수비형 5-1~5-4, 그 외 공격→보조→일반→초과 수비 순서", ALIGN_LEFT)
    table.insert(mainControls, help)

    -- Role editor
    local roleHeader = makeLabel(wnd, "rasRoleHeader", 20, 98, 620, 24, "슬롯        이름                              역할", ALIGN_LEFT)
    table.insert(roleControls, roleHeader)
    for i = 1, ROWS_PER_PAGE do
        local y = 125 + (i - 1) * 25
        local row = {
            slot = makeLabel(wnd, "rasRoleSlot" .. i, 20, y, 60, 22, "", ALIGN_LEFT),
            name = makeLabel(wnd, "rasRoleName" .. i, 85, y, 260, 22, "", ALIGN_LEFT),
            role = makeLabel(wnd, "rasRoleValue" .. i, 350, y, 110, 22, "", ALIGN_LEFT)
        }
        row.change = makeButton(wnd, "rasRoleChange" .. i, 475, y - 1, 74, 22, "변경", function()
            if row.member == nil then return end
            local current = saved.roles[row.member.name] or "unclassified"
            local role = nextRole(current)
            if role == "unclassified" then saved.roles[row.member.name] = nil else saved.roles[row.member.name] = role end
            save(); refreshRoleRows()
        end)
        roleRows[i] = row
        table.insert(roleControls, row.slot); table.insert(roleControls, row.name)
        table.insert(roleControls, row.role); table.insert(roleControls, row.change)
    end
    local rolePrev = makeButton(wnd, "rasRolePrev", 220, 433, 55, 25, "<", function() state.rolePage = state.rolePage - 1; refreshRoleRows() end)
    rolePageLabel = makeLabel(wnd, "rasRolePage", 282, 434, 70, 22, "1/1", ALIGN_CENTER)
    local roleNext = makeButton(wnd, "rasRoleNext", 360, 433, 55, 25, ">", function() state.rolePage = state.rolePage + 1; refreshRoleRows() end)
    local roleBack = makeButton(wnd, "rasRoleBack", 545, 433, 105, 25, "돌아가기", function() switchView("main") end)
    table.insert(roleControls, rolePrev); table.insert(roleControls, rolePageLabel)
    table.insert(roleControls, roleNext); table.insert(roleControls, roleBack)

    -- Preview table
    local previewHeader = makeLabel(wnd, "rasPreviewHeader", 20, 98, 640, 24,
        "현재       예정       이름                         역할             결과", ALIGN_LEFT)
    table.insert(previewControls, previewHeader)
    for i = 1, ROWS_PER_PAGE do
        local y = 125 + (i - 1) * 25
        local row = {
            current = makeLabel(wnd, "rasPreCurrent" .. i, 20, y, 65, 22, "", ALIGN_LEFT),
            target = makeLabel(wnd, "rasPreTarget" .. i, 90, y, 65, 22, "", ALIGN_LEFT),
            name = makeLabel(wnd, "rasPreName" .. i, 160, y, 220, 22, "", ALIGN_LEFT),
            role = makeLabel(wnd, "rasPreRole" .. i, 385, y, 105, 22, "", ALIGN_LEFT),
            move = makeLabel(wnd, "rasPreMove" .. i, 500, y, 75, 22, "", ALIGN_LEFT)
        }
        previewRows[i] = row
        table.insert(previewControls, row.current); table.insert(previewControls, row.target)
        table.insert(previewControls, row.name); table.insert(previewControls, row.role); table.insert(previewControls, row.move)
    end
    local prePrev = makeButton(wnd, "rasPrePrev", 160, 433, 55, 25, "<", function() state.previewPage = state.previewPage - 1; refreshPreviewRows() end)
    previewPageLabel = makeLabel(wnd, "rasPrePage", 222, 434, 70, 22, "1/1", ALIGN_CENTER)
    local preNext = makeButton(wnd, "rasPreNext", 300, 433, 55, 25, ">", function() state.previewPage = state.previewPage + 1; refreshPreviewRows() end)
    local preStop = makeButton(wnd, "rasPreStop", 365, 433, 55, 25, "중지", function()
        if state.job then stopJob("사용자가 정렬을 중지했습니다.") else setStatus("실행 중인 정렬이 없습니다.") end
    end)
    executeButton = makeButton(wnd, "rasExecute", 430, 433, 105, 25, "실행", beginExecution)
    local preBack = makeButton(wnd, "rasPreBack", 545, 433, 105, 25, "돌아가기", function() switchView("main") end)
    table.insert(previewControls, prePrev); table.insert(previewControls, previewPageLabel)
    table.insert(previewControls, preNext); table.insert(previewControls, preStop)
    table.insert(previewControls, executeButton); table.insert(previewControls, preBack)

    switchView("main")
    refreshCounts()
    wnd:Show(false)
end

createWindow()

toggleButton = UIParent:CreateWidget("button", "raidAutoSortToggle", "UIParent", "")
toggleButton:SetStyle("text_default")
toggleButton:SetExtent(132, 28)
toggleButton:AddAnchor("TOPLEFT", "UIParent", 10, 260)
toggleButton:SetText("공격대 자동 정렬")
toggleButton:SetHandler("OnClick", function()
    wnd:Show(not wnd:IsVisible())
    if wnd:IsVisible() then refreshCounts(); switchView("main") end
end)
toggleButton:Show(true)

local updater = CreateEmptyWindow("raidAutoSortUpdater", "UIParent")
updater:Show(true)
updater:SetHandler("OnUpdate", function(_, dt) processJob(dt) end)

local function onTeamChanged(reason)
    if state.job == nil then
        refreshCounts()
        return
    end
    local members = readMembers()
    if Core.NameSignature(members) ~= state.job.signature then
        stopJob("공격대 입장/퇴장 감지: 진행 작업을 취소했습니다.")
        state.members = members
        refreshCounts()
        return
    end
    if state.job.pending and state.job.pending.waiting then
        state.job.pending.waiting = false
        state.job.cooldown = MOVE_DELAY
        verifyPending(state.job, members)
    end
end

UIParent:SetEventHandler(UIEVENT_TYPE.TEAM_MEMBERS_CHANGED, onTeamChanged)
UIParent:SetEventHandler(UIEVENT_TYPE.TEAM_ROLE_CHANGED, function() if state.job == nil then refreshCounts() end end)
UIParent:SetEventHandler(UIEVENT_TYPE.UNIT_COMBAT_STATE_CHANGED, function(inCombat, unitId)
    if inCombat == true and state.job ~= nil then stopJob("전투 진입으로 정렬을 중단했습니다.") end
end)

chat("로드됨. 화면 왼쪽의 '공격대 자동 정렬' 버튼을 사용하세요.")
