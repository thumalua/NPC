--[[
    HRB Kaitun Draco - Island Secrets Diagnostic UI v2.3
    Read-only client diagnostics for Blox Fruits.
    This script NEVER fires RemoteEvents/RemoteFunctions and does not alter progress.
    Run as a standalone LocalPlayer client script through the executor.
]]

local SCRIPT_VERSION = "2.3"
local CLIPBOARD_CHUNK_SIZE = 2400
local COPY_COUNT_FILE = "HRB_IslandSecrets_CopyCount.txt"

-- Persistent copy counter. Executor file APIs survive game/script restarts;
-- the shared/_G fallback survives only while the executor environment remains alive.
local function readSavedCopyCount()
    if type(readfile) == "function" then
        local ok, value = pcall(function()
            if type(isfile) == "function" and not isfile(COPY_COUNT_FILE) then
                return "0"
            end
            return readfile(COPY_COUNT_FILE)
        end)
        if ok then
            local parsed = tonumber(tostring(value):match("%d+"))
            if parsed and parsed >= 0 then return math.floor(parsed) end
        end
    end

    local ok, value = pcall(function()
        if type(shared) == "table" then
            return shared.HRB_IslandSecrets_CopyCount
        end
        return _G.HRB_IslandSecrets_CopyCount
    end)
    if ok then
        local parsed = tonumber(value)
        if parsed and parsed >= 0 then return math.floor(parsed) end
    end
    return 0
end

local function saveCopyCount(value)
    local savedToFile = false
    if type(writefile) == "function" then
        savedToFile = pcall(function()
            writefile(COPY_COUNT_FILE, tostring(value))
        end)
    end

    -- Keep a session fallback for executors without filesystem support.
    pcall(function()
        if type(shared) == "table" then
            shared.HRB_IslandSecrets_CopyCount = value
        else
            _G.HRB_IslandSecrets_CopyCount = value
        end
    end)
    return savedToFile
end

local copyCount = readSavedCopyCount()
warn("[HRB Diagnostic v" .. SCRIPT_VERSION .. "] Boot started.")
local GUI_NAME = "HRB_IslandSecrets_Diagnostic"
local MAX_OUTPUT_LINES = 500
local MAX_GUI_TEXT_MATCHES = 55
local MAX_WORLD_MATCHES = 65
local MAX_PROMPT_MATCHES = 45
local MAX_REMOTE_MATCHES = 55
local MAX_VALUE_MATCHES = 55
local MAX_SCAN_PER_ROOT = 1800

local KEYWORDS = {
    "secret", "star", "island", "quest", "mission", "npc", "boss",
    "master", "finale", "progress", "level", "world", "map",
    "hasan", "gorilla", "chef", "yeti", "vice", "warden",
    "magma", "fishman", "lightning", "cyborg", "colosseum",
    "prison", "desert", "jungle", "frozen", "sky", "fountain",
    "pirate", "windmill", "snowman", "treasure", "rune", "flag",
    "bubble", "temple", "pipe", "sewer", "fruit"
}

local function safeCall(callback, fallback)
    local ok, result = pcall(callback)
    if ok then
        return result
    end
    return fallback
end

local function getService(name)
    return safeCall(function()
        return game:GetService(name)
    end, nil)
end

local function toLower(value)
    return string.lower(tostring(value or ""))
end

local function matchesKeyword(value)
    local text = toLower(value)
    for _, keyword in ipairs(KEYWORDS) do
        if string.find(text, keyword, 1, true) then
            return true
        end
    end
    return false
end

local function safeValue(object)
    return safeCall(function()
        if object:IsA("ValueBase") then
            return tostring(object.Value)
        end
        return ""
    end, "<unreadable>")
end

local Players = getService("Players")
if not Players then
    warn("[HRB Diagnostic v" .. SCRIPT_VERSION .. "] Cannot access Players service.")
    return
end

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    for _ = 1, 40 do
        task.wait(0.25)
        LocalPlayer = Players.LocalPlayer
        if LocalPlayer then
            break
        end
    end
end

if not LocalPlayer then
    warn("[HRB Diagnostic v" .. SCRIPT_VERSION .. "] LocalPlayer was not available after 10 seconds.")
    return
end
warn("[HRB Diagnostic v" .. SCRIPT_VERSION .. "] LocalPlayer ready: " .. tostring(LocalPlayer.Name))

local ReplicatedStorage = getService("ReplicatedStorage")
local Workspace = getService("Workspace")
local UserInputService = getService("UserInputService")
local CollectionService = getService("CollectionService")

