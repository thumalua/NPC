-- KAITUN DRACO - AUTO LEVEL FULL READ-ONLY DATA SCANNER
-- One-shot scan only. Does NOT fire remotes, move, attack, accept quests, equip, or modify data.
-- No GUI. Android-friendly clipboard chunks: 3900 body chars (full copied part stays below ~3940).
-- Paste/run this whole file once. Then run KDScanStatus() and KDScanCopy(1), (2), ... in order.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then warn("KDScan: LocalPlayer unavailable") return end

local ENV = (type(getgenv) == "function" and getgenv()) or _G
local MAX_CHUNK = 3900
local MAX_LINE = 900
local MAX_GUI_TEXT = 180
local MAX_MODELS_PER_FOLDER = 220
local MAX_DESC_PER_MODEL = 80
local MAX_TAGS = 120
local lines = {}
local seen = {}

local function safe(fn, fallback)
    local ok, value = pcall(fn)
    if ok then return value end
    return fallback
end
local function str(v)
    local ok, s = pcall(tostring, v)
    if ok then return s end
    return "<tostring-error>"
end
local function clean(s)
    s = str(s):gsub("\r", " "):gsub("\n", " "):gsub("\t", " ")
    if #s > MAX_LINE then s = s:sub(1, MAX_LINE) .. "...[TRUNCATED]" end
    return s
end
local function add(s)
    lines[#lines + 1] = clean(s)
end
local function pathOf(obj)
    return safe(function() return obj:GetFullName() end, obj and obj.Name or "?")
end
local function posOf(obj)
    return safe(function()
        if obj:IsA("BasePart") then
            local p = obj.Position
            return string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z)
        elseif obj:IsA("Model") then
            local cf = obj:GetPivot()
            local p = cf.Position
            return string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z)
        end
        return "n/a"
    end, "unavailable")
end
local function isValueObject(obj)
    return obj:IsA("StringValue") or obj:IsA("IntValue") or obj:IsA("NumberValue") or obj:IsA("BoolValue") or obj:IsA("ObjectValue")
end
local function valueOf(obj)
    return safe(function()
        local v = obj.Value
        if typeof(v) == "Instance" then return v:GetFullName() end
        return str(v)
    end, "<unreadable>")
end
local function addAttributes(obj, prefix)
    local attrs = safe(function() return obj:GetAttributes() end, {})
    local keys = {}
    for k in pairs(attrs) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do add(prefix .. " ATTR " .. k .. "=" .. valueOf({Value = attrs[k]})) end
end
local function scanValues(root, label, limit)
    if not root then add(label .. " ROOT MISSING") return end
    local count = 0
    for _, obj in ipairs(safe(function() return root:GetDescendants() end, {})) do
        if isValueObject(obj) then
            count = count + 1
            add(label .. " VALUE " .. pathOf(obj) .. "=" .. valueOf(obj))
            if count >= limit then add(label .. " VALUE LIMIT=" .. limit); break end
        end
    end
    if count == 0 then add(label .. " NO_VALUE_OBJECTS_FOUND") end
end

add("=== KAITUN DRACO AUTO LEVEL FULL SCAN ===")
add("MODE=READ_ONLY | REMOTES_FIRED=NONE | CHARACTER_ACTIONS=NONE | INVENTORY_CHANGED=NO")
add("Player=" .. LocalPlayer.Name .. " | UserId=" .. LocalPlayer.UserId)
add("PlaceId=" .. game.PlaceId .. " | JobId=" .. game.JobId)
add("ScanTime=" .. os.date("!%Y-%m-%dT%H:%M:%SZ"))

-- PLAYER / PROGRESSION DATA
add("=== PLAYER ATTRIBUTES ===")
addAttributes(LocalPlayer, "PLAYER")
local data = safe(function() return LocalPlayer:FindFirstChild("Data") end, nil)
if data then
    add("=== PLAYER DATA VALUES ===")
    scanValues(data, "PLAYER_DATA", 260)
else
    add("PLAYER_DATA ROOT MISSING")
end

-- CHARACTER / EQUIPPED TOOLS
add("=== CHARACTER ===")
local char = safe(function() return LocalPlayer.Character end, nil)
if char then
    add("Character=" .. pathOf(char) .. " | Position=" .. posOf(char))
    local hum = safe(function() return char:FindFirstChildOfClass("Humanoid") end, nil)
    if hum then
        add("Humanoid Health=" .. str(hum.Health) .. "/" .. str(hum.MaxHealth) .. " | WalkSpeed=" .. str(hum.WalkSpeed) .. " | JumpPower=" .. str(hum.JumpPower) .. " | State=" .. str(safe(function() return hum:GetState() end, "?")))
    else add("Humanoid=MISSING") end
    addAttributes(char, "CHARACTER")
    scanValues(char, "CHARACTER", 100)
