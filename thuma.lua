--[[
KAITUN DRACO - TWO REMAINING AUTO LEVEL DATA ITEMS
READ ONLY / CLIENT-VISIBLE DATA ONLY

TARGETS (ONLY TWO):
  1) VERIFIED LEVEL -> QUEST -> NPC mapping.
  2) VERIFIED QUEST INTERACTION / ACCEPT / PROGRESS / TURN-IN evidence.

Workflow:
  - Press SCAN TWO ITEMS to capture current Level, quest UI/state, NPC candidates,
    visible interactions, and quest-named replicated references.
  - Press CAPTURE BEFORE immediately before manually accepting a quest.
  - Manually interact with the NPC using the game's normal UI.
  - Press CAPTURE AFTER after accepting the quest.
  - Finish the target objective, then press CAPTURE PROGRESS.
  - Turn in the quest manually, then press AFTER TURN-IN.
  - All collected output remains visible in the scrollable menu; no clipboard is used.

This scanner never fires/invokes remotes, activates prompts/clicks, moves,
attacks, accepts/turns in quests, equips tools, or changes player data.
It cannot read server-only scripts, server-side quest requirements, or hidden
remote arguments that are not replicated to this client.
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local ProximityPromptService = game:GetService("ProximityPromptService")

local player = Players.LocalPlayer
if not player then error("LocalPlayer unavailable: run this scanner on the client.") end

local UI_NAME = "KaitunDracoTwoMissingItemsScanner"
local MAX_WORLD_INDEX = 12000
local MAX_NPC_MODELS = 140
local MAX_NPC_DESCENDANTS = 260
local MAX_INTERACTIONS_PER_NPC = 24
local MAX_QUEST_OBJECTS = 1800
local MAX_OUTPUT_CHARS = 180000
local MAX_OUTPUT_LINES = 9000
local OUTPUT_CHUNK_CHARS = 6500
local MAX_REMOTE_REFERENCES = 100
local MAX_REMOTE_HOOKS = 40
local MAX_REMOTE_EVENT_HISTORY = 120
local MAX_PROMPT_EVENTS = 80
local MAX_EVENT_ARGS = 8

local gui, panel, statusLabel, scroll
local scanning = false
local output = {}
local outputLabels = {}
local beforeSnapshot, afterSnapshot, progressSnapshot
local remoteHooks = {}
local remoteEvents = {}
local promptEvents = {}
local promptEventSeq = 0
local promptEventHistoryCapped = false
local promptConnections = {}
local remoteEventHistory = {}
local remoteEventSeq = 0
local remoteEventHistoryCapped = false
local remoteReferencesSeen = setmetatable({}, { __mode = "k" })
local scanWarnings = {}
local warningCursor = 0
local outputChars = 0
local remoteHookCount = 0
local remoteReferenceCount = 0
local outputTruncated = false
local outputLineTruncated = false
local npcCandidateCapped = false
local initialScanDone = false
local uiConnections = {}

local function safe(fn, fallback)
    local ok, value = pcall(fn)
    if ok then return value end
    return fallback
end

local function clean(value, limit)
    local s = tostring(value == nil and "" or value)
    s = s:gsub("[\r\n\t]", " "):gsub("%s%s+", " ")
    local cap = limit or 240
    if #s > cap then s = s:sub(1, cap - 3) .. "..." end
    return s
end

local function fullName(obj)
    return safe(function() return obj:GetFullName() end, obj and obj.Name or "<nil>")
end

local function hasAny(value, words)
    local s = string.lower(tostring(value or ""))
    for _, word in ipairs(words) do
        if s:find(word, 1, true) then return true end
    end
    return false
end

local QUEST_WORDS = {
    "quest", "mission", "objective", "task", "progress", "reward", "complete", "accept", "level",
    "defeat", "kill", "collect", "hunt", "remaining", "target", "required"
}
local NPC_WORDS = { "quest", "mission", "giver", "npc", "trainer", "dealer", "citizen" }
local REMOTE_WORDS = { "quest", "mission", "objective", "task", "reward", "progress", "level" }