-- Bounded traversal avoids allocating a huge GetDescendants() array on weak phones.
local function walkDescendants(root, maxNodes, callback)
    if not root then return 0 end
    local queue = {root}
    local cursor = 1
    local visited = 0

    while cursor <= #queue and visited < maxNodes do
        local parent = queue[cursor]
        cursor = cursor + 1
        local children = safeCall(function() return parent:GetChildren() end, {})

        for _, child in ipairs(children) do
            visited = visited + 1
            local keepGoing = callback(child, visited)
            if keepGoing == false then
                return visited
            end
            if visited < maxNodes then
                queue[#queue + 1] = child
            end
            if visited % 250 == 0 then
                task.wait()
            end
            if visited >= maxNodes then
                break
            end
        end
    end

    return visited
end

local function getLevel()
    local leaderstats = safeCall(function() return LocalPlayer:FindFirstChild("leaderstats") end, nil)
    local data = safeCall(function() return LocalPlayer:FindFirstChild("Data") end, nil)

    if leaderstats then
        local children = safeCall(function() return leaderstats:GetChildren() end, {})
        for _, item in ipairs(children) do
            local itemName = toLower(item.Name)
            if itemName == "level" or itemName == "lvl" then
                return safeValue(item)
            end
        end
    end

    if data then
        local children = safeCall(function() return data:GetChildren() end, {})
        for _, item in ipairs(children) do
            local itemName = toLower(item.Name)
            if itemName == "level" or itemName == "lvl" then
                return safeValue(item)
            end
        end

        local foundLevel = nil
        walkDescendants(data, 1000, function(item)
            local itemName = toLower(item.Name)
            if itemName == "level" or itemName == "lvl" then
                foundLevel = safeValue(item)
                return false
            end
        end)
        if foundLevel then return foundLevel end
    end

    return "Not found in replicated client values"
end

local function getSea()
    local placeId = safeCall(function() return game.PlaceId end, 0)
    if placeId == 2753915549 then return "First Sea" end
    if placeId == 4442272183 then return "Second Sea" end
    if placeId == 7449423635 then return "Third Sea" end
    return "Unknown PlaceId"
end

-- Remove duplicate GUI from prior execution.
local oldParents = {}
local coreGui = getService("CoreGui")
local oldPlayerGui = safeCall(function()
    return LocalPlayer:FindFirstChildOfClass("PlayerGui")
end, nil)
if not oldPlayerGui then
    oldPlayerGui = safeCall(function() return LocalPlayer:WaitForChild("PlayerGui", 8) end, nil)
end
local hiddenGuiForCleanup = nil
if type(gethui) == "function" then
    hiddenGuiForCleanup = safeCall(function() return gethui() end, nil)
end
if hiddenGuiForCleanup then table.insert(oldParents, hiddenGuiForCleanup) end
if oldPlayerGui then table.insert(oldParents, oldPlayerGui) end
if coreGui then table.insert(oldParents, coreGui) end

for _, parent in ipairs(oldParents) do
    safeCall(function()
        local old = parent:FindFirstChild(GUI_NAME)
        if old then old:Destroy() end
    end)
end

local gui = Instance.new("ScreenGui")
gui.Name = GUI_NAME
gui.ResetOnSpawn = false
safeCall(function() gui.IgnoreGuiInset = true end)
safeCall(function() gui.DisplayOrder = 100000 end)
safeCall(function() gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling end)

-- PlayerGui is the primary supported display container for ScreenGui.
-- Executor-specific containers are fallback options only.
local parentsToTry = {}
if oldPlayerGui then table.insert(parentsToTry, oldPlayerGui) end
if hiddenGuiForCleanup then table.insert(parentsToTry, hiddenGuiForCleanup) end
if coreGui then table.insert(parentsToTry, coreGui) end

local guiParented = false
local parentName = "none"
for _, candidate in ipairs(parentsToTry) do
    local ok = pcall(function()
        gui.Parent = candidate
    end)
    if ok then
        guiParented = true
        parentName = candidate.Name or "GUI container"
        break
    end
end

if not guiParented then
    warn("[HRB Diagnostic v" .. SCRIPT_VERSION .. "] Could not parent ScreenGui to gethui, PlayerGui, or CoreGui.")
    return
end
warn("[HRB Diagnostic v" .. SCRIPT_VERSION .. "] GUI parented to " .. tostring(parentName))

local function make(className, parent, properties)
    local object = Instance.new(className)
    for property, value in pairs(properties or {}) do
        safeCall(function()
            object[property] = value
        end)
    end
    object.Parent = parent
    return object
end

local main = make("Frame", gui, {
    Name = "Main",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.new(0.94, 0, 0.78, 0),
    BackgroundColor3 = Color3.fromRGB(20, 24, 30),
    BorderSizePixel = 0,
    Active = true,
    ClipsDescendants = true
})
make("UICorner", main, {CornerRadius = UDim.new(0, 10)})
make("UIStroke", main, {
    Color = Color3.fromRGB(70, 110, 95),
    Thickness = 1
})

local titleBar = make("Frame", main, {
    Name = "TitleBar",
    Size = UDim2.new(1, 0, 0, 42),
    BackgroundColor3 = Color3.fromRGB(29, 38, 43),
    BorderSizePixel = 0,
    Active = true
})

make("TextLabel", titleBar, {
    Name = "Title",
    Size = UDim2.new(1, -58, 1, 0),
    Position = UDim2.new(0, 12, 0, 0),
    BackgroundTransparency = 1,
    Text = "HRB  |  ISLAND SECRETS SCAN  v" .. SCRIPT_VERSION,
    TextColor3 = Color3.fromRGB(105, 225, 155),
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left
})

local closeButton = make("TextButton", titleBar, {
    Name = "Close",
    Size = UDim2.new(0, 34, 0, 30),
    Position = UDim2.new(1, -40, 0, 6),
    Text = "X",
    TextColor3 = Color3.new(1, 1, 1),
    BackgroundColor3 = Color3.fromRGB(145, 55, 55),
    Font = Enum.Font.GothamBold,
    TextSize = 14,
    AutoButtonColor = true
})
make("UICorner", closeButton, {CornerRadius = UDim.new(0, 6)})

local status = make("TextLabel", main, {
    Name = "Status",
    Size = UDim2.new(1, -20, 0, 26),
    Position = UDim2.new(0, 10, 0, 46),
    BackgroundTransparency = 1,
    Text = "Giao diện đã tạo. Đang chuẩn bị quét...",
    TextColor3 = Color3.fromRGB(235, 205, 110),
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd
})

local output = make("TextBox", main, {
    Name = "Results",
    Size = UDim2.new(1, -20, 1, -132),
    Position = UDim2.new(0, 10, 0, 76),
    BackgroundColor3 = Color3.fromRGB(10, 13, 18),
    TextColor3 = Color3.fromRGB(225, 230, 235),
    PlaceholderColor3 = Color3.fromRGB(150, 150, 150),
    Font = Enum.Font.Code,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    ClearTextOnFocus = false,
    MultiLine = true,
    TextWrapped = true,
    TextEditable = false,
    Text = "HRB Diagnostic v" .. SCRIPT_VERSION .. "\nGUI parent: " .. parentName .. "\n\nScanning will start automatically..."
})
make("UICorner", output, {CornerRadius = UDim.new(0, 6)})

local scanButton = make("TextButton", main, {
    Name = "Scan",
    Size = UDim2.new(0.48, -5, 0, 38),
    Position = UDim2.new(0, 10, 1, -48),
    Text = "SCAN AGAIN",
    BackgroundColor3 = Color3.fromRGB(35, 125, 85),
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 12
})
make("UICorner", scanButton, {CornerRadius = UDim.new(0, 6)})

local copyButton = make("TextButton", main, {
    Name = "Copy",
    Size = UDim2.new(0.48, -5, 0, 38),
    Position = UDim2.new(0.52, 0, 1, -48),
    Text = "COPY PART 1/1",
    BackgroundColor3 = Color3.fromRGB(45, 90, 150),
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 12
})
make("UICorner", copyButton, {CornerRadius = UDim.new(0, 6)})

local closed = false
local scanning = false
local lastResults = ""
local currentPart = 1
local totalParts = 1
local connections = {}

local function keepConnection(connection)
    table.insert(connections, connection)
    return connection
end

local function closeGui()
    if closed then return end
    closed = true
    for _, connection in ipairs(connections) do
        safeCall(function() connection:Disconnect() end)
    end
    safeCall(function() gui:Destroy() end)
end

keepConnection(closeButton.Activated:Connect(closeGui))

-- Drag only from the title bar so buttons remain easy to tap on mobile.
if UserInputService then
    local dragging = false
    local dragInput = nil
    local dragStart = nil
    local startPosition = nil

    keepConnection(titleBar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPosition = main.Position
            keepConnection(input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end))
        end
    end))

    keepConnection(titleBar.InputChanged:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            dragInput = input
        end
    end))

    keepConnection(UserInputService.InputChanged:Connect(function(input)
        if dragging and input == dragInput and dragStart and startPosition then
            local delta = input.Position - dragStart
            main.Position = UDim2.new(
                startPosition.X.Scale, startPosition.X.Offset + delta.X,
                startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
            )
        end
    end))
