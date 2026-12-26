--[[
KAITUN DRACO - SUPPLEMENTAL DATA SCANNER
READ ONLY | Client-visible / replicated data only

Four scan groups:
  1) NPC / Quest Giver
  2) Quest / Mission State
  3) Enemy Spawn / Respawn clues
  4) Interaction / Quest Flow clues

Safety:
  - Does NOT fire or invoke remotes.
  - Does NOT activate prompts, click detectors, or GUI buttons.
  - Does NOT move the character, fight, accept quests, or change inventory.
  - Reads only objects and UI replicated to this client.

UI:
  - One action button only: SCAN DATA.
  - Results appear in the scrollable panel for screen recording.
  - Drag the top title area to move the panel.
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

local GUI_NAME = "KaitunDracoSupplementalReadOnlyUI"
local WORLD_DESCENDANT_LIMIT = 30000
local ROOT_DESCENDANT_LIMIT = 14000
local OUTPUT_LINE_LIMIT = 8000
local OUTPUT_CHAR_LIMIT = 420000
local RENDER_BATCH_LINES = 30

local outputLines = {}
local pendingRenderLines = {}
local totalOutputChars = 0
local renderBatchNumber = 0
local outputTruncated = false
local scanning = false
local scrollFrame
local outputTextContainer
local workspaceObjects = {}
local interactionByModel = {}
local workspaceWasCapped = false

local function safe(fn, fallback)
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    return fallback
end

local function clean(value, maxLength)
    local text = tostring(value)
    text = text:gsub("[\r\n\t]", " ")
    text = text:gsub("%s%s+", " ")
    local limit = maxLength or 260
    if #text > limit then
        text = text:sub(1, limit - 3) .. "..."
    end
    return text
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
        end
        if object:IsA("Attachment") then
            return tostring(object.WorldPosition)
        end
        if object:IsA("Model") then
            local part = object.PrimaryPart
                or object:FindFirstChild("HumanoidRootPart")
                or object:FindFirstChildWhichIsA("BasePart", true)
            return part and tostring(part.Position) or "no BasePart"
        end
        return "n/a"
    end, "position unavailable")
end