else add("CHARACTER=MISSING") end
add("=== EQUIPPED CHARACTER TOOLS ===")
if char then
    local n = 0
    for _, obj in ipairs(char:GetChildren()) do
        if obj:IsA("Tool") then
            n = n + 1
            add("EQUIPPED_TOOL " .. obj.Name .. " | ToolTip=" .. clean(obj.ToolTip) .. " | RequiresHandle=" .. str(obj.RequiresHandle))
            addAttributes(obj, "TOOL " .. obj.Name)
            scanValues(obj, "TOOL " .. obj.Name, 35)
        end
    end
    if n == 0 then add("NO_EQUIPPED_TOOL") end
end
add("=== BACKPACK TOOLS ===")
local backpack = safe(function() return LocalPlayer:FindFirstChildOfClass("Backpack") end, nil)
if backpack then
    local n = 0
    for _, obj in ipairs(backpack:GetChildren()) do
        if obj:IsA("Tool") then
            n = n + 1
            add("BACKPACK_TOOL " .. obj.Name .. " | ToolTip=" .. clean(obj.ToolTip))
            addAttributes(obj, "BACKPACK_TOOL " .. obj.Name)
            scanValues(obj, "BACKPACK_TOOL " .. obj.Name, 25)
        end
    end
    if n == 0 then add("NO_BACKPACK_TOOLS") end
else add("BACKPACK_MISSING") end

-- QUEST / LEVEL UI
add("=== PLAYER GUI SCREENS AND QUEST-RELATED TEXT ===")
local pg = safe(function() return LocalPlayer:FindFirstChildOfClass("PlayerGui") end, nil)
if pg then
    local guis = 0
    local textCount = 0
    for _, obj in ipairs(pg:GetDescendants()) do
        if obj:IsA("ScreenGui") then
            guis = guis + 1
            add("SCREEN_GUI " .. pathOf(obj) .. " Enabled=" .. str(obj.Enabled))
        elseif obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
            local txt = safe(function() return obj.Text end, "")
            local low = string.lower(txt)
            local pth = string.lower(pathOf(obj))
            local inQuestGui = string.find(pth, "quest", 1, true) or string.find(pth, "dialogue", 1, true)
            if txt ~= "" and (inQuestGui or string.find(low, "quest", 1, true) or string.find(low, "level", 1, true) or string.find(low, "cấp", 1, true) or string.find(low, "defeat", 1, true) or string.find(low, "kill", 1, true) or string.find(low, "đánh", 1, true) or string.find(low, "boss", 1, true) or string.find(low, "enemy", 1, true) or string.find(low, "npc", 1, true) or string.find(low, "complete", 1, true) or string.find(low, "reward", 1, true)) then
                textCount = textCount + 1
                add("GUI_TEXT " .. pathOf(obj) .. " Text=" .. string.format("%q", clean(txt)) .. " Visible=" .. str(safe(function() return obj.Visible end, "?")))
                if textCount >= MAX_GUI_TEXT then add("GUI_TEXT_LIMIT=" .. MAX_GUI_TEXT); break end
            end
        end
    end
    add("GUI_SCREEN_COUNT=" .. guis .. " | QUEST_LEVEL_TEXT_COUNT=" .. textCount)
else add("PLAYERGUI_MISSING") end