end

local function scanGame()
    local lines = {}
    local function add(value)
        if #lines < MAX_OUTPUT_LINES then
            table.insert(lines, tostring(value))
        end
    end

    add("=== HRB ISLAND SECRETS DIAGNOSTIC v" .. SCRIPT_VERSION .. " ===")
    add("GUI parent: " .. parentName)
    add("Player: " .. tostring(LocalPlayer.Name))
    add("UserId: " .. tostring(LocalPlayer.UserId))
    add("Level: " .. getLevel())
    add("PlaceId: " .. tostring(safeCall(function() return game.PlaceId end, "?")))
    add("Sea: " .. getSea())
    add("JobId: " .. tostring(safeCall(function() return game.JobId end, "?")))
    add("Character loaded: " .. tostring(LocalPlayer.Character ~= nil))
    add("")

    add("--- PLAYER DATA VALUES ---")
    local data = safeCall(function() return LocalPlayer:FindFirstChild("Data") end, nil)
    local dataCount = 0
    if data then
        local children = safeCall(function() return data:GetChildren() end, {})
        table.sort(children, function(a, b) return a.Name < b.Name end)
        for _, item in ipairs(children) do
            if item:IsA("ValueBase") then
                add("DATA " .. item.Name .. " = " .. safeValue(item))
                dataCount = dataCount + 1
                if dataCount >= MAX_VALUE_MATCHES then break end
            else
                add("DATA NODE " .. item.Name .. " [" .. item.ClassName .. "]")
            end
        end
    end
    if dataCount == 0 then add("No direct ValueBase children found in Player.Data.") end

    local attributes = safeCall(function() return LocalPlayer:GetAttributes() end, {})
    local attributeCount = 0
    for name, value in pairs(attributes) do
        add("PLAYER ATTRIBUTE " .. tostring(name) .. " = " .. tostring(value))
        attributeCount = attributeCount + 1
        if attributeCount >= 25 then break end
    end

    add("")
    add("--- ACTIVE GUI TEXT / QUEST HINTS ---")
    local playerGui = safeCall(function() return LocalPlayer:FindFirstChildOfClass("PlayerGui") end, nil)
    local guiCount = 0
    if playerGui then
        walkDescendants(playerGui, 5000, function(object)
            if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
                local textValue = safeCall(function() return object.Text end, "")
                local hierarchy = safeCall(function() return object:GetFullName() end, object.Name)
                if textValue ~= "" and matchesKeyword(textValue .. " " .. hierarchy) then
                    local visible = safeCall(function() return object.Visible end, false)
                    add("GUI [visible=" .. tostring(visible) .. "] " .. object:GetFullName() .. " = " .. string.sub(textValue, 1, 140))
                    guiCount = guiCount + 1
                    if guiCount >= MAX_GUI_TEXT_MATCHES then return false end
                end
            end
            return true
        end)
    else
        add("PlayerGui not found.")
    end
    if guiCount == 0 then add("No matching quest/secret text found in PlayerGui.") end

    add("")
    add("--- WORKSPACE ROOTS ---")
    local rootsToScan = {}
    if Workspace then
        local rootByName = {}
        local children = safeCall(function() return Workspace:GetChildren() end, {})
        table.sort(children, function(a, b) return a.Name < b.Name end)
        for _, child in ipairs(children) do
            add("ROOT: " .. child.Name .. " [" .. child.ClassName .. "]")
            local name = toLower(child.Name)
            if name == "map" or name == "npcs" or name == "npc" or name == "enemies"
                or name == "characters" or name == "boats" or name == "islands" then
                rootByName[name] = child
            end
        end
        -- Scan the map first; it is the most relevant container for Island Secret objects.
        local rootOrder = {"map", "npcs", "npc", "enemies", "characters", "islands", "boats"}
        for _, name in ipairs(rootOrder) do
            if rootByName[name] then
                table.insert(rootsToScan, rootByName[name])
            end
        end
    else
        add("Workspace service unavailable.")
    end

    add("")
    add("--- NPC / SECRET / INTERACTIVE OBJECTS ---")
    local worldCount = 0
    local promptCount = 0
    for _, root in ipairs(rootsToScan) do
        walkDescendants(root, MAX_SCAN_PER_ROOT, function(object)
            if object:IsA("Model") and matchesKeyword(object.Name) and worldCount < MAX_WORLD_MATCHES then
                local position = safeCall(function()
                    local part = object:FindFirstChild("HumanoidRootPart") or object.PrimaryPart
                    if part then return tostring(part.Position) end
                    return "position unavailable"
                end, "position read failed")
                add("MODEL: " .. object:GetFullName() .. " | " .. position)
                worldCount = worldCount + 1
            elseif object:IsA("ProximityPrompt") then
                local parentNameText = safeCall(function() return object.Parent:GetFullName() end, "unknown parent")
                local promptText = tostring(safeCall(function() return object.ActionText end, ""))
                    .. " / " .. tostring(safeCall(function() return object.ObjectText end, ""))
                if matchesKeyword(parentNameText .. " " .. promptText) and promptCount < MAX_PROMPT_MATCHES then
                    add("PROMPT: " .. parentNameText .. " | " .. promptText)
                    promptCount = promptCount + 1
                end
            elseif object:IsA("ClickDetector") then
                local parentNameText = safeCall(function() return object.Parent:GetFullName() end, "unknown parent")
                if matchesKeyword(parentNameText) and promptCount < MAX_PROMPT_MATCHES then
                    add("CLICK: " .. parentNameText)
                    promptCount = promptCount + 1
                end
            end
            return true
        end)
    end
    if worldCount == 0 then add("No matching models found in selected Workspace folders.") end
    if promptCount == 0 then add("No matching ProximityPrompt/ClickDetector found in selected folders.") end

    add("")
    add("--- REPLICATED REMOTE NAMES (NEVER INVOKED) ---")
    local remoteCount = 0
    if ReplicatedStorage then
        walkDescendants(ReplicatedStorage, 6500, function(object)
            if object:IsA("RemoteEvent") or object:IsA("RemoteFunction") then
                add(object.ClassName .. ": " .. object:GetFullName())
                remoteCount = remoteCount + 1
                if remoteCount >= MAX_REMOTE_MATCHES then return false end
            end
            return true
        end)
    else
        add("ReplicatedStorage service unavailable.")
    end
    if remoteCount == 0 then add("No RemoteEvent/RemoteFunction was found under ReplicatedStorage.") end

    add("")
    add("--- COLLECTION TAGS (IF EXPOSED) ---")
    local tagCount = 0
    if CollectionService then
        local tags = safeCall(function() return CollectionService:GetAllTags() end, {})
        table.sort(tags)
        for _, tag in ipairs(tags) do
            if matchesKeyword(tag) then
                add("TAG: " .. tostring(tag))
                tagCount = tagCount + 1
                if tagCount >= 35 then break end
            end
        end
    end
    if tagCount == 0 then add("No matching tags exposed to this client.") end

    add("")
    add("--- CHARACTER ATTRIBUTES / VALUE OBJECTS ---")
    local character = LocalPlayer.Character
    if character then
        local charAttributes = safeCall(function() return character:GetAttributes() end, {})
        local charAttrCount = 0
        for name, value in pairs(charAttributes) do
            add("CHAR ATTRIBUTE " .. tostring(name) .. " = " .. tostring(value))
            charAttrCount = charAttrCount + 1
            if charAttrCount >= 20 then break end
        end
        local charValueCount = 0
        walkDescendants(character, 1200, function(object)
            if object:IsA("ValueBase") and matchesKeyword(object.Name) then
                add("CHAR VALUE " .. object:GetFullName() .. " = " .. safeValue(object))
                charValueCount = charValueCount + 1
                if charValueCount >= 20 then return false end
            end
            return true
        end)
        if charAttrCount == 0 and charValueCount == 0 then
            add("No matching character attributes or values found.")
        end
    else
        add("Character is not currently loaded.")
    end

    add("")
    add("--- IMPORTANT LIMITS ---")
    add("This reads only client-replicated data and visible UI/object names.")
    add("It cannot reveal hidden server-only flags or unreplicated Island Secret state.")
    add("No remote was fired; no quest, combat, movement, or inventory action was performed.")
    add("Send the complete COPY RESULTS output for analysis.")
    add("=== END DIAGNOSTIC ===")

    return table.concat(lines, "\n")