local function getAttributes(object)
    local values = {}
    safe(function()
        for key, value in pairs(object:GetAttributes()) do
            values[#values + 1] = clean(key, 80) .. "=" .. clean(value, 120)
        end
    end)
    table.sort(values)
    if #values == 0 then
        return "(none)"
    end
    return table.concat(values, "; ")
end

local function getTags(object)
    local tags = safe(function()
        return CollectionService:GetTags(object)
    end, {})
    table.sort(tags)
    if #tags == 0 then
        return "(none)"
    end
    return table.concat(tags, ", ")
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

local function hasKeyword(value, keywords)
    local lower = string.lower(tostring(value or ""))
    for _, keyword in ipairs(keywords) do
        if string.find(lower, keyword, 1, true) then
            return true
        end
    end
    return false
end

local function addLine(value)
    if outputTruncated then
        return
    end

    local line = clean(value, 500)
    local projectedChars = totalOutputChars + #line + 1
    if #outputLines >= OUTPUT_LINE_LIMIT or projectedChars > OUTPUT_CHAR_LIMIT then
        outputTruncated = true
        local notice = "[OUTPUT LIMIT] Output đã đạt giới hạn an toàn; phần dữ liệu sau không được thêm vào giao diện."
        outputLines[#outputLines + 1] = notice
        pendingRenderLines[#pendingRenderLines + 1] = notice
        totalOutputChars = totalOutputChars + #notice
        return
    end

    outputLines[#outputLines + 1] = line
    pendingRenderLines[#pendingRenderLines + 1] = line
    totalOutputChars = projectedChars
end

local function section(name)
    addLine("")
    addLine("================ " .. name .. " ================")
end

local function isPlayerCharacter(model)
    return safe(function()
        return Players:GetPlayerFromCharacter(model) ~= nil
    end, false)
end

local function ancestorModel(object)
    local current = object and object.Parent
    for _ = 1, 12 do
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

local function isUnderNamedFolder(object, folderName)
    return safe(function()
        return object:FindFirstAncestor(folderName) ~= nil
    end, false)
end

local function renderPending(force)
    if not scrollFrame or not outputTextContainer then
        return
    end
    if #pendingRenderLines == 0 then
        return
    end
    if not force and #pendingRenderLines < RENDER_BATCH_LINES then
        return
    end

    local wasNearBottom = scrollFrame.CanvasPosition.Y
        >= math.max(0, scrollFrame.AbsoluteCanvasSize.Y - scrollFrame.AbsoluteSize.Y - 35)

    local textBlock = Instance.new("TextLabel")
    textBlock.Name = "OutputBlock"
    textBlock.BackgroundColor3 = Color3.fromRGB(27, 33, 40)
    textBlock.BackgroundTransparency = 0
    textBlock.BorderSizePixel = 0
    textBlock.Size = UDim2.new(1, -8, 0, 0)
    textBlock.AutomaticSize = Enum.AutomaticSize.Y
    textBlock.Font = Enum.Font.Code
    textBlock.TextSize = 12
    textBlock.TextColor3 = Color3.fromRGB(219, 231, 225)
    textBlock.TextXAlignment = Enum.TextXAlignment.Left
    textBlock.TextYAlignment = Enum.TextYAlignment.Top
    textBlock.TextWrapped = true
    textBlock.RichText = false
    textBlock.LayoutOrder = renderBatchNumber + 1
    textBlock.Text = table.concat(pendingRenderLines, "\n")
    textBlock.Parent = outputTextContainer

    local padding = Instance.new("UIPadding")
    padding.PaddingLeft = UDim.new(0, 7)
    padding.PaddingRight = UDim.new(0, 7)
    padding.PaddingTop = UDim.new(0, 6)
    padding.PaddingBottom = UDim.new(0, 6)
    padding.Parent = textBlock

    renderBatchNumber = renderBatchNumber + 1
    pendingRenderLines = {}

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

local guiParent
local function chooseGuiParent()
    local success, result = pcall(function()
        if type(gethui) == "function" then
            return gethui()
        end
        return CoreGui
    end)
    if success and result then
        return result
    end
    return player:WaitForChild("PlayerGui")
end

guiParent = chooseGuiParent()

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
local parentOK = pcall(function()
    screenGui.Parent = guiParent
end)
if not parentOK then
    screenGui.Parent = player:WaitForChild("PlayerGui")
end

local main = Instance.new("Frame")
main.Name = "MainPanel"
main.AnchorPoint = Vector2.new(0.5, 0.5)
main.Position = UDim2.fromScale(0.5, 0.5)
main.Size = UDim2.fromScale(0.90, 0.82)
main.BackgroundColor3 = Color3.fromRGB(17, 21, 27)
main.BorderSizePixel = 0
main.ClipsDescendants = true
main.Parent = screenGui

local sizeConstraint = Instance.new("UISizeConstraint")
sizeConstraint.MinSize = Vector2.new(290, 245)
sizeConstraint.MaxSize = Vector2.new(780, 680)
sizeConstraint.Parent = main

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 12)
mainCorner.Parent = main

local mainStroke = Instance.new("UIStroke")
mainStroke.Color = Color3.fromRGB(65, 190, 135)
mainStroke.Thickness = 1.5
mainStroke.Parent = main

local header = Instance.new("TextLabel")
header.Name = "DragHeader"
header.Position = UDim2.new(0, 12, 0, 5)
header.Size = UDim2.new(1, -24, 0, 32)
header.BackgroundTransparency = 1
header.Text = "KAITUN DRACO  |  SUPPLEMENTAL DATA SCAN  •  KÉO THANH NÀY ĐỂ DI CHUYỂN"
header.TextColor3 = Color3.fromRGB(230, 245, 238)
header.Font = Enum.Font.GothamBold
header.TextSize = 11
header.TextXAlignment = Enum.TextXAlignment.Left
header.TextTruncate = Enum.TextTruncate.AtEnd
header.Active = true
header.Parent = main

local status = Instance.new("TextLabel")
status.Name = "Status"
status.Position = UDim2.new(0, 10, 0, 39)
status.Size = UDim2.new(1, -20, 0, 31)
status.BackgroundColor3 = Color3.fromRGB(29, 37, 44)
status.BorderSizePixel = 0
status.Text = "READ ONLY  •  Chưa quét dữ liệu. Nhấn nút QUÉT DATA bên dưới."
status.TextColor3 = Color3.fromRGB(186, 222, 202)
status.Font = Enum.Font.Gotham
status.TextSize = 11
status.TextWrapped = true
status.Parent = main
local statusCorner = Instance.new("UICorner")
statusCorner.CornerRadius = UDim.new(0, 6)
statusCorner.Parent = status

scrollFrame = Instance.new("ScrollingFrame")
scrollFrame.Name = "ScrollableResults"
scrollFrame.Position = UDim2.new(0, 10, 0, 77)
scrollFrame.Size = UDim2.new(1, -20, 1, -132)
scrollFrame.BackgroundColor3 = Color3.fromRGB(11, 15, 19)
scrollFrame.BorderSizePixel = 0
scrollFrame.ScrollBarThickness = 7
scrollFrame.ScrollBarImageColor3 = Color3.fromRGB(86, 171, 132)
scrollFrame.ScrollingDirection = Enum.ScrollingDirection.Y
scrollFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
scrollFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
scrollFrame.Active = true
scrollFrame.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
scrollFrame.Parent = main
local scrollCorner = Instance.new("UICorner")
scrollCorner.CornerRadius = UDim.new(0, 7)
scrollCorner.Parent = scrollFrame

outputTextContainer = Instance.new("Frame")
outputTextContainer.Name = "OutputBlocks"
outputTextContainer.BackgroundTransparency = 1
outputTextContainer.Size = UDim2.new(1, -8, 0, 0)
outputTextContainer.AutomaticSize = Enum.AutomaticSize.Y
outputTextContainer.Parent = scrollFrame

local outputLayout = Instance.new("UIListLayout")
outputLayout.SortOrder = Enum.SortOrder.LayoutOrder
outputLayout.Padding = UDim.new(0, 5)
outputLayout.Parent = outputTextContainer

local outputPadding = Instance.new("UIPadding")
outputPadding.PaddingLeft = UDim.new(0, 4)
outputPadding.PaddingRight = UDim.new(0, 2)
outputPadding.PaddingTop = UDim.new(0, 5)
outputPadding.PaddingBottom = UDim.new(0, 5)
outputPadding.Parent = outputTextContainer

local scanButton = Instance.new("TextButton")
scanButton.Name = "ScanDataButton"
scanButton.Position = UDim2.new(0, 10, 1, -47)
scanButton.Size = UDim2.new(1, -20, 0, 37)
scanButton.BackgroundColor3 = Color3.fromRGB(27, 132, 89)
scanButton.BorderSizePixel = 0
scanButton.Text = "QUÉT 4 NHÓM DATA CÒN THIẾU"
scanButton.TextColor3 = Color3.fromRGB(255, 255, 255)
scanButton.Font = Enum.Font.GothamBold
scanButton.TextSize = 12
scanButton.AutoButtonColor = true
scanButton.Parent = main
local scanCorner = Instance.new("UICorner")
scanCorner.CornerRadius = UDim.new(0, 8)
scanCorner.Parent = scanButton

local function clearOutput()
    for _, child in ipairs(outputTextContainer:GetChildren()) do
        if child:IsA("TextLabel") then
            child:Destroy()
        end
    end
    outputLines = {}
    pendingRenderLines = {}
    totalOutputChars = 0
    renderBatchNumber = 0
    outputTruncated = false
    scrollFrame.CanvasPosition = Vector2.new(0, 0)
end

local function snapshotWorkspace()
    workspaceObjects = safe(function()
        return Workspace:GetDescendants()
    end, {})
    if #workspaceObjects > WORLD_DESCENDANT_LIMIT then
        workspaceWasCapped = true
        local limited = {}
        for index = 1, WORLD_DESCENDANT_LIMIT do
            limited[index] = workspaceObjects[index]
        end
        workspaceObjects = limited
    else
        workspaceWasCapped = false
    end

    interactionByModel = {}
    for index, object in ipairs(workspaceObjects) do
        if object:IsA("ProximityPrompt") or object:IsA("ClickDetector") then
            local model = ancestorModel(object)
            if model then
                local entry = interactionByModel[model]
                if not entry then
                    entry = { prompt = 0, click = 0 }
                    interactionByModel[model] = entry
                end
                if object:IsA("ProximityPrompt") then
                    entry.prompt = entry.prompt + 1
                else
                    entry.click = entry.click + 1
                end
            end
        end
        if index % 500 == 0 then
            task.wait()
        end
    end
    addLine("WorkspaceDescendantsIndexed=" .. #workspaceObjects
        .. (workspaceWasCapped and " [CAPPED]" or ""))
end

-- GROUP 1: NPCs and quest giver candidates.
local function scanNPCQuestGivers()
    section("01 - NPC / QUEST GIVER")
    local keywords = {
        "npc", "quest", "giver", "recruiter", "dealer", "citizen",
        "captain", "leader", "hunter", "bartilo", "elite", "marine",
        "pirate", "arena", "sickman", "richson", "tavern", "trevor",
        "alchemist", "scientist", "hungryman", "hornedman", "arowe",
        "chemist", "boatdealer", "fightingstyle", "master", "awakening",
        "dungeon", "colosseum", "homepoint", "law", "rip_indra"
    }
    local found, seen = 0, {}
    local npcFolder = Workspace:FindFirstChild("NPCs")

    if npcFolder then
        addLine("NPCFolder=" .. fullName(npcFolder))
    else
        addLine("NPCFolder=not found; checking client-visible Workspace models by name/interactions.")
    end

    for index, object in ipairs(workspaceObjects) do
        if object:IsA("Model") and not seen[object] and not isPlayerCharacter(object) then
            local underNPCFolder = isUnderNamedFolder(object, "NPCs")
            local interaction = interactionByModel[object]
            local relevantName = hasKeyword(object.Name, keywords)
            local relevantTag = hasKeyword(getTags(object), {"npc", "quest", "giver", "interact"})
            local hasInteraction = interaction ~= nil
            if (underNPCFolder and object.Parent == npcFolder)
                or relevantName or relevantTag or hasInteraction then
                seen[object] = true
                found = found + 1
                if found <= 550 then
                    local humanoid = object:FindFirstChildOfClass("Humanoid")
                    local health = humanoid
                        and (clean(humanoid.Health) .. "/" .. clean(humanoid.MaxHealth))
                        or "no Humanoid"
                    addLine("NPC_CANDIDATE " .. fullName(object)
                        .. " | Pos=" .. getPosition(object)
                        .. " | HP=" .. health
                        .. " | PromptCount=" .. (interaction and interaction.prompt or 0)
                        .. " | ClickCount=" .. (interaction and interaction.click or 0)
                        .. " | Attributes=" .. getAttributes(object)
                        .. " | Tags=" .. getTags(object))
                end
            end
        end
        if index % 700 == 0 then
            status.Text = "Đang quét NPC / Quest Giver... " .. index .. "/" .. #workspaceObjects
            renderPending(false)
            task.wait()
        end
    end

    addLine("NPCQuestCandidates=" .. found .. (found > 550 and " [DETAILS CAPPED AT 550]" or ""))
    renderPending(true)
end

-- GROUP 2: Quest state and quest-related UI/data labels.
local function scanQuestRoot(root, rootLabel, cap, isPlayerGui)
    if not root then
        addLine(rootLabel .. "=not found")
        return
    end

    addLine("QUEST_ROOT " .. rootLabel .. "=" .. fullName(root))
    local descendants = safe(function()
        return root:GetDescendants()
    end, {})
    local total = math.min(#descendants, cap)
    local relevantNames = {
        "quest", "mission", "task", "objective", "progress", "stage",
        "level", "exp", "reward", "boss", "target", "defeat", "kill",
        "complete", "finish", "amount", "count", "title", "datarestore"
    }
    local relevantText = {
        "quest", "mission", "objective", "defeat", "defeated", "remaining",
        "complete", "completed", "reward", "target", "kill", "nhiem vu",
        "hoan thanh", "take down", "eliminate", "boss"
    }
    local count = 0

    for index = 1, total do
        local object = descendants[index]
        local nameMatch = hasKeyword(object.Name, relevantNames)
        if nameMatch then
            count = count + 1
            if count <= 900 then
                local value = object:IsA("ValueBase") and getValue(object) or nil
                addLine("QUEST_OBJECT " .. fullName(object)
                    .. " | Class=" .. object.ClassName
                    .. (value ~= nil and " | Value=" .. value or "")
                    .. " | Attributes=" .. getAttributes(object))
            end
        end

        if isPlayerGui and (object:IsA("TextLabel") or object:IsA("TextButton")
            or object:IsA("TextBox")) then
            local text = safe(function()
                return object.Text
            end, "")
            local ancestor = object.Parent
            local guiContext = false
            for _ = 1, 6 do
                if not ancestor then break end
                if hasKeyword(ancestor.Name, {"quest", "mission", "objective", "task", "bossbar"}) then
                    guiContext = true
                    break
                end
                ancestor = ancestor.Parent
            end
            if text ~= "" and (guiContext or hasKeyword(text, relevantText)) then
                count = count + 1
                if count <= 900 then
                    addLine("QUEST_GUI_TEXT " .. fullName(object)
                        .. " | Visible=" .. clean(object.Visible)
                        .. " | Text=" .. clean(text, 350))
                end
            end
        end

        if index % 600 == 0 then
            status.Text = "Đang quét " .. rootLabel .. "... " .. index .. "/" .. total
            renderPending(false)
            task.wait()
        end
    end

    addLine("QuestMatchesIn_" .. rootLabel .. "=" .. count
        .. (count > 900 and " [DETAILS CAPPED AT 900]" or ""))
    if #descendants > total then
        addLine("[ROOT CAP] " .. rootLabel .. " scanned " .. total .. "/" .. #descendants)
    end
    renderPending(true)
end

local function scanQuestState()
    section("02 - QUEST / MISSION STATE")
    scanQuestRoot(player:FindFirstChild("Data"), "Player.Data", 10000, false)
    scanQuestRoot(player:FindFirstChildOfClass("PlayerGui"), "PlayerGui", ROOT_DESCENDANT_LIMIT, true)
    scanQuestRoot(ReplicatedStorage, "ReplicatedStorage", ROOT_DESCENDANT_LIMIT, false)
    addLine("NOTE: Only client-visible or replicated quest values/UI are readable.")
    renderPending(true)
end

-- GROUP 3: Live enemy models and spawn/respawn location clues.
local function scanEnemySpawnRespawn()
    section("03 - ENEMY SPAWN / RESPAWN")
    local enemyNames = {
        "bandit", "pirate", "raider", "elf", "snow", "jungle",
        "desert", "sky", "magma", "cake", "chocolate", "haunted",
        "hydra", "tiki", "castle", "factory", "colosseum", "grave",
        "fishman", "military", "swan", "zombie", "vampire", "ship",
        "captain", "boss", "warrior", "royal", "serpent", "shark",
        "terror", "leviathan", "rip_indra", "dough", "cookie", "cocoa"
    }
    local spawnNames = {
        "spawn", "respawn", "mobspawn", "enemyspawn", "bossspawn",
        "spawnpoint", "enemy_spawn", "respawnpoint", "monster_spawn"
    }
    local seen = {}
    local enemyCount, spawnCount = 0, 0

    for index, object in ipairs(workspaceObjects) do
        local nameMatch = hasKeyword(object.Name, enemyNames)
        local spawnMatch = hasKeyword(object.Name, spawnNames)
        local classMatch = object:IsA("SpawnLocation")
        local tagMatch = false
        local enemyTagMatch = false
        local tags = safe(function()
            return CollectionService:GetTags(object)
        end, {})
        for _, tag in ipairs(tags) do
            if hasKeyword(tag, {"spawn", "respawn", "enemy", "boss", "mob"}) then
                tagMatch = true
            end
            if hasKeyword(tag, {"enemy", "boss", "mob", "monster"}) then
                enemyTagMatch = true
            end
        end

        if object:IsA("Model") and (nameMatch or enemyTagMatch) and not seen[object] then
            seen[object] = true
            enemyCount = enemyCount + 1
            if enemyCount <= 900 then
                local humanoid = object:FindFirstChildOfClass("Humanoid")
                addLine("ENEMY_MODEL " .. fullName(object)
                    .. " | Pos=" .. getPosition(object)
                    .. " | HP=" .. (humanoid and (clean(humanoid.Health) .. "/" .. clean(humanoid.MaxHealth)) or "no Humanoid")
                    .. " | Attributes=" .. getAttributes(object)
                    .. " | Tags=" .. getTags(object))
            end
        end

        if (spawnMatch or classMatch or tagMatch)
            and (object:IsA("BasePart") or object:IsA("Attachment") or object:IsA("Model")) then
            spawnCount = spawnCount + 1
            if spawnCount <= 900 then
                addLine("SPAWN_POINT_CANDIDATE " .. fullName(object)
                    .. " | Class=" .. object.ClassName
                    .. " | Pos=" .. getPosition(object)
                    .. " | Attributes=" .. getAttributes(object)
                    .. " | Tags=" .. getTags(object))
            end
        end

        if index % 700 == 0 then
            status.Text = "Đang quét Enemy Spawn / Respawn... " .. index .. "/" .. #workspaceObjects
            renderPending(false)
            task.wait()
        end
    end

    addLine("EnemyModelCandidates=" .. enemyCount
        .. (enemyCount > 900 and " [DETAILS CAPPED AT 900]" or ""))
    addLine("SpawnPointCandidates=" .. spawnCount
        .. (spawnCount > 900 and " [DETAILS CAPPED AT 900]" or ""))
    addLine("NOTE: Candidate names/positions do not prove server respawn timers or hidden spawn rules.")
    renderPending(true)
end

-- GROUP 4: ProximityPrompt, ClickDetector, relevant UI buttons and remote names.
-- This group only records their names/properties. It never activates them.
local function scanInteractionFlow()
    section("04 - INTERACTION / QUEST FLOW")
    local worldInteractions = 0

    for index, object in ipairs(workspaceObjects) do
        if object:IsA("ProximityPrompt") then
            worldInteractions = worldInteractions + 1
            if worldInteractions <= 1600 then
                addLine("PROXIMITY_PROMPT " .. fullName(object)
                    .. " | Action=" .. clean(object.ActionText, 100)
                    .. " | Object=" .. clean(object.ObjectText, 100)
                    .. " | Enabled=" .. clean(object.Enabled)
                    .. " | HoldDuration=" .. clean(object.HoldDuration)
                    .. " | MaxDistance=" .. clean(object.MaxActivationDistance)
                    .. " | ParentPos=" .. getPosition(object.Parent))
            end
        elseif object:IsA("ClickDetector") then
            worldInteractions = worldInteractions + 1
            if worldInteractions <= 1600 then
                addLine("CLICK_DETECTOR " .. fullName(object)
                    .. " | MaxDistance=" .. clean(object.MaxActivationDistance)
                    .. " | ParentPos=" .. getPosition(object.Parent))
            end
        end

        if index % 800 == 0 then
            status.Text = "Đang quét Prompt / ClickDetector... " .. index .. "/" .. #workspaceObjects
            renderPending(false)
            task.wait()
        end
    end
    addLine("WorldInteractionObjects=" .. worldInteractions
        .. (worldInteractions > 1600 and " [DETAILS CAPPED AT 1600]" or ""))

    local playerGui = player:FindFirstChildOfClass("PlayerGui")
    local guiCandidates = 0
    if playerGui then
        local descendants = safe(function()
            return playerGui:GetDescendants()
        end, {})
        for index, object in ipairs(descendants) do
            if object:IsA("TextButton") or object:IsA("ImageButton") then
                local buttonText = safe(function()
                    return object.Text
                end, "")
                local nameMatch = hasKeyword(object.Name, {
                    "quest", "accept", "talk", "interact", "mission",
                    "continue", "cancel", "complete", "next", "dialog"
                })
                local textMatch = hasKeyword(buttonText, {
                    "quest", "accept", "talk", "interact", "mission",
                    "continue", "cancel", "complete", "next", "nhiem vu"
                })
                if nameMatch or textMatch then
                    guiCandidates = guiCandidates + 1
                    if guiCandidates <= 700 then
                        addLine("GUI_INTERACTION_CANDIDATE " .. fullName(object)
                            .. " | Visible=" .. clean(object.Visible)
                            .. " | Text=" .. clean(buttonText, 220))
                    end
                end
            end
            if index % 700 == 0 then
                renderPending(false)
                task.wait()
            end
        end
    end
    addLine("GuiInteractionCandidates=" .. guiCandidates
        .. (guiCandidates > 700 and " [DETAILS CAPPED AT 700]" or ""))

    local remoteCandidates = 0
    local replicatedDescendants = safe(function()
        return ReplicatedStorage:GetDescendants()
    end, {})
    for index, object in ipairs(replicatedDescendants) do
        if object:IsA("RemoteEvent") or object:IsA("RemoteFunction") then
            remoteCandidates = remoteCandidates + 1
            if remoteCandidates <= 600 then
                addLine("REMOTE_REFERENCE_ONLY " .. fullName(object)
                    .. " | Class=" .. object.ClassName
                    .. " | FIRED_OR_INVOKED=NO")
            end
        end
        if index % 900 == 0 then
            renderPending(false)
            task.wait()
        end
    end
    addLine("RemoteReferences=" .. remoteCandidates
        .. (remoteCandidates > 600 and " [DETAILS CAPPED AT 600]" or ""))
    addLine("RemoteCalls=NONE; prompts/click detectors/buttons were inspected, never activated.")
    renderPending(true)
end

local function runScan()
    if scanning then
        return
    end

    scanning = true
    scanButton.Active = false
    scanButton.AutoButtonColor = false
    scanButton.BackgroundColor3 = Color3.fromRGB(75, 91, 82)
    scanButton.Text = "ĐANG QUÉT DATA..."
    status.Text = "Đang khởi tạo quét READ ONLY..."
    clearOutput()

    task.spawn(function()
        local scanStages = {
            { "Index Workspace", snapshotWorkspace },
            { "NPC / Quest Giver", scanNPCQuestGivers },
            { "Quest / Mission", scanQuestState },
            { "Enemy Spawn / Respawn", scanEnemySpawnRespawn },
            { "Interaction / Quest Flow", scanInteractionFlow }
        }

        for index, stage in ipairs(scanStages) do
            status.Text = "Đang quét " .. stage[1] .. " (" .. index .. "/" .. #scanStages .. ")..."
            local ok, err = pcall(stage[2])
            if not ok then
                addLine("[SCAN ERROR] " .. stage[1] .. " | " .. clean(err, 350))
                renderPending(true)
            end
            task.wait()
        end

        section("05 - SCAN SUMMARY / LIMITS")
        addLine("Mode=READ ONLY")
        addLine("RemoteCalls=NONE; PromptActivation=NONE; ClickActivation=NONE")
        addLine("CharacterMovement=NONE; Combat=NONE; QuestAcceptance=NONE")
        addLine("InventoryMutation=NONE; PlayerDataMutation=NONE")
        addLine("ClientVisibleOnly=true")
        addLine("WorkspaceIndexCapped=" .. tostring(workspaceWasCapped))
        addLine("OutputTruncated=" .. tostring(outputTruncated))
        addLine("This scan cannot expose server-only flags, hidden server scripts, exact respawn timers, or private quest rules.")
        renderPending(true)

        scanning = false
        scanButton.Active = true
        scanButton.AutoButtonColor = true
        scanButton.BackgroundColor3 = Color3.fromRGB(27, 132, 89)
        scanButton.Text = "QUÉT LẠI 4 NHÓM DATA"
        status.Text = "HOÀN TẤT • " .. #outputLines .. " dòng dữ liệu • Cuộn khung ở giữa để xem toàn bộ."
    end)
end

scanButton.Activated:Connect(runScan)

-- Drag the panel using the header; scrolling remains independent in the result area.
local dragging = false
local dragStartPosition
local panelStartPosition

header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStartPosition = input.Position
        panelStartPosition = main.Position

        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
            end
        end)
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if not dragging then
        return
    end

    local isMouseMove = input.UserInputType == Enum.UserInputType.MouseMovement
    local isTouchMove = input.UserInputType == Enum.UserInputType.Touch
    if isMouseMove or isTouchMove then
        local delta = input.Position - dragStartPosition
        main.Position = UDim2.new(
            panelStartPosition.X.Scale,
            panelStartPosition.X.Offset + delta.X,
            panelStartPosition.Y.Scale,
            panelStartPosition.Y.Offset + delta.Y
        )
    end
end)

addLine("SUPPLEMENTAL SCANNER READY")
addLine("1. Nhấn nút QUÉT DATA ở dưới.")
addLine("2. Dữ liệu sẽ hiện trực tiếp trong khung này.")
addLine("3. Vuốt lên/xuống trong khung để xem dữ liệu; kéo thanh tiêu đề để di chuyển cửa sổ.")
addLine("4. Không cần sao chép thủ công; hãy quay video toàn bộ kết quả sau khi quét xong.")
addLine("Target groups: NPC / Quest | Quest State | Enemy Spawn | Interaction Flow")
renderPending(true)
