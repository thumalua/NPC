--[[
KAITUN DRACO - AUTO LEVEL FULL READ-ONLY SCANNER v2
Purpose: one-pass collection of client-visible diagnostics with an on-screen copy panel.
Safety: READ ONLY. No remote calls, no movement, no combat, no quest acceptance,
no equip/unequip, no inventory/data mutation.

How to use:
1) Run once in the target server.
2) Press SCAN ONCE.
3) Wait until scan completes; the panel shows ONE COPY NEXT button.
4) Press it once, paste the copied part into chat, then press it again for the next part.
5) The counter advances 1, 2, 3...; each click copies a different consecutive chunk.
   Do not mix outputs from different scans.

This reads client-visible/client-replicated instances only. It cannot reveal server-only
state, hidden server code, or authoritative remote argument schemas. Caps are intentional
for weak phones; report includes truncation/cap notices.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
local LocalPlayer = Players.LocalPlayer

local ENV = _G
pcall(function() if type(getgenv) == "function" then ENV = getgenv() end end)

local PREFIX = "[KDRO-SCAN] "
local MAX_CHUNK = 2600 -- conservative phone clipboard size
local MAX_WALK = 1800
local MAX_MODELS = 350
local MAX_TEXT = 500
local MAX_TAGS = 180
local MAX_REMOTE_NAMES = 500
local MAX_VALUE_ITEMS = 600
local reportLines, chunks = {}, {}
local scanned = false
local scanning = false
local nextChunkIndex = 1

local function safe(fn, fallback)
    local ok, value = pcall(fn)
    if ok then return value end
    return fallback
end

local function clean(v)
    local s = tostring(v)
    s = s:gsub("\r", " "):gsub("\n", " "):gsub("\t", " ")
    if #s > 420 then s = s:sub(1, 417) .. "..." end
    return s
end

