-- KAITUN DRACO - AUTO LEVEL MISSING-DATA SCANNER
-- Read-only diagnostic for Roblox client-replicated data.
-- Does NOT move the character, attack, accept/complete quests, change inventory,
-- fire/invoke remotes, or read hidden server-only state.
-- Designed as a one-shot scan; press Run once, then copy the generated report.
--
-- Compatibility note:
-- Executor APIs differ. If setclipboard is unavailable, copy the printed
-- [COPY PART x/y] sections from the executor console manually.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local CollectionService = game:GetService("CollectionService")

local player = Players.LocalPlayer
if not player then
    warn("[KD SCAN] LocalPlayer unavailable.")
    return
end

local character = player.Character
local playerGui = player:FindFirstChildOfClass("PlayerGui")

local MAX_PART_CHARS = 8500
local MAX_DEPTH = 7
local MAX_ITEMS_PER_SECTION = 180
local lines = {}

local function add(s)
    lines[#lines + 1] = tostring(s)
end

local function safeFullName(obj)
    local ok, result = pcall(function() return obj:GetFullName() end)
    return ok and result or (obj and obj.Name or "?")
end

local function safePosition(obj)
    local ok, pos = pcall(function()
        if obj:IsA("BasePart") then return obj.Position end
        if obj:IsA("Model") then
            local root = obj:FindFirstChild("HumanoidRootPart")
                or obj.PrimaryPart
                or obj:FindFirstChildWhichIsA("BasePart", true)
            return root and root.Position or nil
        end
        return nil
    end)
    if ok and pos then
        return string.format("%.1f, %.1f, %.1f", pos.X, pos.Y, pos.Z)
    end
    return "position unavailable"
end

local function safeAttributeList(obj)
    local result = {}
    local ok, attrs = pcall(function() return obj:GetAttributes() end)
    if ok then
        for k, v in pairs(attrs) do
            result[#result + 1] = tostring(k) .. "=" .. tostring(v)
        end
    end
    table.sort(result)
    return #result > 0 and table.concat(result, "; ") or "-"
end

local function getText(obj)
    local out = {}
    local ok, descendants = pcall(function() return obj:GetDescendants() end)
    if not ok then return out end
    for _, d in ipairs(descendants) do
        if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
            local txt = tostring(d.Text or "")
            txt = txt:gsub("%s+", " ")
            if txt ~= "" and txt ~= " " then
                out[#out + 1] = safeFullName(d) .. ' = "' .. txt .. '"'
            end
        end
        if #out >= 45 then break end
    end
    return out
end

local function addTextTree(prefix, obj)
    local texts = getText(obj)
    if #texts == 0 then
        add(prefix .. " | no visible text descendants")
    else
        for _, t in ipairs(texts) do add(prefix .. " | " .. t) end
    end
end

local function collectPrompts(root, prefix)
    local count = 0
    local ok, descendants = pcall(function() return root:GetDescendants() end)
    if not ok then return 0 end
    for _, d in ipairs(descendants) do
        if d:IsA("ProximityPrompt") then
            count = count + 1
            add(prefix .. " PROMPT: " .. safeFullName(d)
                .. " | ActionText=" .. tostring(d.ActionText)
                .. " | ObjectText=" .. tostring(d.ObjectText)
                .. " | HoldDuration=" .. tostring(d.HoldDuration)
                .. " | Enabled=" .. tostring(d.Enabled)
                .. " | ParentPos=" .. safePosition(d.Parent))
        elseif d:IsA("ClickDetector") then
            count = count + 1
            add(prefix .. " CLICK: " .. safeFullName(d)
                .. " | MaxActivationDistance=" .. tostring(d.MaxActivationDistance)
                .. " | ParentPos=" .. safePosition(d.Parent))
        end
        if count >= MAX_ITEMS_PER_SECTION then
            add(prefix .. " ... prompt/click scan capped at " .. MAX_ITEMS_PER_SECTION)
            break
        end
    end
    return count
end

local function scanModels(root, sectionName, filterFn)
    if not root then
        add("[" .. sectionName .. "] folder unavailable")
        return
    end
    add("[" .. sectionName .. "] root=" .. safeFullName(root))
    local count = 0
    for _, obj in ipairs(root:GetChildren()) do
        if (obj:IsA("Model") or obj:IsA("Folder")) and (not filterFn or filterFn(obj)) then
            count = count + 1
            local hum = obj:FindFirstChildOfClass("Humanoid")
            add("MODEL: " .. safeFullName(obj)
                .. " | pos=" .. safePosition(obj)
                .. " | humanoid=" .. tostring(hum ~= nil)
                .. " | health=" .. (hum and tostring(hum.Health) or "-")
                .. " | attrs=" .. safeAttributeList(obj))
            if hum then
                add("  HUMANOID: MaxHealth=" .. tostring(hum.MaxHealth)
                    .. " | DisplayName=" .. tostring(hum.DisplayName)
                    .. " | WalkSpeed=" .. tostring(hum.WalkSpeed))
            end
            addTextTree("  VISIBLE_TEXT", obj)
            collectPrompts(obj, "  INTERACTION")
            if count >= MAX_ITEMS_PER_SECTION then
                add("... model scan capped at " .. MAX_ITEMS_PER_SECTION)
                break
            end
        end
    end
    add("[" .. sectionName .. "] direct model/folder count=" .. tostring(count))
end

local function scanGui()
    add("=== QUEST / PLAYER GUI TEXT ===")
    if not playerGui then
        add("PlayerGui unavailable")
        return
    end
    local count = 0
    for _, gui in ipairs(playerGui:GetChildren()) do
        if gui:IsA("ScreenGui") then
            local name = gui.Name:lower()
            local relevant = name:find("quest") or name:find("main")
                or name:find("level") or name:find("notice")
                or name:find("dialog") or name:find("npc")
                or name:find("restore") or name:find("hud")
            if relevant then
                add("GUI: " .. safeFullName(gui) .. " | Enabled=" .. tostring(gui.Enabled))
                addTextTree("GUI_TEXT", gui)
                count = count + 1
            end
        end
    end
    add("Relevant ScreenGui count=" .. tostring(count))
end

local function scanTagged()
    add("=== COLLECTION TAGS / TAGGED OBJECTS ===")
    local ok, tags = pcall(function() return CollectionService:GetAllTags() end)
    if not ok then
        add("CollectionService:GetAllTags unavailable")
        return
    end
    table.sort(tags)
    for _, tag in ipairs(tags) do
        add("TAG: " .. tostring(tag))
        local objects = {}
        pcall(function() objects = CollectionService:GetTagged(tag) end)
        local shown = 0
        for _, obj in ipairs(objects) do
            if shown < 12 then
                add("  TAGGED: " .. safeFullName(obj) .. " | " .. safePosition(obj))
                shown = shown + 1
            end
        end
        if #objects > shown then add("  ... +" .. tostring(#objects - shown) .. " more") end
    end
end

local function scanQuestLikeObjects()
    add("=== QUEST / INTERACTIVE OBJECT CANDIDATES ===")
    local roots = {
        Workspace:FindFirstChild("NPCs"),
        Workspace:FindFirstChild("Map"),
        Workspace:FindFirstChild("Enemies")
    }
    local seen = {}
    local total = 0
    for _, root in ipairs(roots) do
        if root then
            for _, obj in ipairs(root:GetDescendants()) do
                if obj:IsA("ProximityPrompt") or obj:IsA("ClickDetector") then
                    local parent = obj.Parent
                    local key = safeFullName(obj)
                    if not seen[key] then
                        seen[key] = true
                        total = total + 1
                        if obj:IsA("ProximityPrompt") then
                            add("INTERACT: " .. key
                                .. " | ActionText=" .. tostring(obj.ActionText)
                                .. " | ObjectText=" .. tostring(obj.ObjectText)
                                .. " | pos=" .. safePosition(parent))
                        else
                            add("INTERACT: " .. key
                                .. " | ClickDetector | pos=" .. safePosition(parent))
                        end
                        if total >= MAX_ITEMS_PER_SECTION then
                            add("... candidate scan capped at " .. MAX_ITEMS_PER_SECTION)
                            return
                        end
                    end
                end
            end
        end
    end
    add("Interactive candidate count=" .. tostring(total))
end

local function scanMapIslandFolders()
    add("=== FIRST SEA MAP ROOTS / ISLAND CANDIDATES ===")
    local map = Workspace:FindFirstChild("Map")
    if not map then add("Workspace.Map unavailable") return end
    local islandNames = {
        "Middle Town", "MiddleTown", "Jungle", "Pirate", "PirateVillage",
        "Desert", "FrozenVillage", "MarineStart", "MarineBase",
        "Sky", "SkyArea2", "Prison", "Colosseum", "Magma",
        "MagmaCave", "Fishmen", "UnderwaterCity", "Fountain",
        "Windmill", "MobBoss", "SewerSystem"
    }
    local wanted = {}
    for _, n in ipairs(islandNames) do wanted[n:lower()] = true end
    for _, child in ipairs(map:GetChildren()) do
        if wanted[child.Name:lower()] then
            add("MAP_ROOT: " .. safeFullName(child) .. " | pos=" .. safePosition(child))
            local n = 0
            for _, d in ipairs(child:GetDescendants()) do
                if d:IsA("BasePart") and (d.Name:lower():find("quest")
                    or d.Name:lower():find("secret")
                    or d.Name:lower():find("button")
                    or d.Name:lower():find("door")
                    or d.Name:lower():find("lever")
                    or d.Name:lower():find("pipe")
                    or d.Name:lower():find("rune")
                    or d.Name:lower():find("flag")
                    or d.Name:lower():find("treasure")
                    or d.Name:lower():find("snow")
                    or d.Name:lower():find("lightning")
                    or d.Name:lower():find("windmill")
                    or d.Name:lower():find("cyborg")) then
                    add("  MAP_PART: " .. safeFullName(d) .. " | pos=" .. safePosition(d)
                        .. " | attrs=" .. safeAttributeList(d))
                    n = n + 1
                    if n >= 60 then
                        add("  ... island candidate parts capped at 60")
                        break
                    end
                end
            end
        end
    end
end

local function splitReport(source, limit)
    local chunks = {}
    local current = ""
    for line in source:gmatch("[^\n]*\n?") do
        if line ~= "" then
            if #current + #line > limit and current ~= "" then
                chunks[#chunks + 1] = current
                current = ""
            end
            current = current .. line
        end
    end
    if current ~= "" then chunks[#chunks + 1] = current end
    return chunks
end

-- Header / player state
add("=== KAITUN DRACO AUTO LEVEL - SUPPLEMENTAL SCAN ===")
add("Mode: READ ONLY | Remotes fired: NONE | Character actions: NONE")
add("Player=" .. player.Name .. " | UserId=" .. tostring(player.UserId))
add("PlaceId=" .. tostring(game.PlaceId) .. " | JobId=" .. tostring(game.JobId))
local data = player:FindFirstChild("Data")
if data then
    for _, key in ipairs({"Level", "Exp", "Beli", "Fragments", "Race", "SpawnPoint"}) do
        local v = data:FindFirstChild(key)
        if v then add("DATA " .. key .. "=" .. tostring(v.Value)) end
    end
else
    add("Player.Data unavailable")
end
if character then
    local hum = character:FindFirstChildOfClass("Humanoid")
    local root = character:FindFirstChild("HumanoidRootPart")
    add("CharacterLoaded=true | pos=" .. safePosition(root or character)
        .. " | health=" .. (hum and tostring(hum.Health) or "-"))
    add("CharacterAttributes=" .. safeAttributeList(character))
else
    add("CharacterLoaded=false")
end

scanGui()

add("=== NPC QUEST-GIVER CANDIDATES ===")
scanModels(Workspace:FindFirstChild("NPCs"), "NPCs", function(obj)
    local n = obj.Name:lower()
    return n:find("quest") or n:find("dealer") or n:find("recruiter")
        or n:find("secret") or n:find("master") or obj:FindFirstChildOfClass("Humanoid") ~= nil
end)

add("=== ENEMY / QUEST TARGET CANDIDATES ===")
scanModels(Workspace:FindFirstChild("Enemies"), "Enemies")

scanQuestLikeObjects()
scanMapIslandFolders()
scanTagged()

add("=== REMOTE POLICY ===")
add("Remote names are intentionally NOT enumerated or invoked by this supplemental scan.")
add("No FireServer / InvokeServer / CommF / CommF_ calls are made.")
add("=== END SUPPLEMENTAL SCAN ===")

local report = table.concat(lines, "\n")
local parts = splitReport(report, MAX_PART_CHARS)
local env = (type(getgenv) == "function" and getgenv()) or _G

env.KDScanParts = parts
env.KDScanCopy = function(index)
    index = tonumber(index)
    if not index or not parts[index] then
        warn("[KD SCAN] Invalid part number. Available: 1-" .. tostring(#parts))
        return
    end
    local wrapped = "[COPY PART " .. index .. "/" .. #parts .. "]\n" .. parts[index]
    if type(setclipboard) == "function" then
        local ok = pcall(setclipboard, wrapped)
        if ok then
            print("[KD SCAN] Part " .. index .. " copied. Paste/send it now.")
            return
        end
    end
    print(wrapped)
    warn("[KD SCAN] Clipboard unavailable; copy the printed section manually.")
end

print("[KD SCAN] Complete. Parts=" .. tostring(#parts))
for i, part in ipairs(parts) do
    print("[KD SCAN PART " .. i .. "/" .. #parts .. "]")
    print(part)
end

if type(setclipboard) == "function" then
    local ok = pcall(setclipboard, "[COPY PART 1/" .. #parts .. "]\n" .. parts[1])
    if ok then
        print("[KD SCAN] Part 1 copied to clipboard.")
    else
        warn("[KD SCAN] Clipboard failed; use KDScanCopy(n) or copy from console.")
    end
else
    warn("[KD SCAN] Clipboard unavailable; use KDScanCopy(n) or copy from console.")
end

print("[KD SCAN] To copy a specific part, execute: getgenv().KDScanCopy(2)")
print("[KD SCAN] Replace 2 with the desired part number. Send all parts in order.")
