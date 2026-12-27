--[[
KAITUN DRACO - TWO REMAINING AUTO LEVEL DATA ITEMS | REV7 DEEP REVIEW + CAPTURE SAFETY + ROOT FIXES
READ ONLY / CLIENT-VISIBLE DATA ONLY | REV7 PHASE-SAFE CAPTURES

TARGETS (ONLY TWO):
  1) Current player Level -> observed Quest -> NPC evidence.
  2) Quest interaction / accept / progress / turn-in evidence.

A single client scan cannot establish the complete quest table for every level range.

Workflow:
  - Press SCAN TWO ITEMS to capture current Level, quest UI/state, NPC candidates,
    visible interactions, and quest-named replicated references.
  - Press CAPTURE BEFORE immediately before manually accepting a quest.
  - Manually interact with the NPC using the game's normal UI.
  - Press CAPTURE AFTER after accepting the quest.
  - Finish the target objective, then press CAPTURE PROGRESS.
  - Turn in the quest manually, then press AFTER TURN-IN.
  - Prompt, ClickDetector, and classic Dialog events are observed passively when supported.
  - Each capture is retained in the same scrollable report; phases are ordered and cannot overwrite earlier baselines.
  - Output truncation is explicitly marked; no clipboard is used.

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
local CollectionService = game:GetService("CollectionService")

local player = Players.LocalPlayer
if not player then error("LocalPlayer unavailable: run this scanner on the client.") end

local UI_NAME = "KaitunDracoTwoMissingItemsScannerRev7"
local MAX_WORLD_INDEX = 12000
local MAX_NPC_MODELS = 40
local MAX_NPC_SNAPSHOT_MODELS = 40
local MAX_NPC_SNAPSHOT_DESCENDANTS = 80
local MAX_NPC_CANDIDATE_POOL = 500
local MAX_COLLECTION_TAGS = 160
local MAX_TAGGED_NPC_INSTANCES = 400
local MAX_NPC_DESCENDANTS = 220
local MAX_INTERACTIONS_PER_NPC = 12
local MAX_QUEST_REFERENCE_OBJECTS = 5000
local MAX_QUEST_REFERENCES = 160
local MAX_PLAYERGUI_OBJECTS = 3200
local MAX_OUTPUT_CHARS = 300000
local MAX_OUTPUT_LINES = 12000
local OUTPUT_CHUNK_CHARS = 6500
local MAX_REMOTE_SCAN_OBJECTS = 10000
local MAX_REMOTE_REFERENCES = 140
local MAX_REMOTE_HOOKS = 55
local MAX_REMOTE_EVENT_HISTORY = 120
local MAX_PROMPT_EVENTS = 160
local MAX_CLICK_HOOKS = 48
local MAX_DIALOG_HOOKS = 32
local MAX_EVENT_ARGS = 6
local MAX_REMOTE_EVENT_PAYLOAD = 900

local gui, panel, statusLabel, scroll
local scanning = false
local output = {}
local outputLabels = {}
local npcSnapshotModels = {}
local npcSnapshotModelsCapped = false
local beforeSnapshot, afterSnapshot, progressSnapshot
local remoteHooks = {}
local remoteEvents = {}
local remoteDescendantConnection = nil
local interactionDescendantConnection = nil
local remoteScanDone = false
local promptEvents = {}
local promptEventSeq = 0
local promptEventHistoryCapped = false
local promptConnections = {}
local clickConnections = {}
local dialogConnections = {}
local clickHookCount = 0
local dialogHookCount = 0
local remoteEventHistory = {}
local remoteEventSeq = 0
local remoteEventHistoryCapped = false
local remoteEventPayloadCapped = false
local remoteReferencesSeen = setmetatable({}, { __mode = "k" })
local scanWarnings = {}
local scanWarningSet = {}
local warningCursor = 0
local operationBusy = false
local outputChars = 0
local captureStage = 0 -- 0=ready, 1=BEFORE, 2=AFTER, 3=PROGRESS, 4=TURN-IN complete
local remoteHookCount = 0
local remoteReferenceCount = 0
local outputTruncated = false
local initialScanDone = false
local questReferenceScanDone = false
local uiConnections = {}

local function safe(fn, fallback)
    local ok, value = pcall(fn)
    if ok then return value end
    return fallback
end

local function clean(value, limit)
    local ok, rendered = pcall(tostring, value == nil and "" or value)
    local s = ok and rendered or "<tostring-error>"
    s = s:gsub("[\r\n\t]", " "):gsub("%s%s+", " ")
    local cap = math.max(4, math.floor(tonumber(limit) or 240))
    if #s > cap then
        local cut = cap - 3
        -- Avoid cutting a UTF-8 continuation sequence in the middle of a character.
        while cut > 0 do
            local nextByte = s:byte(cut + 1)
            if not nextByte or nextByte < 128 or nextByte > 191 then break end
            cut -= 1
        end
        s = s:sub(1, cut) .. "..."
    end
    return s
end

local function fullName(obj)
    return safe(function() return obj:GetFullName() end,
        safe(function() return obj.Name end, "<nil>"))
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

