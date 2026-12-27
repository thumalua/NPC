--[[
KAITUN DRACO - AUTO LEVEL MAPPING SCANNER | REV12 MISSING-DATA ONLY
READ ONLY / CLIENT-VISIBLE DATA ONLY | REV12 NO RECAPTURE OF COMPLETED QUEST PHASES

TARGET: REMAINING LEVEL -> QUEST OBJECTIVE -> NPC MAPPING.

The prior four-stage manual Quest capture has already been completed in the earlier report.
This revision does NOT ask for BEFORE / AFTER / PROGRESS / TURN-IN to be repeated.
It scans the current player Level, visible Quest UI/state, client-visible Quest references,
and likely NPC/Quest-giver models with their relevant Prompt/Dialog/text evidence.
A single client scan cannot establish the complete quest table for every level range.

The scanner is read-only. It never fires/invokes remotes, activates prompts/clicks, moves,
attacks, accepts/turns in quests, equips tools, or changes player data. It cannot read
server-only scripts, server-side quest requirements, or hidden remote arguments.
Only relevant Quest text and mapping evidence are included; unrelated HUD text and player metadata are filtered out.
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")

local player = Players.LocalPlayer
if not player then error("LocalPlayer unavailable: run this scanner on the client.") end

local UI_NAME = "KaitunDracoAutoLevelMappingScannerRev12"
local MAX_WORLD_INDEX = 12000
local MAX_NPC_MODELS = 24
local MAX_NPC_CANDIDATE_POOL = 500
local MAX_COLLECTION_TAGS = 160
local MAX_TAGGED_NPC_INSTANCES = 400
local MAX_NPC_DESCENDANTS = 220
local MAX_INTERACTIONS_PER_NPC = 12
local MAX_QUEST_REFERENCE_OBJECTS = 5000
local MAX_QUEST_REFERENCES = 160
local MAX_PLAYERGUI_OBJECTS = 3200
local MAX_PLAYER_DATA_INDEX = 2500
local MAX_OUTPUT_CHARS = 300000
local MAX_OUTPUT_LINES = 12000
local OUTPUT_CHUNK_CHARS = 6500

local gui, panel, statusLabel, scroll
local scanning = false
local output = {}
local outputLabels = {}
local scanWarnings = {}
local scanWarningSet = {}
local operationBusy = false
local outputChars = 0
local outputTruncated = false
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

local QUEST_PATH_WORDS = { "quest", "mission", "objective", "task", "bounty" }
local QUEST_TEXT_TOKEN_SET = {
    quest = true, mission = true, objective = true, task = true, bounty = true,
    defeat = true, kill = true, collect = true, hunt = true, remaining = true,
    required = true, complete = true, completed = true, accept = true,
    deliver = true, gather = true, protect = true, rescue = true, capture = true,
}
local QUEST_TEXT_PHRASES = { "turn in", "return to", "talk to" }
local QUEST_WORDS = {
    "quest", "mission", "objective", "task", "progress", "reward", "complete", "accept",
    "defeat", "collect", "hunt", "remaining", "target", "required", "bounty"
}
local NPC_WORDS = { "giver", "npc", "trainer", "dealer", "citizen" }

local function hasQuestTextKeyword(value)
    local lower = string.lower(tostring(value or ""))
    for token in lower:gmatch("[%a%d]+") do
        if QUEST_TEXT_TOKEN_SET[token] then return true end
    end
    for _, phrase in ipairs(QUEST_TEXT_PHRASES) do
        if lower:find(phrase, 1, true) then return true end
    end
    return false
end

local function isQuestRelevantText(path, text)
    path = tostring(path or "")
    text = tostring(text or "")
    if hasAny(path, QUEST_PATH_WORDS) then return true end
    if hasQuestTextKeyword(text) then return true end
    local counterLike = text:match("%d+%s*/%s*%d+") ~= nil
        or text:lower():match("%d+%s+of%s+%d+") ~= nil
    return counterLike and hasAny(path, { "progress", "objective", "mission", "task", "quest" })
end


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
    local relevant = {}
    for _, tag in ipairs(tags) do
        if hasAny(string.lower(tag), { "npc", "quest", "mission", "giver", "trainer", "enemy", "boss" }) then
            relevant[#relevant + 1] = tag
        end
    end
    table.sort(relevant)
    local parts = {}
    for i, tag in ipairs(relevant) do
        if i > 8 then
            parts[#parts + 1] = "..."
            break
        end
        parts[#parts + 1] = clean(tag, 48)
    end
    return #parts > 0 and table.concat(parts, ",") or "-"
end

local NPC_MAPPING_ATTRIBUTE_KEYS = {
    quest = true, questid = true, questname = true, mission = true, missionid = true,
    objective = true, task = true, level = true, minlevel = true, maxlevel = true,
    npc = true, npcid = true, npcname = true, giver = true, questgiver = true,
    role = true, enemy = true, enemyname = true, target = true, targetname = true,
    objectiveid = true, questprogress = true, missionprogress = true,
    name = true, id = true, type = true,
}

local function safeAttributes(obj)
    local attrs = safe(function() return obj:GetAttributes() end, {})
    local keys = {}
    for k in pairs(attrs) do
        local normalized = string.lower(tostring(k)):gsub("[^%a%d]", "")
        if NPC_MAPPING_ATTRIBUTE_KEYS[normalized] then
            keys[#keys + 1] = tostring(k)
        end
    end
    table.sort(keys)
    local parts = {}
    for i, k in ipairs(keys) do
        if i > 12 then
            parts[#parts + 1] = "..."
            break
        end
        local attributeValue = attrs[k]
        local rendered = typeof(attributeValue) == "Instance" and fullName(attributeValue) or clean(attributeValue, 80)
        parts[#parts + 1] = k .. "=" .. rendered
    end
    return #parts > 0 and table.concat(parts, ";") or "-"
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
                if text ~= "" and isQuestRelevantText(path, text) then
                    out[#out + 1] = "TEXT|" .. path .. "|" .. clean(text, 220)
                end
            elseif obj:IsA("ValueBase") then
                local value = safe(function() return obj.Value end, nil)
                local path = fullName(obj)
                local renderedValue = typeof(value) == "Instance" and fullName(value) or clean(value, 180)
                if hasAny(path, QUEST_WORDS) or (type(value) == "string" and hasQuestTextKeyword(value)) then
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

    -- Build one bounded index instead of calling recursive FindFirstChild/GetDescendants
    -- repeatedly for each Quest field. This prevents a large player Data tree from
    -- causing many full-tree scans on a mobile Executor.
    local valueIndex, indexedLevelObjects = {}, {}
    local indexQueue, indexHead, indexVisited = {}, 1, 0
    local playerDataIndexCapped = false
    for _, root in ipairs(valueRoots) do
        for _, child in ipairs(safe(function() return root:GetChildren() end, {})) do
            if #indexQueue >= MAX_PLAYER_DATA_INDEX then
                playerDataIndexCapped = true
                break
            end
            indexQueue[#indexQueue + 1] = { Object = child }
        end
        if playerDataIndexCapped then break end
    end
    while indexHead <= #indexQueue and indexVisited < MAX_PLAYER_DATA_INDEX do
        local item = indexQueue[indexHead]
        indexHead += 1
        indexVisited += 1
        local descendant = item.Object
        if safe(function() return descendant:IsA("ValueBase") end, false) then
            local name = safe(function() return descendant.Name end, "")
            valueIndex[name] = valueIndex[name] or {}
            valueIndex[name][#valueIndex[name] + 1] = descendant
            if name == "Level" then
                indexedLevelObjects[#indexedLevelObjects + 1] = descendant
            end
        end
        if indexVisited % 300 == 0 then task.wait() end
        for _, child in ipairs(safe(function() return descendant:GetChildren() end, {})) do
            if #indexQueue >= MAX_PLAYER_DATA_INDEX then
                playerDataIndexCapped = true
                break
            end
            indexQueue[#indexQueue + 1] = { Object = child }
        end
    end
    if indexHead <= #indexQueue then playerDataIndexCapped = true end
    if playerDataIndexCapped then
        addWarning("PLAYER_DATA_VALUE_INDEX_CAP visited=" .. tostring(indexVisited)
            .. " queued=" .. tostring(#indexQueue) .. " limit=" .. tostring(MAX_PLAYER_DATA_INDEX))
    end

    local function findValueObject(root, name)
        if not root then return nil end
        local direct = safe(function() return root:FindFirstChild(name) end, nil)
        if direct and safe(function() return direct:IsA("ValueBase") end, false) then
            return direct
        end
        for _, candidate in ipairs(valueIndex[name] or {}) do
            if safe(function() return candidate:IsDescendantOf(root) end, false) then
                return candidate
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

    -- Player level must not be confused with Stats.Melee.Level, Stats.Gun.Level,
    -- Stats.Sword.Level, or other category-specific stat levels.
    local levelObject, levelSource, levelConfidence = nil, "NONE", "MISSING"
    local directRoots = { { Root = data, Label = "DATA_DIRECT" }, { Root = leaderstats, Label = "LEADERSTATS_DIRECT" } }
    for _, entry in ipairs(directRoots) do
        if entry.Root then
            local direct = safe(function() return entry.Root:FindFirstChild("Level") end, nil)
            if direct and safe(function() return direct:IsA("ValueBase") end, false) then
                levelObject, levelSource, levelConfidence = direct, fullName(direct), entry.Label
                break
            end
        end
    end

    local levelCandidates = {}
    local levelCandidateSeen = {}
    local function isStatLevelPath(path)
        local lower = string.lower(path)
        local statSegments = { ".stats.", ".melee.", ".gun.", ".sword.", ".defense.", ".fruit.", ".bloxfruit.", ".fightingstyle." }
        for _, segment in ipairs(statSegments) do
            if lower:find(segment, 1, true) then return true end
        end
        return false
    end

    local levelValue
    if levelObject then
        levelValue = safe(function() return levelObject.Value end, "read-error")
    else
        -- Explicit Level attributes are safer than choosing an arbitrary nested
        -- ValueBase named Level (which may belong to a weapon/stat category).
        local dataAttribute = data and safe(function() return data:GetAttribute("Level") end, nil) or nil
        local statsAttribute = leaderstats and safe(function() return leaderstats:GetAttribute("Level") end, nil) or nil
        local playerAttribute = safe(function() return player:GetAttribute("Level") end, nil)
        if dataAttribute ~= nil then
            levelValue, levelSource, levelConfidence = dataAttribute, fullName(data) .. "[ATTRIBUTE]", "DATA_ATTRIBUTE"
        elseif statsAttribute ~= nil then
            levelValue, levelSource, levelConfidence = statsAttribute, fullName(leaderstats) .. "[ATTRIBUTE]", "LEADERSTATS_ATTRIBUTE"
        elseif playerAttribute ~= nil then
            levelValue, levelSource, levelConfidence = playerAttribute, "PLAYER[ATTRIBUTE]", "PLAYER_ATTRIBUTE"
        else
            local nestedCandidates = {}
            for _, descendant in ipairs(indexedLevelObjects) do
                local path = fullName(descendant)
                if not levelCandidateSeen[path] then
                    levelCandidateSeen[path] = true
                    levelCandidates[#levelCandidates + 1] = descendant
                end
                if not isStatLevelPath(path) then
                    local depth = select(2, path:gsub("%.", ""))
                    local rootPriority = data and safe(function() return descendant:IsDescendantOf(data) end, false) and 1 or 2
                    nestedCandidates[#nestedCandidates + 1] = {
                        Object = descendant,
                        Path = path,
                        Depth = depth,
                        RootPriority = rootPriority,
                    }
                end
            end
            table.sort(nestedCandidates, function(a, b)
                if a.Depth ~= b.Depth then return a.Depth < b.Depth end
                if a.RootPriority ~= b.RootPriority then return a.RootPriority < b.RootPriority end
                return a.Path < b.Path
            end)
            if #nestedCandidates > 0 then
                levelObject = nestedCandidates[1].Object
                levelSource = nestedCandidates[1].Path
                levelConfidence = #nestedCandidates == 1 and "UNIQUE_NON_STAT_NESTED" or "BEST_NON_STAT_NESTED_CANDIDATE"
                levelValue = safe(function() return levelObject.Value end, "read-error")
                if #nestedCandidates > 1 then
                    addWarning("PLAYER_LEVEL_MULTIPLE_NON_STAT_CANDIDATES count=" .. tostring(#nestedCandidates)
                        .. " chosen=" .. clean(levelSource, 180))
                end
            else
                levelValue = "missing"
                if #levelCandidates > 0 then
                    levelConfidence = "AMBIGUOUS_STAT_LEVELS_ONLY"
                    addWarning("PLAYER_LEVEL_AMBIGUOUS_ONLY_STAT_LEVEL_CANDIDATES")
                else
                    addWarning("PLAYER_LEVEL_VALUE_MISSING")
                end
            end
        end
    end

    local out = {
        "LEVEL=" .. renderValue(levelValue),
        "LEVEL_SOURCE=" .. renderValue(levelSource, 240),
        "LEVEL_CONFIDENCE=" .. clean(levelConfidence, 80),
    }
    for i = 1, math.min(#levelCandidates, 12) do
        local candidate = levelCandidates[i]
        out[#out + 1] = "LEVEL_CANDIDATE|" .. fullName(candidate)
            .. "|Value=" .. renderValue(safe(function() return candidate.Value end, "read-error"), 100)
            .. "|StatPath=" .. tostring(isStatLevelPath(fullName(candidate)))
    end
    if #levelCandidates > 12 then
        out[#out + 1] = "LEVEL_CANDIDATES_CAPPED|kept=12|available=" .. tostring(#levelCandidates)
    end

    out[#out + 1] = "PLACE_ID=" .. tostring(game.PlaceId)
    for _, key in ipairs({
        "Quest", "QuestName", "CurrentQuest", "CurrentQuestName",
        "Mission", "MissionName", "QuestProgress", "MissionProgress",
        "Objective", "ObjectiveProgress", "Task", "TaskProgress"
    }) do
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
    local rootChildren = safe(function() return Workspace:GetChildren() end, nil)
    if not rootChildren then
        addWarning("WORKSPACE_NPC_SCAN_ROOT_READ_FAIL")
        return result, 0, 0, 0
    end

    local priorityQueue, normalQueue = {}, {}
    local priorityHead, normalHead, visited, queuedCount = 1, 1, 0, 0
    local candidateMap, candidates = {}, {}
    local candidatePoolCapped, worldQueueCapped = false, false

    local playerCharacters = {}
    for _, otherPlayer in ipairs(Players:GetPlayers()) do
        local character = otherPlayer.Character
        if character then playerCharacters[#playerCharacters + 1] = character end
    end

    local function isPlayerCharacterModel(model)
        for _, character in ipairs(playerCharacters) do
            if model == character or safe(function() return model:IsDescendantOf(character) end, false) then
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

    local function isNpcContainerName(name)
        local lower = string.lower(tostring(name or ""))
        return lower == "npcs" or lower == "npc" or lower == "questnpcs"
            or lower == "questgivers" or lower == "quest_givers"
    end

    local function isPriorityWorldObject(obj)
        if not obj or isExcludedWorldContainer(obj) then return false end
        local name = safe(function() return obj.Name end, "")
        if isNpcContainerName(name) or hasAny(name, NPC_WORDS) then return true end
        if isInsideNpcContainer(obj) then return true end
        if safe(function()
            return obj:IsA("ProximityPrompt") or obj:IsA("ClickDetector")
                or obj:IsA("Dialog") or obj:IsA("DialogChoice")
        end, false) then return true end
        if safe(function() return obj:IsA("Model") end, false) then
            -- Only a direct Humanoid makes this Model priority. A recursive test here
            -- promotes the whole Workspace.Map ancestor when it merely CONTAINS NPCs,
            -- filling the priority queue with scenery and starving actual NPC branches.
            return safe(function() return obj:FindFirstChildOfClass("Humanoid") ~= nil end, false)
        end
        return false
    end

    local function enqueueWorldObject(obj)
        if queuedCount >= MAX_WORLD_INDEX then
            worldQueueCapped = true
            return false
        end
        queuedCount += 1
        if isPriorityWorldObject(obj) then
            priorityQueue[#priorityQueue + 1] = obj
        else
            normalQueue[#normalQueue + 1] = obj
        end
        return true
    end

    for _, child in ipairs(rootChildren) do
        if not enqueueWorldObject(child) then break end
    end
    if worldQueueCapped then addWarning("WORLD_ROOT_CHILDREN_CAPPED") end

    local function hasNpcIdentity(model)
        if hasAny(model.Name, NPC_WORDS) then return true, 108, "NAME_HINT" end
        if isNpcContainerName(safe(function() return model.Parent.Name end, "")) then
            return true, 132, "NPC_CONTAINER_MODEL"
        end
        local hasHumanoid = safe(function()
            return model:FindFirstChildWhichIsA("Humanoid", true) ~= nil
        end, false)
        if hasHumanoid then return true, 88, "HUMANOID_MODEL" end
        return false, 0, nil
    end

    local function interactionHasQuestText(obj)
        local values = { safe(function() return obj.Name end, "") }
        if safe(function() return obj:IsA("ProximityPrompt") end, false) then
            values[#values + 1] = safe(function() return obj.ActionText end, "")
            values[#values + 1] = safe(function() return obj.ObjectText end, "")
        elseif safe(function() return obj:IsA("Dialog") end, false) then
            values[#values + 1] = safe(function() return obj.InitialPrompt end, "")
        elseif safe(function() return obj:IsA("DialogChoice") end, false) then
            values[#values + 1] = safe(function() return obj.UserDialog end, "")
            values[#values + 1] = safe(function() return obj.ResponseDialog end, "")
        end
        for _, value in ipairs(values) do
            if hasAny(value, { "quest", "mission", "task", "bounty", "objective" }) then
                return true
            end
        end
        return false
    end

    local function addInteractionAncestors(obj, reason)
        local ancestor = safe(function() return obj:FindFirstAncestorOfClass("Model") end, nil)
        local questTextEvidence = interactionHasQuestText(obj)
        local depth = 0
        while ancestor and ancestor ~= Workspace and depth < 6 do
            local qualifies, score, identityReason = hasNpcIdentity(ancestor)
            if qualifies then
                addCandidate(ancestor, reason .. ":" .. identityReason, score)
                -- Stop at the nearest model with actual NPC identity evidence. Do not
                -- promote outer map/room models merely because they contain a prompt.
                return
            elseif questTextEvidence and depth == 0 then
                addCandidate(ancestor, reason .. ":QUEST_INTERACTION_TEXT", 82)
                return
            end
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
        local relevantTags = {}
        local relevantTagNamesCapped = false
        for _, tag in ipairs(allTags) do
            local lowerTag = string.lower(tag)
            if hasAny(lowerTag, { "npc", "quest", "mission", "giver", "trainer" }) then
                relevantTags[#relevantTags + 1] = tag
                if #relevantTags >= MAX_COLLECTION_TAGS * 2 then
                    relevantTagNamesCapped = true
                    break
                end
            end
        end
        table.sort(relevantTags)
        local tagCount, taggedInstanceCount, tagScanCapped = 0, 0, false
        for _, tag in ipairs(relevantTags) do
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
        if tagScanCapped or relevantTagNamesCapped or #relevantTags > MAX_COLLECTION_TAGS then
            addWarning("COLLECTION_TAG_SCAN_CAP tags=" .. tostring(tagCount)
                .. " relevant_tag_names_kept=" .. tostring(#relevantTags)
                .. " relevant_names_capped=" .. tostring(relevantTagNamesCapped)
                .. " tagged_instances=" .. tostring(taggedInstanceCount))
        end
    else
        addWarning("COLLECTION_SERVICE_TAGS_UNAVAILABLE")
    end

    while (priorityHead <= #priorityQueue or normalHead <= #normalQueue) and visited < MAX_WORLD_INDEX do
        local obj
        if priorityHead <= #priorityQueue then
            obj = priorityQueue[priorityHead]
            priorityHead += 1
        else
            obj = normalQueue[normalHead]
            normalHead += 1
        end
        visited += 1
        if visited % 300 == 0 then task.wait() end

        if obj:IsA("Model") and hasAny(obj.Name, NPC_WORDS) then
            local lowerName = string.lower(obj.Name)
            local score = lowerName:find("npc", 1, true) and 80 or 105
            if lowerName:find("giver", 1, true)
                or lowerName:find("questnpc", 1, true)
                or lowerName:find("questgiver", 1, true)
                or lowerName:find("missionnpc", 1, true)
                or lowerName:find("missiongiver", 1, true) then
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
        elseif obj:IsA("Model") and isNpcContainerName(safe(function() return obj.Parent.Name end, "")) then
            addCandidate(obj, "NPC_CONTAINER_MODEL", 132)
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
                if not enqueueWorldObject(child) then break end
            end
        end
    end
    if worldQueueCapped or priorityHead <= #priorityQueue or normalHead <= #normalQueue then
        addWarning("WORLD_INDEX_CAP visited=" .. tostring(visited) .. " queued=" .. tostring(queuedCount))
    end
    if candidatePoolCapped then addWarning("NPC_CANDIDATE_POOL_CAP") end

    -- Rank only by visible identity evidence. Distance sorting previously forced a
    -- recursive BasePart search through as many as 500 candidate models and did not
    -- contribute any mapping evidence, so it is intentionally removed.
    table.sort(candidates, function(a, b)
        if a.Score ~= b.Score then return a.Score > b.Score end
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
                if visibleText ~= "" and isQuestRelevantText(fullName(child), visibleText) then
                    if textCount < MAX_NPC_TEXT_ITEMS then
                        interactions[#interactions + 1] = "TEXT|" .. fullName(child) .. "|" .. clean(visibleText, 180)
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
                interactionCount += 1
                interactions[#interactions + 1] = "CLICK|" .. fullName(child)
                    .. "|Distance=" .. tostring(child.MaxActivationDistance)
            elseif child:IsA("Dialog") then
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
            .. "|Humanoid=" .. tostring(humanoid ~= nil)
            .. "|Attrs=" .. safeAttributes(model)
            .. "|Tags=" .. safeTags(model)
        for _, item in ipairs(interactions) do result[#result + 1] = "  " .. item end
    end
    return result, visited, #candidates, selectedCount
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
    addClientReferenceRoot(safe(function() return player:FindFirstChildOfClass("PlayerGui") end, nil), "PlayerGui")
    addClientReferenceRoot(safe(function() return player:FindFirstChild("Data") end, nil), "Data")
    addClientReferenceRoot(safe(function() return player:FindFirstChild("PlayerScripts") end, nil), "PlayerScripts")
    addClientReferenceRoot(ReplicatedStorage, "ReplicatedStorage")
    addClientReferenceRoot(safe(function() return game:GetService("ReplicatedFirst") end, nil), "ReplicatedFirst")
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
        Values = {},
        Text = {}
    }
    for _, line in ipairs(readPlayerProgress()) do
        snapshot.Values[#snapshot.Values + 1] = line
    end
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
    table.sort(snapshot.Values)
    table.sort(snapshot.Text)
    return snapshot
end

local function appendSnapshot(snapshot)
    add("=== " .. snapshot.Label .. " ===")
    add("SNAPSHOT_META|LocalTime=" .. clean(snapshot.CapturedLocalTime, 40)
        .. "|Monotonic=" .. string.format("%.3f", snapshot.CapturedAt)
        .. "|PlaceId=" .. tostring(snapshot.PlaceId))
    for _, item in ipairs(snapshot.Values) do add("PLAYER|" .. item) end
    for _, item in ipairs(snapshot.Text) do add(item) end
end

local function runMappingScan()
    if scanning then return end
    scanning = true
    scanWarnings = {}
    scanWarningSet = {}
    output = {}
    outputChars, outputTruncated = 0, false
    questReferenceScanDone = false
    statusLabel.Text = "Đang quét Level, Quest và NPC liên quan..."
    add("KDR AUTO LEVEL MAPPING SCAN REV12 | READ ONLY | PlaceId=" .. tostring(game.PlaceId))
    add("TARGET: CURRENT PLAYER LEVEL -> OBSERVED QUEST/OBJECTIVE -> NPC CANDIDATES")
    add("The earlier four-stage Quest interaction capture is not repeated by this scanner.")
    add("IMPORTANT_ONLY_MODE: unrelated race, currencies, player position, generic HUD counters, and non-quest text are omitted.")
    add("Client-visible evidence only; server-only Quest tables and hidden server rules cannot be read here.")
    add("Player Data ValueBase indexing is one-pass and bounded; any cap is reported in WARNING lines.")
    add("No remote calls, prompt activation, clicks, movement, attacks, quest acceptance/turn-in, or data changes. No clipboard is used.")

    local scanOk, scanErr = pcall(function()
        add("=== NPC / QUEST-GIVER CANDIDATES ===")
        statusLabel.Text = "Đang ưu tiên quét NPC, Prompt, Dialog và tag..."
        local npcs, visited, poolCount, detailedCount = scanNPCs()
        add("WORLD_SCAN|Visited=" .. tostring(visited)
            .. "|CandidatePool=" .. tostring(poolCount)
            .. "|DetailedNPCModels=" .. tostring(detailedCount))
        for _, line in ipairs(npcs) do add(line) end

        add("=== QUEST-NAMED CLIENT DATA REFERENCES ===")
        statusLabel.Text = "Đang quét tham chiếu Quest phía client..."
        local questRefs = scanQuestClientReferences()
        for _, line in ipairs(questRefs) do add(line) end
        if #questRefs == 0 then
            add("NO_QUEST_NAMED_CLIENT_REFERENCE_VISIBLE; this does not prove none exists on the server.")
        end
        add("ModuleScript references are listed by path only and are never required/executed.")

        add("=== CURRENT LEVEL / QUEST UI SNAPSHOT ===")
        statusLabel.Text = "Đang đọc Level và nội dung Quest đang hiển thị..."
        local snapshot = captureSnapshot("CURRENT_LEVEL_QUEST_NPC_MAPPING")
        appendSnapshot(snapshot)
    end)

    if not scanOk then add("[FATAL_SCAN_ERROR] " .. clean(scanErr, 360)) end
    if #scanWarnings > 0 then
        add("=== SCAN WARNINGS / LIMITS ===")
        for _, warning in ipairs(scanWarnings) do add("WARNING|" .. warning) end
    end
    if outputTruncated then
        add("WARNING|OUTPUT_TRUNCATED - report reached its bounded display limit.")
    end
    add("=== RESULT INTERPRETATION ===")
    add("NPC entries are candidates based on names, tags, Humanoid, Prompt, ClickDetector, or Dialog evidence; they are not all confirmed Quest givers.")
    add("A mapping is confirmed only when the visible Quest/objective text and the corresponding NPC/dialog evidence agree.")
    add("This scan records the current player Level only; other Level ranges require separate in-game observations.")
    render(false)

    if not scanOk then
        statusLabel.Text = "Quét lỗi; xem FATAL_SCAN_ERROR trong báo cáo."
    elseif outputTruncated then
        statusLabel.Text = "Báo cáo bị giới hạn; xem OUTPUT_TRUNCATED và các WARNING."
    elseif #scanWarnings > 0 then
        statusLabel.Text = "Đã quét xong nhưng có giới hạn; xem WARNING trước khi dùng dữ liệu."
    else
        statusLabel.Text = "Quét mapping hoàn tất. Chỉ dùng các dòng Level, Quest, Objective và NPC có bằng chứng."
    end
    scanning = false
end

local function disconnectAll()
    for _, connection in ipairs(uiConnections) do
        pcall(function() connection:Disconnect() end)
    end
    table.clear(uiConnections)
end

local playerGui = player:WaitForChild("PlayerGui")
for _, oldName in ipairs({ UI_NAME, "KaitunDracoAutoLevelMappingScannerRev11", "KaitunDracoAutoLevelMappingScannerRev10", "KaitunDracoTwoMissingItemsScannerRev9", "KaitunDracoTwoMissingItemsScannerRev8", "KaitunDracoTwoMissingItemsScannerRev7", "KaitunDracoTwoMissingItemsScannerRev6", "KaitunDracoTwoMissingItemsScannerRev5", "KaitunDracoTwoMissingItemsScannerRev4", "KaitunDracoTwoMissingItemsScannerRev3", "KaitunDracoTwoMissingItemsScannerRev2" }) do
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
title.Text = "KDR AUTO LEVEL - MAPPING SCANNER REV12"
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
statusLabel.Text = "Sẵn sàng. Chỉ quét mapping Level - Quest - NPC."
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

makeButton("SCAN MAPPING", 0.02, 0.48, 74, runMappingScan)

scroll = Instance.new("ScrollingFrame")
scroll.Name = "ReportScroll"
scroll.Position = UDim2.new(0, 8, 0, 116)
scroll.Size = UDim2.new(1, -16, 1, -124)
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
placeholder.Text = "Nhấn SCAN MAPPING. Báo cáo chỉ chứa Level, Quest/objective, NPC và bằng chứng Prompt/Dialog; không cần làm lại 4 giai đoạn đã quay."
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

print("[KDR MAPPING SCANNER REV12] Loaded. Scans current Level, Quest/objective text, prioritized NPC candidates, and Prompt/Dialog evidence only; read-only, bounded, no clipboard.")