-- NPC / ENEMY MODEL DETAILS
local function scanModelFolder(folderName, label)
    local root = safe(function() return Workspace:FindFirstChild(folderName) end, nil)
    add("=== " .. label .. " FOLDER ===")
    if not root then add(label .. "_FOLDER_MISSING") return end
    add(label .. "_ROOT=" .. pathOf(root) .. " | DirectChildren=" .. #root:GetChildren())
    local models = {}
    if root:IsA("Model") then models[#models + 1] = root end
    for _, obj in ipairs(root:GetDescendants()) do
        if obj:IsA("Model") then models[#models + 1] = obj end
        if #models >= MAX_MODELS_PER_FOLDER then break end
    end
    local recorded = 0
    for _, model in ipairs(models) do
        if not seen[model] then
            seen[model] = true
            recorded = recorded + 1
            local h = safe(function() return model:FindFirstChildOfClass("Humanoid") end, nil)
            add(label .. "_MODEL " .. pathOf(model) .. " | Pos=" .. posOf(model) .. " | Humanoid=" .. str(h ~= nil))
            if h then add(label .. "_HUMANOID " .. model.Name .. " HP=" .. str(h.Health) .. "/" .. str(h.MaxHealth) .. " | WalkSpeed=" .. str(h.WalkSpeed) .. " | DisplayName=" .. clean(h.DisplayName) .. " | HealthDisplayType=" .. str(h.HealthDisplayType)) end
            addAttributes(model, label .. " " .. model.Name)
            local descN = 0
            for _, d in ipairs(model:GetDescendants()) do
                if isValueObject(d) then
                    add(label .. "_VALUE " .. pathOf(d) .. "=" .. valueOf(d)); descN = descN + 1
                elseif d:IsA("ProximityPrompt") then
                    add(label .. "_PROMPT " .. pathOf(d) .. " Action=" .. clean(d.ActionText) .. " Object=" .. clean(d.ObjectText) .. " Enabled=" .. str(d.Enabled) .. " Distance=" .. str(d.MaxActivationDistance)); descN = descN + 1
                elseif d:IsA("ClickDetector") then
                    add(label .. "_CLICK " .. pathOf(d) .. " Distance=" .. str(d.MaxActivationDistance)); descN = descN + 1
                end
                if descN >= MAX_DESC_PER_MODEL then add(label .. "_MODEL_DESC_LIMIT " .. model.Name); break end
            end
        end
    end
    add(label .. "_MODEL_COUNT=" .. recorded .. " | MODEL_SCAN_CAP=" .. MAX_MODELS_PER_FOLDER)
end
scanModelFolder("NPCs", "NPC")
scanModelFolder("Enemies", "ENEMY")

-- ACTIVE QUEST / INTERACTION OBJECTS IN WORLD
add("=== WORLD PROMPTS AND CLICK DETECTORS ===")
local interactCount = 0
local interactionRoots = {
    Workspace:FindFirstChild("NPCs"),
    Workspace:FindFirstChild("Enemies"),
    Workspace:FindFirstChild("Map"),
}
local interactionSeen = {}
for _, root in ipairs(interactionRoots) do
    if root then
        for _, obj in ipairs(root:GetDescendants()) do
            if not interactionSeen[obj] and (obj:IsA("ProximityPrompt") or obj:IsA("ClickDetector")) then
                interactionSeen[obj] = true
                interactCount = interactCount + 1
                if obj:IsA("ProximityPrompt") then
                    add("WORLD_PROMPT " .. pathOf(obj) .. " Action=" .. clean(obj.ActionText) .. " Object=" .. clean(obj.ObjectText) .. " Enabled=" .. str(obj.Enabled) .. " Distance=" .. str(obj.MaxActivationDistance) .. " Pos=" .. posOf(obj.Parent))
                else
                    add("WORLD_CLICK " .. pathOf(obj) .. " Distance=" .. str(obj.MaxActivationDistance) .. " Pos=" .. posOf(obj.Parent))
                end
            end
            if interactCount >= 260 then add("WORLD_INTERACTION_LIMIT=260"); break end
        end
    end
    if interactCount >= 260 then break end
end
add("WORLD_INTERACTION_COUNT=" .. interactCount .. " | SCAN_ROOTS=NPCs,Enemies,Map")

-- MAP / ISLAND LANDMARKS
add("=== MAP AND ISLAND LANDMARKS ===")
local map = safe(function() return Workspace:FindFirstChild("Map") end, nil)
if map then
    add("MAP_ROOT=" .. pathOf(map))
    local count = 0
    for _, obj in ipairs(map:GetDescendants()) do
        local nm = string.lower(obj.Name)
        if obj:IsA("Model") or obj:IsA("BasePart") then
            if string.find(nm, "island", 1, true) or string.find(nm, "jungle", 1, true) or string.find(nm, "desert", 1, true) or string.find(nm, "village", 1, true) or string.find(nm, "prison", 1, true) or string.find(nm, "fountain", 1, true) or string.find(nm, "marine", 1, true) or string.find(nm, "sky", 1, true) or string.find(nm, "colosseum", 1, true) or string.find(nm, "underwater", 1, true) or string.find(nm, "north pole", 1, true) or string.find(nm, "spawn", 1, true) then
                count = count + 1
                add("MAP_OBJECT " .. pathOf(obj) .. " Class=" .. obj.ClassName .. " Pos=" .. posOf(obj))
                if count >= 260 then add("MAP_OBJECT_LIMIT=260"); break end
            end
        end
    end
    add("MAP_CANDIDATE_COUNT=" .. count)
else add("MAP_ROOT_MISSING") end

-- QUEST / LEVEL RELATED REPLICATED INSTANCE NAMES (NO SOURCE CODE EXECUTION)
add("=== REPLICATED QUEST / LEVEL OBJECT NAMES ===")
local replicatedCount = 0
for _, obj in ipairs(ReplicatedStorage:GetDescendants()) do
    local nm = string.lower(obj.Name)
    if string.find(nm, "quest", 1, true) or string.find(nm, "level", 1, true) or string.find(nm, "enemy", 1, true) or string.find(nm, "npc", 1, true) or string.find(nm, "mob", 1, true) or string.find(nm, "boss", 1, true) or string.find(nm, "island", 1, true) or string.find(nm, "spawn", 1, true) then
        replicatedCount = replicatedCount + 1
        add("REPLICATED_CANDIDATE " .. pathOf(obj) .. " Class=" .. obj.ClassName .. " Children=" .. #obj:GetChildren())
        if replicatedCount >= 180 then add("REPLICATED_CANDIDATE_LIMIT=180"); break end
    end
end
add("REPLICATED_CANDIDATE_COUNT=" .. replicatedCount)

-- TAGS / REMOTE NAMES (NAMES ONLY; NEVER INVOKED)
add("=== COLLECTION SERVICE TAGS ===")
local tags = safe(function() return CollectionService:GetAllTags() end, {})
table.sort(tags)
for i, tag in ipairs(tags) do
    if i > MAX_TAGS then add("TAG_LIMIT=" .. MAX_TAGS); break end
    local tagged = safe(function() return CollectionService:GetTagged(tag) end, {})
    add("TAG " .. tag .. " COUNT=" .. #tagged)
    for j = 1, math.min(#tagged, 5) do add("TAG_ITEM " .. tag .. " " .. pathOf(tagged[j]) .. " Class=" .. tagged[j].ClassName .. " Pos=" .. posOf(tagged[j])) end
end
add("=== REMOTE NAMES ONLY - NOT FIRED ===")
local remoteCount = 0
for _, root in ipairs({ReplicatedStorage, Workspace}) do
    for _, obj in ipairs(root:GetDescendants()) do
        if obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") or obj:IsA("UnreliableRemoteEvent") then
            remoteCount = remoteCount + 1
            add("REMOTE_NAME " .. pathOf(obj) .. " Class=" .. obj.ClassName)
            if remoteCount >= 220 then add("REMOTE_NAME_LIMIT=220"); break end
        end
    end
    if remoteCount >= 220 then break end
end
add("REMOTE_NAME_COUNT=" .. remoteCount .. " | REMOTES_FIRED=NONE")

-- FINALIZE REPORT; split only on complete lines to avoid corrupting records.
local report = table.concat(lines, "\n")
local chunks = {}
local current = ""
for line in (report .. "\n"):gmatch("(.-)\n") do
    local candidate = (current == "" and line) or (current .. "\n" .. line)
    if #candidate > MAX_CHUNK and current ~= "" then
        chunks[#chunks + 1] = current
        current = line
    else
        current = candidate
    end
end
if current ~= "" then chunks[#chunks + 1] = current end

ENV.KDScanParts = chunks
ENV.KDScanCopy = function(index)
    index = tonumber(index)
    if not index or index < 1 or index > #ENV.KDScanParts or index % 1 ~= 0 then
        warn("KDScanCopy: choose 1 to " .. #ENV.KDScanParts)
        return false
    end
    local payload = "[COPY PART " .. index .. "/" .. #ENV.KDScanParts .. "]\n" .. ENV.KDScanParts[index]
    local copier = (type(setclipboard) == "function" and setclipboard) or (type(toclipboard) == "function" and toclipboard) or nil
    if copier then
        local ok, err = pcall(copier, payload)
        if ok then
            print("KDScan: copied PART " .. index .. "/" .. #ENV.KDScanParts .. " (" .. #payload .. " chars). Paste it into ChatGPT.")
            return true
        else
            warn("KDScan clipboard error: " .. str(err))
        end
    end
    print(payload)
    warn("Clipboard API unavailable/failed; PART printed in console.")
    return false
end
ENV.KDScanStatus = function()
    print("KDScan ready | Parts=" .. #ENV.KDScanParts .. " | MaxChunk=" .. MAX_CHUNK .. " chars")
    print("Run KDScanCopy(1), then KDScanCopy(2), etc. Do not rerun the scanner between parts.")
end

print("KDScan complete | Lines=" .. #lines .. " | Chars=" .. #report .. " | Parts=" .. #chunks .. " | ChunkLimit=" .. MAX_CHUNK)
print("Run KDScanStatus() then KDScanCopy(1). Continue in order until all parts are copied.")
