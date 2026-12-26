--[[
KAITUN DRACO - TARGETED REMAINING DATA SCANNER (REVISION 10)
READ ONLY | CLIENT-VISIBLE / REPLICATED DATA ONLY

ONLY FOUR TARGET GROUPS:
  1. NPC / QUEST GIVER / REQUIREMENTS
  2. QUEST / MISSION STATE / PROGRESS
  3. CLIENT-VISIBLE ENEMY CANDIDATES / HUMANOIDS / POSITIONS / ATTRIBUTES
  4. PROMPTS / CLICK DETECTORS / MAP / SPAWN REFERENCES / TAGS / REMOTES

No RemoteEvent/RemoteFunction is fired or invoked.
No prompt/click/button is activated.
No movement, combat, quest acceptance, equip action, or data mutation.
No server scripts or server-only state can be read from this client scanner.

UI: one button only; output is rendered inside a vertically scrollable panel.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ReplicatedFirst
local okReplicatedFirst, replicatedFirstService = pcall(function() return game:GetService("ReplicatedFirst") end)
if okReplicatedFirst then ReplicatedFirst = replicatedFirstService end
local Lighting
local okLighting, lightingService = pcall(function() return game:GetService("Lighting") end)
if okLighting then Lighting = lightingService end
local CollectionService = game:GetService("CollectionService")
local CoreGui = nil
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
if not player then
    error("LocalPlayer unavailable: this scanner must run on the client.")
end

local UI_NAME = "KaitunDracoRemainingFourReadOnlyUI"
local MAX_OUTPUT_LINES = 14000
local MAX_OUTPUT_CHARS = 1650000
local MAX_LINE_LENGTH = 560
local RENDER_BATCH_SIZE = 18
local NPC_DETAIL_LIMIT = 120
local ENEMY_DETAIL_LIMIT = 250
local NPC_CHILD_SCAN_LIMIT = 2200
local ENEMY_CHILD_SCAN_LIMIT = 1800
local NPC_VALUE_DETAIL_LIMIT = 10
local NPC_TEXT_DETAIL_LIMIT = 14
local ENEMY_CHILD_DETAIL_LIMIT = 10
local NPC_QUEST_CHILD_SCAN_LIMIT = 1800
local INTERACTION_DETAIL_LIMIT = 300
local REMOTE_DETAIL_LIMIT = 250
local QUEST_MATCH_LIMIT = 120
local MAP_DETAIL_LIMIT = 300
local TAGGED_OBJECT_DETAIL_LIMIT = 220

local outputLines = {}
local pendingLines = {}
local outputChars = 0
local outputTruncated = false
local renderBatch = 0
local scanning = false
local readAccessFailureCount = 0
local readAccessFailureSamples = {}
local objectIndexReadErrors = {}
-- Cache stable metadata for this scan so large trees are not repeatedly queried.
local attributeCache = setmetatable({}, { __mode = "k" })
local attributeReadFailed = setmetatable({}, { __mode = "k" })
local tagCache = setmetatable({}, { __mode = "k" })
local tagReadFailed = setmetatable({}, { __mode = "k" })

local workspaceObjects = {}
local replicatedObjects = {}
local playerGuiObjects = {}
local playerDataObjects = {}
local playerScriptsObjects = {}
local replicatedFirstObjects = {}
local lightingObjects = {}
local worldOriginObjects = {}
local objectIndexCapped = {}
local objectIndexMissing = {}
local seenWorkspaceObjects = {}
local npcCandidates = {}
local npcCandidateList = {}
local npcDescendantCache = {}
local npcDescendantCacheCapped = {}
local enemyCandidates = {}
local unclassifiedCharacterCandidates = {}
local replicatedNpcCandidates = {}
local interactionObjects = {}
local replicatedInteractionObjects = {}
local interactionByModel = {}

local scrollFrame
local outputContainer
local statusLabel
local scanButton
local mainPanel

local function recordReadFailure(operation, object, err)
    readAccessFailureCount = readAccessFailureCount + 1
    if #readAccessFailureSamples < 24 then
        local path = "<unknown>"
        pcall(function() path = object and object:GetFullName() or "<nil>" end)
        local function sanitize(value, limit)
            local text = tostring(value or "")
            text = text:gsub("[\r\n\t]", " "):gsub("%s%s+", " ")
            if #text > limit then text = text:sub(1, limit - 3) .. "..." end
            return text
        end
        readAccessFailureSamples[#readAccessFailureSamples + 1] =
            sanitize(operation, 70) .. " | " .. sanitize(path, 180) .. " | " .. sanitize(err, 180)
    end
    objectIndexReadErrors[operation] = (objectIndexReadErrors[operation] or 0) + 1
end

local function safe(fn, fallback)
    local ok, value = pcall(fn)
    if ok then return value end
    return fallback
end

CoreGui = safe(function() return game:GetService("CoreGui") end, nil)

local function clean(value, limit)
    local s = tostring(value)
    s = s:gsub("[\r\n\t]", " ")
    s = s:gsub("%s%s+", " ")
    local max = limit or MAX_LINE_LENGTH
    if #s > max then
        s = s:sub(1, max - 3) .. "..."
    end
    return s
end

local function hasKeyword(value, words)
    local s = string.lower(tostring(value or ""))
    for _, word in ipairs(words) do
        if string.find(s, word, 1, true) then
            return true
        end
    end
    return false
end

local function fullName(object)
    local ok, value = pcall(function() return object:GetFullName() end)
    if ok then return value end
    recordReadFailure("Instance:GetFullName", object, value)
    local fallback = "<nil>"
    pcall(function() fallback = object and object.Name or "<nil>" end)
    return fallback
end

local function getPosition(object)
    local ok, value = pcall(function()
        if object:IsA("BasePart") then
            return tostring(object.Position)
        elseif object:IsA("Attachment") then
            return tostring(object.WorldPosition)
        elseif object:IsA("Model") then
            local part = object.PrimaryPart
                or object:FindFirstChild("HumanoidRootPart", true)
                or object:FindFirstChildWhichIsA("BasePart", true)
            return part and tostring(part.Position) or "no BasePart"
        end
        return "n/a"
    end)
    if not ok then
        recordReadFailure("Position", object, value)
        return "unavailable"
    end
    return value
end

local function getText(object)
    local ok, value = pcall(function()
        if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
            return object.Text
        end
        -- ImageButton is a GUI action reference, not a text-bearing object.
        return ""
    end)
    if not ok then
        recordReadFailure("GuiObject.Text", object, value)
        return ""
    end
    return tostring(value or "")
end

local function getTags(object)
    if tagCache[object] ~= nil then
        local tags = tagCache[object]
        return #tags > 0 and table.concat(tags, ", ") or "(none)"
    end
    if tagReadFailed[object] then return "(unavailable)" end
    local ok, tags = pcall(function() return CollectionService:GetTags(object) end)
    if not ok or type(tags) ~= "table" then
        tagReadFailed[object] = true
        recordReadFailure("CollectionService:GetTags", object, tags)
        return "(unavailable)"
    end
    table.sort(tags)
    tagCache[object] = tags
    return #tags > 0 and table.concat(tags, ", ") or "(none)"
end

local function readAttributeSnapshot(object, operation)
    if attributeCache[object] ~= nil then return true, attributeCache[object] end
    if attributeReadFailed[object] then return false, nil end
    local ok, attributes = pcall(function() return object:GetAttributes() end)
    if not ok or type(attributes) ~= "table" then
        attributeReadFailed[object] = true
        recordReadFailure(operation or "Instance:GetAttributes", object, attributes)
        return false, nil
    end
    attributeCache[object] = attributes
    return true, attributes
end

local function getAttributes(object, filterWords)
    local result = {}
    local ok, attributes = readAttributeSnapshot(object, "Instance:GetAttributes")
    if not ok then return "(unavailable)" end
    for key, value in pairs(attributes) do
        if not filterWords or hasKeyword(key, filterWords) then
            result[#result + 1] = clean(key, 70) .. "=" .. clean(value, 120)
        end
    end
    table.sort(result)
    return #result > 0 and table.concat(result, "; ") or "(none)"
end

local function getAttributeEvidence(object, words)
    local result = {}
    local ok, attributes = readAttributeSnapshot(object, "Instance:GetAttributes(evidence)")
    if not ok then return nil end
    for key, value in pairs(attributes) do
        if hasKeyword(key, words) or hasKeyword(value, words) then
            result[#result + 1] = clean(key, 70) .. "=" .. clean(value, 120)
        end
    end
    table.sort(result)
    return #result > 0 and table.concat(result, "; ") or nil
end

local function getValue(object)
    local ok, result = pcall(function()
        if object:IsA("ValueBase") then
            local raw = object.Value
            if typeof(raw) == "Instance" then
                return raw and fullName(raw) or "nil"
            end
            return clean(raw, 180)
        end
        return nil
    end)
    if not ok then
        recordReadFailure("ValueBase.Value", object, result)
        return "<unavailable>"
    end
    return result
end

local currentSectionKey = "READY"
local sectionUsage = {}
local SECTION_BUDGETS = {
    READY = { lines = 40, chars = 8000 },
    INDEX = { lines = 300, chars = 40000 },
    NPC = { lines = 2400, chars = 250000 },
    QUEST = { lines = 2400, chars = 300000 },
    ENEMY = { lines = 2800, chars = 330000 },
    INTERACTION = { lines = 40, chars = 10000 },
    INTERACTION_PROMPTS = { lines = 900, chars = 180000 },
    INTERACTION_GUI = { lines = 500, chars = 120000 },
    INTERACTION_MAP = { lines = 450, chars = 110000 },
    INTERACTION_SPAWN = { lines = 250, chars = 60000 },
    INTERACTION_TAGS = { lines = 350, chars = 80000 },
    INTERACTION_REMOTES = { lines = 300, chars = 80000 },
    SUMMARY = { lines = 150, chars = 20000 }
}

local function appendRawLine(line)
    if #outputLines >= MAX_OUTPUT_LINES or outputChars + #line + 1 > MAX_OUTPUT_CHARS then
        outputTruncated = true
        return false
    end
    outputLines[#outputLines + 1] = line
    pendingLines[#pendingLines + 1] = line
    outputChars = outputChars + #line + 1
    return true
end

local function addLine(value)
    if outputTruncated then return false end
    local line = clean(value, MAX_LINE_LENGTH)
    local budget = SECTION_BUDGETS[currentSectionKey] or SECTION_BUDGETS.READY
    local usage = sectionUsage[currentSectionKey]
    if not usage then
        usage = { lines = 0, chars = 0, capped = false }
        sectionUsage[currentSectionKey] = usage
    end

    if usage.lines >= budget.lines or usage.chars + #line + 1 > budget.chars then
        if not usage.capped then
            usage.capped = true
            return appendRawLine("[SECTION DETAIL LIMIT] " .. currentSectionKey
                .. " reached its display budget; later scan groups are still running.")
        end
        return false
    end

    if not appendRawLine(line) then return false end
    usage.lines = usage.lines + 1
    usage.chars = usage.chars + #line + 1
    return true
end

-- Essential counts bypass a detail quota but still obey the global output limit.
local function addSummaryLine(value)
    if outputTruncated then return false end
    return appendRawLine(clean(value, MAX_LINE_LENGTH))
end

local function section(name)
    if string.find(name, "SCAN INDEX", 1, true) then
        currentSectionKey = "INDEX"
    elseif string.find(name, "01 -", 1, true) then
        currentSectionKey = "NPC"
    elseif string.find(name, "02 -", 1, true) then
        currentSectionKey = "QUEST"
    elseif string.find(name, "03 -", 1, true) then
        currentSectionKey = "ENEMY"
    elseif string.find(name, "04 -", 1, true) then
        currentSectionKey = "INTERACTION"
    elseif string.find(name, "SCAN SUMMARY", 1, true) then
        currentSectionKey = "SUMMARY"
    else
        currentSectionKey = "READY"
    end
    addLine("")
    addLine("================ " .. name .. " ================")
end

local function nearestModel(object)
    local current = object and object.Parent
    for _ = 1, 16 do
        if not current then return nil end
        if current:IsA("Model") then return current end
        current = current.Parent
    end
    return nil
end

local function isInside(object, ancestor)
    if not object or not ancestor then return false end
    local ok, result = pcall(function()
        return object == ancestor or object:IsDescendantOf(ancestor)
    end)
    if not ok then
        recordReadFailure("Instance:IsDescendantOf", object, result)
        return false
    end
    return result
end

local function isPlayerCharacter(model)
    local ok, result = pcall(function() return Players:GetPlayerFromCharacter(model) ~= nil end)
    if not ok then
        recordReadFailure("Players:GetPlayerFromCharacter", model, result)
        return false
    end
    return result
end

-- Some NPC/enemy rigs place the Humanoid inside a nested rig Model.
-- A direct-child-only lookup silently classified those rigs as having no Humanoid.
local function findHumanoid(model)
    local ok, humanoid = pcall(function()
        return model and model:FindFirstChildWhichIsA("Humanoid", true) or nil
    end)
    if not ok then
        recordReadFailure("FindFirstChildWhichIsA(Humanoid)", model, humanoid)
        return nil
    end
    return humanoid
end

local QUEST_WORDS = {
    "quest", "mission", "objective", "defeat", "defeated", "kill ",
    "collect", "bring ", "talk to", "required", "requirement", "complete",
    "completed", "remaining", "reward", "unlock", "you need", "must be",
    "to start", "nhiem vu", "hoan thanh", "muc tieu", "phan thuong"
}

local REQUIREMENT_WORDS = {
    "required", "requirement", "need level", "need to be", "must be",
    "minimum level", "min level", "level required", "unlock", "you need",
    "to start", "quest", "mission", "defeat", "collect", "bring ", "talk to"
}

local QUEST_NAME_WORDS = {
    "quest", "mission", "objective", "queststate", "questdata", "questprogress",
    "queststage", "currentquest", "activequest", "requirement", "unlockrequirement",
    "taskprogress", "missionstate", "questgiver", "quest_giver", "questid",
    "questname", "questlevel", "requiredlevel", "minlevel", "levelrequirement",
    "questtarget", "questreward", "questcomplete", "queststatus", "questcount"
}

local NPC_NAME_WORDS = {
    "quest", "giver", "recruiter", "dealer", "citizen", "captain", "leader",
    "hunter", "bartilo", "alchemist", "scientist", "trevor", "arowe", "hungryman",
    "sickman", "richson", "chemist", "master", "awakening", "boatdealer", "rip_indra",
    "law", "tavern", "homeless", "waterfighter", "water fighter", "hungry", "hungry man",
    "sick man", "rich son", "elitehunter", "elite hunter", "boat dealer", "manager",
    "detective", "bartender", "mysterious", "mysterious man", "friend", "fruit dealer",
    "weapon dealer", "blacksmith", "aura editor", "title specialist", "ability teacher",
    "sword", "shop", "military", "royal", "rip indra", "npc"
}

local DIALOG_ACTION_WORDS = {
    "accept", "decline", "reject", "talk", "interact", "start", "continue",
    "complete", "confirm", "next", "yes", "no", "quest", "mission", "speak"
}

local INTERACTION_WORDS = {
    "quest", "mission", "talk", "interact", "accept", "start", "continue",
    "complete", "dialog", "npc", "giver", "objective", "bartilo", "alchemist",
    "hunter", "citizen", "recruiter", "dealer", "click", "open", "speak"
}

local SPAWN_WORDS = {
    "spawn", "respawn", "spawner", "spawnpoint", "spawn_point", "enemyspawn",
    "mobspawn", "bossspawn", "monster_spawn", "respawnpoint", "spawnlocation",
    "spawn_location", "spawnedby", "spawnorigin", "respawntime", "spawntime"
}

-- Do not use generic delay/cooldown/interval/timer words here: they match
-- unrelated FX attributes such as ParticleEmitter.EmitDelay.
local SPAWN_SETTING_WORDS = {
    "spawn", "respawn", "spawntime", "respawntime", "spawncooldown",
    "respawndelay", "spawninterval", "nextspawn", "lastspawn",
    "spawnpoint", "spawnlocation", "spawnedby"
}

local SPAWN_VISUAL_ONLY_CLASSES = {
    ParticleEmitter = true, Beam = true, Trail = true,
    Smoke = true, Fire = true, Sparkles = true
}

local function getSpawnEvidence(object)
    local ownNameEvidence = hasKeyword(object.Name, SPAWN_WORDS)
    local pathNameEvidence = hasKeyword(fullName(object), SPAWN_WORDS)
    local attributeEvidence = getAttributeEvidence(object, SPAWN_SETTING_WORDS)
    local value = object:IsA("ValueBase") and getValue(object) or nil
    local valueEvidence = value ~= nil and hasKeyword(value, SPAWN_WORDS)
    local isVisualOnly = SPAWN_VISUAL_ONLY_CLASSES[object.ClassName] == true

    -- A VFX object under a spawn-named ancestor is not itself a spawn record.
    -- Keep it only when its own name explicitly identifies a spawn object.
    if isVisualOnly and not ownNameEvidence then
        pathNameEvidence = false
        attributeEvidence = nil
        valueEvidence = false
    end

    local isSpawnLocation = object:IsA("SpawnLocation")
    local matched = ownNameEvidence or pathNameEvidence or attributeEvidence ~= nil
        or valueEvidence or isSpawnLocation
    local reasons = {}
    if ownNameEvidence then reasons[#reasons + 1] = "OWN_NAME" end
    if pathNameEvidence then reasons[#reasons + 1] = "ANCESTOR_PATH" end
    if attributeEvidence then reasons[#reasons + 1] = "ATTRIBUTE:" .. attributeEvidence end
    if valueEvidence then reasons[#reasons + 1] = "VALUE" end
    if isSpawnLocation then reasons[#reasons + 1] = "SPAWNLOCATION_CLASS" end
    return matched, table.concat(reasons, ", "), value
end

local ENEMY_NAME_WORDS = {
    "bandit", "pirate", "brute", "monkey", "gorilla", "raider", "elf",
    "boss", "monster", "mob", "snow", "swan", "marine", "zombie",
    "skeleton", "guard", "chief", "commander", "warrior",
    "agent", "recruit", "soldier", "gladiator", "fishman", "shark",
    "ghost", "demon", "dragon", "cookie", "cake", "knight", "samurai",
    "musketeer", "mercenary", "mummy", "vampire", "living zombie",
    "possessed", "factory staff", "royal squad", "god's guard", "god's chosen",
    "arctic warrior", "snow trooper", "military soldier", "military spy",
    "sea beast", "ship raid", "raider", "stone", "ember", "wrath"
}

local ENEMY_TAG_WORDS = { "enemy", "boss", "mob", "monster", "hostile", "raid" }
local ENEMY_ATTRIBUTE_WORDS = { "enemy", "boss", "mob", "monster", "hostile", "isenemy", "isboss", "enemytype", "mobtype" }
local MAP_NAME_WORDS = {
    "island", "town", "village", "castle", "sea", "jungle", "desert",
    "snow", "magma", "sky", "cafe", "ship", "temple", "tree", "spawn",
    "port", "dock", "factory", "colosseum", "grave", "hydra", "tiki",
    "cake", "chocolate", "haunted", "mansion", "fountain", "kingdom",
    "kingdom of", "sea of", "great tree", "castle on the sea", "hydra island"
}

local LEVEL_CONTEXT_WORDS = {
    "required", "requirement", "need", "must", "minimum", "min ", "at least",
    "reach", "unlock", "start", "quest", "mission", "entry", "access", "to enter"
}

local function hasLevelRequirementText(value)
    local text = string.lower(tostring(value or ""))
    local hasLevelToken = hasKeyword(text, { "level", "lvl", "lv." })
        or text:match("%f[%a]lv%f[%A]") ~= nil
    return hasLevelToken and hasKeyword(text, LEVEL_CONTEXT_WORDS)
end

local function hasQuestText(value)
    return hasKeyword(value, QUEST_WORDS) or hasLevelRequirementText(value)
end

local function isQuestObjectName(value)
    return hasKeyword(value, QUEST_NAME_WORDS)
end

local function hasQuestAncestor(object)
    local current = object and object.Parent
    for _ = 1, 16 do
        if not current then break end
        if isQuestObjectName(current.Name) then return true end
        current = current.Parent
    end
    return false
end

-- Bounded breadth-first walk; reports when a root was capped.
local function collectBounded(root, limit, progressText)
    local result, queue, queued = {}, {}, {}
    if not root then return result, false end

    local childrenOk, children = pcall(function() return root:GetChildren() end)
    if not childrenOk or type(children) ~= "table" then
        recordReadFailure("GetChildren(root)", root, children)
        return result, true
    end
    for _, child in ipairs(children) do
        if #queue < limit then
            queue[#queue + 1] = child
            queued[child] = true
        end
    end

    local cursor = 1
    local capped = #children > limit
    while cursor <= #queue and #result < limit do
        local object = queue[cursor]
        cursor = cursor + 1
        result[#result + 1] = object

        local descendantsOk, descendants = pcall(function() return object:GetChildren() end)
        if not descendantsOk or type(descendants) ~= "table" then
            recordReadFailure("GetChildren(descendant)", object, descendants)
            capped = true
            descendants = {}
        end
        for _, child in ipairs(descendants) do
            if not queued[child] then
                if #queue < limit then
                    queue[#queue + 1] = child
                    queued[child] = true
                else
                    capped = true
                    break
                end
            end
        end

        if #result % 500 == 0 then
            if progressText and statusLabel then
                statusLabel.Text = progressText .. " " .. #result .. " / " .. limit
            end
            task.wait()
        end
    end
    if cursor <= #queue then capped = true end
    return result, capped
end

local function appendUnique(destination, seen, source)
    for _, object in ipairs(source) do
        if not seen[object] then
            seen[object] = true
            destination[#destination + 1] = object
        end
    end
end

local function indexRoot(root, limit, label, destination, seen)
    if not root then
        objectIndexCapped[label] = false
        objectIndexMissing[label] = true
        addLine("INDEX_ROOT " .. label .. "=NOT FOUND")
        return
    end
    objectIndexMissing[label] = false
    local found, capped = collectBounded(root, limit, "Indexing " .. label .. ":")
    appendUnique(destination, seen, found)
    if #found > limit then
        capped = true
        addLine("[INTERNAL INVARIANT ERROR] " .. label .. " returned " .. #found
            .. " objects above configured limit " .. limit)
    end
    objectIndexCapped[label] = capped
    addLine("INDEX_ROOT " .. label .. " | Objects=" .. #found
        .. " | Limit=" .. limit .. " | Capped=" .. tostring(capped))
end

local function renderPending(force)
    if not scrollFrame or not outputContainer or #pendingLines == 0 then return end
    if not force and #pendingLines < RENDER_BATCH_SIZE then return end

    local wasNearBottom = scrollFrame.CanvasPosition.Y >= math.max(
        0,
        scrollFrame.AbsoluteCanvasSize.Y - scrollFrame.AbsoluteSize.Y - 36
    )

    local label = Instance.new("TextLabel")
    label.Name = "ResultBlock"
    label.BackgroundColor3 = Color3.fromRGB(27, 33, 40)
    label.BorderSizePixel = 0
    label.Size = UDim2.new(1, -8, 0, 0)
    label.AutomaticSize = Enum.AutomaticSize.Y
    label.Font = Enum.Font.Code
    label.TextSize = 13
    label.TextColor3 = Color3.fromRGB(224, 235, 228)
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextYAlignment = Enum.TextYAlignment.Top
    label.TextWrapped = true
    label.RichText = false
    label.LayoutOrder = renderBatch + 1
    label.Text = table.concat(pendingLines, "\n")
    label.Parent = outputContainer

    local padding = Instance.new("UIPadding")
    padding.PaddingLeft = UDim.new(0, 8)
    padding.PaddingRight = UDim.new(0, 8)
    padding.PaddingTop = UDim.new(0, 6)
    padding.PaddingBottom = UDim.new(0, 6)
    padding.Parent = label

    renderBatch = renderBatch + 1
    pendingLines = {}

    if wasNearBottom then
        task.defer(function()
            if scrollFrame and scrollFrame.Parent then
                scrollFrame.CanvasPosition = Vector2.new(
                    0,
                    math.max(0, scrollFrame.AbsoluteCanvasSize.Y - scrollFrame.AbsoluteSize.Y)
                )
            end
        end)
    end
end

local function clearOutput()
    if outputContainer then
        for _, child in ipairs(outputContainer:GetChildren()) do
            if child:IsA("TextLabel") then child:Destroy() end
        end
    end
    outputLines = {}
    pendingLines = {}
    outputChars = 0
    outputTruncated = false
    renderBatch = 0
    currentSectionKey = "READY"
    sectionUsage = {}
    if scrollFrame then scrollFrame.CanvasPosition = Vector2.new(0, 0) end
end

local function indexData()
    section("SCAN INDEX - PRIORITIZED TARGETS FOR THE FOUR MISSING GROUPS")
    addSummaryLine("ScannerBuild=V10 | Fingerprint=KDR-SCAN-10-20261226")

    workspaceObjects = {}
    replicatedObjects = {}
    playerGuiObjects = {}
    playerDataObjects = {}
    playerScriptsObjects = {}
    replicatedFirstObjects = {}
    lightingObjects = {}
    objectIndexCapped = {}
    objectIndexMissing = {}
    objectIndexReadErrors = {}
    readAccessFailureCount = 0
    readAccessFailureSamples = {}
    attributeCache = setmetatable({}, { __mode = "k" })
    attributeReadFailed = setmetatable({}, { __mode = "k" })
    tagCache = setmetatable({}, { __mode = "k" })
    tagReadFailed = setmetatable({}, { __mode = "k" })
    seenWorkspaceObjects = {}
    npcCandidates = {}
    npcCandidateList = {}
    npcDescendantCache = {}
    npcDescendantCacheCapped = {}
    enemyCandidates = {}
    unclassifiedCharacterCandidates = {}
    replicatedNpcCandidates = {}
    interactionObjects = {}
    replicatedInteractionObjects = {}
    interactionByModel = {}

    -- Prioritize likely NPC and spawn-related containers before broad Workspace traversal.
    indexRoot(Workspace:FindFirstChild("NPCs"), 12000, "Workspace.NPCs", workspaceObjects, seenWorkspaceObjects)
    indexRoot(Workspace:FindFirstChild("Characters"), 14000, "Workspace.Characters", workspaceObjects, seenWorkspaceObjects)
    indexRoot(Workspace:FindFirstChild("Enemies"), 14000, "Workspace.Enemies", workspaceObjects, seenWorkspaceObjects)
    indexRoot(Workspace:FindFirstChild("Map"), 20000, "Workspace.Map", workspaceObjects, seenWorkspaceObjects)
    local worldOriginRoot = Workspace:FindFirstChild("_WorldOrigin")
    indexRoot(worldOriginRoot, 16000, "Workspace._WorldOrigin", workspaceObjects, seenWorkspaceObjects)
    worldOriginObjects = {}
    if worldOriginRoot then
        for _, object in ipairs(workspaceObjects) do
            if isInside(object, worldOriginRoot) then
                worldOriginObjects[#worldOriginObjects + 1] = object
            end
        end
    end
    indexRoot(Workspace, 42000, "Workspace (fallback)", workspaceObjects, seenWorkspaceObjects)

    local dataRoot = player:FindFirstChild("Data")
    if dataRoot then
        local dataCapped
        playerDataObjects, dataCapped = collectBounded(dataRoot, 6000, "Indexing Player.Data:")
        objectIndexCapped["Player.Data"] = dataCapped
    else
        objectIndexCapped["Player.Data"] = false
        objectIndexMissing["Player.Data"] = true
        addLine("INDEX_ROOT Player.Data=NOT FOUND")
    end

    local playerGui = player:FindFirstChildOfClass("PlayerGui")
    if playerGui then
        local capped
        playerGuiObjects, capped = collectBounded(playerGui, 15000, "Indexing PlayerGui:")
        objectIndexCapped.PlayerGui = capped
    else
        playerGuiObjects = {}
        objectIndexCapped.PlayerGui = false
        objectIndexMissing.PlayerGui = true
        addLine("INDEX_ROOT PlayerGui=NOT FOUND")
    end

    local playerScripts = player:FindFirstChild("PlayerScripts")
    if playerScripts then
        local capped
        playerScriptsObjects, capped = collectBounded(playerScripts, 12000, "Indexing PlayerScripts:")
        objectIndexCapped.PlayerScripts = capped
    else
        objectIndexCapped.PlayerScripts = false
        objectIndexMissing.PlayerScripts = true
        addLine("INDEX_ROOT PlayerScripts=NOT FOUND")
    end

    if ReplicatedFirst then
        local capped
        replicatedFirstObjects, capped = collectBounded(ReplicatedFirst, 10000, "Indexing ReplicatedFirst:")
        objectIndexCapped.ReplicatedFirst = capped
    else
        objectIndexCapped.ReplicatedFirst = false
        objectIndexMissing.ReplicatedFirst = true
        addLine("INDEX_ROOT ReplicatedFirst=NOT FOUND")
    end

    if Lighting then
        local capped
        lightingObjects, capped = collectBounded(Lighting, 6000, "Indexing Lighting:")
        objectIndexCapped.Lighting = capped
    else
        objectIndexCapped.Lighting = false
        objectIndexMissing.Lighting = true
    end

    local replicatedCapped
    replicatedObjects, replicatedCapped = collectBounded(ReplicatedStorage, 26000, "Indexing ReplicatedStorage:")
    objectIndexCapped.ReplicatedStorage = replicatedCapped
    objectIndexMissing.ReplicatedStorage = false

    -- Index replicated templates as references too; these are not activated or cloned.
    local replicatedNpcSeen = {}
    local replicatedInteractionSeen = {}
    local function inspectReplicatedTemplates(sourceList, sourceName)
        for objectIndex, object in ipairs(sourceList) do
            if object:IsA("ProximityPrompt") or object:IsA("ClickDetector") then
                if not replicatedInteractionSeen[object] then
                    replicatedInteractionSeen[object] = true
                    replicatedInteractionObjects[#replicatedInteractionObjects + 1] = object
                end
            elseif object:IsA("Model") and not replicatedNpcSeen[object] then
                local nameMatch = hasKeyword(object.Name, NPC_NAME_WORDS)
                local tagMatch = hasKeyword(getTags(object), { "npc", "quest", "questgiver", "quest_giver" })
                local hasHumanoid = findHumanoid(object) ~= nil
                if nameMatch or tagMatch or (hasHumanoid and hasKeyword(fullName(object), { "npc", "quest", "giver" })) then
                    replicatedNpcSeen[object] = true
                    replicatedNpcCandidates[#replicatedNpcCandidates + 1] = object
                end
            end
            if objectIndex % 900 == 0 then
                statusLabel.Text = "Checking replicated templates " .. tostring(sourceName) .. ": " .. objectIndex .. "/" .. #sourceList
                renderPending(false)
                task.wait()
            end
        end
    end
    inspectReplicatedTemplates(replicatedObjects, "ReplicatedStorage")
    inspectReplicatedTemplates(replicatedFirstObjects, "ReplicatedFirst")

    -- First pass indexes every world ProximityPrompt / ClickDetector, regardless of its name.
    for objectIndex, object in ipairs(workspaceObjects) do
        if object:IsA("ProximityPrompt") or object:IsA("ClickDetector") then
            interactionObjects[#interactionObjects + 1] = object
            local ancestor = object.Parent
            for _ = 1, 16 do
                if not ancestor then break end
                if ancestor:IsA("Model") then
                    local row = interactionByModel[ancestor]
                    if not row then
                        row = { prompt = 0, click = 0 }
                        interactionByModel[ancestor] = row
                    end
                    if object:IsA("ProximityPrompt") then
                        row.prompt = row.prompt + 1
                    else
                        row.click = row.click + 1
                    end
                end
                ancestor = ancestor.Parent
            end
        end
        if objectIndex % 1200 == 0 then
            statusLabel.Text = "Indexing world interactions: " .. objectIndex .. "/" .. #workspaceObjects
            renderPending(false)
            task.wait()
        end
    end

    local npcRoot = Workspace:FindFirstChild("NPCs")
    local characterRoot = Workspace:FindFirstChild("Characters")
    local enemyRoot = Workspace:FindFirstChild("Enemies")

    for objectIndex, object in ipairs(workspaceObjects) do
        if object:IsA("Model") and not isPlayerCharacter(object) then
            local inNpcFolder = npcRoot and isInside(object, npcRoot)
            local inCharacterFolder = characterRoot and isInside(object, characterRoot)
            local inEnemyFolder = enemyRoot and isInside(object, enemyRoot)
            local interaction = interactionByModel[object] ~= nil
            local objectTags = getTags(object)
            local objectPath = fullName(object)
            local nameMatch = hasKeyword(object.Name, NPC_NAME_WORDS)
                or (inNpcFolder == true and hasKeyword(objectPath, NPC_NAME_WORDS))
            local npcTagMatch = hasKeyword(objectTags, { "npc", "quest", "questgiver", "quest_giver" })
            local enemyTagMatch = hasKeyword(objectTags, ENEMY_TAG_WORDS)
            local enemyNameMatch = hasKeyword(object.Name, ENEMY_NAME_WORDS)
                or hasKeyword(objectPath, ENEMY_NAME_WORDS)
            local enemyAttrMatch = getAttributeEvidence(object, ENEMY_ATTRIBUTE_WORDS) ~= nil
            local hasHumanoid = findHumanoid(object) ~= nil
            -- Enemy evidence wins over broad Character-folder membership.
            local isEnemy = inEnemyFolder == true or enemyTagMatch or enemyAttrMatch
                or (hasHumanoid and enemyNameMatch and not npcTagMatch and not inNpcFolder)
            if isEnemy then
                enemyCandidates[object] = {
                    inEnemyFolder = inEnemyFolder == true,
                    inCharacterFolder = inCharacterFolder == true,
                    hasHumanoid = hasHumanoid,
                    nameMatch = enemyNameMatch,
                    tagMatch = enemyTagMatch,
                    attributeMatch = enemyAttrMatch
                }
            else
                -- Membership in Workspace.Characters alone is NOT sufficient to classify an NPC.
                local isNpc = inNpcFolder == true or npcTagMatch
                    or (hasHumanoid and nameMatch)
                if isNpc then
                    npcCandidates[object] = {
                        inNpcFolder = inNpcFolder == true,
                        inCharacterFolder = inCharacterFolder == true,
                        hasHumanoid = hasHumanoid,
                        nameMatch = nameMatch,
                        tagMatch = npcTagMatch,
                        interaction = interaction
                    }
                elseif inCharacterFolder == true or hasHumanoid then
                    -- Keep otherwise-unclassified character/humanoid models visible for manual classification instead of dropping them.
                    unclassifiedCharacterCandidates[object] = true
                end
            end
        end
        if objectIndex % 500 == 0 then
            statusLabel.Text = "Classifying NPC / Enemy candidates: " .. objectIndex .. "/" .. #workspaceObjects
            renderPending(false)
            task.wait()
        end
    end

    -- Stable ordering: prioritize explicit NPC-folder membership and objects with interactions/tags.
    for model, reasons in pairs(npcCandidates) do
        npcCandidateList[#npcCandidateList + 1] = { model = model, reasons = reasons }
    end
    local function npcScore(reasons)
        local score = 0
        if reasons.inNpcFolder then score = score + 100 end
        if reasons.interaction then score = score + 60 end
        if reasons.tagMatch then score = score + 40 end
        if reasons.nameMatch then score = score + 20 end
        if reasons.hasHumanoid then score = score + 10 end
        return score
    end
    table.sort(npcCandidateList, function(a, b)
        local scoreA = npcScore(a.reasons)
        local scoreB = npcScore(b.reasons)
        if scoreA ~= scoreB then return scoreA > scoreB end
        return fullName(a.model) < fullName(b.model)
    end)

    addSummaryLine("WorkspaceIndexedObjects=" .. #workspaceObjects)
    addSummaryLine("ReplicatedStorageIndexedObjects=" .. #replicatedObjects)
    addSummaryLine("PlayerGuiIndexedObjects=" .. #playerGuiObjects)
    addSummaryLine("PlayerDataIndexedObjects=" .. #playerDataObjects)
    addSummaryLine("PlayerScriptsIndexedObjects=" .. #playerScriptsObjects)
    addSummaryLine("ReplicatedFirstIndexedObjects=" .. #replicatedFirstObjects)
    addSummaryLine("LightingIndexedObjects=" .. #lightingObjects)
    local npcCount = 0
    npcCount = #npcCandidateList
    local enemyCandidateCount = 0
    for _ in pairs(enemyCandidates) do enemyCandidateCount = enemyCandidateCount + 1 end
    local unknownCharacterCount = 0
    for _ in pairs(unclassifiedCharacterCandidates) do unknownCharacterCount = unknownCharacterCount + 1 end
    addSummaryLine("NPCModelCandidates=" .. npcCount)
    addSummaryLine("EnemyModelCandidatesFromIndex=" .. enemyCandidateCount)
    addSummaryLine("UnclassifiedCharacterModels=" .. unknownCharacterCount)
    addSummaryLine("WorldInteractionObjectsIndexed=" .. #interactionObjects)
    for rootName, capped in pairs(objectIndexCapped) do
        if capped then addSummaryLine("INDEX_LIMIT_REACHED " .. rootName) end
    end
    renderPending(true)
end

-- GROUP 1: NPC candidates, dialogue and visible quest requirements.
local function scanNpcQuestGivers()
    section("01 - NPC / QUEST GIVER / REQUIREMENTS")
    local modelCount = 0
    for _, entry in ipairs(npcCandidateList) do
        local model = entry.model
        local reasons = entry.reasons
        modelCount = modelCount + 1
        if modelCount <= NPC_DETAIL_LIMIT then
            local humanoid = findHumanoid(model)
            local interaction = interactionByModel[model] or { prompt = 0, click = 0 }
            addLine("NPC_CANDIDATE " .. fullName(model)
                .. " | Pos=" .. getPosition(model)
                .. " | Humanoid=" .. tostring(humanoid ~= nil)
                .. " | HP=" .. (humanoid and (clean(humanoid.Health) .. "/" .. clean(humanoid.MaxHealth)) or "n/a")
                .. " | Prompt=" .. interaction.prompt
                .. " | Click=" .. interaction.click
                .. " | InNPCFolder=" .. tostring(reasons.inNpcFolder)
                .. " | InCharacterFolder=" .. tostring(reasons.inCharacterFolder)
                .. " | NameMatch=" .. tostring(reasons.nameMatch)
                .. " | TagMatch=" .. tostring(reasons.tagMatch)
                .. " | Attributes=" .. getAttributes(model)
                .. " | Tags=" .. getTags(model))
        end

        -- Include child values and billboard/surface dialogue for each NPC model.
        if modelCount <= NPC_DETAIL_LIMIT then
            local descendants, descendantsCapped = collectBounded(
                model, NPC_CHILD_SCAN_LIMIT, "Scanning NPC descendants:")
            npcDescendantCache[model] = descendants
            npcDescendantCacheCapped[model] = descendantsCapped
            local valueCount, textCount = 0, 0
            for childIndex, child in ipairs(descendants) do
                local childPath = fullName(child)
                if child:IsA("ValueBase") then
                    local rawValue = getValue(child)
                    local pathMatch = hasKeyword(childPath, {
                        "quest", "level", "require", "unlock", "reward", "stage", "mission",
                        "objective", "progress", "target", "task", "count", "defeat", "collect"
                    })
                    local valueMatch = rawValue ~= nil and hasQuestText(rawValue)
                    local attrMatch = getAttributeEvidence(child, { "quest", "mission", "level", "require", "unlock", "stage", "progress", "target" }) ~= nil
                    if pathMatch or valueMatch or attrMatch then
                        valueCount = valueCount + 1
                        if valueCount <= NPC_VALUE_DETAIL_LIMIT then
                            addLine("NPC_VALUE " .. childPath
                                .. " | Class=" .. child.ClassName
                                .. " | Value=" .. tostring(rawValue)
                                .. " | Attributes=" .. getAttributes(child))
                        end
                    end
                elseif child:IsA("ProximityPrompt") then
                    addLine("NPC_PROMPT_REFERENCE " .. childPath
                        .. " | Action=" .. clean(child.ActionText, 100)
                        .. " | Object=" .. clean(child.ObjectText, 100)
                        .. " | Enabled=" .. clean(child.Enabled)
                        .. " | HoldDuration=" .. clean(child.HoldDuration)
                        .. " | MaxDistance=" .. clean(child.MaxActivationDistance))
                elseif child:IsA("ClickDetector") then
                    addLine("NPC_CLICK_REFERENCE " .. childPath
                        .. " | MaxDistance=" .. clean(child.MaxActivationDistance))
                elseif child:IsA("TextLabel") or child:IsA("TextButton") or child:IsA("TextBox") then
                    local text = getText(child)
                    local dialoguePath = hasKeyword(childPath, {
                        "quest", "mission", "dialog", "talk", "objective", "task", "require",
                        "unlock", "prompt", "interaction", "message", "conversation", "billboardgui", "surfacegui"
                    })
                    local actionText = child:IsA("TextButton") and hasKeyword(text, DIALOG_ACTION_WORDS)
                    local underWorldGui = false
                    local uiAncestor = child.Parent
                    for _ = 1, 10 do
                        if not uiAncestor or uiAncestor == model then break end
                        if uiAncestor:IsA("BillboardGui") or uiAncestor:IsA("SurfaceGui") then
                            underWorldGui = true
                            break
                        end
                        uiAncestor = uiAncestor.Parent
                    end
                    if text ~= "" and (hasQuestText(text) or hasKeyword(text, REQUIREMENT_WORDS)
                        or dialoguePath or actionText or underWorldGui) then
                        textCount = textCount + 1
                        if textCount <= NPC_TEXT_DETAIL_LIMIT then
                            addLine("NPC_DIALOG_TEXT " .. childPath
                                .. " | Class=" .. child.ClassName
                                .. " | Text=" .. clean(text, 360)
                                .. " | Visible=" .. clean(child.Visible))
                        end
                    end
                end
                if childIndex % 600 == 0 then
                    renderPending(false)
                    task.wait()
                end
            end
            if valueCount > NPC_VALUE_DETAIL_LIMIT then
                addLine("NPC_VALUE_DETAILS_CAPPED " .. fullName(model) .. "=" .. valueCount)
            end
            if textCount > NPC_TEXT_DETAIL_LIMIT then
                addLine("NPC_DIALOG_DETAILS_CAPPED " .. fullName(model) .. "=" .. textCount)
            end
            if descendantsCapped then
                addLine("NPC_DESCENDANT_INDEX_CAPPED " .. fullName(model)
                    .. " | Scanned=" .. #descendants .. " | Limit=" .. NPC_CHILD_SCAN_LIMIT)
            end
        end
        if modelCount % 30 == 0 then
            statusLabel.Text = "Scanning NPC / Quest Giver: " .. modelCount
            renderPending(false)
            task.wait()
        end
    end

    local templateCount = 0
    for _, model in ipairs(replicatedNpcCandidates) do
        templateCount = templateCount + 1
        if templateCount <= 50 then
            local humanoid = findHumanoid(model)
            addLine("REPLICATED_NPC_TEMPLATE " .. fullName(model)
                .. " | Pos=" .. getPosition(model)
                .. " | Humanoid=" .. tostring(humanoid ~= nil)
                .. " | HP=" .. (humanoid and (clean(humanoid.Health) .. "/" .. clean(humanoid.MaxHealth)) or "n/a")
                .. " | Attributes=" .. getAttributes(model)
                .. " | Tags=" .. getTags(model))
        end
    end
    addSummaryLine("ReplicatedNpcTemplateCandidates=" .. templateCount
        .. (templateCount > 50 and " [DETAILS CAPPED]" or ""))
    local templateClueCount = 0
    local templateModelsScanned = 0
    for _, model in ipairs(replicatedNpcCandidates) do
        if templateModelsScanned >= 50 then break end
        templateModelsScanned = templateModelsScanned + 1
        local descendants, capped = collectBounded(model, 1400, "Scanning replicated NPC template:")
        for childIndex, child in ipairs(descendants) do
            if child:IsA("TextLabel") or child:IsA("TextButton") or child:IsA("TextBox") then
                local text = getText(child)
                local promptText = child:IsA("TextButton") and hasKeyword(text, DIALOG_ACTION_WORDS)
                if text ~= "" and (hasQuestText(text) or hasKeyword(text, REQUIREMENT_WORDS)
                    or promptText or hasKeyword(fullName(child), { "dialog", "talk", "quest", "mission", "billboardgui", "surfacegui" })) then
                    templateClueCount = templateClueCount + 1
                    if templateClueCount <= 160 then
                        addLine("REPLICATED_NPC_DIALOG " .. fullName(child)
                            .. " | Class=" .. child.ClassName
                            .. " | Text=" .. clean(text, 340))
                    end
                end
            elseif child:IsA("ValueBase") and (isQuestObjectName(fullName(child))
                or getAttributeEvidence(child, { "quest", "mission", "level", "require", "unlock", "stage", "progress" }) ~= nil) then
                templateClueCount = templateClueCount + 1
                if templateClueCount <= 160 then
                    addLine("REPLICATED_NPC_VALUE " .. fullName(child)
                        .. " | Class=" .. child.ClassName
                        .. " | Value=" .. tostring(getValue(child)))
                end
            end
            if childIndex % 600 == 0 then renderPending(false); task.wait() end
        end
        if capped then
            addLine("REPLICATED_NPC_TEMPLATE_CAPPED " .. fullName(model) .. " | Limit=1400")
        end
    end
    addSummaryLine("ReplicatedNpcTemplatesDeepScanned=" .. templateModelsScanned .. "/" .. #replicatedNpcCandidates
        .. (templateModelsScanned < #replicatedNpcCandidates and " [MODEL SCAN CAPPED]" or ""))
    addSummaryLine("ReplicatedNpcTemplateClues=" .. templateClueCount
        .. (templateClueCount > 160 and " [DETAILS CAPPED]" or ""))

    -- Capture requirement/quest phrases in relevant GUI text even when the UI is not parented to an NPC.
    local textCount = 0
    for index, object in ipairs(playerGuiObjects) do
        if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
            local text = getText(object)
            if text ~= "" and (hasQuestText(text) or hasKeyword(text, REQUIREMENT_WORDS)) then
                textCount = textCount + 1
                if textCount <= 200 then
                    addLine("QUEST_REQUIREMENT_GUI_TEXT " .. fullName(object)
                        .. " | Visible=" .. clean(object.Visible)
                        .. " | Text=" .. clean(text, 360))
                end
            end
        end
        if index % 1000 == 0 then renderPending(false); task.wait() end
    end

    addSummaryLine("NPCQuestGiverCandidates=" .. modelCount
        .. (modelCount > NPC_DETAIL_LIMIT and " [DETAILS CAPPED]" or ""))
    addSummaryLine("NPCModelsDeepScanned=" .. math.min(modelCount, NPC_DETAIL_LIMIT)
        .. "/" .. modelCount)
    addSummaryLine("QuestRequirementGuiText=" .. textCount
        .. (textCount > 200 and " [DETAILS CAPPED]" or ""))
    if modelCount == 0 then
        addLine("NO NPC MODEL CANDIDATE FOUND IN THE INDEXED CLIENT TREE.")
    end
    renderPending(true)
end

-- GROUP 2: Quest values, attributes, UI text and replicated references.
local function scanQuestTree(rootName, objects, isGui)
    local matches = 0
    for index, object in ipairs(objects) do
        local nameMatch = isQuestObjectName(object.Name) or hasQuestAncestor(object)
        local attrEvidence = getAttributeEvidence(object, {
            "quest", "mission", "task", "stage", "progress", "objective", "require",
            "unlock", "target", "complete", "count", "level", "reward"
        })
        local rawValue = object:IsA("ValueBase") and getValue(object) or nil
        local valueEvidence = rawValue ~= nil and hasQuestText(rawValue)

        if nameMatch or attrEvidence or valueEvidence then
            matches = matches + 1
            if matches <= QUEST_MATCH_LIMIT then
                local value = rawValue
                addLine("QUEST_STATE_OBJECT " .. fullName(object)
                    .. " | Class=" .. object.ClassName
                    .. (value ~= nil and " | Value=" .. value or "")
                    .. (attrEvidence and " | AttributeEvidence=" .. attrEvidence or "")
                    .. " | Attributes=" .. getAttributes(object))
            end
        end

        if isGui and (object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox")) then
            local text = getText(object)
            local guiNameMatch = hasKeyword(fullName(object), { "quest", "mission", "dialog", "objective", "task", "notification" })
            if text ~= "" and (hasQuestText(text) or hasKeyword(text, REQUIREMENT_WORDS) or guiNameMatch) then
                matches = matches + 1
                if matches <= QUEST_MATCH_LIMIT then
                    addLine("QUEST_UI_TEXT " .. fullName(object)
                        .. " | Visible=" .. clean(object.Visible)
                        .. " | Text=" .. clean(text, 360))
                end
            end
        end

        if index % 800 == 0 then
            statusLabel.Text = "Scanning quest state " .. rootName .. ": " .. index .. "/" .. #objects
            renderPending(false)
            task.wait()
        end
    end
    addSummaryLine("QuestStateMatches_" .. rootName .. "=" .. matches
        .. (matches > QUEST_MATCH_LIMIT and " [DETAILS CAPPED]" or ""))
end

local function scanQuestState()
    section("02 - QUEST / MISSION STATE / PROGRESS")

    local playerAttributesOk, playerAttributes = pcall(function() return player:GetAttributes() end)
    if not playerAttributesOk or type(playerAttributes) ~= "table" then
        recordReadFailure("Player:GetAttributes", player, playerAttributes)
        playerAttributes = {}
        addLine("PLAYER_ATTRIBUTES=UNAVAILABLE")
    end
    local playerAttrCount = 0
    for key, value in pairs(playerAttributes) do
        if hasKeyword(key, {
            "quest", "mission", "task", "objective", "progress", "stage", "target", "complete", "unlock", "require"
        }) then
            playerAttrCount = playerAttrCount + 1
            addLine("PLAYER_QUEST_ATTRIBUTE " .. clean(key) .. "=" .. clean(value))
        end
    end
    addSummaryLine("PlayerQuestAttributeCount=" .. playerAttrCount)

    scanQuestTree("Player.Data", playerDataObjects, false)
    scanQuestTree("PlayerGui", playerGuiObjects, true)
    -- World objects and SurfaceGui/BillboardGui text can hold visible quest requirements.
    scanQuestTree("Workspace", workspaceObjects, true)
    scanQuestTree("ReplicatedStorage", replicatedObjects, true)
    scanQuestTree("PlayerScripts", playerScriptsObjects, false)
    scanQuestTree("ReplicatedFirst", replicatedFirstObjects, true)
    scanQuestTree("Lighting", lightingObjects, false)

    -- NPC model descendants can expose local quest values or labels not named 'Quest'.
    local npcValueCount = 0
    local npcQuestModelsScanned = 0
    for _, entry in ipairs(npcCandidateList) do
        if npcQuestModelsScanned >= NPC_DETAIL_LIMIT then break end
        npcQuestModelsScanned = npcQuestModelsScanned + 1
        local model = entry.model
        local descendants = npcDescendantCache[model]
        local descendantsCapped = npcDescendantCacheCapped[model]
        if not descendants then
            descendants, descendantsCapped = collectBounded(
                model, NPC_QUEST_CHILD_SCAN_LIMIT, "Scanning NPC quest descendants:")
        end
        for objectIndex, object in ipairs(descendants) do
            if object:IsA("ValueBase") or object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
                local value = object:IsA("ValueBase") and getValue(object) or getText(object)
                if hasQuestText(value) or isQuestObjectName(fullName(object))
                    or (object:IsA("TextButton") and hasKeyword(value, DIALOG_ACTION_WORDS))
                    or hasKeyword(fullName(object), { "billboardgui", "surfacegui", "dialog", "talk" }) then
                    npcValueCount = npcValueCount + 1
                    if npcValueCount <= 350 then
                        addLine("NPC_QUEST_STATE " .. fullName(object) .. " | Class=" .. object.ClassName .. " | Value=" .. clean(value, 360) .. " | Attributes=" .. getAttributes(object))
                    end
                end
            end
            if objectIndex % 800 == 0 then renderPending(false); task.wait() end
        end
        if descendantsCapped then
            addLine("NPC_QUEST_DESCENDANT_INDEX_CAPPED " .. fullName(model)
                .. " | Scanned=" .. #descendants .. " | Limit=" .. NPC_QUEST_CHILD_SCAN_LIMIT)
        end
    end
    addSummaryLine("NpcQuestModelsScanned=" .. npcQuestModelsScanned .. "/" .. #npcCandidateList
        .. (npcQuestModelsScanned < #npcCandidateList and " [MODEL SCAN CAPPED]" or ""))
    addSummaryLine("NpcQuestStateClues=" .. npcValueCount
        .. (npcValueCount > 350 and " [DETAILS CAPPED]" or ""))
    addSummaryLine("NOTE: Only replicated/client-visible quest state and text can be reported.")
    renderPending(true)
end

-- GROUP 3: live enemy candidates; counts and detail caps are reported explicitly.
local function scanEnemySpawnRespawn()
    section("03 - ENEMY / HUMANOID / POSITION / ATTRIBUTES")
    local enemyRoot = Workspace:FindFirstChild("Enemies")
    if not enemyRoot then
        addLine("Workspace.Enemies=NOT FOUND")
        addLine("Fallback: using enemy names/tags/attributes and unclassified humanoid rigs from client-visible Workspace trees.")
    end

    local seen, totalCandidates = {}, 0
    local enemyCandidateTotal, unclassifiedCandidateTotal = 0, 0
    local enemyDetailCount, unclassifiedDetailCount = 0, 0
    local UNCLASSIFIED_DETAIL_LIMIT = 80
    local function reportEnemy(model, source, classification)
        if seen[model] or not model:IsA("Model") then return end
        if isPlayerCharacter(model) then return end
        local hum = findHumanoid(model)
        local reasons = enemyCandidates[model]
        local unknownCharacter = unclassifiedCharacterCandidates[model] == true
        if not reasons and not unknownCharacter and source ~= "Workspace.Enemies" then return end

        seen[model] = true
        totalCandidates = totalCandidates + 1
        local isUnclassifiedOnly = unknownCharacter and reasons == nil and source ~= "Workspace.Enemies"
        if isUnclassifiedOnly then
            unclassifiedCandidateTotal = unclassifiedCandidateTotal + 1
        else
            enemyCandidateTotal = enemyCandidateTotal + 1
        end
        if isUnclassifiedOnly then
            if unclassifiedDetailCount >= UNCLASSIFIED_DETAIL_LIMIT then return end
            unclassifiedDetailCount = unclassifiedDetailCount + 1
        else
            if enemyDetailCount >= ENEMY_DETAIL_LIMIT then return end
            enemyDetailCount = enemyDetailCount + 1
        end
        local classLabel = classification or (isUnclassifiedOnly and "UNCLASSIFIED_CHARACTER" or "ENEMY_CANDIDATE")
        addLine("ENEMY_MODEL " .. fullName(model)
            .. " | Classification=" .. classLabel
            .. " | Source=" .. source
            .. " | Pos=" .. getPosition(model)
            .. " | Humanoid=" .. tostring(hum ~= nil)
            .. " | HP=" .. (hum and (clean(hum.Health) .. "/" .. clean(hum.MaxHealth)) or "n/a")
            .. " | MaxHealth=" .. (hum and clean(hum.MaxHealth) or "n/a")
            .. " | WalkSpeed=" .. (hum and clean(hum.WalkSpeed) or "n/a")
            .. " | DisplayName=" .. (hum and clean(hum.DisplayName) or "n/a")
            .. " | ModelAttributes=" .. getAttributes(model)
            .. " | HumanoidAttributes=" .. (hum and getAttributes(hum) or "n/a")
            .. " | Tags=" .. getTags(model))

        local childCount = 0
        local descendants, descendantsCapped = collectBounded(
            model, ENEMY_CHILD_SCAN_LIMIT, "Scanning Enemy descendants:")
        for childIndex, child in ipairs(descendants) do
            local childEnemyAttributes = getAttributeEvidence(child, ENEMY_ATTRIBUTE_WORDS)
            if child:IsA("ValueBase") or child:IsA("Humanoid")
                or child:IsA("ProximityPrompt") or child:IsA("ClickDetector")
                or hasKeyword(child.Name, SPAWN_WORDS) or childEnemyAttributes ~= nil then
                childCount = childCount + 1
                if childCount <= ENEMY_CHILD_DETAIL_LIMIT then
                    local value = child:IsA("ValueBase") and getValue(child) or nil
                    addLine("ENEMY_CHILD " .. fullName(child)
                        .. " | Class=" .. child.ClassName
                        .. (value ~= nil and " | Value=" .. value or "")
                        .. " | Pos=" .. getPosition(child)
                        .. " | Attributes=" .. getAttributes(child)
                        .. " | Tags=" .. getTags(child))
                end
            end
            if childIndex % 700 == 0 then renderPending(false); task.wait() end
        end
        if childCount > ENEMY_CHILD_DETAIL_LIMIT then addLine("ENEMY_CHILD_DETAILS_CAPPED " .. fullName(model) .. "=" .. childCount .. " | Printed=" .. ENEMY_CHILD_DETAIL_LIMIT) end
        if descendantsCapped then
            addLine("ENEMY_DESCENDANT_INDEX_CAPPED " .. fullName(model)
                .. " | Scanned=" .. #descendants .. " | Limit=" .. ENEMY_CHILD_SCAN_LIMIT)
        end
    end

    if enemyRoot then
        local enemyObjects, capped = collectBounded(enemyRoot, 26000, "Indexing live Enemy folder:")
        for index, object in ipairs(enemyObjects) do
            if object:IsA("Model") then reportEnemy(object, "Workspace.Enemies", "ENEMY_FOLDER_MEMBER") end
            if index % 800 == 0 then
                statusLabel.Text = "Scanning Enemy models: " .. index .. "/" .. #enemyObjects
                renderPending(false)
                task.wait()
            end
        end
        objectIndexCapped["Workspace.Enemies (detail pass)"] = capped
        addLine("EnemyFolderIndexCapped=" .. tostring(capped))
    end

    -- Pass 1: explicit Enemy evidence gets priority over ambiguous Character rigs.
    for index, object in ipairs(workspaceObjects) do
        if object:IsA("Model") and not seen[object] and not isPlayerCharacter(object)
            and enemyCandidates[object] then
            reportEnemy(object, "Workspace indexed fallback", "ENEMY_EVIDENCE_MATCH")
        end
        if index % 1200 == 0 then
            statusLabel.Text = "Checking Enemy evidence: " .. index .. "/" .. #workspaceObjects
            renderPending(false)
            task.wait()
        end
    end

    -- Pass 2: ambiguous Character rigs are listed separately and cannot consume the Enemy detail quota.
    for index, object in ipairs(workspaceObjects) do
        if object:IsA("Model") and not seen[object] and not isPlayerCharacter(object)
            and unclassifiedCharacterCandidates[object] then
            reportEnemy(object, "Workspace.Characters", "UNCLASSIFIED_CHARACTER")
        end
        if index % 1600 == 0 then renderPending(false); task.wait() end
    end

    addSummaryLine("EnemyCandidateTotal=" .. enemyCandidateTotal)
    addSummaryLine("EnemyDetailsPrinted=" .. enemyDetailCount
        .. (enemyCandidateTotal > enemyDetailCount and " [DETAILS CAPPED]" or ""))
    addSummaryLine("UnclassifiedCharacterCandidateTotal=" .. unclassifiedCandidateTotal)
    addSummaryLine("UnclassifiedCharacterDetailsPrinted=" .. unclassifiedDetailCount
        .. (unclassifiedCandidateTotal > unclassifiedDetailCount and " [DETAILS CAPPED]" or ""))
    addSummaryLine("AllEnemyAndUnclassifiedModelsVisited=" .. totalCandidates)
    addSummaryLine("UnclassifiedCharacterCandidateCount=" .. (function() local n=0; for _ in pairs(unclassifiedCharacterCandidates) do n=n+1 end; return n end)())
    if totalCandidates == 0 then
        addSummaryLine("NO CLIENT-VISIBLE ENEMY MODEL CANDIDATES FOUND IN INDEXED TREES.")
        addSummaryLine("This is not proof that the game has no enemies; check root availability and INDEX_LIMIT_REACHED markers.")
    end
    addSummaryLine("Enemy classification uses folder membership, Humanoid, names, tags and attributes. Unclear Character rigs are shown separately rather than silently discarded.")
    renderPending(true)
end

-- GROUP 4: ALL world interactions + map-position references + tags + remote names.
local function scanInteractionQuestFlow()
    section("04 - PROMPT / CLICK / MAP POSITION / TAG / REMOTE REFERENCES")
    local worldCount = 0
    currentSectionKey = "INTERACTION_PROMPTS"

    -- Do not keyword-filter the world interaction objects: every indexed prompt/click is reported.
    for index, object in ipairs(interactionObjects) do
        worldCount = worldCount + 1
        if worldCount <= INTERACTION_DETAIL_LIMIT then
            local model = nearestModel(object)
            if object:IsA("ProximityPrompt") then
                addLine("WORLD_PROMPT " .. fullName(object)
                    .. " | Action=" .. clean(object.ActionText, 120)
                    .. " | Object=" .. clean(object.ObjectText, 120)
                    .. " | Enabled=" .. clean(object.Enabled)
                    .. " | HoldDuration=" .. clean(object.HoldDuration)
                    .. " | MaxDistance=" .. clean(object.MaxActivationDistance)
                    .. " | ParentPos=" .. getPosition(object.Parent)
                    .. " | Attributes=" .. getAttributes(object)
                    .. " | Tags=" .. getTags(object)
                    .. " | Model=" .. (model and fullName(model) or "none"))
            else
                addLine("WORLD_CLICK_DETECTOR " .. fullName(object)
                    .. " | MaxDistance=" .. clean(object.MaxActivationDistance)
                    .. " | ParentPos=" .. getPosition(object.Parent)
                    .. " | Attributes=" .. getAttributes(object)
                    .. " | Tags=" .. getTags(object)
                    .. " | Model=" .. (model and fullName(model) or "none"))
            end
        end
        if index % 700 == 0 then
            statusLabel.Text = "Reading all Prompt / ClickDetector: " .. index .. "/" .. #interactionObjects
            renderPending(false)
            task.wait()
        end
    end
    addSummaryLine("IndexedWorldPromptClickCount=" .. worldCount
        .. (worldCount > INTERACTION_DETAIL_LIMIT and " [DETAILS CAPPED]" or ""))
    local workspaceIndexPartial = objectIndexCapped["Workspace (fallback)"]
        or objectIndexCapped["Workspace.NPCs"]
        or objectIndexCapped["Workspace.Characters"]
        or objectIndexCapped["Workspace.Enemies"]
        or objectIndexCapped["Workspace.Map"]
        or objectIndexCapped["Workspace._WorldOrigin"]
    addSummaryLine("WorldInteractionCoverage=" .. (workspaceIndexPartial and "PARTIAL_INDEX_LIMIT_REACHED" or "NO_WORKSPACE_INDEX_CAP_REPORTED"))

    local replicatedInteractionCount = 0
    for index, object in ipairs(replicatedInteractionObjects) do
        replicatedInteractionCount = replicatedInteractionCount + 1
        if replicatedInteractionCount <= 150 then
            addLine("REPLICATED_INTERACTION_TEMPLATE " .. fullName(object)
                .. " | Class=" .. object.ClassName
                .. " | Parent=" .. fullName(object.Parent)
                .. " | Pos=" .. getPosition(object.Parent))
        end
        if index % 700 == 0 then renderPending(false); task.wait() end
    end
    addSummaryLine("ReplicatedPromptClickTemplateCount=" .. replicatedInteractionCount
        .. (replicatedInteractionCount > 150 and " [DETAILS CAPPED]" or ""))

    -- GUI controls and dialogue: include visible text and candidate actions.
    currentSectionKey = "INTERACTION_GUI"
    local guiButtonCount, guiTextCount = 0, 0
    for index, object in ipairs(playerGuiObjects) do
        if object:IsA("TextButton") or object:IsA("ImageButton") then
            local text = getText(object)
            guiButtonCount = guiButtonCount + 1
            if guiButtonCount <= 250 then
                addLine("GUI_BUTTON_REFERENCE " .. fullName(object)
                    .. " | Visible=" .. clean(object.Visible)
                    .. " | Text=" .. clean(text, 260))
            end
        elseif object:IsA("TextLabel") or object:IsA("TextBox") then
            local text = getText(object)
            if text ~= "" and (hasQuestText(text) or hasKeyword(fullName(object), {
                "dialog", "quest", "mission", "talk", "npc", "interaction", "objective", "task"
            })) then
                guiTextCount = guiTextCount + 1
                if guiTextCount <= 200 then
                    addLine("GUI_DIALOG_TEXT " .. fullName(object)
                        .. " | Visible=" .. clean(object.Visible)
                        .. " | Text=" .. clean(text, 360))
                end
            end
        end
        if index % 1000 == 0 then renderPending(false); task.wait() end
    end

    -- Map location references: report named Models / SpawnLocations and interaction-bearing map objects.
    currentSectionKey = "INTERACTION_MAP"
    local mapRoot = Workspace:FindFirstChild("Map")
    local mapCount = 0
    if mapRoot then
        local mapObjects, mapCapped = collectBounded(mapRoot, 22000, "Reading Map location references:")
        for index, object in ipairs(mapObjects) do
            if object:IsA("Model") or object:IsA("BasePart") or object:IsA("Attachment") or object:IsA("Folder") then
                local hasInteraction = interactionByModel[object] ~= nil
                local nameMatch = hasKeyword(object.Name, MAP_NAME_WORDS)
                    or ((object:IsA("Model") or object:IsA("Folder"))
                        and hasKeyword(fullName(object), MAP_NAME_WORDS))
                local tagMatch = hasKeyword(getTags(object), { "island", "map", "location", "spawn", "zone" })
                local attrMatch = getAttributeEvidence(object, { "island", "location", "zone", "region", "sea", "spawn" }) ~= nil
                local isDirectMapEntry = (object:IsA("Model") or object:IsA("Folder")) and object.Parent == mapRoot
                if nameMatch or hasInteraction or object:IsA("SpawnLocation") or tagMatch or attrMatch or isDirectMapEntry then
                    mapCount = mapCount + 1
                    if mapCount <= MAP_DETAIL_LIMIT then
                        addLine("MAP_LOCATION_REFERENCE " .. fullName(object)
                            .. " | Class=" .. object.ClassName
                            .. " | Pos=" .. getPosition(object)
                            .. " | Attributes=" .. getAttributes(object)
                            .. " | Tags=" .. getTags(object)
                            .. " | HasInteraction=" .. tostring(hasInteraction))
                    end
                end
            end
            if index % 1200 == 0 then renderPending(false); task.wait() end
        end
        objectIndexCapped["Workspace.Map (detail pass)"] = mapCapped
        addSummaryLine("MapLocationCandidates=" .. mapCount
            .. (mapCount > MAP_DETAIL_LIMIT and " [DETAILS CAPPED]" or "")
            .. " | MapIndexCapped=" .. tostring(mapCapped))
    else
        addLine("Workspace.Map=NOT FOUND")
    end

    local worldOriginRoot = Workspace:FindFirstChild("_WorldOrigin")
    local worldOriginCount = 0
    if worldOriginRoot then
        for index, object in ipairs(worldOriginObjects) do
            if object:IsA("Model") or object:IsA("BasePart") or object:IsA("Attachment") or object:IsA("Folder") or object:IsA("SpawnLocation") then
                local hasInteraction = interactionByModel[object] ~= nil
                local nameMatch = hasKeyword(object.Name, MAP_NAME_WORDS)
                    or ((object:IsA("Model") or object:IsA("Folder"))
                        and hasKeyword(fullName(object), MAP_NAME_WORDS))
                local spawnMatch = hasKeyword(fullName(object), SPAWN_WORDS)
                local tagMatch = hasKeyword(getTags(object), { "island", "map", "location", "spawn", "zone" })
                local attrMatch = getAttributeEvidence(object, { "island", "location", "zone", "region", "sea", "spawn" }) ~= nil
                if nameMatch or spawnMatch or hasInteraction or tagMatch or attrMatch or object:IsA("SpawnLocation") then
                    worldOriginCount = worldOriginCount + 1
                    if worldOriginCount <= MAP_DETAIL_LIMIT then
                        addLine("WORLD_ORIGIN_REFERENCE " .. fullName(object)
                            .. " | Class=" .. object.ClassName
                            .. " | Pos=" .. getPosition(object)
                            .. " | Attributes=" .. getAttributes(object)
                            .. " | Tags=" .. getTags(object)
                            .. " | HasInteraction=" .. tostring(hasInteraction))
                    end
                end
            end
            if index % 1200 == 0 then renderPending(false); task.wait() end
        end
        addSummaryLine("WorldOriginIndexedObjects=" .. #worldOriginObjects
            .. " | LocationCandidates=" .. worldOriginCount
            .. " | IndexCapped=" .. tostring(objectIndexCapped["Workspace._WorldOrigin"]))
    else
        addLine("Workspace._WorldOrigin=NOT FOUND")
    end

    -- Spawn / respawn configuration references: names, attributes and ValueBase content.
    currentSectionKey = "INTERACTION_SPAWN"
    -- This is a client-visible object scan only; it does not inspect or execute server scripts.
    local spawnSeen, spawnCount = {}, 0
    local spawnSources = { workspaceObjects, worldOriginObjects, replicatedObjects, playerDataObjects, playerScriptsObjects, replicatedFirstObjects, lightingObjects }
    for _, sourceList in ipairs(spawnSources) do
        for objectIndex, object in ipairs(sourceList) do
            if not spawnSeen[object] then
                spawnSeen[object] = true
                local spawnMatch, spawnReason, value = getSpawnEvidence(object)
                if spawnMatch then
                    spawnCount = spawnCount + 1
                    if spawnCount <= 180 then
                        addLine("SPAWN_RESPAWN_REFERENCE " .. fullName(object)
                            .. " | Class=" .. object.ClassName
                            .. " | Reason=" .. clean(spawnReason, 220)
                            .. (value ~= nil and " | Value=" .. clean(value, 180) or "")
                            .. " | Pos=" .. getPosition(object)
                            .. " | Attributes=" .. getAttributes(object))
                    end
                end
            end
            if objectIndex % 1200 == 0 then renderPending(false); task.wait() end
        end
        task.wait()
    end
    addSummaryLine("SpawnRespawnReferenceCount=" .. spawnCount
        .. (spawnCount > 180 and " [DETAILS CAPPED]" or ""))

    -- CollectionService: include tag names/counts and tagged object paths/positions.
    currentSectionKey = "INTERACTION_TAGS"
    local allTagsOk, allTags = pcall(function() return CollectionService:GetAllTags() end)
    if not allTagsOk or type(allTags) ~= "table" then
        recordReadFailure("CollectionService:GetAllTags", CollectionService, allTags)
        allTags = {}
        addLine("COLLECTION_SERVICE_TAGS=UNAVAILABLE")
    end
    table.sort(allTags)
    local tagObjectTotal, tagRows = 0, 0
    for _, tagName in ipairs(allTags) do
        local taggedOk, tagged = pcall(function() return CollectionService:GetTagged(tagName) end)
        if not taggedOk or type(tagged) ~= "table" then
            recordReadFailure("CollectionService:GetTagged", CollectionService, tagged)
            tagged = {}
            addLine("COLLECTION_TAG_READ_UNAVAILABLE " .. clean(tagName, 100))
        end
        tagObjectTotal = tagObjectTotal + #tagged
        addLine("COLLECTION_TAG " .. clean(tagName, 100) .. " | Count=" .. #tagged)
        for taggedIndex, object in ipairs(tagged) do
            if tagRows < TAGGED_OBJECT_DETAIL_LIMIT then
                tagRows = tagRows + 1
                addLine("TAGGED_OBJECT " .. fullName(object)
                    .. " | Tag=" .. clean(tagName, 100)
                    .. " | Class=" .. object.ClassName
                    .. " | Pos=" .. getPosition(object))
            end
            if taggedIndex % 500 == 0 then renderPending(false); task.wait() end
        end
        task.wait()
    end
    addSummaryLine("CollectionServiceTagCount=" .. #allTags
        .. " | TaggedObjectTotal=" .. tagObjectTotal
        .. " | TaggedObjectRows=" .. tagRows
        .. (tagObjectTotal > tagRows and " [DETAILS CAPPED]" or ""))

    -- Remote names are references only. Search every indexed client-visible root, de-duplicated.
    currentSectionKey = "INTERACTION_REMOTES"
    -- No InvokeServer / FireServer is called.
    local remoteCount, remoteSeen = 0, {}
    local remoteSources = { replicatedObjects, replicatedFirstObjects, workspaceObjects, worldOriginObjects,
        playerDataObjects, playerGuiObjects, playerScriptsObjects, lightingObjects }
    for _, sourceList in ipairs(remoteSources) do
        for index, object in ipairs(sourceList) do
            if not remoteSeen[object] then
                remoteSeen[object] = true
                if object:IsA("RemoteEvent") or object:IsA("RemoteFunction")
                    or object:IsA("UnreliableRemoteEvent") then
                    remoteCount = remoteCount + 1
                    if remoteCount <= REMOTE_DETAIL_LIMIT then
                        addLine("REMOTE_REFERENCE_ONLY " .. fullName(object)
                            .. " | Class=" .. object.ClassName
                            .. " | Attributes=" .. getAttributes(object)
                            .. " | FiredOrInvoked=NO")
                    end
                end
            end
            if index % 1200 == 0 then
                statusLabel.Text = "Listing Remote names only: " .. index .. "/" .. #sourceList
                renderPending(false)
                task.wait()
            end
        end
    end

    addSummaryLine("GuiButtonReferences=" .. guiButtonCount
        .. (guiButtonCount > 250 and " [DETAILS CAPPED]" or ""))
    addSummaryLine("GuiDialogTextCandidates=" .. guiTextCount
        .. (guiTextCount > 200 and " [DETAILS CAPPED]" or ""))
    addSummaryLine("RemoteReferences=" .. remoteCount
        .. (remoteCount > REMOTE_DETAIL_LIMIT and " [DETAILS CAPPED]" or ""))
    addSummaryLine("Prompt / Click / GUI buttons were inspected as references only and never activated.")
    renderPending(true)
end

local function buildGui()
    local parent = CoreGui
        or safe(function() return player:WaitForChild("PlayerGui") end, nil)
    if not parent then error("No accessible GUI parent (CoreGui/PlayerGui).") end
    local gethuiFn = safe(function() return gethui end, nil)
    if type(gethuiFn) == "function" then
        local host = safe(function() return gethuiFn() end, nil)
        if host then parent = host end
    end

    local old = safe(function() return parent:FindFirstChild(UI_NAME) end, nil)
    if old then safe(function() old:Destroy() end) end

    local gui = Instance.new("ScreenGui")
    gui.Name = UI_NAME
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 9999
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    local ok = pcall(function() gui.Parent = parent end)
    if not ok then gui.Parent = player:WaitForChild("PlayerGui") end

    mainPanel = Instance.new("Frame")
    mainPanel.Name = "MainPanel"
    mainPanel.AnchorPoint = Vector2.new(0.5, 0.5)
    mainPanel.Position = UDim2.fromScale(0.5, 0.5)
    mainPanel.Size = UDim2.fromScale(0.90, 0.84)
    mainPanel.BackgroundColor3 = Color3.fromRGB(17, 21, 27)
    mainPanel.BorderSizePixel = 0
    mainPanel.ClipsDescendants = true
    mainPanel.Parent = gui

    local constraint = Instance.new("UISizeConstraint")
    constraint.MinSize = Vector2.new(270, 280)
    constraint.MaxSize = Vector2.new(780, 720)
    constraint.Parent = mainPanel

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 12)
    corner.Parent = mainPanel
    local outline = Instance.new("UIStroke")
    outline.Color = Color3.fromRGB(65, 190, 135)
    outline.Thickness = 1.5
    outline.Parent = mainPanel

    local header = Instance.new("TextLabel")
    header.Name = "DragHeader"
    header.Position = UDim2.new(0, 12, 0, 6)
    header.Size = UDim2.new(1, -24, 0, 34)
    header.BackgroundTransparency = 1
    header.Text = "KAITUN DRACO  |  TARGET 4 DATA GROUPS  •  DRAG"
    header.TextColor3 = Color3.fromRGB(230, 245, 238)
    header.Font = Enum.Font.GothamBold
    header.TextSize = 11
    header.TextXAlignment = Enum.TextXAlignment.Left
    header.TextTruncate = Enum.TextTruncate.AtEnd
    header.Active = true
    header.Parent = mainPanel

    statusLabel = Instance.new("TextLabel")
    statusLabel.Name = "Status"
    statusLabel.Position = UDim2.new(0, 10, 0, 42)
    statusLabel.Size = UDim2.new(1, -20, 0, 34)
    statusLabel.BackgroundColor3 = Color3.fromRGB(29, 37, 44)
    statusLabel.BorderSizePixel = 0
    statusLabel.Text = "READ ONLY  •  Chua quet. Nhan nut QUET DATA ben duoi."
    statusLabel.TextColor3 = Color3.fromRGB(190, 225, 204)
    statusLabel.Font = Enum.Font.Gotham
    statusLabel.TextSize = 11
    statusLabel.TextWrapped = true
    statusLabel.Parent = mainPanel
    local statusCorner = Instance.new("UICorner")
    statusCorner.CornerRadius = UDim.new(0, 6)
    statusCorner.Parent = statusLabel

    scrollFrame = Instance.new("ScrollingFrame")
    scrollFrame.Name = "ScrollableResults"
    scrollFrame.Position = UDim2.new(0, 10, 0, 82)
    scrollFrame.Size = UDim2.new(1, -20, 1, -139)
    scrollFrame.BackgroundColor3 = Color3.fromRGB(10, 14, 18)
    scrollFrame.BorderSizePixel = 0
    scrollFrame.ScrollBarThickness = 8
    scrollFrame.ScrollBarImageColor3 = Color3.fromRGB(86, 171, 132)
    scrollFrame.ScrollingDirection = Enum.ScrollingDirection.Y
    scrollFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
    scrollFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
    scrollFrame.Active = true
    scrollFrame.ScrollingEnabled = true
    scrollFrame.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
    scrollFrame.Parent = mainPanel
    local scrollCorner = Instance.new("UICorner")
    scrollCorner.CornerRadius = UDim.new(0, 7)
    scrollCorner.Parent = scrollFrame

    outputContainer = Instance.new("Frame")
    outputContainer.Name = "OutputBlocks"
    outputContainer.BackgroundTransparency = 1
    outputContainer.Size = UDim2.new(1, -8, 0, 0)
    outputContainer.AutomaticSize = Enum.AutomaticSize.Y
    outputContainer.Parent = scrollFrame
    local layout = Instance.new("UIListLayout")
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Padding = UDim.new(0, 5)
    layout.Parent = outputContainer
    local padding = Instance.new("UIPadding")
    padding.PaddingLeft = UDim.new(0, 4)
    padding.PaddingRight = UDim.new(0, 2)
    padding.PaddingTop = UDim.new(0, 5)
    padding.PaddingBottom = UDim.new(0, 5)
    padding.Parent = outputContainer

    scanButton = Instance.new("TextButton")
    scanButton.Name = "ScanDataButton"
    scanButton.Position = UDim2.new(0, 10, 1, -47)
    scanButton.Size = UDim2.new(1, -20, 0, 37)
    scanButton.BackgroundColor3 = Color3.fromRGB(27, 132, 89)
    scanButton.BorderSizePixel = 0
    scanButton.Text = "QUET 4 NHOM DATA CON THIEU"
    scanButton.TextColor3 = Color3.fromRGB(255, 255, 255)
    scanButton.Font = Enum.Font.GothamBold
    scanButton.TextSize = 12
    scanButton.AutoButtonColor = true
    scanButton.Parent = mainPanel
    local buttonCorner = Instance.new("UICorner")
    buttonCorner.CornerRadius = UDim.new(0, 8)
    buttonCorner.Parent = scanButton

    -- Drag panel using title only. Touch movement inside the result frame remains scrollable.
    local dragging = false
    local dragInput = nil
    local dragStart = nil
    local panelStart = nil
    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragInput = input
            dragStart = input.Position
            panelStart = mainPanel.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    dragInput = nil
                end
            end)
        end
    end)
    local dragConnection = UserInputService.InputChanged:Connect(function(input)
        if not dragging then return end
        local isMouseMove = input.UserInputType == Enum.UserInputType.MouseMovement
        local isTouchMove = dragInput and input == dragInput
        if isMouseMove or isTouchMove then
            local delta = input.Position - dragStart
            mainPanel.Position = UDim2.new(
                panelStart.X.Scale, panelStart.X.Offset + delta.X,
                panelStart.Y.Scale, panelStart.Y.Offset + delta.Y
            )
        end
    end)
    gui.Destroying:Connect(function()
        if dragConnection then
            dragConnection:Disconnect()
            dragConnection = nil
        end
    end)

    scanButton.Activated:Connect(function()
        if scanning then return end
        scanning = true
        scanButton.Active = false
        scanButton.AutoButtonColor = false
        scanButton.BackgroundColor3 = Color3.fromRGB(78, 91, 83)
        scanButton.Text = "DANG QUET 4 NHOM..."
        statusLabel.Text = "READ ONLY • Dang quet du lieu client-visible."
        clearOutput()

        task.spawn(function()
            local stageErrors = 0
            local anyIndexCap = false
            local anyDetailCap = false
            local anyRootMissing = false
            local taskOk, taskErr = pcall(function()
            local stages = {
                { "Index target data", indexData },
                { "NPC / Quest Giver", scanNpcQuestGivers },
                { "Quest / Mission State", scanQuestState },
                { "Enemy / Humanoid / Position", scanEnemySpawnRespawn },
                { "Interaction / Map / Tags / Remotes", scanInteractionQuestFlow }
            }

            for index, stage in ipairs(stages) do
                statusLabel.Text = "Dang quet " .. stage[1] .. " (" .. index .. "/" .. #stages .. ")..."
                local okStage, err = pcall(stage[2])
                if not okStage then
                    stageErrors = stageErrors + 1
                    addLine("[SCAN ERROR] " .. stage[1] .. " | " .. clean(err, 380))
                    renderPending(true)
                end
                task.wait()
            end

            anyIndexCap = false
            for _, capped in pairs(objectIndexCapped) do
                if capped then anyIndexCap = true; break end
            end
            local missingRootNames = {}
            for rootName, missing in pairs(objectIndexMissing) do
                if missing then missingRootNames[#missingRootNames + 1] = rootName end
            end
            table.sort(missingRootNames)
            anyRootMissing = #missingRootNames > 0
            anyDetailCap = false
            for _, line in ipairs(outputLines) do
                -- All markers are literal text; keep plain=true because several contain [brackets].
                if string.find(line, "_CAPPED", 1, true)
                    or string.find(line, "[DETAILS CAPPED]", 1, true)
                    or string.find(line, "[SECTION DETAIL LIMIT]", 1, true)
                    or string.find(line, "[MODEL SCAN CAPPED]", 1, true)
                    or string.find(line, "Capped=true", 1, true)
                    or string.find(line, "IndexCapped=true", 1, true) then
                    anyDetailCap = true
                    break
                end
            end

            section("SCAN SUMMARY / LIMITATIONS")
            addLine("TargetGroups=4: NPC/Quest Giver; Quest State/Value Evidence; Enemy/Humanoid; Interaction/Map/Spawn/Tags/Remote References")
            addLine("ScannerBuild=V10 | Fingerprint=KDR-SCAN-10-20261226")
            addSummaryLine("StageErrors=" .. stageErrors .. (stageErrors == 0 and " [NO STAGE ERROR REPORTED]" or " [REVIEW SCAN ERROR LINES]"))
            addSummaryLine("AnyIndexCap=" .. tostring(anyIndexCap))
            addSummaryLine("AnyDetailCap=" .. tostring(anyDetailCap))
            addSummaryLine("MissingClientRootCount=" .. #missingRootNames
                .. (#missingRootNames > 0 and " | " .. table.concat(missingRootNames, "; ") or " [NO MISSING ROOT RECORDED]"))
            addSummaryLine("ReadAccessFailures=" .. readAccessFailureCount
                .. (readAccessFailureCount > 0 and " [SOME OBJECTS COULD NOT BE READ]" or " [NO READ FAILURE RECORDED]"))
            for operation, count in pairs(objectIndexReadErrors) do
                addSummaryLine("ReadFailureType " .. operation .. "=" .. count)
            end
            for sampleIndex, sample in ipairs(readAccessFailureSamples) do
                addLine("READ_ACCESS_FAILURE_SAMPLE " .. sampleIndex .. " | " .. sample)
            end
            addLine("Character models without enough evidence are preserved as UNCLASSIFIED_CHARACTER candidates; they are not automatically removed from Enemy review.")
            addLine("Output uses independent budgets for NPC, Quest, Enemy, prompts, GUI, map, spawn, tags and remotes so one subscan cannot hide the next.")
            addLine("This supplemental scan targets NPC, Enemy, Quest state (including Workspace world text), and interaction/map/spawn/tag/remote references; it does not re-dump Player/Character, GUI/Level or Backpack/Tools.")
            addLine("NPC/Enemy descendant sub-scans are bounded; every hit limit is reported with an explicit *_CAPPED line.")
            addLine("World scans cover indexed client-visible objects only; an index cap or read-access failure means unseen objects may remain outside this report.")
            addLine("Mode=READ ONLY; RemoteCalls=NONE; PromptActivation=NONE; ClickActivation=NONE; GuiButtonActivation=NONE")
            addLine("Movement=NONE; Combat=NONE; QuestAcceptance=NONE; InventoryMutation=NONE; PlayerDataMutation=NONE")
            for rootName, capped in pairs(objectIndexCapped) do
                if capped then addLine("[INDEX CAP] " .. rootName .. " reached its scan limit.") end
            end
            addSummaryLine("OutputTruncated=" .. tostring(outputTruncated))
            addLine("Server-only quest rules, hidden spawn scripts and exact server respawn timers are not readable from a client scanner.")
            addLine("ReplicatedFirst / PlayerScripts / Lighting are inspected as client-visible references; script source is not read or executed.")
            renderPending(true)
            end)
            if not taskOk then
                stageErrors = stageErrors + 1
                addLine("[FATAL SCAN ERROR] " .. clean(taskErr, 380))
                addSummaryLine("FATAL_SCAN_ERROR=true")
                renderPending(true)
            end

            scanning = false
            scanButton.Active = true
            scanButton.AutoButtonColor = true
            scanButton.BackgroundColor3 = Color3.fromRGB(27, 132, 89)
            scanButton.Text = "QUET LAI 4 NHOM DATA"
            local finalStatus = (taskOk and stageErrors == 0 and readAccessFailureCount == 0
                and not anyIndexCap and not anyDetailCap and not anyRootMissing and not outputTruncated)
                and "HOAN TAT - KHONG GHI NHAN LOI / CAT DU LIEU TRONG PHAM VI CLIENT-VISIBLE"
                or "HOAN TAT CO CANH BAO / LOI / CAT DU LIEU"
            statusLabel.Text = finalStatus .. " • " .. #outputLines .. " dong • Vuot khung ket qua de xem tiep."
        end)
    end)

    addLine("SCANNER READY - REVISION 9")
    addLine("Client-visible roots are indexed for four targets: NPC, Quest (including Workspace), Enemy, and Interaction/Map/_WorldOrigin/Spawn/Tag/Remote references. Player/Character, GUI/Level and Backpack/Tools are not re-dumped.")
    addLine("1. Press QUET DATA. 2. Wait for completion. 3. Scroll the result area vertically and record the screen.")
    addLine("REVISION 9 REVIEW: stage errors, missing roots and all cap markers are tracked; GUI text reads are class-guarded; Attributes/Tags are cached per scan; level-requirement phrases are detected.")
    addLine("READ ONLY: no remote call, prompt activation, click, combat, movement or data mutation.")
    renderPending(true)
end

buildGui()
