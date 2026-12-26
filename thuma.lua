--[[
KAITUN DRACO - REMAINING 4 DATA GROUPS SCANNER
READ ONLY | Client-visible / replicated data only

FOCUSED GROUPS (does NOT re-scan the five previously collected groups):
  1) QUEST GIVER / REQUIREMENTS
  2) QUEST / MISSION STATE & PROGRESSION
  3) ENEMY SPAWN / RESPAWN EVIDENCE
  4) INTERACTION / QUEST FLOW REFERENCES

Safety:
  - No RemoteEvent:FireServer or RemoteFunction:InvokeServer.
  - No prompt activation, click simulation, GUI-button activation, or touch simulation.
  - No character movement, combat, quest acceptance, equip actions, or data mutation.
  - Reads only objects replicated / visible to this client.

UI:
  - Exactly one TextButton: QUET DATA.
  - All findings appear inside the scrollable result area.
  - Large, non-full-screen panel; draggable by its title bar.
  - No copy buttons or other action buttons.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local CoreGui = game:GetService("CoreGui")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
if not player then
    error("LocalPlayer is unavailable; run this from a client executor.")
end

local GUI_NAME = "KaitunDracoRemainingFourReadOnlyUI"
local WORKSPACE_LIMIT = 26000
local ROOT_LIMIT = 14000
local OUTPUT_LINE_LIMIT = 8500
local OUTPUT_CHAR_LIMIT = 360000
local RENDER_BATCH_LINES = 22
local DETAIL_LIMIT = 650

local outputLines = {}
local pendingLines = {}
local outputChars = 0
local outputTruncated = false
local renderBatch = 0
local scanning = false
local workspaceObjects = {}
local workspaceWasCapped = false
local npcCandidates = {}
local npcInteractionCounts = {}
local interactionObjects = {}

local function safe(fn, fallback)
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    return fallback
end

local function clean(value, maxLength)
    local s = tostring(value)
    s = s:gsub("[\r\n\t]", " ")
    s = s:gsub("%s%s+", " ")
    local limit = maxLength or 260
    if #s > limit then
        s = s:sub(1, limit - 3) .. "..."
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
    return safe(function()
        return object:GetFullName()
    end, object and object.Name or "<nil>")
end

local function getPosition(object)
    return safe(function()
        if object:IsA("BasePart") then
            return tostring(object.Position)
        elseif object:IsA("Attachment") then
            return tostring(object.WorldPosition)
        elseif object:IsA("Model") then
            local part = object.PrimaryPart
                or object:FindFirstChild("HumanoidRootPart")
                or object:FindFirstChildWhichIsA("BasePart", true)
            return part and tostring(part.Position) or "no BasePart"
        end
        return "n/a"
    end, "unavailable")
end