local function add(line)
    if #output >= MAX_OUTPUT_LINES then
        if not outputLineTruncated then
            outputLineTruncated = true
            outputTruncated = true
            output[#output + 1] = "[OUTPUT_TRUNCATED] Report reached the line safety limit."
        end
        return
    end
    line = clean(line, 1800)
    if outputChars + #line + 1 > MAX_OUTPUT_CHARS then
        if not outputTruncated then
            outputTruncated = true
            output[#output + 1] = "[OUTPUT_TRUNCATED] Report reached the character safety limit."
        end
        return
    end
    output[#output + 1] = line
    outputChars += #line + 1
end

local function render()
    if not scroll then return end
    for _, label in ipairs(outputLabels) do
        pcall(function() label:Destroy() end)
    end
    table.clear(outputLabels)

    local chunk, chunkChars = {}, 0
    local function flushChunk()
        if #chunk == 0 then return end
        local label = Instance.new("TextLabel")
        label.Name = "ReportPart_" .. tostring(#outputLabels + 1)
        label.BackgroundTransparency = 1
        label.Size = UDim2.new(1, -16, 0, 0)
        label.AutomaticSize = Enum.AutomaticSize.Y
        label.Font = Enum.Font.Code
        label.TextSize = 11
        label.TextColor3 = Color3.fromRGB(205, 225, 210)
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.TextYAlignment = Enum.TextYAlignment.Top
        label.TextWrapped = true
        label.LayoutOrder = #outputLabels + 1
        label.Text = table.concat(chunk, "\n")
        label.Parent = scroll
        outputLabels[#outputLabels + 1] = label
        chunk, chunkChars = {}, 0
    end

    for _, line in ipairs(output) do
        local lineSize = #line + 1
        if #chunk > 0 and chunkChars + lineSize > OUTPUT_CHUNK_CHARS then
            flushChunk()
        end
        chunk[#chunk + 1] = line
        chunkChars += lineSize
    end
    flushChunk()

    task.defer(function()
        if scroll and scroll.Parent then
            local maxScrollY = math.max(0, scroll.AbsoluteCanvasSize.Y - scroll.AbsoluteSize.Y)
            scroll.CanvasPosition = Vector2.new(0, maxScrollY)
        end
    end)
end

local function safeAttributes(obj)
    local attrs = safe(function() return obj:GetAttributes() end, {})
    local keys = {}
    for k in pairs(attrs) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    for i, k in ipairs(keys) do
        if i > 24 then
            parts[#parts + 1] = "..."
            break
        end
        parts[#parts + 1] = k .. "=" .. clean(attrs[k], 100)
    end
    return #parts > 0 and table.concat(parts, ";") or "-"
end

local function getPosition(obj)
    return safe(function()
        if obj:IsA("BasePart") then
            local p = obj.Position
            return string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z)
        end
        if obj:IsA("Attachment") then
            local p = obj.WorldPosition
            return string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z)
        end
        if obj:IsA("Model") then
            local root = obj.PrimaryPart or obj:FindFirstChild("HumanoidRootPart")
                or obj:FindFirstChildWhichIsA("BasePart", true)
            if root then
                local p = root.Position
                return string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z)
            end
        end
        return "unavailable"
    end, "read-error")
end

local function addTextAndValues(root, prefix, out, budget)
    local queue = safe(function() return root:GetChildren() end, nil)
    if not queue then
        scanWarnings[#scanWarnings + 1] = "READ_FAIL " .. fullName(root)
        return 0
    end
    local head, processed = 1, 0
    while head <= #queue and processed < budget do
        local obj = queue[head]
        head += 1
        processed += 1
        if processed % 250 == 0 then task.wait() end
        if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
            local text = safe(function() return obj.Text end, "")
            local path = fullName(obj)
            local counterLike = type(text) == "string" and (
                text:match("%d+%s*/%s*%d+") or text:lower():match("%d+%s+of%s+%d+")
            )
            if text ~= "" and (hasAny(path, QUEST_WORDS) or hasAny(text, QUEST_WORDS) or counterLike) then
                out[#out + 1] = "TEXT|" .. path .. "|" .. clean(text, 260)
            end
        elseif obj:IsA("ValueBase") then
            local value = safe(function() return obj.Value end, nil)
            local path = fullName(obj)
            if hasAny(path, QUEST_WORDS) or (type(value) == "string" and hasAny(value, QUEST_WORDS)) then
                out[#out + 1] = "VALUE|" .. path .. "|" .. clean(value, 180)
            end
        end
        for _, child in ipairs(safe(function() return obj:GetChildren() end, {})) do
            if #queue >= budget then
                scanWarnings[#scanWarnings + 1] = "DETAIL_CAP " .. prefix
                break
            end
            queue[#queue + 1] = child
        end
    end
    if head <= #queue then scanWarnings[#scanWarnings + 1] = "DETAIL_CAP " .. prefix end
    return processed
end

local function describeRemoteValue(value, depth, seen)
    local kind = typeof(value)
    if kind == "Instance" then return fullName(value) end
    if kind ~= "table" then return clean(value, 140) end
    depth = depth or 0
    seen = seen or {}
    if depth >= 2 then return "{...}" end
    if seen[value] then return "{<cycle>}" end
    seen[value] = true
    local parts, count = {}, 0
    for key, item in pairs(value) do
        count += 1
        if count > 8 then
            parts[#parts + 1] = "..."
            break
        end
        parts[#parts + 1] = clean(key, 40) .. "=" .. describeRemoteValue(item, depth + 1, seen)
    end
    seen[value] = nil
    return "{" .. table.concat(parts, ",") .. "}"
end

local function hookQuestRemotes()
    local queue = safe(function() return ReplicatedStorage:GetChildren() end, nil)
    if not queue then
        scanWarnings[#scanWarnings + 1] = "REPLICATED_STORAGE_READ_FAIL"
        return
    end
    local head, visited = 1, 0
    local referenceCapped, hookCapped = false, false
    local queueCapped = false
    while head <= #queue and visited < 8000 do
        local obj = queue[head]
        head += 1
        visited += 1
        if visited % 500 == 0 then task.wait() end
        local isRemote = safe(function() return obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") end, false)
        if isRemote and hasAny(obj.Name, REMOTE_WORDS) then
            if not remoteReferencesSeen[obj] then
                if remoteReferenceCount < MAX_REMOTE_REFERENCES then
                    remoteReferencesSeen[obj] = true
                    remoteReferenceCount += 1
                    remoteEvents[fullName(obj)] = obj.ClassName
                else
                    referenceCapped = true
                end
            end
            if obj:IsA("RemoteEvent") and not remoteHooks[obj] then
                if remoteHookCount < MAX_REMOTE_HOOKS then
                    local ok, connection = pcall(function()
                        return obj.OnClientEvent:Connect(function(...)
                            local args = table.pack(...)
                            local parts = {}
                            for i = 1, math.min(args.n, MAX_EVENT_ARGS) do
                                parts[#parts + 1] = "arg" .. i .. "<" .. typeof(args[i]) .. ">="
                                    .. describeRemoteValue(args[i], 0, {})
                            end
                            local path = fullName(obj)
                            local payload = table.concat(parts, " | ")
                            remoteEventSeq += 1
                            local eventLine = "SEQ=" .. tostring(remoteEventSeq)
                                .. "|T=" .. string.format("%.3f", os.clock())
                                .. "|" .. path .. "|" .. payload
                            if #remoteEventHistory >= MAX_REMOTE_EVENT_HISTORY then
                                table.remove(remoteEventHistory, 1)
                                remoteEventHistoryCapped = true
                            end
                            remoteEventHistory[#remoteEventHistory + 1] = eventLine
                            remoteEvents[path] = "RemoteEvent|RECEIVED|" .. payload
                        end)
                    end)
                    if ok and connection then
                        remoteHooks[obj] = connection
                        remoteHookCount += 1
                    end
                else
                    hookCapped = true
                end
            end
        end
        for _, child in ipairs(safe(function() return obj:GetChildren() end, {})) do
            if #queue >= 8000 then
                queueCapped = true
                break
            end
            queue[#queue + 1] = child
        end
    end
    if queueCapped or head <= #queue then scanWarnings[#scanWarnings + 1] = "REPLICATED_STORAGE_INDEX_CAP" end
    if referenceCapped then scanWarnings[#scanWarnings + 1] = "QUEST_REMOTE_REFERENCE_CAP" end
    if hookCapped then scanWarnings[#scanWarnings + 1] = "QUEST_REMOTE_EVENT_HOOK_CAP" end
end

local function recordPromptEvent(kind, prompt)
    local parentModel = safe(function() return prompt:FindFirstAncestorOfClass("Model") end, nil)
    promptEventSeq += 1
    local line = kind .. "|SEQ=" .. tostring(promptEventSeq)
        .. "|T=" .. string.format("%.3f", os.clock()) .. "|" .. fullName(prompt)
        .. "|NPC=" .. (parentModel and fullName(parentModel) or "unresolved")
        .. "|Action=" .. clean(safe(function() return prompt.ActionText end, ""), 80)
        .. "|Object=" .. clean(safe(function() return prompt.ObjectText end, ""), 80)
        .. "|Enabled=" .. tostring(safe(function() return prompt.Enabled end, "?"))
        .. "|Hold=" .. tostring(safe(function() return prompt.HoldDuration end, "?"))
        .. "|Distance=" .. tostring(safe(function() return prompt.MaxActivationDistance end, "?"))
    promptEvents[#promptEvents + 1] = line
    if #promptEvents > MAX_PROMPT_EVENTS then
        table.remove(promptEvents, 1)
        promptEventHistoryCapped = true
    end
end

local function hookPromptObserver()
    if not promptConnections.Shown then
        local ok, connection = pcall(function()
            return ProximityPromptService.PromptShown:Connect(function(prompt)
                recordPromptEvent("PROMPT_SHOWN", prompt)
            end)
        end)
        if ok and connection then
            promptConnections.Shown = connection
        else
            scanWarnings[#scanWarnings + 1] = "PROMPT_SHOWN_OBSERVER_UNAVAILABLE"
        end
    end
    if not promptConnections.Hidden then
        local ok, connection = pcall(function()
            return ProximityPromptService.PromptHidden:Connect(function(prompt)
                recordPromptEvent("PROMPT_HIDDEN", prompt)
            end)
        end)
        if ok and connection then
            promptConnections.Hidden = connection
        else
            scanWarnings[#scanWarnings + 1] = "PROMPT_HIDDEN_OBSERVER_UNAVAILABLE"
        end
    end
end

local function readPlayerProgress()
    local data = player:FindFirstChild("Data")
    if not data then scanWarnings[#scanWarnings + 1] = "PLAYER_DATA_ROOT_MISSING" end
    local function value(name)
        local obj = data and data:FindFirstChild(name)
        if obj and obj:IsA("ValueBase") then
            return safe(function() return obj.Value end, "read-error")
        end
        return "missing"
    end
    local levelValue = value("Level")
    if levelValue == "missing" then scanWarnings[#scanWarnings + 1] = "PLAYER_LEVEL_VALUE_MISSING" end
    local out = {
        "LEVEL=" .. clean(levelValue),
        "RACE=" .. clean(value("Race")),
        "PLACE_ID=" .. tostring(game.PlaceId),
        "JOB_ID=" .. clean(game.JobId, 80),
    }
    for _, key in ipairs({ "Sea", "World", "CurrentSea", "Quest", "QuestName", "Mission", "MissionName" }) do
        local v = value(key)
        if v ~= "missing" then out[#out + 1] = string.upper(key) .. "=" .. clean(v) end
    end
    return out
end

local function scanNPCs()
    local result = {}
    local queue = safe(function() return Workspace:GetChildren() end, nil)
    if not queue then
        scanWarnings[#scanWarnings + 1] = "WORKSPACE_NPC_SCAN_ROOT_READ_FAIL"
        return result, 0, 0
    end
    local head, visited = 1, 0
    local candidates, seen = {}, {}
    local enemyContainerNames = { enemies = true, enemy = true, mobs = true, monsters = true, monster = true }

    local function isPlayerCharacterModel(model)
        for _, otherPlayer in ipairs(Players:GetPlayers()) do
            local character = otherPlayer.Character
            if character and (model == character or safe(function() return model:IsDescendantOf(character) end, false)) then
                return true
            end
        end
        return false
    end

    local function isInsideEnemyContainer(model)
        local ancestor = model.Parent
        while ancestor and ancestor ~= Workspace do
            if enemyContainerNames[string.lower(ancestor.Name)] then return true end
            ancestor = ancestor.Parent
        end
        return false
    end

    local function addCandidate(model, reason)
        if not model or not safe(function() return model:IsA("Model") end, false) or seen[model] then return end
        if isPlayerCharacterModel(model) or isInsideEnemyContainer(model) then return end
        if #candidates >= MAX_NPC_MODELS then npcCandidateCapped = true; return end
        seen[model] = true
        candidates[#candidates + 1] = { Model = model, Reason = reason }
    end

    while head <= #queue and visited < MAX_WORLD_INDEX do
        local obj = queue[head]
        head += 1
        visited += 1
        if visited % 400 == 0 then task.wait() end
        if obj:IsA("Model") then
            local nameHit = hasAny(obj.Name, NPC_WORDS)
            local humanoid = safe(function() return obj:FindFirstChildWhichIsA("Humanoid") end, nil)
            if nameHit or humanoid then addCandidate(obj, nameHit and "NAME_HINT" or "HUMANOID_MODEL") end
        elseif obj:IsA("ProximityPrompt") or obj:IsA("ClickDetector")
            or obj:IsA("Dialog") or obj:IsA("DialogChoice") then
            local model = safe(function() return obj:FindFirstAncestorOfClass("Model") end, nil)
            addCandidate(model, "INTERACTION_ANCESTOR")
        end
        local children = safe(function() return obj:GetChildren() end, {})
        for _, child in ipairs(children) do
            if #queue >= MAX_WORLD_INDEX then break end
            queue[#queue + 1] = child
        end
    end
    if visited >= MAX_WORLD_INDEX then scanWarnings[#scanWarnings + 1] = "WORLD_INDEX_CAP" end
    if npcCandidateCapped then scanWarnings[#scanWarnings + 1] = "NPC_MODEL_CANDIDATE_CAP" end

    for candidateIndex, entry in ipairs(candidates) do
        if candidateIndex % 10 == 0 then task.wait() end
        local model = entry.Model
        local humanoid = safe(function() return model:FindFirstChildWhichIsA("Humanoid", true) end, nil)
        local interactions, detailQueue = {}, safe(function() return model:GetChildren() end, {})
        local detailHead, detailVisited, interactionCapped, detailQueueCapped = 1, 0, false, false
        while detailHead <= #detailQueue and detailVisited < MAX_NPC_DESCENDANTS do
            local child = detailQueue[detailHead]
            detailHead += 1
            detailVisited += 1
            if child:IsA("ProximityPrompt") then
                interactions[#interactions + 1] = "PROMPT|" .. fullName(child)
                    .. "|Action=" .. clean(child.ActionText, 80)
                    .. "|Object=" .. clean(child.ObjectText, 80)
                    .. "|Enabled=" .. tostring(child.Enabled)
                    .. "|Hold=" .. tostring(child.HoldDuration)
                    .. "|Distance=" .. tostring(child.MaxActivationDistance)
            elseif child:IsA("ClickDetector") then
                interactions[#interactions + 1] = "CLICK|" .. fullName(child)
                    .. "|Distance=" .. tostring(child.MaxActivationDistance)
            elseif child:IsA("Dialog") then
                interactions[#interactions + 1] = "DIALOG|" .. fullName(child)
                    .. "|Prompt=" .. clean(child.InitialPrompt, 180)
            elseif child:IsA("DialogChoice") then
                interactions[#interactions + 1] = "DIALOG_CHOICE|" .. fullName(child)
                    .. "|User=" .. clean(child.UserDialog, 100)
                    .. "|Response=" .. clean(child.ResponseDialog, 120)
            end
            if #interactions >= MAX_INTERACTIONS_PER_NPC then
                interactionCapped = true
                break
            end
            for _, grandchild in ipairs(safe(function() return child:GetChildren() end, {})) do
                if #detailQueue >= MAX_NPC_DESCENDANTS then
                    detailQueueCapped = true
                    break
                end
                detailQueue[#detailQueue + 1] = grandchild
            end
        end
        if interactionCapped or detailQueueCapped or detailHead <= #detailQueue then
            local reason = interactionCapped and "NPC_INTERACTION_COUNT_CAP " or "NPC_DETAIL_CAP "
            scanWarnings[#scanWarnings + 1] = reason .. fullName(model)
        end
        result[#result + 1] = "NPC|" .. fullName(model)
                .. "|CandidateReason=" .. entry.Reason
                .. "|Pos=" .. getPosition(model)
                .. "|Humanoid=" .. tostring(humanoid ~= nil)
                .. "|Health=" .. tostring(humanoid and safe(function() return humanoid.Health end, "?"))
                .. "|Attrs=" .. safeAttributes(model)
            for _, item in ipairs(interactions) do result[#result + 1] = "  " .. item end
    end
    return result, visited, #candidates
end

local function captureSnapshot(label)
    local snapshot = { Label = label, CapturedAt = os.clock(), Values = {}, Text = {}, Remote = {}, Prompt = {} }
    for _, line in ipairs(readPlayerProgress()) do snapshot.Values[#snapshot.Values + 1] = line end
    local guiRoot = player:FindFirstChildOfClass("PlayerGui")
    if guiRoot then
        addTextAndValues(guiRoot, "PLAYERGUI", snapshot.Text, 1000)
    else
        scanWarnings[#scanWarnings + 1] = "PLAYER_GUI_ROOT_MISSING"
    end
    local data = player:FindFirstChild("Data")
    if data then addTextAndValues(data, "DATA", snapshot.Text, 250) end
    local character = player.Character
    if character then addTextAndValues(character, "CHARACTER", snapshot.Text, 180) end
    -- Workspace text is bounded and filtered; this is not a general map/enemy dump.
    local worldQueue = safe(function() return Workspace:GetChildren() end, nil)
    if not worldQueue then
        scanWarnings[#scanWarnings + 1] = "WORKSPACE_QUEST_TEXT_READ_FAIL"
        worldQueue = {}
    end
    local worldHead, worldCount, worldQueueCapped = 1, 0, false
    while worldHead <= #worldQueue and worldCount < MAX_QUEST_OBJECTS do
        local obj = worldQueue[worldHead]
        worldHead += 1
        worldCount += 1
        if worldCount % 300 == 0 then task.wait() end
        if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
            local txt = safe(function() return obj.Text end, "")
            local path = fullName(obj)
            local counterLike = type(txt) == "string" and txt:match("%d+%s*/%s*%d+")
            if txt ~= "" and (hasAny(path, QUEST_WORDS) or hasAny(txt, QUEST_WORDS) or counterLike) then
                snapshot.Text[#snapshot.Text + 1] = "WORLD_TEXT|" .. path .. "|" .. clean(txt, 260)
            end
        end
        for _, child in ipairs(safe(function() return obj:GetChildren() end, {})) do
            if #worldQueue >= MAX_QUEST_OBJECTS then
                worldQueueCapped = true
                break
            end
            worldQueue[#worldQueue + 1] = child
        end
    end
    if worldQueueCapped or worldHead <= #worldQueue then
        scanWarnings[#scanWarnings + 1] = "WORLD_QUEST_TEXT_CAP"
    end
    for path, info in pairs(remoteEvents) do snapshot.Remote[#snapshot.Remote + 1] = "REF|" .. path .. "=" .. clean(info, 360) end
    for _, eventLine in ipairs(remoteEventHistory) do snapshot.Remote[#snapshot.Remote + 1] = "EVENT|" .. eventLine end
    for _, eventLine in ipairs(promptEvents) do snapshot.Prompt[#snapshot.Prompt + 1] = eventLine end
    if remoteEventHistoryCapped then scanWarnings[#scanWarnings + 1] = "REMOTE_EVENT_HISTORY_CAP" end
    if promptEventHistoryCapped then scanWarnings[#scanWarnings + 1] = "PROMPT_EVENT_HISTORY_CAP" end
    table.sort(snapshot.Values); table.sort(snapshot.Text); table.sort(snapshot.Remote); table.sort(snapshot.Prompt)
    return snapshot
end

local function appendSnapshot(snapshot)
    add("=== " .. snapshot.Label .. " ===")
    for _, item in ipairs(snapshot.Values) do add("PLAYER|" .. item) end
    for _, item in ipairs(snapshot.Text) do add(item) end
    for _, item in ipairs(snapshot.Remote) do add("REMOTE|" .. item) end
    for _, item in ipairs(snapshot.Prompt) do add("INTERACTION_EVIDENCE|" .. item) end
end

local function appendNewWarnings()
    if #scanWarnings <= warningCursor then return end
    add("=== NEW SCAN WARNINGS / LIMITS ===")
    for i = warningCursor + 1, #scanWarnings do
        add("WARNING|" .. scanWarnings[i])
    end
    warningCursor = #scanWarnings
end

local function updatePhaseStatus(message)
    if outputTruncated then
        statusLabel.Text = message .. " | Báo cáo đã chạm giới hạn; xem OUTPUT_TRUNCATED."
    elseif #scanWarnings > 0 then
        statusLabel.Text = message .. " | Có cảnh báo=" .. tostring(#scanWarnings) .. "; xem trong báo cáo."
    else
        statusLabel.Text = message
    end
end

local function diffSnapshots(before, after)
    add("=== CLIENT-VISIBLE CHANGES: BEFORE -> AFTER ===")
    local function diffList(a, b, prefix)
        local setA = {}
        for _, item in ipairs(a or {}) do setA[item] = true end
        local changed = 0
        for _, item in ipairs(b or {}) do
            if not setA[item] then add(prefix .. "+ " .. item); changed += 1 end
        end
        local setB = {}
        for _, item in ipairs(b or {}) do setB[item] = true end
        for _, item in ipairs(a or {}) do
            if not setB[item] then add(prefix .. "- " .. item); changed += 1 end
        end
        if changed == 0 then add(prefix .. "NO_VISIBLE_CHANGE") end
    end
    diffList(before.Values, after.Values, "PLAYER_STATE ")
    diffList(before.Text, after.Text, "QUEST_UI ")
    diffList(before.Remote, after.Remote, "REMOTE ")
    diffList(before.Prompt, after.Prompt, "INTERACTION ")
end

local function runInitialScan()
    if scanning then return end
    scanning = true
    scanWarnings = {}
    warningCursor = 0
    output = {}
    outputChars, outputTruncated, outputLineTruncated = 0, false, false
    npcCandidateCapped = false
    beforeSnapshot, afterSnapshot, progressSnapshot = nil, nil, nil
    promptEvents = {}
    promptEventSeq = 0
    promptEventHistoryCapped = false
    remoteEventHistory = {}
    remoteEventSeq = 0
    remoteEventHistoryCapped = false
    for _, connection in pairs(remoteHooks) do pcall(function() connection:Disconnect() end) end
    table.clear(remoteHooks)
    remoteEvents = {}
    remoteReferencesSeen = setmetatable({}, { __mode = "k" })
    remoteReferenceCount, remoteHookCount = 0, 0
    initialScanDone = false
    statusLabel.Text = "Đang quét đúng 2 mục còn thiếu..."
    add("KDR TWO-ITEM SCAN | READ ONLY | PlaceId=" .. tostring(game.PlaceId))
    add("TARGET 1: VERIFIED LEVEL -> QUEST -> NPC MAPPING")
    add("TARGET 2: VERIFIED QUEST INTERACTION / ACCEPT / PROGRESS / TURN-IN EVIDENCE")
    add("No broad Enemy/Map/Backpack/Character dump. No remote calls or game actions.")
    add("The UI displays the complete collected report in scrollable text chunks; no clipboard API is used.")
    local scanOk, scanErr = pcall(function()
        hookQuestRemotes()
        hookPromptObserver()
        add("=== LEVEL / PLAYER PROGRESSION ===")
        for _, line in ipairs(readPlayerProgress()) do add(line) end
        add("=== NPC / QUEST GIVER CANDIDATES ===")
        local npcs, visited, count = scanNPCs()
        add("WorkspaceIndexed=" .. tostring(visited) .. " | NPCModelCandidates=" .. tostring(count))
        for _, line in ipairs(npcs) do add(line) end
        add("=== CURRENT QUEST STATE SNAPSHOT ===")
        local snapshot = captureSnapshot("CURRENT")
        appendSnapshot(snapshot)
    end)
    if not scanOk then add("[FATAL_SCAN_ERROR] " .. clean(scanErr, 360)) end
    add("=== QUEST-NAMED REPLICATED REFERENCES ===")
    local remoteCount = 0
    for path, info in pairs(remoteEvents) do
        add("REMOTE_REF|" .. path .. "|" .. clean(info, 220))
        remoteCount += 1
    end
    if remoteCount == 0 then add("NO_QUEST_NAMED_REMOTE_REFERENCE_VISIBLE") end
    add("=== NEXT CAPTURE PROCEDURE ===")
    add("1) Press BEFORE ACCEPT immediately before manually accepting one visible quest.")
    add("2) Accept it yourself, then press AFTER ACCEPT.")
    add("3) Finish the objective and press CAPTURE PROGRESS before turning it in.")
    add("4) Turn in manually, then press AFTER TURN-IN.")
    add("All phases stay in this scroll menu. Take screenshots of each section; no clipboard copy is needed.")
    for _, warning in ipairs(scanWarnings) do add("WARNING|" .. warning) end
    warningCursor = #scanWarnings
    if outputTruncated then add("WARNING|OUTPUT_TRUNCATED - xem báo cáo hiện trong menu; dữ liệu bị giới hạn.") end
    render()
    local hasWarnings = #scanWarnings > 0 or outputTruncated
    if not scanOk then
        statusLabel.Text = "Quét lỗi; xem FATAL_SCAN_ERROR trong khung dữ liệu."
    elseif hasWarnings then
        statusLabel.Text = "Quét có cảnh báo/giới hạn. Xem WARNING trong khung dữ liệu trước khi dùng kết quả."
    else
        statusLabel.Text = "Quét nền xong. Tiếp theo bấm BEFORE ACCEPT."
    end
    initialScanDone = scanOk
    scanning = false
end

local function captureBefore()
    if not initialScanDone then
        statusLabel.Text = "Bấm SCAN 2 ITEMS trước."
        return
    end
    hookQuestRemotes()
    afterSnapshot, progressSnapshot = nil, nil
    beforeSnapshot = captureSnapshot("BEFORE_MANUAL_QUEST_ACCEPT")
    add("=== CAPTURED BEFORE ===")
    appendSnapshot(beforeSnapshot)
    appendNewWarnings()
    render()
    updatePhaseStatus("Đã lưu BEFORE. Giờ tự nhận Quest trong game rồi bấm AFTER.")
end

local function captureAfter()
    if not initialScanDone then
        statusLabel.Text = "Bấm SCAN 2 ITEMS trước."
        return
    end
    if not beforeSnapshot then
        statusLabel.Text = "Phải bấm BEFORE trước."
        return
    end
    hookQuestRemotes()
    progressSnapshot = nil
    afterSnapshot = captureSnapshot("AFTER_MANUAL_QUEST_ACCEPT")
    appendSnapshot(afterSnapshot)
    diffSnapshots(beforeSnapshot, afterSnapshot)
    add("=== ACCEPT PHASE LIMITATIONS ===")
    add("A client-side diff shows replicated changes only; it cannot prove hidden server rules or undocumented remote arguments.")
    appendNewWarnings()
    render()
    updatePhaseStatus("Đã lưu trạng thái nhận Quest. Hãy đánh bại đủ mục tiêu rồi bấm CAPTURE PROGRESS.")
end

local function captureProgress()
    if not afterSnapshot then
        statusLabel.Text = "Phải bấm AFTER ACCEPT trước."
        return
    end
    hookQuestRemotes()
    progressSnapshot = captureSnapshot("AFTER_OBJECTIVE_PROGRESS_BEFORE_TURN_IN")
    appendSnapshot(progressSnapshot)
    diffSnapshots(afterSnapshot, progressSnapshot)
    add("=== OBJECTIVE PROGRESS PHASE ===")
    add("This phase separates visible objective counters/quest state changes from the later turn-in interaction.")
    appendNewWarnings()
    render()
    updatePhaseStatus("Đã lưu tiến độ mục tiêu. Bây giờ tự trả Quest cho NPC rồi bấm AFTER TURN-IN.")
end

local function captureTurnIn()
    if not progressSnapshot then
        statusLabel.Text = "Phải bấm CAPTURE PROGRESS sau khi hoàn thành mục tiêu trước."
        return
    end
    hookQuestRemotes()
    local turnInSnapshot = captureSnapshot("AFTER_MANUAL_QUEST_TURN_IN")
    appendSnapshot(turnInSnapshot)
    diffSnapshots(progressSnapshot, turnInSnapshot)
    add("=== TURN-IN PHASE LIMITATIONS ===")
    add("No prompt/click/remote is activated by this scanner. RemoteFunction names are references only; the scanner never calls remotes.")
    add("A visible client-side diff is evidence only; hidden server rules and undocumented arguments remain unknown.")
    appendNewWarnings()
    render()
    updatePhaseStatus("Đã lưu so sánh trả Quest. Xem dữ liệu trong khung cuộn.")
end

local function disconnectAll()
    for _, connection in pairs(remoteHooks) do pcall(function() connection:Disconnect() end) end
    table.clear(remoteHooks)
    for _, connection in pairs(promptConnections) do pcall(function() connection:Disconnect() end) end
    table.clear(promptConnections)
    for _, connection in ipairs(uiConnections) do pcall(function() connection:Disconnect() end) end
    table.clear(uiConnections)
end

local playerGui = player:WaitForChild("PlayerGui")
local old = safe(function() return playerGui:FindFirstChild(UI_NAME) end, nil)
if old then pcall(function() old:Destroy() end) end

gui = Instance.new("ScreenGui")
gui.Name = UI_NAME
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 900
gui.Parent = playerGui

panel = Instance.new("Frame")
panel.Name = "Panel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.new(0.96, 0, 0.90, 0)
panel.BackgroundColor3 = Color3.fromRGB(15, 22, 19)
panel.BorderSizePixel = 0
panel.Parent = gui
local corner = Instance.new("UICorner"); corner.CornerRadius = UDim.new(0, 12); corner.Parent = panel
local sizeConstraint = Instance.new("UISizeConstraint"); sizeConstraint.MinSize = Vector2.new(260, 280); sizeConstraint.MaxSize = Vector2.new(900, 760); sizeConstraint.Parent = panel

local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.Position = UDim2.new(0, 12, 0, 8)
title.Size = UDim2.new(1, -24, 0, 28)
title.Font = Enum.Font.GothamBold
title.TextSize = 16
title.TextColor3 = Color3.fromRGB(230, 245, 235)
title.Text = "KAITUN DRACO - 2 MỤC AUTO LEVEL CÒN THIẾU"
title.Active = true
title.Parent = panel

statusLabel = Instance.new("TextLabel")
statusLabel.BackgroundTransparency = 1
statusLabel.Position = UDim2.new(0, 12, 0, 38)
statusLabel.Size = UDim2.new(1, -24, 0, 30)
statusLabel.Font = Enum.Font.Gotham
statusLabel.TextSize = 12
statusLabel.TextWrapped = true
statusLabel.TextColor3 = Color3.fromRGB(170, 220, 185)
statusLabel.Text = "Sẵn sàng. Chỉ quét 2 mục còn thiếu."
statusLabel.Parent = panel

local function makeButton(text, x, width, y, callback)
    local b = Instance.new("TextButton")
    b.Position = UDim2.new(x, 0, 0, y or 74)
    b.Size = UDim2.new(width, -6, 0, 34)
    b.BackgroundColor3 = Color3.fromRGB(35, 110, 72)
    b.TextColor3 = Color3.fromRGB(245, 250, 245)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 11
    b.Text = text
    b.Parent = panel
    local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, 7); c.Parent = b
    table.insert(uiConnections, b.Activated:Connect(function()
        local ok, err = pcall(callback)
        if not ok then
            scanning = false
            if statusLabel and statusLabel.Parent then
                statusLabel.Text = "Lỗi thao tác: " .. clean(err, 180)
            end
            add("[BUTTON_CALLBACK_ERROR] " .. clean(err, 420))
            render()
        end
    end))
    return b
end

makeButton("SCAN 2 ITEMS", 0.02, 0.30, 74, runInitialScan)
makeButton("BEFORE ACCEPT", 0.34, 0.30, 74, captureBefore)
makeButton("AFTER ACCEPT", 0.66, 0.32, 74, captureAfter)
makeButton("CAPTURE PROGRESS", 0.02, 0.47, 112, captureProgress)
makeButton("AFTER TURN-IN", 0.51, 0.47, 112, captureTurnIn)

scroll = Instance.new("ScrollingFrame")
scroll.Name = "ReportScroll"
scroll.Position = UDim2.new(0, 8, 0, 152)
scroll.Size = UDim2.new(1, -16, 1, -160)
scroll.BackgroundColor3 = Color3.fromRGB(8, 13, 11)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 8
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.Parent = panel
local scrollCorner = Instance.new("UICorner"); scrollCorner.CornerRadius = UDim.new(0, 8); scrollCorner.Parent = scroll
local reportLayout = Instance.new("UIListLayout")
reportLayout.Name = "ReportLayout"
reportLayout.SortOrder = Enum.SortOrder.LayoutOrder
reportLayout.Padding = UDim.new(0, 5)
reportLayout.Parent = scroll

local placeholder = Instance.new("TextLabel")
placeholder.BackgroundTransparency = 1
placeholder.Size = UDim2.new(1, -16, 0, 0)
placeholder.AutomaticSize = Enum.AutomaticSize.Y
placeholder.LayoutOrder = 1
placeholder.Font = Enum.Font.Code
placeholder.TextSize = 11
placeholder.TextColor3 = Color3.fromRGB(205, 225, 210)
placeholder.TextXAlignment = Enum.TextXAlignment.Left
placeholder.TextYAlignment = Enum.TextYAlignment.Top
placeholder.TextWrapped = true
placeholder.Text = "Nhấn SCAN 2 ITEMS. Kết quả sẽ hiển thị trực tiếp trong khung cuộn này; không cần sao chép clipboard."
placeholder.Parent = scroll
outputLabels[#outputLabels + 1] = placeholder

-- Touch-friendly drag handle: only the title region moves the panel.
local dragging, dragStart, panelStart = false, nil, nil
table.insert(uiConnections, title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging, dragStart, panelStart = true, input.Position, panel.Position
    end
end))
table.insert(uiConnections, UserInputService.InputChanged:Connect(function(input)
    if not dragging then return end
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement then
        local delta = input.Position - dragStart
        local camera = Workspace.CurrentCamera
        local viewport = camera and camera.ViewportSize or Vector2.new(800, 600)
        local x = panelStart.X.Scale * viewport.X + panelStart.X.Offset + delta.X
        local y = panelStart.Y.Scale * viewport.Y + panelStart.Y.Offset + delta.Y
        local minX = panel.AbsoluteSize.X * panel.AnchorPoint.X
        local maxX = viewport.X - panel.AbsoluteSize.X * (1 - panel.AnchorPoint.X)
        local minY = panel.AbsoluteSize.Y * panel.AnchorPoint.Y
        local maxY = viewport.Y - panel.AbsoluteSize.Y * (1 - panel.AnchorPoint.Y)
        panel.Position = UDim2.fromOffset(math.clamp(x, minX, maxX), math.clamp(y, minY, maxY))
    end
end))
table.insert(uiConnections, UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end))

gui.Destroying:Connect(disconnectAll)

print("[KDR TWO-ITEM SCANNER] Loaded. Results stay visible in the scroll menu. Workflow: SCAN -> BEFORE -> AFTER ACCEPT -> CAPTURE PROGRESS -> AFTER TURN-IN.")