end

local function runScan()
    if closed or scanning then return end
    scanning = true
    scanButton.Text = "SCANNING..."
    scanButton.Active = false
    status.Text = "Đang quét dữ liệu client; có thể mất vài giây..."

    task.spawn(function()
        local ok, result = pcall(scanGame)
        if closed then return end
        if ok then
            lastResults = result
            currentPart = 1
            totalParts = math.max(1, math.ceil(#lastResults / CLIPBOARD_CHUNK_SIZE))
            copyButton.Text = "COPY PART 1/" .. tostring(totalParts)
            output.Text = result
            status.Text = "Quét xong • " .. tostring(#result) .. " ký tự • " .. tostring(totalParts) .. " phần • Đã sao chép: " .. tostring(copyCount)
        else
            local errorText = tostring(result)
            lastResults = "HRB DIAGNOSTIC SCAN ERROR\n" .. errorText
            output.Text = lastResults
            status.Text = "Lỗi khi quét: " .. string.sub(errorText, 1, 65) .. " • Đã sao chép: " .. tostring(copyCount)
            warn("[HRB Diagnostic] Scan failed: " .. errorText)
        end
        scanning = false
        if not closed then
            scanButton.Text = "SCAN AGAIN"
            scanButton.Active = true
        end
    end)
end

keepConnection(scanButton.Activated:Connect(runScan))
keepConnection(copyButton.Activated:Connect(function()
    if lastResults == "" then
        status.Text = "Chưa có kết quả. Hãy bấm SCAN AGAIN."
        return
    end

    -- Count every deliberate COPY PART button press and save immediately.
    copyCount = copyCount + 1
    local fileSaved = saveCopyCount(copyCount)

    totalParts = math.max(1, math.ceil(#lastResults / CLIPBOARD_CHUNK_SIZE))
    if currentPart > totalParts then currentPart = 1 end

    local firstChar = (currentPart - 1) * CLIPBOARD_CHUNK_SIZE + 1
    local lastChar = math.min(currentPart * CLIPBOARD_CHUNK_SIZE, #lastResults)
    local partText = string.sub(lastResults, firstChar, lastChar)

    local clipboardFunction = nil
    if type(setclipboard) == "function" then
        clipboardFunction = setclipboard
    elseif type(toclipboard) == "function" then
        clipboardFunction = toclipboard
    elseif type(syn) == "table" and type(syn.write_clipboard) == "function" then
        clipboardFunction = syn.write_clipboard
    end

    if clipboardFunction then
        local ok = pcall(function()
            clipboardFunction(partText)
        end)
        if ok then
            status.Text = "Đã copy phần " .. tostring(currentPart) .. "/" .. tostring(totalParts)
                .. " • Tổng lượt: " .. tostring(copyCount)
                .. (fileSaved and " • Đã lưu trên máy" or " • Chỉ lưu phiên Executor")
                .. " • Dán rồi bấm tiếp."
        else
            output.Text = partText
            safeCall(function() output:CaptureFocus() end)
            status.Text = "Clipboard lỗi • Lượt bấm: " .. tostring(copyCount)
                .. (fileSaved and " • Đã lưu trên máy" or " • Chỉ lưu phiên Executor")
                .. " • Đang hiện phần " .. tostring(currentPart) .. "/" .. tostring(totalParts) .. "."
        end
    else
        output.Text = partText
        safeCall(function() output:CaptureFocus() end)
        status.Text = "Lượt bấm: " .. tostring(copyCount)
            .. (fileSaved and " • Đã lưu trên máy" or " • Chỉ lưu phiên Executor")
            .. " • Đang hiện phần " .. tostring(currentPart) .. "/" .. tostring(totalParts)
            .. " • Chạm giữ ô chữ để sao chép."
    end

    currentPart = currentPart + 1
    if currentPart > totalParts then currentPart = 1 end
    copyButton.Text = "COPY PART " .. tostring(currentPart) .. "/" .. tostring(totalParts)
end))

status.Text = "Giao diện đã tạo • Parent: " .. parentName .. " • Tổng lượt sao chép: " .. tostring(copyCount)
lastResults = "HRB Diagnostic v" .. SCRIPT_VERSION
    .. "\nGUI successfully created. Parent: " .. parentName
    .. "\nSaved copy count: " .. tostring(copyCount) .. "\nPress SCAN AGAIN to collect client diagnostics."
output.Text = lastResults

-- First scan starts automatically after the GUI has been created.
task.delay(0.6, runScan)