local function getAttributes(object, filterWords)
    local values = {}
    safe(function()
        for key, value in pairs(object:GetAttributes()) do
            if not filterWords or hasKeyword(key, filterWords) then
                values[#values + 1] = clean(key, 70) .. "=" .. clean(value, 110)
            end
        end
    end)
    table.sort(values)
    return #values > 0 and table.concat(values, "; ") or "(none)"
end

local function getTags(object)
    local tags = safe(function()
        return CollectionService:GetTags(object)
    end, {})
    table.sort(tags)
    return #tags > 0 and table.concat(tags, ", ") or "(none)"
end

local function getValue(object)
    return safe(function()
        if object:IsA("StringValue") or object:IsA("NumberValue")
            or object:IsA("IntValue") or object:IsA("BoolValue") then
            return clean(object.Value, 180)
        elseif object:IsA("ObjectValue") then
            return object.Value and fullName(object.Value) or "nil"
        elseif object:IsA("Vector3Value") then
            return tostring(object.Value)
        elseif object:IsA("CFrameValue") then
            return tostring(object.Value.Position)
        end
        return nil
    end, nil)
end

local function addLine(value)
    if outputTruncated then
        return
    end
    local line = clean(value, 520)
    if #outputLines >= OUTPUT_LINE_LIMIT or outputChars + #line + 1 > OUTPUT_CHAR_LIMIT then
        outputTruncated = true
        local notice = "[OUTPUT LIMIT] Gioi han hien thi da dat; du lieu tiep theo khong duoc them vao giao dien."
        outputLines[#outputLines + 1] = notice
        pendingLines[#pendingLines + 1] = notice
        outputChars = outputChars + #notice
        return
    end
    outputLines[#outputLines + 1] = line
    pendingLines[#pendingLines + 1] = line
    outputChars = outputChars + #line + 1
end

local function section(name)
    addLine("")
    addLine("================ " .. name .. " ================")
end

local function nearestModel(object)
    local current = object and object.Parent
    for _ = 1, 14 do
        if not current then
            return nil
        end
        if current:IsA("Model") then
            return current
        end
        current = current.Parent
    end
    return nil
end

local function isInside(object, ancestor)
    if not object or not ancestor then
        return false
    end
    return safe(function()
        return object == ancestor or object:IsDescendantOf(ancestor)
    end, false)
end

local function isPlayerCharacter(model)
    return safe(function()
        return Players:GetPlayerFromCharacter(model) ~= nil
    end, false)
end

local function hasQuestText(value)
    return hasKeyword(value, {
        "quest", "mission", "objective", "defeat", "defeated", "kill ",
        "collect", "bring ", "talk to", "required", "requirement",
        "complete", "completed", "remaining", "reward", "unlock",
        "you need", "must be", "to start", "nhiem vu", "hoan thanh"
    })
end

local function hasRequirementText(value)
    return hasKeyword(value, {
        "required", "requirement", "need level", "need to be", "must be",
        "minimum level", "min level", "level required", "unlock",
        "you need", "to start", "quest", "mission", "defeat", "collect",
        "bring ", "talk to", "nhiem vu"
    })
end

local function isQuestObjectName(value)
    return hasKeyword(value, {
        "quest", "mission", "objective", "queststate", "questdata",
        "questprogress", "queststage", "currentquest", "activequest",
        "requirement", "unlockrequirement", "taskprogress", "missionstate"
    })
end

local function hasQuestAncestor(object)
    local current = object and object.Parent
    for _ = 1, 8 do
        if not current then
            break
        end
        if isQuestObjectName(current.Name) then
            return true
        end
        current = current.Parent
    end
    return false
end

-- Bounded breadth-first traversal. It avoids building an unbounded GetDescendants array.
local function collectBounded(root, limit, progressLabel)
    local queue = {}
    local capped = false
    local rootChildren = safe(function()
        return root:GetChildren()
    end, {})
    for _, child in ipairs(rootChildren) do
        if #queue >= limit then
            capped = true
            break
        end
        queue[#queue + 1] = child
    end

    local result = {}
    local cursor = 1
    while cursor <= #queue and #result < limit do
        local object = queue[cursor]
        cursor = cursor + 1
        result[#result + 1] = object

        local children = safe(function()
            return object:GetChildren()
        end, {})
        for _, child in ipairs(children) do
            if #queue >= limit then
                capped = true
                break
            end
            queue[#queue + 1] = child
        end

        if #result % 450 == 0 then
            if progressLabel then
                status.Text = progressLabel .. " " .. #result .. "..."
            end
            task.wait()
        end
    end
    if cursor <= #queue then
        capped = true
    end
    return result, capped
end

local function renderPending(force)
    if not scrollFrame or not outputContainer or #pendingLines == 0 then
        return
    end
    if not force and #pendingLines < RENDER_BATCH_LINES then
        return
    end

    local nearBottom = scrollFrame.CanvasPosition.Y
        >= math.max(0, scrollFrame.AbsoluteCanvasSize.Y - scrollFrame.AbsoluteSize.Y - 32)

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

    if nearBottom then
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

-- Create the single-button, scrollable mobile interface.
local function getGuiParent()
    local gethuiFunction = safe(function()
        return gethui
    end, nil)
    if type(gethuiFunction) == "function" then
        local host = safe(function()
            return gethuiFunction()
        end, nil)
        if host then
            return host
        end
    end
    return CoreGui
end

local guiParent = getGuiParent()
local oldGui = safe(function()
    return guiParent:FindFirstChild(GUI_NAME)
end, nil)
if oldGui then
    safe(function()
        oldGui:Destroy()
    end)
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = GUI_NAME
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 9999
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local guiParented = pcall(function()
    screenGui.Parent = guiParent
end)
if not guiParented then
    screenGui.Parent = player:WaitForChild("PlayerGui")
end

local main = Instance.new("Frame")
main.Name = "MainPanel"
main.AnchorPoint = Vector2.new(0.5, 0.5)
main.Position = UDim2.fromScale(0.5, 0.5)
main.Size = UDim2.fromScale(0.88, 0.82)
main.BackgroundColor3 = Color3.fromRGB(17, 21, 27)
main.BorderSizePixel = 0
main.ClipsDescendants = true
main.Parent = screenGui

local sizeConstraint = Instance.new("UISizeConstraint")
sizeConstraint.MinSize = Vector2.new(280, 290)
sizeConstraint.MaxSize = Vector2.new(760, 690)
sizeConstraint.Parent = main

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 12)
corner.Parent = main

local outline = Instance.new("UIStroke")
outline.Color = Color3.fromRGB(65, 190, 135)
outline.Thickness = 1.5
outline.Parent = main

local header = Instance.new("TextLabel")
header.Name = "DragHeader"
header.Position = UDim2.new(0, 12, 0, 6)
header.Size = UDim2.new(1, -24, 0, 34)
header.BackgroundTransparency = 1
header.Text = "KAITUN DRACO  |  4 NHOM DATA CON THIEU  •  KEO DE DI CHUYEN"
header.TextColor3 = Color3.fromRGB(230, 245, 238)
header.Font = Enum.Font.GothamBold
header.TextSize = 11
header.TextXAlignment = Enum.TextXAlignment.Left
header.TextTruncate = Enum.TextTruncate.AtEnd
header.Active = true
header.Parent = main

local status = Instance.new("TextLabel")
status.Name = "Status"
status.Position = UDim2.new(0, 10, 0, 42)
status.Size = UDim2.new(1, -20, 0, 34)
status.BackgroundColor3 = Color3.fromRGB(29, 37, 44)
status.BorderSizePixel = 0
status.Text = "READ ONLY  •  Chua quet. Nhan nut QUET DATA ben duoi."
status.TextColor3 = Color3.fromRGB(190, 225, 204)
status.Font = Enum.Font.Gotham
status.TextSize = 11
status.TextWrapped = true
status.Parent = main
local statusCorner = Instance.new("UICorner")
statusCorner.CornerRadius = UDim.new(0, 6)
statusCorner.Parent = status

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
scrollFrame.Parent = main
local scrollCorner = Instance.new("UICorner")
scrollCorner.CornerRadius = UDim.new(0, 7)
scrollCorner.Parent = scrollFrame

outputContainer = Instance.new("Frame")
outputContainer.Name = "OutputBlocks"
outputContainer.BackgroundTransparency = 1
outputContainer.Size = UDim2.new(1, -8, 0, 0)
outputContainer.AutomaticSize = Enum.AutomaticSize.Y
outputContainer.Parent = scrollFrame

local outputLayout = Instance.new("UIListLayout")
outputLayout.SortOrder = Enum.SortOrder.LayoutOrder
outputLayout.Padding = UDim.new(0, 5)
outputLayout.Parent = outputContainer

local outputPadding = Instance.new("UIPadding")
outputPadding.PaddingLeft = UDim.new(0, 4)
outputPadding.PaddingRight = UDim.new(0, 2)
outputPadding.PaddingTop = UDim.new(0, 5)
outputPadding.PaddingBottom = UDim.new(0, 5)
outputPadding.Parent = outputContainer

local scanButton = Instance.new("TextButton")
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
scanButton.Parent = main
local scanButtonCorner = Instance.new("UICorner")
scanButtonCorner.CornerRadius = UDim.new(0, 8)
scanButtonCorner.Parent = scanButton

local function clearOutput()
    for _, child in ipairs(outputContainer:GetChildren()) do
        if child:IsA("TextLabel") then
            child:Destroy()
        end
    end
    outputLines = {}
    pendingLines = {}
    outputChars = 0
    outputTruncated = false
    renderBatch = 0
    scrollFrame.CanvasPosition = Vector2.new(0, 0)
end

local function indexWorkspace()
    section("SCAN INDEX - CHI LAY DU LIEU PHUC VU 4 NHOM CON THIEU")
    workspaceObjects, workspaceWasCapped = collectBounded(Workspace, WORKSPACE_LIMIT, "Dang doc nhanh Workspace:")
    npcCandidates = {}
    npcInteractionCounts = {}
    interactionObjects = {}

    local npcFolder = Workspace:FindFirstChild("NPCs")
    local charactersFolder = Workspace:FindFirstChild("Characters")
    local enemiesFolder = Workspace:FindFirstChild("Enemies")
    local npcNameWords = {
        "quest", "giver", "recruiter", "dealer", "citizen", "captain",
        "leader", "hunter", "bartilo", "alchemist", "scientist", "trevor",
        "arowe", "hungryman", "sickman", "richson", "chemist", "master",
        "awakening", "boatdealer", "rip_indra", "law", "tavern", "homeless",
        "waterfighter", "hungry", "elitehunter", "manager", "detective"
    }

    for index, object in ipairs(workspaceObjects) do
        if object:IsA("ProximityPrompt") or object:IsA("ClickDetector") then
            interactionObjects[#interactionObjects + 1] = object
            local model = nearestModel(object)
            if model then
                local entry = npcInteractionCounts[model]
                if not entry then
                    entry = { prompt = 0, click = 0 }
                    npcInteractionCounts[model] = entry
                end
                if object:IsA("ProximityPrompt") then
                    entry.prompt = entry.prompt + 1
                else
                    entry.click = entry.click + 1
                end
            end
        end

        if object:IsA("Model") and not isPlayerCharacter(object) then
            local hasHumanoid = object:FindFirstChildOfClass("Humanoid") ~= nil
            local inNpcFolder = npcFolder and isInside(object, npcFolder)
            local inCharactersFolder = charactersFolder and isInside(object, charactersFolder)
            local inEnemiesFolder = enemiesFolder and isInside(object, enemiesFolder)
            local nameMatch = hasKeyword(object.Name, npcNameWords)
            local hasInteraction = npcInteractionCounts[object] ~= nil
            local tagMatch = hasKeyword(getTags(object), {
                "npc", "quest", "questgiver", "quest_giver", "interact"
            })
            local isNpc = not inEnemiesFolder and (
                (inNpcFolder and hasHumanoid)
                or (inCharactersFolder and hasHumanoid)
                or nameMatch
                or tagMatch
                or (hasInteraction and hasHumanoid)
            )
            if isNpc then
                npcCandidates[object] = true
            end
        end

        if index % 800 == 0 then
            status.Text = "Dang phan loai NPC va interaction: " .. index .. "/" .. #workspaceObjects
            task.wait()
        end
    end

    -- Second pass: prompts are indexed after some model objects in traversal order,
    -- so include humanoid models that were not marked during the first pass.
    for _, object in ipairs(workspaceObjects) do
        if object:IsA("Model") and not isPlayerCharacter(object) then
            local hasHumanoid = object:FindFirstChildOfClass("Humanoid") ~= nil
            local inNpcFolder = npcFolder and isInside(object, npcFolder)
            local inCharactersFolder = charactersFolder and isInside(object, charactersFolder)
            local inEnemiesFolder = enemiesFolder and isInside(object, enemiesFolder)
            if not inEnemiesFolder and hasHumanoid
                and (inNpcFolder or inCharactersFolder or npcInteractionCounts[object] ~= nil) then
                npcCandidates[object] = true
            end
        end
    end

    addLine("WorkspaceObjectsIndexed=" .. #workspaceObjects
        .. (workspaceWasCapped and " [CAP DAT]" or ""))
    addLine("QuestNpcCandidateModels=" .. (function()
        local n = 0
        for _ in pairs(npcCandidates) do n = n + 1 end
        return n
    end)())
    addLine("InteractionObjectsIndexed=" .. #interactionObjects)
    renderPending(true)
end

-- GROUP 1: Quest giver candidates and any client-visible requirement/dialog text.
local function scanQuestGiversAndRequirements()
    section("01 - QUEST GIVER / REQUIREMENTS")
    local count = 0
    for _, object in ipairs(workspaceObjects) do
        if object:IsA("Model") and npcCandidates[object] then
            count = count + 1
            if count <= DETAIL_LIMIT then
                local humanoid = object:FindFirstChildOfClass("Humanoid")
                local interaction = npcInteractionCounts[object] or { prompt = 0, click = 0 }
                addLine("QUEST_GIVER_CANDIDATE " .. fullName(object)
                    .. " | Pos=" .. getPosition(object)
                    .. " | Humanoid=" .. tostring(humanoid ~= nil)
                    .. " | HP=" .. (humanoid and (clean(humanoid.Health) .. "/" .. clean(humanoid.MaxHealth)) or "n/a")
                    .. " | PromptCount=" .. interaction.prompt
                    .. " | ClickCount=" .. interaction.click
                    .. " | Attributes=" .. getAttributes(object)
                    .. " | Tags=" .. getTags(object))
            end
        end
    end

    local textCount = 0
    local requirementValueCount = 0
    for _, object in ipairs(workspaceObjects) do
        local model = nearestModel(object)
        local belongsToNpc = model and npcCandidates[model]

        if belongsToNpc and object:IsA("ValueBase")
            and hasKeyword(object.Name, {
                "quest", "level", "require", "unlock", "reward", "stage",
                "mission", "objective", "progress", "count", "target"
            }) then
            requirementValueCount = requirementValueCount + 1
            if requirementValueCount <= 350 then
                addLine("NPC_REQUIREMENT_VALUE " .. fullName(object)
                    .. " | Class=" .. object.ClassName
                    .. " | Value=" .. tostring(getValue(object))
                    .. " | Attributes=" .. getAttributes(object))
            end
        elseif object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
            local text = safe(function() return object.Text end, "")
            if text ~= "" and (belongsToNpc or hasRequirementText(text)) then
                textCount = textCount + 1
                if textCount <= 500 then
                    addLine("NPC_DIALOG_OR_REQUIREMENT " .. fullName(object)
                        .. " | NPC=" .. (model and fullName(model) or "no model")
                        .. " | Visible=" .. clean(object.Visible)
                        .. " | Text=" .. clean(text, 360))
                end
            end
        end
    end

    addLine("QuestGiverModels=" .. count .. (count > DETAIL_LIMIT and " [DETAILS CAPPED]" or ""))
    addLine("NpcDialogRequirementText=" .. textCount .. (textCount > 500 and " [DETAILS CAPPED]" or ""))
    addLine("NpcRequirementValues=" .. requirementValueCount
        .. (requirementValueCount > 350 and " [DETAILS CAPPED]" or ""))
    if count == 0 then
        addLine("NO NPC MODEL MATCHED: co the game khong replicate NPC folder/model hoac NPC dung ten khac.")
    end
    renderPending(true)
end

-- GROUP 2: Replicated quest state, requirements, objectives and visible progress.
local function scanQuestRoot(root, rootName, limit, isGui)
    if not root then
        addLine("QUEST_ROOT " .. rootName .. "=NOT FOUND")
        return 0
    end

    addLine("QUEST_ROOT " .. rootName .. "=" .. fullName(root))
    local objects, capped = collectBounded(root, limit, "Dang doc " .. rootName .. ":")
    local matches = 0
    local guiTextCount = 0

    for index, object in ipairs(objects) do
        local questName = isQuestObjectName(object.Name) or hasQuestAncestor(object)
        local value = object:IsA("ValueBase") and getValue(object) or nil
        if questName then
            matches = matches + 1
            if matches <= 750 then
                addLine("QUEST_STATE_OBJECT " .. fullName(object)
                    .. " | Class=" .. object.ClassName
                    .. (value ~= nil and " | Value=" .. value or "")
                    .. " | Attributes=" .. getAttributes(object, {
                        "quest", "mission", "task", "stage", "progress", "objective",
                        "require", "unlock", "target", "complete", "count", "level"
                    }))
            end
        end

        if isGui and (object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox")) then
            local text = safe(function() return object.Text end, "")
            if text ~= "" and (hasQuestAncestor(object) or hasQuestText(text) or hasRequirementText(text)) then
                guiTextCount = guiTextCount + 1
                if guiTextCount <= 800 then
                    addLine("QUEST_UI_TEXT " .. fullName(object)
                        .. " | Visible=" .. clean(object.Visible)
                        .. " | Text=" .. clean(text, 360))
                end
            end
        end

        if index % 700 == 0 then
            renderPending(false)
            task.wait()
        end
    end

    addLine("QuestStateMatches_" .. rootName .. "=" .. matches
        .. (matches > 750 and " [DETAILS CAPPED]" or ""))
    if isGui then
        addLine("QuestUiText_" .. rootName .. "=" .. guiTextCount
            .. (guiTextCount > 800 and " [DETAILS CAPPED]" or ""))
    end
    if capped then
        addLine("[ROOT CAP] " .. rootName .. " was limited to " .. limit .. " client-visible descendants.")
    end
    renderPending(true)
    return matches + guiTextCount
end

local function scanQuestStateAndProgress()
    section("02 - QUEST / MISSION STATE & PROGRESSION")

    local attributeCount = 0
    local attrs = safe(function() return player:GetAttributes() end, {})
    for key, value in pairs(attrs) do
        if hasKeyword(key, {
            "quest", "mission", "task", "objective", "progress", "stage",
            "target", "complete", "unlock", "require"
        }) then
            attributeCount = attributeCount + 1
            addLine("PLAYER_QUEST_ATTRIBUTE " .. clean(key) .. "=" .. clean(value))
        end
    end
    addLine("PlayerQuestAttributes=" .. attributeCount)

    local dataRoot = player:FindFirstChild("Data")
    scanQuestRoot(dataRoot, "Player.Data", ROOT_LIMIT, false)
    scanQuestRoot(player:FindFirstChildOfClass("PlayerGui"), "PlayerGui", ROOT_LIMIT, true)
    scanQuestRoot(ReplicatedStorage, "ReplicatedStorage", ROOT_LIMIT, false)

    addLine("NOTE: Quest state is reported only when replicated or visible in this client.")
    renderPending(true)
end

-- GROUP 3: Explicit spawn/respawn markers only. Does not re-list ordinary enemy models.
local function scanEnemySpawnRespawn()
    section("03 - ENEMY SPAWN / RESPAWN EVIDENCE")
    local spawnWords = {
        "spawn", "respawn", "spawner", "spawnpoint", "spawn_point",
        "enemyspawn", "mobspawn", "bossspawn", "monster_spawn", "respawnpoint"
    }
    local spawnTagWords = { "spawn", "respawn", "spawner", "enemyspawn", "bossspawn", "mobspawn" }
    local found = 0
    local timerWords = { "respawn", "spawn", "delay", "cooldown", "interval", "timer", "alive", "enabled" }

    for index, object in ipairs(workspaceObjects) do
        local nameMatch = hasKeyword(object.Name, spawnWords)
        local classMatch = object:IsA("SpawnLocation")
        local tagString = getTags(object)
        local tagMatch = hasKeyword(tagString, spawnTagWords)
        local attrString = "(none)"
        if nameMatch or classMatch or tagMatch then
            attrString = getAttributes(object, timerWords)
        end

        if nameMatch or classMatch or tagMatch then
            if object:IsA("BasePart") or object:IsA("Attachment") or object:IsA("Model")
                or object:IsA("Folder") or object:IsA("Configuration") or object:IsA("SpawnLocation") then
                found = found + 1
                if found <= DETAIL_LIMIT then
                    addLine("SPAWN_RESPAWN_MARKER " .. fullName(object)
                        .. " | Class=" .. object.ClassName
                        .. " | Pos=" .. getPosition(object)
                        .. " | NameMatch=" .. tostring(nameMatch)
                        .. " | TagMatch=" .. tostring(tagMatch)
                        .. " | Attributes=" .. attrString
                        .. " | Tags=" .. tagString)

                    local children = safe(function() return object:GetChildren() end, {})
                    for _, child in ipairs(children) do
                        if hasKeyword(child.Name, timerWords) then
                            local childValue = child:IsA("ValueBase") and getValue(child) or "n/a"
                            addLine("  SPAWN_SETTING " .. fullName(child)
                                .. " | Class=" .. child.ClassName
                                .. " | Value=" .. tostring(childValue)
                                .. " | Attributes=" .. getAttributes(child))
                        end
                    end
                end
            end
        end

        if index % 850 == 0 then
            status.Text = "Dang tim dau vet spawn/respawn: " .. index .. "/" .. #workspaceObjects
            renderPending(false)
            task.wait()
        end
    end

    addLine("ExplicitSpawnRespawnCandidates=" .. found
        .. (found > DETAIL_LIMIT and " [DETAILS CAPPED]" or ""))
    if found == 0 then
        addLine("NO EXPLICIT CLIENT-VISIBLE SPAWN MARKER FOUND.")
    end
    addLine("Khong the suy ra timer/luat respawn server neu game khong replicate cac gia tri nay.")
    renderPending(true)
end

-- GROUP 4: Quest-related interactions, UI actions and references (never activate them).
local function scanInteractionQuestFlow()
    section("04 - INTERACTION / QUEST FLOW REFERENCES")
    local actionWords = {
        "quest", "mission", "talk", "interact", "accept", "start",
        "continue", "complete", "dialog", "npc", "giver", "objective",
        "bartilo", "alchemist", "hunter", "citizen", "recruiter", "dealer"
    }
    local worldCount = 0
    for index, object in ipairs(interactionObjects) do
        local parentName = object.Parent and fullName(object.Parent) or "no parent"
        local model = nearestModel(object)
        local modelRelevant = model and npcCandidates[model]
        local promptRelevant = object:IsA("ProximityPrompt")
            and hasKeyword(object.ActionText .. " " .. object.ObjectText, actionWords)
        local pathRelevant = hasKeyword(parentName, actionWords)

        if modelRelevant or promptRelevant or pathRelevant then
            worldCount = worldCount + 1
            if worldCount <= 1100 then
                if object:IsA("ProximityPrompt") then
                    addLine("QUEST_INTERACTION_PROMPT " .. fullName(object)
                        .. " | Action=" .. clean(object.ActionText, 100)
                        .. " | Object=" .. clean(object.ObjectText, 100)
                        .. " | Enabled=" .. clean(object.Enabled)
                        .. " | HoldDuration=" .. clean(object.HoldDuration)
                        .. " | MaxDistance=" .. clean(object.MaxActivationDistance)
                        .. " | ParentPos=" .. getPosition(object.Parent)
                        .. " | NPCModel=" .. (model and fullName(model) or "none"))
                else
                    addLine("QUEST_INTERACTION_CLICK " .. fullName(object)
                        .. " | MaxDistance=" .. clean(object.MaxActivationDistance)
                        .. " | ParentPos=" .. getPosition(object.Parent)
                        .. " | NPCModel=" .. (model and fullName(model) or "none"))
                end
            end
        end
        if index % 650 == 0 then
            renderPending(false)
            task.wait()
        end
    end

    local guiCount = 0
    local playerGui = player:FindFirstChildOfClass("PlayerGui")
    if playerGui then
        local guiObjects, capped = collectBounded(playerGui, ROOT_LIMIT, "Dang doc nut/hoi thoai GUI:")
        for index, object in ipairs(guiObjects) do
            if object:IsA("TextButton") or object:IsA("ImageButton") then
                local buttonText = safe(function() return object.Text end, "")
                if hasKeyword(object.Name, actionWords) or hasQuestText(buttonText) then
                    guiCount = guiCount + 1
                    if guiCount <= 650 then
                        addLine("QUEST_GUI_ACTION " .. fullName(object)
                            .. " | Visible=" .. clean(object.Visible)
                            .. " | Text=" .. clean(buttonText, 260))
                    end
                end
            end
            if index % 750 == 0 then
                renderPending(false)
                task.wait()
            end
        end
        if capped then
            addLine("[GUI CAP] PlayerGui interaction tree was capped at " .. ROOT_LIMIT .. ".")
        end
    else
        addLine("PlayerGui=NOT FOUND")
    end

    local remoteCount = 0
    local remoteObjects, remoteCapped = collectBounded(ReplicatedStorage, ROOT_LIMIT, "Dang loc Remote tham khao:")
    local remoteWords = {
        "quest", "talk", "npc", "mission", "progress", "bartilo",
        "refreshquest", "commf", "buttonenabler", "alchemist", "hunter"
    }
    for index, object in ipairs(remoteObjects) do
        if (object:IsA("RemoteEvent") or object:IsA("RemoteFunction"))
            and hasKeyword(fullName(object), remoteWords) then
            remoteCount = remoteCount + 1
            if remoteCount <= 500 then
                addLine("REMOTE_REFERENCE_ONLY " .. fullName(object)
                    .. " | Class=" .. object.ClassName
                    .. " | InvokedOrFired=NO")
            end
        end
        if index % 900 == 0 then
            renderPending(false)
            task.wait()
        end
    end

    addLine("QuestWorldInteractionCandidates=" .. worldCount
        .. (worldCount > 1100 and " [DETAILS CAPPED]" or ""))
    addLine("QuestGuiActionCandidates=" .. guiCount
        .. (guiCount > 650 and " [DETAILS CAPPED]" or ""))
    addLine("QuestRelatedRemoteReferences=" .. remoteCount
        .. (remoteCount > 500 and " [DETAILS CAPPED]" or ""))
    if remoteCapped then
        addLine("[REPLICATEDSTORAGE CAP] Remote reference search reached the descendant limit.")
    end
    addLine("REMOTE CALLS=NONE; Prompt/Click/Button activations=NONE.")
    addLine("Auto-level step order is not claimed unless visible quest UI/state provides evidence.")
    renderPending(true)
end

local function runScan()
    if scanning then
        return
    end
    scanning = true
    scanButton.Active = false
    scanButton.AutoButtonColor = false
    scanButton.BackgroundColor3 = Color3.fromRGB(78, 91, 83)
    scanButton.Text = "DANG QUET 4 NHOM..."
    status.Text = "Dang quet READ ONLY. Khong tuong tac voi game."
    clearOutput()

    task.spawn(function()
        local stages = {
            { "Index 4-group evidence", indexWorkspace },
            { "Quest giver / requirements", scanQuestGiversAndRequirements },
            { "Quest / mission progression", scanQuestStateAndProgress },
            { "Enemy spawn / respawn", scanEnemySpawnRespawn },
            { "Interaction / quest flow", scanInteractionQuestFlow }
        }

        for index, stage in ipairs(stages) do
            status.Text = "Dang quet " .. stage[1] .. " (" .. index .. "/" .. #stages .. ")..."
            local ok, err = pcall(stage[2])
            if not ok then
                addLine("[SCAN ERROR] " .. stage[1] .. " | " .. clean(err, 360))
                renderPending(true)
            end
            task.wait()
        end

        section("SCAN SUMMARY / LIMITATIONS")
        addLine("TargetGroups=4 (Quest Giver/Requirements; Quest State; Enemy Spawn/Respawn; Interaction/Quest Flow)")
        addLine("Previously collected Player/Character, GUI/Level, Backpack/Tools, Enemy, Map Object groups were NOT separately scanned or output.")
        addLine("Mode=READ ONLY; RemoteCalls=NONE; PromptActivation=NONE; ClickActivation=NONE; GuiButtonActivation=NONE")
        addLine("Movement=NONE; Combat=NONE; QuestAcceptance=NONE; InventoryMutation=NONE; PlayerDataMutation=NONE")
        addLine("ClientVisibleOnly=true; WorkspaceIndexCapped=" .. tostring(workspaceWasCapped))
        addLine("OutputTruncated=" .. tostring(outputTruncated))
        addLine("Server-only quest rules, hidden spawn scripts and exact server respawn timers cannot be read from a client scan.")
        renderPending(true)

        scanning = false
        scanButton.Active = true
        scanButton.AutoButtonColor = true
        scanButton.BackgroundColor3 = Color3.fromRGB(27, 132, 89)
        scanButton.Text = "QUET LAI 4 NHOM DATA"
        status.Text = "HOAN TAT • " .. #outputLines .. " dong • Vuot khung ket qua de xem tiep va quay video."
    end)
end

scanButton.Activated:Connect(runScan)

-- Drag only from the title area. Touch scrolling inside the results stays independent.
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
        panelStart = main.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
                dragInput = nil
            end
        end)
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if not dragging then
        return
    end
    local matchingInput = input.UserInputType == Enum.UserInputType.MouseMovement
        or (dragInput and input == dragInput)
    if matchingInput then
        local delta = input.Position - dragStart
        main.Position = UDim2.new(
            panelStart.X.Scale, panelStart.X.Offset + delta.X,
            panelStart.Y.Scale, panelStart.Y.Offset + delta.Y
        )
    end
end)

addLine("SUPPLEMENTAL SCANNER READY")
addLine("Chi quet 4 nhom con thieu; khong quet lai Player/Character, GUI/Level, Backpack/Tools, Enemy, Map Object.")
addLine("1. Nhan QUET DATA. 2. Cho quet xong. 3. Vuot len/xuong trong khung ket qua de xem va quay video.")
addLine("Khung giao dien co the keo bang thanh tieu de; chi co mot nut thao tac.")
renderPending(true)