local function add(s)
    reportLines[#reportLines + 1] = clean(s)
end

local function section(name)
    add("")
    add("================ " .. name .. " ================")
end

local function fullName(obj)
    return safe(function() return obj:GetFullName() end, obj.Name)
end

local function valueText(obj)
    return safe(function()
        if obj:IsA("StringValue") then return obj.Value end
        if obj:IsA("NumberValue") or obj:IsA("IntValue") or obj:IsA("BoolValue") then return obj.Value end
        if obj:IsA("Vector3Value") then return obj.Value end
        if obj:IsA("CFrameValue") then return obj.Value end
        if obj:IsA("Color3Value") then return obj.Value end
        if obj:IsA("ObjectValue") then return obj.Value and fullName(obj.Value) or "nil" end
        return nil
    end, nil)
end

local function attrs(obj)
    local out = {}
    safe(function()
        for k, v in pairs(obj:GetAttributes()) do
            out[#out + 1] = clean(k) .. "=" .. clean(v)
        end
    end)
    table.sort(out)
    return #out > 0 and table.concat(out, "; ") or "(none)"
end

local function posOf(obj)
    return safe(function()
        if obj:IsA("BasePart") then return tostring(obj.Position) end
        if obj:IsA("Model") then
            local p = obj.PrimaryPart or obj:FindFirstChild("HumanoidRootPart") or obj:FindFirstChildWhichIsA("BasePart")
            if p then return tostring(p.Position) end
        end
        return "position unavailable"
    end, "position error")
end

local function addValues(root, cap)
    if not root then add("Root unavailable") return end
    local count = 0
    local descendants = safe(function() return root:GetDescendants() end, {})
    for _, obj in ipairs(descendants) do
        if count >= (cap or MAX_VALUE_ITEMS) then add("[CAP] Value scan stopped at " .. tostring(cap or MAX_VALUE_ITEMS)); break end
        if obj:IsA("ValueBase") then
            count = count + 1
            add(fullName(obj) .. " = " .. clean(valueText(obj)))
        end
    end
    add("ValueObjects=" .. count)
end

local function addDirectValues(root, cap)
    if not root then return end
    local count = 0
    for _, obj in ipairs(safe(function() return root:GetChildren() end, {})) do
        if count >= (cap or 250) then add("[CAP] Direct values capped"); break end
        if obj:IsA("ValueBase") then
            count = count + 1
            add(fullName(obj) .. " = " .. clean(valueText(obj)))
        end
    end
end

local function walk(root, cap, callback)
    if not root then return 0 end
    local queue, head, count = {root}, 1, 0
    while head <= #queue and count < (cap or MAX_WALK) do
        local obj = queue[head]; head = head + 1
        count = count + 1
        callback(obj)
        if count % 200 == 0 then task.wait() end
        local children = safe(function() return obj:GetChildren() end, {})
        for _, child in ipairs(children) do
            if #queue < (cap or MAX_WALK) + 1 then queue[#queue + 1] = child end
        end
    end
    if head <= #queue then add("[CAP] Tree walk reached " .. tostring(cap or MAX_WALK) .. " objects under " .. fullName(root)) end
    return count
end

local function scanPlayer()
    section("01 - SESSION / PLAYER")
    add("ScanTime=" .. os.date("!%Y-%m-%dT%H:%M:%SZ"))
    add("Player=" .. clean(LocalPlayer and LocalPlayer.Name))
    add("UserId=" .. clean(LocalPlayer and LocalPlayer.UserId))
    add("DisplayName=" .. clean(LocalPlayer and LocalPlayer.DisplayName))
    add("PlaceId=" .. clean(game.PlaceId))
    add("GameId=" .. clean(game.GameId))
    add("JobId=" .. clean(game.JobId))
    add("CreatorId=" .. clean(game.CreatorId))
    add("PlaceVersion=" .. clean(game.PlaceVersion))
    add("PlayersInServer=" .. #Players:GetPlayers())
    add("PlayerAttributes=" .. attrs(LocalPlayer))
    local data = LocalPlayer:FindFirstChild("Data")
    add("DataFolder=" .. (data and fullName(data) or "missing"))
    -- addValues already includes direct and nested ValueObjects; do not scan twice.
    if data then addValues(data, 600) end
end

local function scanCharacter()
    section("02 - CHARACTER / HUMANOID / STATE")
    local char = LocalPlayer.Character
    add("Character=" .. (char and fullName(char) or "nil"))
    if not char then return end
    add("CharacterAttributes=" .. attrs(char))
    add("CharacterPosition=" .. posOf(char))
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum then
        add("HumanoidHealth=" .. clean(hum.Health) .. "/" .. clean(hum.MaxHealth))
        add("WalkSpeed=" .. clean(hum.WalkSpeed) .. "; JumpPower=" .. clean(hum.JumpPower) .. "; JumpHeight=" .. clean(hum.JumpHeight))
        add("RigType=" .. clean(hum.RigType) .. "; State=" .. clean(safe(function() return hum:GetState() end, "unknown")))
        add("PlatformStand=" .. clean(hum.PlatformStand) .. "; Sit=" .. clean(hum.Sit) .. "; AutoRotate=" .. clean(hum.AutoRotate))
    else add("Humanoid=missing") end
    -- Tool inventory is listed once in section 03.
    addValues(char, 300)
end

local function scanTools()
    section("03 - BACKPACK / TOOLS")
    local backpack = LocalPlayer:FindFirstChildOfClass("Backpack")
    add("Backpack=" .. (backpack and fullName(backpack) or "missing"))
    local function listTools(root, label)
        if not root then return end
        for _, obj in ipairs(root:GetChildren()) do
            if obj:IsA("Tool") then
                add(label .. ": " .. obj.Name .. " | ToolTip=" .. clean(obj.ToolTip) .. " | RequiresHandle=" .. clean(obj.RequiresHandle) .. " | attrs=" .. attrs(obj))
                addValues(obj, 100)
            end
        end
    end
    listTools(backpack, "BackpackTool")
    listTools(LocalPlayer.Character, "CharacterTool")
end

local function scanGui()
    section("04 - PLAYER GUI / QUEST / LEVEL TEXT")
    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if not pg then add("PlayerGui missing"); return end
    local guiCount, textCount = 0, 0
    for _, sg in ipairs(pg:GetChildren()) do
        if sg:IsA("ScreenGui") then
            guiCount = guiCount + 1
            add("ScreenGui=" .. sg.Name .. " Enabled=" .. clean(sg.Enabled) .. " DisplayOrder=" .. clean(sg.DisplayOrder))
        end
    end
    add("ScreenGuiCount=" .. guiCount)
    local keywords = {"quest","level","cấp","exp","mastery","boss","island","sea","race","draco","dojo","belt","dragon","levi","prehistoric","egg","gear","altar","trial","event","objective","progress","skill","upgrade","awakening","fruit","sword","gun","melee","defense"}
    walk(pg, 7000, function(obj)
        if (obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox")) and textCount < MAX_TEXT then
            local t = safe(function() return obj.Text end, "")
            local low = string.lower(tostring(t))
            local match = false
            for _, key in ipairs(keywords) do if string.find(low, key, 1, true) then match = true break end end
            if match and #tostring(t) > 0 then
                textCount = textCount + 1
                add("GUI_TEXT " .. fullName(obj) .. " | Visible=" .. clean(obj.Visible) .. " | Text=" .. clean(t))
            end
        end
    end)
    add("MatchedGuiText=" .. textCount .. (textCount >= MAX_TEXT and " [CAP]" or ""))
end

local function scanWorldActors()
    section("05 - NPC / ENEMY / BOSS MODELS")
    local roots = {Workspace:FindFirstChild("NPCs"), Workspace:FindFirstChild("Enemies")}
    local seen, modelCount = {}, 0
    for _, root in ipairs(roots) do
        if root then
            add("ActorRoot=" .. fullName(root))
            walk(root, 12000, function(obj)
                if obj:IsA("Model") and not seen[obj] and modelCount < MAX_MODELS then
                    seen[obj] = true; modelCount = modelCount + 1
                    local hum = obj:FindFirstChildOfClass("Humanoid")
                    local hp = hum and (clean(hum.Health) .. "/" .. clean(hum.MaxHealth)) or "no humanoid"
                    add("MODEL " .. fullName(obj) .. " | pos=" .. posOf(obj) .. " | HP=" .. hp .. " | attrs=" .. attrs(obj))
                    -- Prompts/click detectors are collected once globally in section 10.
                end
            end)
        else add("ActorRoot missing (expected NPCs/Enemies)") end
    end
    add("UniqueActorModels=" .. modelCount .. (modelCount >= MAX_MODELS and " [CAP]" or ""))
end

local function scanMap()
    section("06 - MAP / ISLAND / LOCATION OBJECTS")
    local map = Workspace:FindFirstChild("Map")
    add("MapRoot=" .. (map and fullName(map) or "missing"))
    if not map then return end
    local keys = {"island","village","town","sea","temple","dojo","castle","fountain","desert","jungle","sky","magma","prison","underwater","frozen","port","harbor","ship","boat","spawn","altar","trial","dragon","prehistoric","volcano","tiki","hydra","greattree","castle","mansion","factory","colosseum","graveyard","snow","cake","chocolate","haunted","castle","dungeon"}
    local found = 0
    walk(map, 16000, function(obj)
        if found >= 900 then return end
        if obj:IsA("Model") or obj:IsA("BasePart") then
            local low = string.lower(obj.Name)
            for _, key in ipairs(keys) do
                if string.find(low, key, 1, true) then
                    found = found + 1
                    add("MAP_OBJECT " .. fullName(obj) .. " | class=" .. obj.ClassName .. " | pos=" .. posOf(obj) .. " | attrs=" .. attrs(obj))
                    break
                end
            end
        end
    end)
    add("MatchedMapObjects=" .. found .. (found >= 900 and " [CAP]" or ""))
end

local function scanReplicated()
    section("07 - REPLICATED STORAGE OBJECTS / MODULE NAMES")
    local keys = {"quest","level","enemy","npc","mob","boss","island","spawn","sea","race","draco","dojo","belt","dragon","levi","prehistoric","egg","gear","fruit","sword","style","mastery","upgrade","event","teleport","location","skill","ability","trial","awakening","data"}
    local count = 0
    walk(ReplicatedStorage, 14000, function(obj)
        if count >= 1100 then return end
        local low = string.lower(obj.Name)
        for _, key in ipairs(keys) do
            if string.find(low, key, 1, true) then
                count = count + 1
                add("REPLICATED " .. fullName(obj) .. " | class=" .. obj.ClassName .. " | attrs=" .. attrs(obj))
                break
            end
        end
    end)
    add("MatchedReplicatedObjects=" .. count .. (count >= 1100 and " [CAP]" or ""))
end

local function scanRemotes()
    section("08 - REMOTE NAMES ONLY (NEVER INVOKED)")
    local count, seen = 0, {}
    local function inspect(root)
        if not root then return end
        walk(root, 16000, function(obj)
            if (obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") or obj.ClassName == "UnreliableRemoteEvent") and not seen[obj] then
                seen[obj] = true; count = count + 1
                if count <= MAX_REMOTE_NAMES then add("REMOTE_NAME " .. fullName(obj) .. " | class=" .. obj.ClassName) end
            end
        end)
    end
    inspect(ReplicatedStorage); inspect(Workspace)
    add("RemoteNamesFound=" .. count .. (count > MAX_REMOTE_NAMES and " [OUTPUT CAP]" or ""))
    add("IMPORTANT: No remote was fired or invoked; argument schemas are not inferred.")
end

local function scanTags()
    section("09 - COLLECTION SERVICE TAGS")
    local tags = safe(function() return CollectionService:GetAllTags() end, {})
    table.sort(tags)
    local total = #tags
    for i, tag in ipairs(tags) do
        if i > MAX_TAGS then add("[CAP] Tags limited to " .. MAX_TAGS); break end
        local instances = safe(function() return CollectionService:GetTagged(tag) end, {})
        add("TAG " .. clean(tag) .. " | count=" .. #instances)
        for j = 1, math.min(#instances, 8) do add("  INSTANCE " .. fullName(instances[j]) .. " | class=" .. instances[j].ClassName .. " | pos=" .. posOf(instances[j])) end
    end
    add("TotalTagTypes=" .. total)
end

local function scanPromptsWide()
    section("10 - INTERACTION OBJECTS / PROMPTS / CLICK DETECTORS")
    local found, cap = 0, 700
    walk(Workspace, 26000, function(obj)
        if found >= cap then return end
        if obj:IsA("ProximityPrompt") then
            found = found + 1
            add("PROMPT " .. fullName(obj) .. " | Action=" .. clean(obj.ActionText) .. " | Object=" .. clean(obj.ObjectText) .. " | Enabled=" .. clean(obj.Enabled) .. " | Hold=" .. clean(obj.HoldDuration) .. " | Distance=" .. clean(obj.MaxActivationDistance))
        elseif obj:IsA("ClickDetector") then
            found = found + 1
            add("CLICK " .. fullName(obj) .. " | Distance=" .. clean(obj.MaxActivationDistance))
        end
    end)
    add("InteractionObjects=" .. found .. (found >= cap and " [CAP]" or ""))
end

local function scanOtherPlayers()
    section("11 - OTHER PLAYER PRESENCE (PUBLIC CLIENT VIEW)")
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local ch = plr.Character
            local hum = ch and ch:FindFirstChildOfClass("Humanoid")
            add("PLAYER " .. plr.Name .. " UserId=" .. plr.UserId .. " Team=" .. clean(plr.Team and plr.Team.Name or "nil") .. " Character=" .. clean(ch and ch.Name or "nil") .. " HP=" .. clean(hum and hum.Health or "nil") .. " Pos=" .. clean(ch and posOf(ch) or "nil"))
        end
    end
end

local function splitReport()
    chunks = {}
    local current = ""
    for _, line in ipairs(reportLines) do
        local candidate = current == "" and line or (current .. "\n" .. line)
        if #candidate > MAX_CHUNK and current ~= "" then
            chunks[#chunks + 1] = current
            current = line
        else current = candidate end
    end
    if current ~= "" then chunks[#chunks + 1] = current end
    for i, body in ipairs(chunks) do
        chunks[i] = "[COPY PART " .. i .. "/" .. #chunks .. "]\n" .. body
    end
end

local function clipboard(text)
    local funcs = {"setclipboard", "toclipboard", "set_clipboard", "writeclipboard"}
    for _, name in ipairs(funcs) do
        local fn = ENV[name] or _G[name]
        if type(fn) == "function" then
            local ok = pcall(fn, text)
            if ok then return true, name end
        end
    end
    return false, "clipboard API unavailable"
end

-- UI: ONE sequential copy button only.
local gui = Instance.new("ScreenGui")
gui.Name = "KaitunDracoReadOnlyScannerUI"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local parentOk = pcall(function() gui.Parent = CoreGui end)
if not parentOk then
    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if pg then gui.Parent = pg end
end

local main = Instance.new("Frame")
main.Name = "Main"
main.Size = UDim2.new(0, 310, 0, 205)
main.Position = UDim2.new(0.5, -155, 0.5, -102)
main.BackgroundColor3 = Color3.fromRGB(20, 24, 30)
main.BorderSizePixel = 0
main.Parent = gui
local corner = Instance.new("UICorner"); corner.CornerRadius = UDim.new(0, 10); corner.Parent = main
local stroke = Instance.new("UIStroke"); stroke.Color = Color3.fromRGB(65, 190, 135); stroke.Thickness = 1.4; stroke.Parent = main

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -42, 0, 36)
title.Position = UDim2.new(0, 10, 0, 4)
title.BackgroundTransparency = 1
title.Text = "KAITUN DRACO | DATA SCANNER"
title.TextColor3 = Color3.fromRGB(230, 245, 238)
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = main
local close = Instance.new("TextButton")
close.Size = UDim2.new(0, 30, 0, 28); close.Position = UDim2.new(1, -36, 0, 7)
close.Text = "X"; close.Font = Enum.Font.GothamBold; close.TextSize = 14
close.TextColor3 = Color3.new(1,1,1); close.BackgroundColor3 = Color3.fromRGB(150,55,55); close.Parent = main
Instance.new("UICorner", close).CornerRadius = UDim.new(0,7)
close.MouseButton1Click:Connect(function() gui:Destroy() end)

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -20, 0, 64); status.Position = UDim2.new(0,10,0,43)
status.BackgroundColor3 = Color3.fromRGB(30,36,43); status.TextColor3 = Color3.fromRGB(190,220,205)
status.Font = Enum.Font.Gotham; status.TextSize = 11; status.TextWrapped = true
status.Text = "READ ONLY | Bam SCAN ONCE de quet du lieu."
status.Parent = main; Instance.new("UICorner", status).CornerRadius = UDim.new(0,6)

local scanBtn = Instance.new("TextButton")
scanBtn.Size = UDim2.new(1, -20, 0, 38); scanBtn.Position = UDim2.new(0,10,0,116)
scanBtn.Text = "SCAN ONCE"; scanBtn.Font = Enum.Font.GothamBold; scanBtn.TextSize = 12
scanBtn.TextColor3 = Color3.new(1,1,1); scanBtn.BackgroundColor3 = Color3.fromRGB(25,125,85)
scanBtn.Parent = main; Instance.new("UICorner", scanBtn).CornerRadius = UDim.new(0,7)

local copyBtn = Instance.new("TextButton")
copyBtn.Size = UDim2.new(1, -20, 0, 38); copyBtn.Position = UDim2.new(0,10,0,160)
copyBtn.Text = "COPY NEXT PART"; copyBtn.Font = Enum.Font.GothamBold; copyBtn.TextSize = 12
copyBtn.TextColor3 = Color3.new(1,1,1); copyBtn.BackgroundColor3 = Color3.fromRGB(45,90,145)
copyBtn.Parent = main; Instance.new("UICorner", copyBtn).CornerRadius = UDim.new(0,7)
copyBtn.Active = false

scanBtn.MouseButton1Click:Connect(function()
    if scanning then return end
    scanning = true; scanned = false; nextChunkIndex = 1; reportLines = {}; chunks = {}
    copyBtn.Active = false; copyBtn.Text = "WAIT FOR SCAN"
    status.Text = "Dang quet read-only... vui long doi."
    scanBtn.Text = "SCANNING..."; scanBtn.Active = false
    task.spawn(function()
        local stages = {
            scanPlayer, scanCharacter, scanTools, scanGui, scanWorldActors,
            scanMap, scanReplicated, scanRemotes, scanTags, scanPromptsWide, scanOtherPlayers
        }
        for i, fn in ipairs(stages) do
            status.Text = "Dang quet muc " .. i .. "/" .. #stages .. "..."
            local ok, err = pcall(fn)
            if not ok then add("[SCAN ERROR] section " .. i .. ": " .. clean(err)) end
            task.wait()
        end
        section("12 - COVERAGE / LIMITATIONS")
        add("Mode=READ ONLY")
        add("RemoteCalls=NONE; CharacterActions=NONE; InventoryMutation=NONE")
        add("ClientVisibleOnly=true")
        add("Cannot read server-only flags, server scripts, hidden quest state, or private game logic.")
        add("Some scans have caps; search roots are limited to replicated storage, workspace, player GUI, NPCs and Enemies folders, tags, and selected map-name matches.")
        splitReport()
        scanned = true; scanning = false; scanBtn.Text = "SCAN AGAIN"; scanBtn.Active = true
        if #chunks > 0 then
            copyBtn.Active = true
            copyBtn.Text = "COPY PART 1/" .. #chunks
            status.Text = "Quet xong " .. #chunks .. " phan rieng biet. Bam COPY NEXT, dan vao chat, roi bam tiep de lay phan ke."
        else
            copyBtn.Text = "NO DATA"
            status.Text = "Khong co du lieu de sao chep."
        end
    end)
end)

copyBtn.MouseButton1Click:Connect(function()
    if not scanned then status.Text = "Hay bam SCAN ONCE truoc."; return end
    if nextChunkIndex > #chunks then
        status.Text = "Da sao chep het " .. #chunks .. " phan. Khong tu dong lap lai; bam SCAN AGAIN neu muon quet server moi."
        copyBtn.Text = "ALL PARTS COPIED"
        copyBtn.Active = false
        return
    end
    local index = nextChunkIndex
    local ok, method = clipboard(chunks[index])
    if ok then
        nextChunkIndex = index + 1
        if nextChunkIndex <= #chunks then
            copyBtn.Text = "COPY PART " .. nextChunkIndex .. "/" .. #chunks
            status.Text = "Da copy PART " .. index .. "/" .. #chunks .. " (" .. method .. "). Dan phan nay vao chat, sau do bam tiep PART " .. nextChunkIndex .. "."
        else
            copyBtn.Text = "ALL PARTS COPIED"
            copyBtn.Active = false
            status.Text = "Da copy PART " .. index .. "/" .. #chunks .. ". Day la phan cuoi. Hay dan vao chat."
        end
    else
        status.Text = "Clipboard API loi/khong ho tro. Chua tang so thu tu; thu lai hoac doi Executor."
    end
end)

-- Drag panel on touch/mouse.
local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
local function updateDrag(input)
    local delta = input.Position - dragStart
    main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
end
title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true; dragStart = input.Position; startPos = main.Position
        input.Changed:Connect(function() if input.UserInputState == Enum.UserInputState.End then dragging = false end end)
    end
end)
title.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then dragInput = input end
end)
game:GetService("UserInputService").InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then updateDrag(input) end
end)

status.Text = "READ ONLY | Bam SCAN ONCE de thu thap. Khong co remote/action nao duoc goi."