local function addWarning(message)
    local key = tostring(message)
    if scanWarningSet[key] then return end
    scanWarningSet[key] = true
    scanWarnings[#scanWarnings + 1] = key
end

local TRUNCATION_MARKER = "[OUTPUT_TRUNCATED] Report reached a safety limit; later output was omitted."
local function add(line)
    if outputTruncated then return end
    line = clean(line, 1800)
    -- Reserve one line and enough characters for an explicit truncation marker.
    if #output >= MAX_OUTPUT_LINES - 1
        or outputChars + #line + 1 > MAX_OUTPUT_CHARS - #TRUNCATION_MARKER - 1 then
        outputTruncated = true
        if #output < MAX_OUTPUT_LINES then
            output[#output + 1] = TRUNCATION_MARKER
            outputChars += #TRUNCATION_MARKER + 1
        end
        return
    end
    output[#output + 1] = line
    outputChars += #line + 1
end

local function render(scrollToBottom)
    if not scroll then return end
    if scrollToBottom == nil then scrollToBottom = true end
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
        label.TextSize = 12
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
        -- Let UIListLayout/AutomaticCanvasSize calculate after labels are recreated.
        task.wait()
        if scroll and scroll.Parent then
            if scrollToBottom then
                local maxScrollY = math.max(0, scroll.AbsoluteCanvasSize.Y - scroll.AbsoluteSize.Y)
                scroll.CanvasPosition = Vector2.new(0, maxScrollY)
            else
                scroll.CanvasPosition = Vector2.new(0, 0)
            end
        end
    end)
end

local function safeTags(obj)
    local tags = safe(function() return CollectionService:GetTags(obj) end, nil)
    if not tags then return "unavailable" end
    table.sort(tags)
    local parts = {}
    for i, tag in ipairs(tags) do
        if i > 12 then
            parts[#parts + 1] = "..."
            break
        end
        parts[#parts + 1] = clean(tag, 48)
    end
    return #parts > 0 and table.concat(parts, ",") or "-"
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
        local attributeValue = attrs[k]
        local rendered = typeof(attributeValue) == "Instance" and fullName(attributeValue) or clean(attributeValue, 100)
        parts[#parts + 1] = k .. "=" .. rendered
    end
    return #parts > 0 and table.concat(parts, ";") or "-"
end

local function getRootPart(obj)
    return safe(function()
        if obj:IsA("BasePart") then return obj end
        if obj:IsA("Model") then
            return obj.PrimaryPart or obj:FindFirstChild("HumanoidRootPart")
                or obj:FindFirstChildWhichIsA("BasePart", true)
        end
        return nil
    end, nil)
end

local function getPosition(obj)
    return safe(function()
        local root = getRootPart(obj)
        if not root then return "unavailable" end
        local p = root.Position
        return string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z)
    end, "read-error")
end

local function getDistanceToPlayer(obj)
    return safe(function()
        local character = player.Character
        if not character then return "unavailable" end
        local playerRoot = getRootPart(character)
        local targetRoot = getRootPart(obj)
        if not playerRoot or not targetRoot then return "unavailable" end
        return string.format("%.1f", (playerRoot.Position - targetRoot.Position).Magnitude)
    end, "unavailable")
end

local EXCLUDED_WORLD_CONTAINERS = {
    enemies = true, enemy = true, mobs = true, mob = true,
    monsters = true, monster = true, raidnpcs = true, raid_enemies = true,
}

local function isExcludedWorldContainer(obj)
    if not obj or not safe(function() return obj:IsA("Folder") or obj:IsA("Model") end, false) then
        return false
    end
    local lowerName = string.lower(obj.Name)
    if EXCLUDED_WORLD_CONTAINERS[lowerName] then return true end
    -- Catch numbered/variant folders without excluding a named NPC model such as "Boss NPC".
    if lowerName:match("^enemies?%d*$") or lowerName:match("^mobs?%d*$")
        or lowerName:match("^monsters?%d*$") then
        return true
    end
    return false
end

local function addTextAndValues(root, prefix, out, budget)
    local queue = safe(function() return root:GetChildren() end, nil)
    if not queue then
        addWarning("READ_FAIL " .. fullName(root))
        return 0
    end
    local head, processed, capped = 1, 0, false
    while head <= #queue and processed < budget do
        local obj = queue[head]
        head += 1
        processed += 1
        if processed % 250 == 0 then task.wait() end
        local isScannerGui = gui and safe(function()
            return obj == gui or obj:IsDescendantOf(gui)
        end, false)
        if not isScannerGui then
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
                local renderedValue = typeof(value) == "Instance" and fullName(value) or clean(value, 180)
                if hasAny(path, QUEST_WORDS) or (type(value) == "string" and hasAny(value, QUEST_WORDS)) then
                    out[#out + 1] = "VALUE|" .. path .. "|" .. renderedValue
                end
            end
            local children = safe(function() return obj:GetChildren() end, {})
            for _, child in ipairs(children) do
                if #queue >= budget then
                    capped = true
                    break
                end
                queue[#queue + 1] = child
            end
        end
        if capped then break end
    end
    if capped or head <= #queue then addWarning("DETAIL_CAP " .. prefix .. " (budget=" .. tostring(budget) .. "; this section was safely capped once)") end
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

local function registerQuestRemote(obj)
    if not obj or not safe(function() return obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") end, false) then
        return
    end
    local path = fullName(obj)
    if not hasAny(obj.Name, REMOTE_WORDS) and not hasAny(path, REMOTE_WORDS) then return end
    if not remoteReferencesSeen[obj] then
        if remoteReferenceCount < MAX_REMOTE_REFERENCES then
            remoteReferencesSeen[obj] = true
            remoteReferenceCount += 1
            remoteEvents[path] = obj.ClassName
        else
            addWarning("QUEST_REMOTE_REFERENCE_CAP")
        end
    end

    if obj:IsA("RemoteEvent") and not remoteHooks[obj] then
        if remoteHookCount >= MAX_REMOTE_HOOKS then
            addWarning("QUEST_REMOTE_EVENT_HOOK_CAP")
            return
        end
        local ok, connection = pcall(function()
            return obj.OnClientEvent:Connect(function(...)
                local args = table.pack(...)
                local callbackOk, callbackErr = pcall(function()
                local parts = {}
                for i = 1, math.min(args.n, MAX_EVENT_ARGS) do
                    parts[#parts + 1] = "arg" .. i .. "<" .. typeof(args[i]) .. ">="
                        .. describeRemoteValue(args[i], 0, {})
                end
                if args.n > MAX_EVENT_ARGS then
                    parts[#parts + 1] = "...(" .. tostring(args.n - MAX_EVENT_ARGS) .. " more args)"
                end
                local payload = table.concat(parts, " | ")
                if #payload > MAX_REMOTE_EVENT_PAYLOAD then
                    payload = payload:sub(1, MAX_REMOTE_EVENT_PAYLOAD - 3) .. "..."
                    remoteEventPayloadCapped = true
                end
                remoteEventSeq += 1
                local eventLine = "SEQ=" .. tostring(remoteEventSeq)
                    .. "|T=" .. string.format("%.3f", os.clock())
                    .. "|" .. fullName(obj) .. "|" .. payload
                if #remoteEventHistory >= MAX_REMOTE_EVENT_HISTORY then
                    table.remove(remoteEventHistory, 1)
                    remoteEventHistoryCapped = true
                end
                remoteEventHistory[#remoteEventHistory + 1] = eventLine
                end)
                if not callbackOk then
                    addWarning("REMOTE_EVENT_CAPTURE_ERROR " .. clean(callbackErr, 140))
                end
            end)
        end)
        if ok and connection then
            remoteHooks[obj] = connection
            remoteHookCount += 1
        else
            addWarning("REMOTE_EVENT_HOOK_FAILED " .. path)
        end
    end
end

local function hookQuestRemotes()
    if not remoteDescendantConnection then
        local ok, connection = pcall(function()
            return game.DescendantAdded:Connect(function(obj)
                local okRegister, registerError = pcall(registerQuestRemote, obj)
                if not okRegister then
                    addWarning("DYNAMIC_REMOTE_REGISTER_ERROR " .. clean(registerError, 140))
                end
            end)
        end)
        if ok and connection then
            remoteDescendantConnection = connection
        else
            addWarning("DYNAMIC_REMOTE_OBSERVER_UNAVAILABLE")
        end
    end
    if remoteScanDone then return end

    local roots = {}
    local function addRoot(root)
        if root then roots[#roots + 1] = root end
    end
    addRoot(ReplicatedStorage)
    addRoot(safe(function() return game:GetService("ReplicatedFirst") end, nil))
    addRoot(safe(function() return player:FindFirstChild("PlayerScripts") end, nil))
    addRoot(safe(function() return player:FindFirstChildOfClass("PlayerGui") end, nil))
    addRoot(Workspace)

    -- Seed the queue with roots themselves, not every direct child of the first
    -- root. This gives PlayerScripts/PlayerGui/Workspace a chance to be visited
    -- even when ReplicatedStorage contains many direct children.
    local queue, queuedRoots = {}, {}
    for _, root in ipairs(roots) do
        if not queuedRoots[root] then
            queuedRoots[root] = true
            queue[#queue + 1] = root
        end
    end

    local head, visited = 1, 0
    while head <= #queue and visited < MAX_REMOTE_SCAN_OBJECTS do
        local obj = queue[head]
        head += 1
        visited += 1
        if visited % 500 == 0 then task.wait() end
        registerQuestRemote(obj)
        local children = isExcludedWorldContainer(obj) and {} or safe(function() return obj:GetChildren() end, {})
        for _, child in ipairs(children) do
            if #queue >= MAX_REMOTE_SCAN_OBJECTS then
                addWarning("QUEST_REMOTE_SCAN_QUEUE_CAP")
                break
            end
            queue[#queue + 1] = child
        end
    end
    if head <= #queue then addWarning("QUEST_REMOTE_SCAN_OBJECT_CAP") end
    remoteScanDone = true
end

local function appendInteractionHistory(line)
    promptEvents[#promptEvents + 1] = line
    if #promptEvents > MAX_PROMPT_EVENTS then
        table.remove(promptEvents, 1)
        promptEventHistoryCapped = true
    end
end

local function recordPromptEvent(kind, prompt, eventArgument)
    local parentModel = safe(function() return prompt:FindFirstAncestorOfClass("Model") end, nil)
    local argumentField = ""
    if eventArgument ~= nil then
        local argumentType = typeof(eventArgument)
        if argumentType == "EnumItem" then
            argumentField = "|InputType=" .. clean(eventArgument, 40)
        elseif argumentType == "Instance" and safe(function() return eventArgument:IsA("Player") end, false) then
            argumentField = "|PlayerArg=" .. (eventArgument == player and "LocalPlayer" or "OtherPlayer")
        else
            argumentField = "|EventArg=" .. clean(eventArgument, 60)
        end
    end
    promptEventSeq += 1
    local line = kind .. "|SEQ=" .. tostring(promptEventSeq)
        .. "|T=" .. string.format("%.3f", os.clock()) .. "|" .. fullName(prompt)
        .. "|NPC=" .. (parentModel and fullName(parentModel) or "unresolved")
        .. "|Action=" .. clean(safe(function() return prompt.ActionText end, ""), 80)
        .. "|Object=" .. clean(safe(function() return prompt.ObjectText end, ""), 80)
        .. "|Enabled=" .. tostring(safe(function() return prompt.Enabled end, "?"))
        .. "|Hold=" .. tostring(safe(function() return prompt.HoldDuration end, "?"))
        .. "|Distance=" .. tostring(safe(function() return prompt.MaxActivationDistance end, "?"))
        .. argumentField
    appendInteractionHistory(line)
end

local function hookPromptObserver()
    local observers = {
        { Key = "Shown", Signal = "PromptShown", Label = "PROMPT_SHOWN" },
        { Key = "Hidden", Signal = "PromptHidden", Label = "PROMPT_HIDDEN" },
        { Key = "HoldBegan", Signal = "PromptButtonHoldBegan", Label = "PROMPT_HOLD_BEGAN" },
        { Key = "HoldEnded", Signal = "PromptButtonHoldEnded", Label = "PROMPT_HOLD_ENDED" },
        { Key = "Triggered", Signal = "PromptTriggered", Label = "PROMPT_TRIGGERED" },
        { Key = "TriggerEnded", Signal = "PromptTriggerEnded", Label = "PROMPT_TRIGGER_ENDED" },
    }
    for _, observer in ipairs(observers) do
        if not promptConnections[observer.Key] then
            local signal = safe(function() return ProximityPromptService[observer.Signal] end, nil)
            if signal then
                local ok, connection = pcall(function()
                    return signal:Connect(function(prompt, eventArgument)
                        -- These four events include the Player who interacted. Ignore
                        -- other players so their activity cannot contaminate this capture.
                        local hasPlayerArgument = observer.Key == "HoldBegan"
                            or observer.Key == "HoldEnded"
                            or observer.Key == "Triggered"
                            or observer.Key == "TriggerEnded"
                        if hasPlayerArgument and eventArgument ~= player then return end
                        recordPromptEvent(observer.Label, prompt, eventArgument)
                    end)
                end)
                if ok and connection then
                    promptConnections[observer.Key] = connection
                else
                    addWarning(observer.Label .. "_OBSERVER_UNAVAILABLE")
                end
            else
                addWarning(observer.Label .. "_SIGNAL_UNAVAILABLE")
            end
        end
    end
end

local function hookClickDetector(detector)
    if clickConnections[detector] then return end
    if clickHookCount >= MAX_CLICK_HOOKS then
        addWarning("CLICK_DETECTOR_HOOK_CAP")
        return
    end
    local ok, connection = pcall(function()
        return detector.MouseClick:Connect(function(clicker)
            if clicker ~= player then return end
            promptEventSeq += 1
            local parentModel = safe(function() return detector:FindFirstAncestorOfClass("Model") end, nil)
            local line = "CLICK_DETECTOR_TRIGGERED|SEQ=" .. tostring(promptEventSeq)
                .. "|T=" .. string.format("%.3f", os.clock())
                .. "|" .. fullName(detector)
                .. "|NPC=" .. (parentModel and fullName(parentModel) or "unresolved")
                .. "|Clicker=LocalPlayer"
            appendInteractionHistory(line)
        end)
    end)
    if ok and connection then
        clickConnections[detector] = connection
        clickHookCount += 1
    else
        addWarning("CLICK_DETECTOR_HOOK_FAILED " .. fullName(detector))
    end
end

local function hookDialogObserver(dialog)
    if dialogConnections[dialog] then return end
    if dialogHookCount >= MAX_DIALOG_HOOKS then
        addWarning("DIALOG_CHOICE_HOOK_CAP")
        return
    end
    local ok, connection = pcall(function()
        return dialog.DialogChoiceSelected:Connect(function(dialogPlayer, choice)
            if dialogPlayer ~= player then return end
            promptEventSeq += 1
            local parentModel = safe(function() return dialog:FindFirstAncestorOfClass("Model") end, nil)
            local line = "DIALOG_CHOICE_SELECTED|SEQ=" .. tostring(promptEventSeq)
                .. "|T=" .. string.format("%.3f", os.clock())
                .. "|DIALOG=" .. fullName(dialog)
                .. "|NPC=" .. (parentModel and fullName(parentModel) or "unresolved")
                .. "|CHOICE=" .. fullName(choice)
                .. "|User=" .. clean(safe(function() return choice.UserDialog end, ""), 120)
                .. "|Response=" .. clean(safe(function() return choice.ResponseDialog end, ""), 160)
            appendInteractionHistory(line)
        end)
    end)
    if ok and connection then
        dialogConnections[dialog] = connection
        dialogHookCount += 1
    else
        addWarning("DIALOG_CHOICE_HOOK_FAILED " .. fullName(dialog))
    end
end

local function isUnderTrackedNpc(obj)
    for _, model in ipairs(npcSnapshotModels) do
        if model and safe(function() return obj == model or obj:IsDescendantOf(model) end, false) then
            return true
        end
    end
    return false
end

local function hookDynamicInteractions()
    if interactionDescendantConnection then return end
    local ok, connection = pcall(function()
        return Workspace.DescendantAdded:Connect(function(obj)
            local okHook, hookError = pcall(function()
                local classIsClick = obj:IsA("ClickDetector")
                local classIsDialog = obj:IsA("Dialog")
                local classIsChoice = obj:IsA("DialogChoice")
                if not (classIsClick or classIsDialog or classIsChoice) then return end
                local path = fullName(obj)
                -- Keep the hook set focused and bounded. Tracked NPC ancestry is also
                -- accepted, including NPCs whose names do not contain quest keywords.
                if not isUnderTrackedNpc(obj)
                    and not hasAny(path, { "npc", "quest", "mission", "giver", "trainer", "citizen" }) then return end
                if classIsClick then
                    hookClickDetector(obj)
                elseif classIsDialog then
                    hookDialogObserver(obj)
                else
                    local dialog = safe(function() return obj:FindFirstAncestorOfClass("Dialog") end, nil)
                    if dialog then hookDialogObserver(dialog) end
                end
            end)
            if not okHook then addWarning("DYNAMIC_INTERACTION_HOOK_ERROR " .. clean(hookError, 140)) end
        end)
    end)
    if ok and connection then
        interactionDescendantConnection = connection
    else
        addWarning("DYNAMIC_INTERACTION_OBSERVER_UNAVAILABLE")
    end
end

local function readPlayerProgress()
    local data = safe(function() return player:FindFirstChild("Data") end, nil)
    local leaderstats = safe(function() return player:FindFirstChild("leaderstats") end, nil)
    if not data and not leaderstats then
        addWarning("PLAYER_PROGRESS_ROOTS_MISSING")
    elseif not data then
        addWarning("PLAYER_DATA_ROOT_MISSING_USING_LEADERSTATS_OR_ATTRIBUTES")
    end

    local valueRoots = {}
    if data then valueRoots[#valueRoots + 1] = data end
    if leaderstats then valueRoots[#valueRoots + 1] = leaderstats end

    local function findValueObject(root, name)
        if not root then return nil end
        local direct = safe(function() return root:FindFirstChild(name) end, nil)
        if direct and safe(function() return direct:IsA("ValueBase") end, false) then
            return direct
        end
        local nested = safe(function() return root:FindFirstChild(name, true) end, nil)
        if nested and safe(function() return nested:IsA("ValueBase") end, false) then
            return nested
        end
        -- FindFirstChild(name, true) may return a same-named Folder before the
        -- actual ValueBase. Search remaining descendants for an exact ValueBase match.
        for _, descendant in ipairs(safe(function() return root:GetDescendants() end, {})) do
            if safe(function() return descendant.Name == name and descendant:IsA("ValueBase") end, false) then
                return descendant
            end
        end
        return nil
    end

    local function value(name)
        for _, root in ipairs(valueRoots) do
            local obj = findValueObject(root, name)
            if obj then return safe(function() return obj.Value end, "read-error") end
        end
        for _, root in ipairs(valueRoots) do
            local attribute = safe(function() return root:GetAttribute(name) end, nil)
            if attribute ~= nil then return attribute end
        end
        local playerAttribute = safe(function() return player:GetAttribute(name) end, nil)
        if playerAttribute ~= nil then return playerAttribute end
        return "missing"
    end

    local function valueSource(name)
        for _, root in ipairs(valueRoots) do
            local obj = findValueObject(root, name)
            if obj then return fullName(obj) end
        end
        for _, root in ipairs(valueRoots) do
            if safe(function() return root:GetAttribute(name) end, nil) ~= nil then
                return fullName(root) .. "[ATTRIBUTE]"
            end
        end
        if safe(function() return player:GetAttribute(name) end, nil) ~= nil then
            return "PLAYER[ATTRIBUTE]"
        end
        return "NONE"
    end

    local function renderValue(valueToRender, limit)
        if typeof(valueToRender) == "Instance" then return fullName(valueToRender) end
        return clean(valueToRender, limit)
    end

    local levelValue = value("Level")
    local levelSource = valueSource("Level")
    if levelValue == "missing" then addWarning("PLAYER_LEVEL_VALUE_MISSING") end
    local character = safe(function() return player.Character end, nil)
    local out = {
        "LEVEL=" .. renderValue(levelValue),
        "LEVEL_SOURCE=" .. renderValue(levelSource),
        "RACE=" .. renderValue(value("Race")),
        "RACE_VERSION=" .. renderValue(value("RaceVersion")),
        "PLACE_ID=" .. tostring(game.PlaceId),
        "JOB_ID=" .. clean(game.JobId, 80),
        "PLAYER_POSITION=" .. (character and getPosition(character) or "character-unavailable"),
    }
    for _, key in ipairs({ "Sea", "World", "CurrentSea", "Quest", "QuestName", "Mission", "MissionName", "Exp", "Beli", "Fragments" }) do
        local v = value(key)
        if v ~= "missing" then
            out[#out + 1] = string.upper(key) .. "=" .. renderValue(v)
            out[#out + 1] = string.upper(key) .. "_SOURCE=" .. renderValue(valueSource(key), 240)
        end
    end
    return out
end

local function scanNPCs()
    local result = {}
    local queue = safe(function() return Workspace:GetChildren() end, nil)
    if not queue then
        addWarning("WORKSPACE_NPC_SCAN_ROOT_READ_FAIL")
        return result, 0, 0, 0
    end

    local head, visited = 1, 0
    local candidateMap, candidates = {}, {}
    local candidatePoolCapped, worldQueueCapped = false, false
    if #queue > MAX_WORLD_INDEX then
        while #queue > MAX_WORLD_INDEX do table.remove(queue) end
        worldQueueCapped = true
        addWarning("WORLD_ROOT_CHILDREN_CAPPED")
    end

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
            if isExcludedWorldContainer(ancestor) then return true end
            ancestor = ancestor.Parent
        end
        return false
    end

    local function isInsideNpcContainer(model)
        local ancestor = model.Parent
        while ancestor and ancestor ~= Workspace do
            local lowerName = string.lower(ancestor.Name)
            if lowerName == "npcs" or lowerName == "npc" or lowerName == "questnpcs"
                or lowerName == "questgivers" or lowerName == "quest_givers" then
                return true
            end
            ancestor = ancestor.Parent
        end
        return false
    end

    local function addCandidate(model, reason, score, evidenceSource)
        if not model or not safe(function() return model:IsA("Model") end, false) then return end
        if isPlayerCharacterModel(model) or isInsideEnemyContainer(model) then return end
        local entry = candidateMap[model]
        if entry then
            entry.Score = math.max(entry.Score, score)
            entry.Reasons[reason] = true
            if evidenceSource then
                entry.EvidenceSources = entry.EvidenceSources or {}
                entry.EvidenceSources[evidenceSource] = true
            end
            return
        end
        if #candidates >= MAX_NPC_CANDIDATE_POOL then
            candidatePoolCapped = true
            local worstIndex, worstEntry = nil, nil
            for index, existing in ipairs(candidates) do
                if not worstEntry or existing.Score < worstEntry.Score
                    or (existing.Score == worstEntry.Score and fullName(existing.Model) > fullName(worstEntry.Model)) then
                    worstIndex, worstEntry = index, existing
                end
            end
            if not worstEntry or score < worstEntry.Score
                or (score == worstEntry.Score and fullName(model) >= fullName(worstEntry.Model)) then
                return
            end
            candidateMap[worstEntry.Model] = nil
            table.remove(candidates, worstIndex)
        end
        entry = { Model = model, Score = score, Reasons = { [reason] = true }, EvidenceSources = {} }
        if evidenceSource then entry.EvidenceSources[evidenceSource] = true end
        candidateMap[model] = entry
        candidates[#candidates + 1] = entry
    end

    local function addInteractionAncestors(obj, reason)
        local ancestor = safe(function() return obj:FindFirstAncestorOfClass("Model") end, nil)
        local depth = 0
        while ancestor and ancestor ~= Workspace and depth < 4 do
            addCandidate(ancestor, reason, depth == 0 and 95 or 72 - depth)
            ancestor = ancestor.Parent
            while ancestor and not ancestor:IsA("Model") and ancestor ~= Workspace do
                ancestor = ancestor.Parent
            end
            depth += 1
        end
    end

    -- CollectionService tags can identify NPC/quest models even when their names and
    -- parent folders are generic. Only read tag metadata; never mutate tags.
    local allTags = safe(function() return CollectionService:GetAllTags() end, nil)
    if allTags then
        table.sort(allTags)
        local tagCount, taggedInstanceCount, tagScanCapped = 0, 0, false
        for _, tag in ipairs(allTags) do
            if tagCount >= MAX_COLLECTION_TAGS then
                tagScanCapped = true
                break
            end
            local lowerTag = string.lower(tag)
            if hasAny(lowerTag, { "npc", "quest", "mission", "giver", "trainer" }) then
                tagCount += 1
                local tagged = safe(function() return CollectionService:GetTagged(tag) end, nil)
                if not tagged then
                    addWarning("COLLECTION_TAG_READ_FAIL " .. clean(tag, 64))
                else
                    for _, taggedObject in ipairs(tagged) do
                        taggedInstanceCount += 1
                        if taggedInstanceCount > MAX_TAGGED_NPC_INSTANCES then
                            tagScanCapped = true
                            break
                        end
                        local model = safe(function()
                            if taggedObject:IsA("Model") then return taggedObject end
                            return taggedObject:FindFirstAncestorOfClass("Model")
                        end, nil)
                        if model and safe(function() return model:IsDescendantOf(Workspace) end, false) then
                            local score = 122
                            if hasAny(lowerTag, { "quest", "mission", "giver" }) then
                                score = 150
                            elseif lowerTag:find("npc", 1, true) then
                                score = 132
                            elseif lowerTag:find("trainer", 1, true) then
                                score = 105
                            end
                            addCandidate(model, "COLLECTION_TAG:" .. clean(tag, 48), score, fullName(taggedObject))
                        end
                    end
                end
            end
            if tagScanCapped then break end
        end
        if tagScanCapped then
            addWarning("COLLECTION_TAG_SCAN_CAP tags=" .. tostring(tagCount)
                .. " tagged_instances=" .. tostring(taggedInstanceCount))
        end
    else
        addWarning("COLLECTION_SERVICE_TAGS_UNAVAILABLE")
    end

    while head <= #queue and visited < MAX_WORLD_INDEX do
        local obj = queue[head]
        head += 1
        visited += 1
        if visited % 400 == 0 then task.wait() end

        if obj:IsA("Model") and hasAny(obj.Name, NPC_WORDS) then
            local lowerName = string.lower(obj.Name)
            local score = lowerName:find("npc", 1, true) and 80 or 105
            if lowerName:find("quest", 1, true) or lowerName:find("mission", 1, true)
                or lowerName:find("giver", 1, true) then
                score = 150
            elseif lowerName:find("trainer", 1, true) then
                score = 88
            elseif lowerName:find("citizen", 1, true) then
                score = 70
            elseif lowerName:find("dealer", 1, true) then
                score = 60
            end
            if isInsideNpcContainer(obj) then score = math.max(score, 115) end
            addCandidate(obj, "NAME_HINT", score)
        elseif obj:IsA("Model") and isInsideNpcContainer(obj) then
            addCandidate(obj, "NPC_CONTAINER_MODEL", 115)
        elseif obj:IsA("ProximityPrompt") then
            addInteractionAncestors(obj, "PROXIMITY_PROMPT_ANCESTOR")
        elseif obj:IsA("ClickDetector") then
            addInteractionAncestors(obj, "CLICK_DETECTOR_ANCESTOR")
        elseif obj:IsA("Dialog") or obj:IsA("DialogChoice") then
            addInteractionAncestors(obj, "DIALOG_ANCESTOR")
        elseif obj:IsA("Model") then
            local hasHumanoid = safe(function() return obj:FindFirstChildWhichIsA("Humanoid", true) ~= nil end, false)
            if hasHumanoid then
                addCandidate(obj, "LOW_CONFIDENCE_HUMANOID_MODEL", 48)
            end
        end

        if not isExcludedWorldContainer(obj) then
            local children = safe(function() return obj:GetChildren() end, {})
            for _, child in ipairs(children) do
                if #queue >= MAX_WORLD_INDEX then
                    worldQueueCapped = true
                    break
                end
                queue[#queue + 1] = child
            end
        end
    end
    if worldQueueCapped or head <= #queue then addWarning("WORLD_INDEX_CAP") end
    if candidatePoolCapped then addWarning("NPC_CANDIDATE_POOL_CAP") end

    for _, entry in ipairs(candidates) do
        entry.Distance = safe(function()
            local character = player.Character
            local playerRoot = character and getRootPart(character)
            local npcRoot = getRootPart(entry.Model)
            if not playerRoot or not npcRoot then return math.huge end
            return (playerRoot.Position - npcRoot.Position).Magnitude
        end, math.huge)
    end
    table.sort(candidates, function(a, b)
        if a.Score ~= b.Score then return a.Score > b.Score end
        if a.Distance ~= b.Distance then return a.Distance < b.Distance end
        return fullName(a.Model) < fullName(b.Model)
    end)
    local selectedCount = math.min(#candidates, MAX_NPC_MODELS)
    if #candidates == 0 then
        addWarning("NO_NPC_QUEST_CANDIDATES_FOUND_WITH_VISIBLE_NAME_OR_INTERACTION_EVIDENCE")
    elseif #candidates > MAX_NPC_MODELS then
        addWarning("NPC_MODEL_CANDIDATE_CAP detailed=" .. tostring(selectedCount) .. " candidate_pool=" .. tostring(#candidates))
    end

    local detailCapCount, textCapCount = 0, 0
    local detailCapExamples, textCapExamples = {}, {}
    npcSnapshotModels = {}
    npcSnapshotModelsCapped = #candidates > MAX_NPC_SNAPSHOT_MODELS
    for candidateIndex = 1, selectedCount do
        if candidateIndex % 10 == 0 then task.wait() end
        local entry = candidates[candidateIndex]
        local model = entry.Model
        local humanoid = safe(function() return model:FindFirstChildWhichIsA("Humanoid", true) end, nil)
        local interactions, detailQueue = {}, safe(function() return model:GetChildren() end, {})
        local detailHead, detailVisited, detailQueueCapped = 1, 0, false
        local interactionCount, textCount = 0, 0
        local interactionCapped, textCapped = false, false
        local MAX_NPC_TEXT_ITEMS = 10
        while detailHead <= #detailQueue and detailVisited < MAX_NPC_DESCENDANTS do
            local child = detailQueue[detailHead]
            detailHead += 1
            detailVisited += 1
            if child:IsA("TextLabel") or child:IsA("TextButton") or child:IsA("TextBox") then
                local visibleText = safe(function() return child.Text end, "")
                if visibleText ~= "" then
                    if textCount < MAX_NPC_TEXT_ITEMS then
                        interactions[#interactions + 1] = "TEXT|" .. fullName(child) .. "|" .. clean(visibleText, 220)
                        textCount += 1
                    else
                        textCapped = true
                    end
                end
            elseif child:IsA("ProximityPrompt") then
                interactionCount += 1
                interactions[#interactions + 1] = "PROMPT|" .. fullName(child)
                    .. "|Action=" .. clean(child.ActionText, 80)
                    .. "|Object=" .. clean(child.ObjectText, 80)
                    .. "|Enabled=" .. tostring(child.Enabled)
                    .. "|Hold=" .. tostring(child.HoldDuration)
                    .. "|Distance=" .. tostring(child.MaxActivationDistance)
            elseif child:IsA("ClickDetector") then
                hookClickDetector(child)
                interactionCount += 1
                interactions[#interactions + 1] = "CLICK|" .. fullName(child)
                    .. "|Distance=" .. tostring(child.MaxActivationDistance)
            elseif child:IsA("Dialog") then
                hookDialogObserver(child)
                interactionCount += 1
                interactions[#interactions + 1] = "DIALOG|" .. fullName(child)
                    .. "|Prompt=" .. clean(child.InitialPrompt, 180)
            elseif child:IsA("DialogChoice") then
                interactionCount += 1
                interactions[#interactions + 1] = "DIALOG_CHOICE|" .. fullName(child)
                    .. "|User=" .. clean(child.UserDialog, 100)
                    .. "|Response=" .. clean(child.ResponseDialog, 120)
            end
            if interactionCount >= MAX_INTERACTIONS_PER_NPC then
                -- Count both queued nodes and this node's children: children have not
                -- been enqueued yet at this point in the traversal.
                local hasUnvisitedChildren = safe(function() return #child:GetChildren() > 0 end, false)
                interactionCapped = detailHead <= #detailQueue or hasUnvisitedChildren
                break
            end
            local grandchildren = safe(function() return child:GetChildren() end, {})
            for _, grandchild in ipairs(grandchildren) do
                if #detailQueue >= MAX_NPC_DESCENDANTS then
                    detailQueueCapped = true
                    break
                end
                detailQueue[#detailQueue + 1] = grandchild
            end
        end
        if detailVisited >= MAX_NPC_DESCENDANTS and detailHead <= #detailQueue then detailQueueCapped = true end
        if interactionCapped or detailQueueCapped then
            detailCapCount += 1
            if #detailCapExamples < 4 then detailCapExamples[#detailCapExamples + 1] = fullName(model) end
        end
        if textCapped then
            textCapCount += 1
            if #textCapExamples < 4 then textCapExamples[#textCapExamples + 1] = fullName(model) end
        end
        local reasonList = {}
        for reason in pairs(entry.Reasons) do reasonList[#reasonList + 1] = reason end
        table.sort(reasonList)
        local evidenceSources = {}
        for source in pairs(entry.EvidenceSources or {}) do evidenceSources[#evidenceSources + 1] = source end
        table.sort(evidenceSources)
        result[#result + 1] = "NPC|" .. fullName(model)
            .. "|Score=" .. tostring(entry.Score)
            .. "|CandidateReason=" .. table.concat(reasonList, ",")
            .. "|TagEvidence=" .. (#evidenceSources > 0 and table.concat(evidenceSources, ",") or "-")
            .. "|Pos=" .. getPosition(model)
            .. "|DistanceToPlayer=" .. getDistanceToPlayer(model)
            .. "|Humanoid=" .. tostring(humanoid ~= nil)
            .. "|Health=" .. tostring(humanoid and safe(function() return humanoid.Health end, "?") or "-")
            .. "|Attrs=" .. safeAttributes(model)
            .. "|Tags=" .. safeTags(model)
        for _, item in ipairs(interactions) do result[#result + 1] = "  " .. item end
    end
    -- Keep nearby candidates for phase snapshots so changes in NPC dialogue/state are not
    -- hidden behind an arbitrary Workspace traversal order.
    local nearby = {}
    for _, entry in ipairs(candidates) do
        local distance = safe(function()
            local character = player.Character
            local playerRoot = character and getRootPart(character)
            local npcRoot = getRootPart(entry.Model)
            if not playerRoot or not npcRoot then return math.huge end
            return (playerRoot.Position - npcRoot.Position).Magnitude
        end, math.huge)
        nearby[#nearby + 1] = { Model = entry.Model, Score = entry.Score, Distance = distance }
    end
    table.sort(nearby, function(a, b)
        if a.Score == b.Score and a.Distance == b.Distance then return fullName(a.Model) < fullName(b.Model) end
        if a.Score == b.Score then return a.Distance < b.Distance end
        return a.Score > b.Score
    end)
    -- Keep high-confidence quest candidates first, then fill by proximity.
    for i = 1, math.min(#nearby, MAX_NPC_SNAPSHOT_MODELS) do
        npcSnapshotModels[#npcSnapshotModels + 1] = nearby[i].Model
    end
    if detailCapCount > 0 then
        addWarning("NPC_INTERACTION_DETAIL_CAP count=" .. tostring(detailCapCount)
            .. " examples=" .. table.concat(detailCapExamples, " ; "))
    end
    if textCapCount > 0 then
        addWarning("NPC_TEXT_CAP count=" .. tostring(textCapCount)
            .. " examples=" .. table.concat(textCapExamples, " ; "))
    end
    if npcSnapshotModelsCapped then
        addWarning("NPC_SNAPSHOT_MODEL_CAP kept=" .. tostring(#npcSnapshotModels)
            .. " available=" .. tostring(#candidates))
    end
    return result, visited, #candidates, selectedCount
end

local function captureNpcVisibleState(out)
    local capturedModels = 0
    for _, model in ipairs(npcSnapshotModels) do
        if model and safe(function() return model.Parent ~= nil end, false) then
            capturedModels += 1
            out[#out + 1] = "NPC_MODEL_STATE|" .. fullName(model)
                .. "|Pos=" .. getPosition(model)
                .. "|Attrs=" .. safeAttributes(model)
                .. "|Tags=" .. safeTags(model)
            local queue = safe(function() return model:GetChildren() end, {})
            local head, visited, capped = 1, 0, false
            while head <= #queue and visited < MAX_NPC_SNAPSHOT_DESCENDANTS do
                local obj = queue[head]
                head += 1
                visited += 1
                if visited % 40 == 0 then task.wait() end
                if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
                    local txt = safe(function() return obj.Text end, "")
                    if txt ~= "" then
                        out[#out + 1] = "NPC_TEXT|" .. fullName(obj) .. "|" .. clean(txt, 240)
                    end
                elseif obj:IsA("ProximityPrompt") then
                    out[#out + 1] = "NPC_PROMPT|" .. fullName(obj)
                        .. "|Action=" .. clean(safe(function() return obj.ActionText end, ""), 80)
                        .. "|Object=" .. clean(safe(function() return obj.ObjectText end, ""), 80)
                        .. "|Enabled=" .. tostring(safe(function() return obj.Enabled end, "?"))
                elseif obj:IsA("ClickDetector") then
                    hookClickDetector(obj)
                    out[#out + 1] = "NPC_CLICK|" .. fullName(obj)
                        .. "|MaxActivationDistance=" .. tostring(safe(function() return obj.MaxActivationDistance end, "?"))
                elseif obj:IsA("Dialog") then
                    hookDialogObserver(obj)
                    out[#out + 1] = "NPC_DIALOG|" .. fullName(obj)
                        .. "|InitialPrompt=" .. clean(safe(function() return obj.InitialPrompt end, ""), 220)
                elseif obj:IsA("DialogChoice") then
                    out[#out + 1] = "NPC_DIALOG_CHOICE|" .. fullName(obj)
                        .. "|User=" .. clean(safe(function() return obj.UserDialog end, ""), 140)
                        .. "|Response=" .. clean(safe(function() return obj.ResponseDialog end, ""), 180)
                elseif obj:IsA("ValueBase") and hasAny(fullName(obj), QUEST_WORDS) then
                    out[#out + 1] = "NPC_VALUE|" .. fullName(obj) .. "|" .. clean(safe(function() return obj.Value end, "?"), 180)
                end
                for _, child in ipairs(safe(function() return obj:GetChildren() end, {})) do
                    if #queue >= MAX_NPC_SNAPSHOT_DESCENDANTS then capped = true; break end
                    queue[#queue + 1] = child
                end
                if capped then break end
            end
            if capped or head <= #queue then
                addWarning("NPC_PHASE_SNAPSHOT_DETAIL_CAP " .. fullName(model))
            end
        end
    end
    if capturedModels == 0 and #npcSnapshotModels > 0 then
        addWarning("NPC_SNAPSHOT_CANDIDATES_NO_LONGER_PRESENT")
    end
end

local function scanQuestClientReferences()
    if questReferenceScanDone then return {} end
    questReferenceScanDone = true
    local roots = {}
    local function addClientReferenceRoot(root, label)
        if root then
            roots[#roots + 1] = root
        else
            addWarning("QUEST_CLIENT_REFERENCE_ROOT_MISSING " .. label)
        end
    end
    addClientReferenceRoot(ReplicatedStorage, "ReplicatedStorage")
    addClientReferenceRoot(safe(function() return game:GetService("ReplicatedFirst") end, nil), "ReplicatedFirst")
    addClientReferenceRoot(safe(function() return player:FindFirstChild("PlayerScripts") end, nil), "PlayerScripts")
    addClientReferenceRoot(safe(function() return player:FindFirstChildOfClass("PlayerGui") end, nil), "PlayerGui")
    addClientReferenceRoot(safe(function() return player:FindFirstChild("Data") end, nil), "Data")
    local rootNames = {}
    local queue, queuedRoots = {}, {}
    for _, root in ipairs(roots) do
        rootNames[#rootNames + 1] = fullName(root)
        if not queuedRoots[root] then
            queuedRoots[root] = true
            -- Start with roots themselves so no single large root can starve
            -- later roots such as PlayerGui or Data at queue initialization.
            queue[#queue + 1] = root
        end
    end
    add("QUEST_CLIENT_REFERENCE_ROOTS|" .. table.concat(rootNames, " ; "))
    local outputRefs, head, visited = {}, 1, 0
    local resultCapped = false
    while head <= #queue and visited < MAX_QUEST_REFERENCE_OBJECTS do
        local obj = queue[head]
        head += 1
        visited += 1
        if visited % 500 == 0 then task.wait() end
        local path = fullName(obj)
        local matched = hasAny(obj.Name, { "quest", "mission", "objective", "task" })
            or hasAny(path, { "quest", "mission", "objective", "task" })
        if matched then
            if #outputRefs < MAX_QUEST_REFERENCES then
                local className = safe(function() return obj.ClassName end, "Unknown")
                local line = "QUEST_CLIENT_REF|" .. path .. "|Class=" .. className
                if obj:IsA("ValueBase") then
                    local value = safe(function() return obj.Value end, "?")
                    local renderedValue = typeof(value) == "Instance" and fullName(value) or clean(value, 180)
                    line = line .. "|Value=" .. renderedValue
                end
                outputRefs[#outputRefs + 1] = line
            else
                resultCapped = true
            end
        end
        if not isExcludedWorldContainer(obj) then
            for _, child in ipairs(safe(function() return obj:GetChildren() end, {})) do
                if #queue >= MAX_QUEST_REFERENCE_OBJECTS then
                    addWarning("QUEST_CLIENT_REFERENCE_QUEUE_CAP")
                    break
                end
                queue[#queue + 1] = child
            end
        end
    end
    if head <= #queue then
        addWarning("QUEST_CLIENT_REFERENCE_SCAN_CAP visited=" .. tostring(visited))
    end
    if resultCapped then
        addWarning("QUEST_CLIENT_REFERENCE_RESULT_CAP kept=" .. tostring(#outputRefs))
    end
    table.sort(outputRefs)
    return outputRefs
end

local function captureSnapshot(label)
    local snapshot = {
        Label = label,
        CapturedAt = os.clock(),
        CapturedLocalTime = safe(function() return os.date("%Y-%m-%d %H:%M:%S") end, "unavailable"),
        PlaceId = game.PlaceId,
        JobId = clean(game.JobId, 80),
        Values = {}, Text = {}, Remote = {}, Prompt = {}
    }
    for _, line in ipairs(readPlayerProgress()) do snapshot.Values[#snapshot.Values + 1] = line end
    local guiRoot = safe(function() return player:FindFirstChildOfClass("PlayerGui") end, nil)
    if guiRoot then
        addTextAndValues(guiRoot, "PLAYERGUI", snapshot.Text, MAX_PLAYERGUI_OBJECTS)
    else
        addWarning("PLAYER_GUI_ROOT_MISSING")
    end
    local data = safe(function() return player:FindFirstChild("Data") end, nil)
    if data then addTextAndValues(data, "DATA", snapshot.Text, 250) end
    local character = safe(function() return player.Character end, nil)
    if character then addTextAndValues(character, "CHARACTER", snapshot.Text, 180) end
    -- Snapshot the NPCs selected by the dedicated candidate scan instead of walking
    -- Workspace from its first child, which could consume the entire budget before reaching quest givers.
    captureNpcVisibleState(snapshot.Text)
    local remotePaths = {}
    for path in pairs(remoteEvents) do remotePaths[#remotePaths + 1] = path end
    table.sort(remotePaths)
    for _, path in ipairs(remotePaths) do
        snapshot.Remote[#snapshot.Remote + 1] = "REF|" .. path .. "=" .. clean(remoteEvents[path], 360)
    end
    -- Keep event and prompt records in capture order; their sequence numbers are meaningful.
    for _, eventLine in ipairs(remoteEventHistory) do snapshot.Remote[#snapshot.Remote + 1] = "EVENT|" .. eventLine end
    for _, eventLine in ipairs(promptEvents) do snapshot.Prompt[#snapshot.Prompt + 1] = eventLine end
    if #snapshot.Prompt == 0 then
        snapshot.Prompt[#snapshot.Prompt + 1] = "NO_PROMPT_CLICK_OR_DIALOG_EVENT_OBSERVED_SINCE_SCAN_START (interaction may use custom GUI/remote instead)"
    end
    if #snapshot.Remote == 0 then
        snapshot.Remote[#snapshot.Remote + 1] = "NO_QUEST_NAMED_REMOTE_EVENT_OR_REFERENCE_OBSERVED (not proof that no quest remote exists)"
    end
    if remoteEventHistoryCapped then addWarning("REMOTE_EVENT_HISTORY_CAP") end
    if remoteEventPayloadCapped then addWarning("REMOTE_EVENT_PAYLOAD_CAP") end
    if promptEventHistoryCapped then addWarning("INTERACTION_EVENT_HISTORY_CAP") end
    table.sort(snapshot.Values); table.sort(snapshot.Text)
    return snapshot
end

local function appendSnapshot(snapshot)
    add("=== " .. snapshot.Label .. " ===")
    add("SNAPSHOT_META|LocalTime=" .. clean(snapshot.CapturedLocalTime, 40)
        .. "|Monotonic=" .. string.format("%.3f", snapshot.CapturedAt)
        .. "|PlaceId=" .. tostring(snapshot.PlaceId)
        .. "|JobId=" .. clean(snapshot.JobId, 80)
        .. "|Stage=" .. tostring(captureStage))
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
    message = message .. " | Giai đoạn=" .. tostring(captureStage) .. "/4"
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
    if captureStage > 0 then
        statusLabel.Text = "Đã có dữ liệu các giai đoạn. Không quét lại để tránh xóa báo cáo; thực thi lại scanner chỉ khi muốn bắt đầu chu trình mới."
        return
    end
    scanning = true
    scanWarnings = {}
    scanWarningSet = {}
    warningCursor = 0
    output = {}
    outputChars, outputTruncated = 0, false
    beforeSnapshot, afterSnapshot, progressSnapshot = nil, nil, nil
    captureStage = 0
    promptEvents = {}
    promptEventSeq = 0
    promptEventHistoryCapped = false
    for _, connection in pairs(clickConnections) do pcall(function() connection:Disconnect() end) end
    for _, connection in pairs(dialogConnections) do pcall(function() connection:Disconnect() end) end
    table.clear(clickConnections)
    table.clear(dialogConnections)
    clickHookCount, dialogHookCount = 0, 0
    remoteEventHistory = {}
    remoteEventSeq = 0
    remoteEventHistoryCapped = false
    remoteEventPayloadCapped = false
    for _, connection in pairs(remoteHooks) do pcall(function() connection:Disconnect() end) end
    table.clear(remoteHooks)
    if remoteDescendantConnection then
        pcall(function() remoteDescendantConnection:Disconnect() end)
        remoteDescendantConnection = nil
    end
    remoteEvents = {}
    remoteScanDone = false
    remoteReferencesSeen = setmetatable({}, { __mode = "k" })
    remoteReferenceCount, remoteHookCount = 0, 0
    npcSnapshotModels = {}
    npcSnapshotModelsCapped = false
    questReferenceScanDone = false
    initialScanDone = false
    statusLabel.Text = "Đang quét đúng 2 mục còn thiếu..."
    add("KDR TWO-ITEM SCAN REV7 | READ ONLY | PlaceId=" .. tostring(game.PlaceId))
    add("TARGET 1: CURRENT PLAYER LEVEL -> OBSERVED QUEST -> NPC EVIDENCE (not a complete all-level table)")
    add("TARGET 2: QUEST INTERACTION / ACCEPT / PROGRESS / TURN-IN EVIDENCE")
    add("Bounded client-visible scan only; server-only quest tables and hidden client-to-server arguments are not available here.")
    add("No remote calls, prompt activation, clicks, movement, attacks, or game-data changes. The scanner only observes your own manual interaction events. No clipboard API is used.")
    local scanOk, scanErr = pcall(function()
        statusLabel.Text = "Quét các Remote liên quan Quest..."
        hookQuestRemotes()
        hookPromptObserver()
        hookDynamicInteractions()
        add("=== LEVEL / PLAYER PROGRESSION ===")
        add("Player level, race, sea, and position are recorded once in the CURRENT snapshot below.")
        add("=== NPC / QUEST GIVER CANDIDATES ===")
        statusLabel.Text = "Quét NPC, Prompt, Dialog và CollectionService tags..."
        local npcs, visited, poolCount, detailedCount = scanNPCs()
        add("WorkspaceIndexed=" .. tostring(visited) .. " | CandidatePool=" .. tostring(poolCount)
            .. " | DetailedNPCModels=" .. tostring(detailedCount))
        for _, line in ipairs(npcs) do add(line) end
        add("=== CLIENT-VISIBLE QUEST DATA REFERENCES ===")
        statusLabel.Text = "Quét tham chiếu Quest phía client..."
        local questRefs = scanQuestClientReferences()
        for _, line in ipairs(questRefs) do add(line) end
        if #questRefs == 0 then add("NO_QUEST_NAMED_CLIENT_REFERENCE_VISIBLE; this does not prove none exists on the server.") end
        add("ModuleScript references are listed by path only and are never required/executed by this scanner.")
        add("=== CURRENT QUEST STATE SNAPSHOT ===")
        statusLabel.Text = "Chụp trạng thái Quest hiện tại..."
        local snapshot = captureSnapshot("CURRENT")
        appendSnapshot(snapshot)
    end)
    if not scanOk then add("[FATAL_SCAN_ERROR] " .. clean(scanErr, 360)) end
    add("=== QUEST-NAMED REPLICATED REFERENCES ===")
    local remotePaths = {}
    for path in pairs(remoteEvents) do remotePaths[#remotePaths + 1] = path end
    table.sort(remotePaths)
    for _, path in ipairs(remotePaths) do
        add("REMOTE_REF|" .. path .. "|" .. clean(remoteEvents[path], 220))
    end
    if #remotePaths == 0 then add("NO_QUEST_NAMED_REMOTE_REFERENCE_VISIBLE") end
    add("=== NEXT CAPTURE PROCEDURE ===")
    add("This scan records the current Level only; a full Level-to-Quest table across every level range requires evidence from the relevant level ranges.")
    add("1) Press BEFORE ACCEPT immediately before manually accepting one visible quest.")
    add("2) Accept it yourself, then press AFTER ACCEPT.")
    add("3) Finish the objective and press CAPTURE PROGRESS before turning it in.")
    add("4) Turn in manually, then press AFTER TURN-IN.")
    add("All phases append to this same report. Once BEFORE is captured, SCAN is locked so this report cannot be erased accidentally; execute the scanner again only to intentionally start a fresh report.")
    add("All phases stay in this scroll menu. ProximityPrompt, ClickDetector and classic Dialog events are observed only during your normal manual interaction; this scanner never activates them.")
    add("NPC dialogue snapshots prioritize the selected quest/NPC candidates; any omitted candidates are reported as scan caps.")
    for _, warning in ipairs(scanWarnings) do add("WARNING|" .. warning) end
    warningCursor = #scanWarnings
    if outputTruncated then add("WARNING|OUTPUT_TRUNCATED - xem báo cáo hiện trong menu; dữ liệu bị giới hạn.") end
    render(false)
    local hasWarnings = #scanWarnings > 0 or outputTruncated
    if not scanOk then
        statusLabel.Text = "Quét lỗi; xem FATAL_SCAN_ERROR trong khung dữ liệu."
    elseif hasWarnings then
        statusLabel.Text = "Quét có cảnh báo/giới hạn. Xem WARNING trong khung dữ liệu trước khi dùng kết quả."
    else
        statusLabel.Text = "Quét nền xong. Tiếp theo bấm BEFORE ACCEPT."
    end
    initialScanDone = scanOk and not outputTruncated
    if scanOk and outputTruncated then
        statusLabel.Text = "Báo cáo ban đầu bị giới hạn; không cho chụp các giai đoạn để tránh dữ liệu không đầy đủ."
    end
    scanning = false
end

local function captureBefore()
    if outputTruncated then statusLabel.Text = "Báo cáo đã chạm giới hạn; không thể ghi thêm giai đoạn. Muốn làm mới, thực thi lại scanner từ đầu."; return end
    if not initialScanDone then
        statusLabel.Text = "Bấm SCAN 2 ITEMS trước."
        return
    end
    if captureStage ~= 0 then
        statusLabel.Text = "BEFORE đã được chụp hoặc chu trình đã bắt đầu; không ghi đè dữ liệu cũ. Muốn làm lại, thực thi lại scanner từ đầu."
        return
    end
    hookQuestRemotes()
    local snapshot = captureSnapshot("BEFORE_MANUAL_QUEST_ACCEPT")
    beforeSnapshot = snapshot
    captureStage = 1
    add("=== CAPTURED BEFORE ===")
    appendSnapshot(beforeSnapshot)
    add("CAPTURE_PROGRESS_STATE|1/4|BEFORE_ACCEPT")
    appendNewWarnings()
    render()
    updatePhaseStatus("Đã lưu BEFORE. Giờ tự nhận Quest trong game rồi bấm AFTER.")
end

local function captureAfter()
    if outputTruncated then statusLabel.Text = "Báo cáo đã chạm giới hạn; không thể ghi thêm giai đoạn. Muốn làm mới, thực thi lại scanner từ đầu."; return end
    if not initialScanDone then
        statusLabel.Text = "Bấm SCAN 2 ITEMS trước."
        return
    end
    if not beforeSnapshot or captureStage ~= 1 then
        statusLabel.Text = "Thứ tự đúng: SCAN → BEFORE ACCEPT → AFTER ACCEPT."
        return
    end
    hookQuestRemotes()
    progressSnapshot = nil
    afterSnapshot = captureSnapshot("AFTER_MANUAL_QUEST_ACCEPT")
    captureStage = 2
    appendSnapshot(afterSnapshot)
    add("CAPTURE_PROGRESS_STATE|2/4|AFTER_ACCEPT")
    diffSnapshots(beforeSnapshot, afterSnapshot)
    add("=== ACCEPT PHASE LIMITATIONS ===")
    add("A client-side diff shows replicated changes only; it cannot prove hidden server rules or undocumented remote arguments.")
    appendNewWarnings()
    render()
    updatePhaseStatus("Đã lưu trạng thái nhận Quest. Hãy đánh bại đủ mục tiêu rồi bấm CAPTURE PROGRESS.")
end

local function captureProgress()
    if outputTruncated then statusLabel.Text = "Báo cáo đã chạm giới hạn; không thể ghi thêm giai đoạn. Muốn làm mới, thực thi lại scanner từ đầu."; return end
    if not afterSnapshot or captureStage ~= 2 then
        statusLabel.Text = "Thứ tự đúng: BEFORE ACCEPT → AFTER ACCEPT → CAPTURE PROGRESS."
        return
    end
    hookQuestRemotes()
    progressSnapshot = captureSnapshot("AFTER_OBJECTIVE_PROGRESS_BEFORE_TURN_IN")
    captureStage = 3
    appendSnapshot(progressSnapshot)
    add("CAPTURE_PROGRESS_STATE|3/4|OBJECTIVE_PROGRESS")
    diffSnapshots(afterSnapshot, progressSnapshot)
    add("=== OBJECTIVE PROGRESS PHASE ===")
    add("This phase separates visible objective counters/quest state changes from the later turn-in interaction.")
    appendNewWarnings()
    render()
    updatePhaseStatus("Đã lưu tiến độ mục tiêu. Bây giờ tự trả Quest cho NPC rồi bấm AFTER TURN-IN.")
end

local function captureTurnIn()
    if outputTruncated then statusLabel.Text = "Báo cáo đã chạm giới hạn; không thể ghi thêm giai đoạn. Muốn làm mới, thực thi lại scanner từ đầu."; return end
    if not progressSnapshot or captureStage ~= 3 then
        statusLabel.Text = "Thứ tự đúng: AFTER ACCEPT → CAPTURE PROGRESS → AFTER TURN-IN."
        return
    end
    hookQuestRemotes()
    local turnInSnapshot = captureSnapshot("AFTER_MANUAL_QUEST_TURN_IN")
    captureStage = 4
    appendSnapshot(turnInSnapshot)
    add("CAPTURE_PROGRESS_STATE|4/4|AFTER_TURN_IN")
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
    if remoteDescendantConnection then
        pcall(function() remoteDescendantConnection:Disconnect() end)
        remoteDescendantConnection = nil
    end
    if interactionDescendantConnection then
        pcall(function() interactionDescendantConnection:Disconnect() end)
        interactionDescendantConnection = nil
    end
    for _, connection in pairs(promptConnections) do pcall(function() connection:Disconnect() end) end
    table.clear(promptConnections)
    for _, connection in pairs(clickConnections) do pcall(function() connection:Disconnect() end) end
    table.clear(clickConnections)
    for _, connection in pairs(dialogConnections) do pcall(function() connection:Disconnect() end) end
    table.clear(dialogConnections)
    for _, connection in ipairs(uiConnections) do pcall(function() connection:Disconnect() end) end
    table.clear(uiConnections)
end

local playerGui = player:WaitForChild("PlayerGui")
for _, oldName in ipairs({ UI_NAME, "KaitunDracoTwoMissingItemsScannerRev6", "KaitunDracoTwoMissingItemsScannerRev5", "KaitunDracoTwoMissingItemsScannerRev4", "KaitunDracoTwoMissingItemsScannerRev3", "KaitunDracoTwoMissingItemsScannerRev2" }) do
    local old = safe(function() return playerGui:FindFirstChild(oldName) end, nil)
    if old then pcall(function() old:Destroy() end) end
end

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
title.Size = UDim2.new(1, -58, 0, 28)
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.TextColor3 = Color3.fromRGB(230, 245, 235)
title.Text = "KDR AUTO LEVEL - SCANNER REV7"
title.Active = true
title.Parent = panel

local closeButton = Instance.new("TextButton")
closeButton.Name = "CloseButton"
closeButton.Position = UDim2.new(1, -38, 0, 7)
closeButton.Size = UDim2.new(0, 30, 0, 28)
closeButton.BackgroundColor3 = Color3.fromRGB(120, 48, 48)
closeButton.TextColor3 = Color3.fromRGB(255, 245, 245)
closeButton.Font = Enum.Font.GothamBold
closeButton.TextSize = 16
closeButton.Text = "X"
closeButton.Parent = panel
local closeCorner = Instance.new("UICorner"); closeCorner.CornerRadius = UDim.new(0, 6); closeCorner.Parent = closeButton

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
        if operationBusy then
            if statusLabel and statusLabel.Parent then statusLabel.Text = "Đang xử lý thao tác trước; đợi hoàn tất." end
            return
        end
        operationBusy = true
        local ok, err = pcall(callback)
        operationBusy = false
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
scroll.Active = true
scroll.ScrollingEnabled = true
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
placeholder.TextSize = 12
placeholder.TextColor3 = Color3.fromRGB(205, 225, 210)
placeholder.TextXAlignment = Enum.TextXAlignment.Left
placeholder.TextYAlignment = Enum.TextYAlignment.Top
placeholder.TextWrapped = true
placeholder.Text = "Nhấn SCAN 2 ITEMS một lần. Các nút chụp sẽ nối thêm dữ liệu; sau BEFORE, nút SCAN bị khóa để tránh xóa báo cáo. Không cần clipboard."
placeholder.Parent = scroll
outputLabels[#outputLabels + 1] = placeholder

-- Touch-friendly drag handle: only the initiating touch/mouse gesture moves the panel.
local dragging, dragStart, panelStart, dragInput = false, nil, nil, nil
table.insert(uiConnections, closeButton.Activated:Connect(function()
    if operationBusy then
        if statusLabel and statusLabel.Parent then statusLabel.Text = "Đang quét; đợi thao tác hiện tại kết thúc rồi đóng." end
        return
    end
    if gui and gui.Parent then gui:Destroy() end
end))
table.insert(uiConnections, title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging, dragStart, panelStart, dragInput = true, input.Position, panel.Position, input
    end
end))
table.insert(uiConnections, UserInputService.InputChanged:Connect(function(input)
    if not dragging then return end
    if input == dragInput or (dragInput and dragInput.UserInputType == Enum.UserInputType.MouseButton1
        and input.UserInputType == Enum.UserInputType.MouseMovement) then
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
    if input == dragInput then
        dragging, dragStart, panelStart, dragInput = false, nil, nil, nil
    elseif dragInput and dragInput.UserInputType == Enum.UserInputType.MouseButton1
        and input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging, dragStart, panelStart, dragInput = false, nil, nil, nil
    end
end))

gui.Destroying:Connect(disconnectAll)

print("[KDR TWO-ITEM SCANNER REV7] Loaded. Captures current-level and candidate-NPC evidence, quest-named client references, Prompt/ClickDetector/Dialog interaction phases, and targeted NPC snapshots; read-only, bounded, no clipboard.")
