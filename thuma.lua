-- HRB Kaitun Draco - Island Secrets Diagnostic UI
-- Read-only client scanner. Does NOT invoke remotes or modify quest progress.
-- Run as a standalone script in the target Blox Fruits server.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local CoreGui = game:GetService("CoreGui")
local LocalPlayer = Players.LocalPlayer

local GUI_NAME = "HRB_IslandSecrets_Diagnostic"
local MAX_ITEMS = 160
local KEYWORDS = {
    "secret", "star", "island", "quest", "mission", "npc", "boss",
    "master", "finale", "progress", "level", "world", "map",
    "hasan", "gorilla", "chef", "yeti", "vice", "warden",
    "magma", "fishman", "lightning", "cyborg", "colosseum"
}

local function safeGet(fn, fallback)
    local ok, result = pcall(fn)
    if ok then return result end
    return fallback
end

local function lower(value)
    return string.lower(tostring(value or ""))
end

local function matchesKeyword(value)
    local s = lower(value)
    for _, word in ipairs(KEYWORDS) do
        if string.find(s, word, 1, true) then
            return true
        end
    end
    return false
end

local function getLevel()
    local leaderstats = safeGet(function() return LocalPlayer:FindFirstChild("leaderstats") end)
    if leaderstats then
        for _, item in ipairs(leaderstats:GetChildren()) do
            if lower(item.Name) == "level" or lower(item.Name) == "lvl" then
                return tostring(safeGet(function() return item.Value end, "?"))
            end
        end
    end
    local data = safeGet(function() return LocalPlayer:FindFirstChild("Data") end)
    if data then
        for _, item in ipairs(data:GetDescendants()) do
            if (lower(item.Name) == "level" or lower(item.Name) == "lvl") and item:IsA("ValueBase") then
                return tostring(safeGet(function() return item.Value end, "?"))
            end
        end
    end
    return "Không đọc được"
end

local function getSea()
    local id = game.PlaceId
    if id == 2753915549 then return "First Sea" end
    if id == 4442272183 then return "Second Sea" end
    if id == 7449423635 then return "Third Sea" end
    return "Không xác định"
end

-- Remove an older copy, if possible.
safeGet(function()
    local old = CoreGui:FindFirstChild(GUI_NAME)
    if old then old:Destroy() end
end)
safeGet(function()
    local old = LocalPlayer:FindFirstChildOfClass("PlayerGui"):FindFirstChild(GUI_NAME)
    if old then old:Destroy() end
end)

local gui = Instance.new("ScreenGui")
gui.Name = GUI_NAME
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local parented = pcall(function() gui.Parent = CoreGui end)
if not parented then
    local playerGui = safeGet(function() return LocalPlayer:WaitForChild("PlayerGui", 10) end)
    if playerGui then
        local ok = pcall(function() gui.Parent = playerGui end)
        if not ok then
            warn("[HRB Diagnostic] Không thể gắn ScreenGui vào CoreGui hoặc PlayerGui.")
            return
        end
    else
        warn("[HRB Diagnostic] Không tìm thấy PlayerGui.")
        return
    end
end

local main = Instance.new("Frame")
main.Name = "Main"
main.Size = UDim2.new(0, 340, 0, 420)
main.Position = UDim2.new(0.5, -170, 0.5, -210)
main.BackgroundColor3 = Color3.fromRGB(20, 24, 30)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 10)
corner.Parent = main

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -50, 0, 38)
title.Position = UDim2.new(0, 12, 0, 2)
title.BackgroundTransparency = 1
title.Text = "HRB • ISLAND SECRETS SCAN"
title.TextColor3 = Color3.fromRGB(100, 220, 150)
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = main

local close = Instance.new("TextButton")
close.Size = UDim2.new(0, 34, 0, 30)
close.Position = UDim2.new(1, -40, 0, 6)
close.Text = "X"
close.TextColor3 = Color3.new(1, 1, 1)
close.BackgroundColor3 = Color3.fromRGB(150, 55, 55)
close.Font = Enum.Font.GothamBold
close.TextSize = 14
close.Parent = main
Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)
close.MouseButton1Click:Connect(function() gui:Destroy() end)

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -20, 0, 24)
status.Position = UDim2.new(0, 10, 0, 42)
status.BackgroundTransparency = 1
status.Text = "Đang khởi tạo..."
status.TextColor3 = Color3.fromRGB(230, 205, 110)
status.Font = Enum.Font.Gotham
status.TextSize = 11
status.TextXAlignment = Enum.TextXAlignment.Left
status.Parent = main

local output = Instance.new("TextBox")
output.Name = "Results"
output.Size = UDim2.new(1, -20, 1, -125)
output.Position = UDim2.new(0, 10, 0, 70)
output.BackgroundColor3 = Color3.fromRGB(10, 13, 18)
output.TextColor3 = Color3.fromRGB(225, 230, 235)
output.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
output.Font = Enum.Font.Code
output.TextSize = 11
output.TextXAlignment = Enum.TextXAlignment.Left
output.TextYAlignment = Enum.TextYAlignment.Top
output.ClearTextOnFocus = false
output.MultiLine = true
output.TextWrapped = true
output.TextEditable = false
output.Text = "Nhấn SCAN để bắt đầu."
output.Parent = main
Instance.new("UICorner", output).CornerRadius = UDim.new(0, 6)

local scan = Instance.new("TextButton")
scan.Size = UDim2.new(0.48, -5, 0, 36)
scan.Position = UDim2.new(0, 10, 1, -46)
scan.Text = "SCAN"
scan.BackgroundColor3 = Color3.fromRGB(35, 125, 85)
scan.TextColor3 = Color3.new(1, 1, 1)
scan.Font = Enum.Font.GothamBold
scan.TextSize = 13
scan.Parent = main
Instance.new("UICorner", scan).CornerRadius = UDim.new(0, 6)

local copy = Instance.new("TextButton")
copy.Size = UDim2.new(0.48, -5, 0, 36)
copy.Position = UDim2.new(0.52, 0, 1, -46)
copy.Text = "COPY RESULTS"
copy.BackgroundColor3 = Color3.fromRGB(45, 90, 150)
copy.TextColor3 = Color3.new(1, 1, 1)
copy.Font = Enum.Font.GothamBold
copy.TextSize = 12
copy.Parent = main
Instance.new("UICorner", copy).CornerRadius = UDim.new(0, 6)

-- Drag support for touch and mouse.
local dragging, dragInput, dragStart, startPos
main.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPos = main.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
main.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end)
game:GetService("UserInputService").InputChanged:Connect(function(input)
    if dragging and input == dragInput then
        local delta = input.Position - dragStart
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)

local lastResults = ""

local function scanGame()
    local lines = {}
    local function add(s)
        if #lines < MAX_ITEMS then table.insert(lines, tostring(s)) end
    end

    add("=== HRB ISLAND SECRETS DIAGNOSTIC ===")
    add("Player: " .. tostring(LocalPlayer.Name))
    add("UserId: " .. tostring(LocalPlayer.UserId))
    add("Level: " .. getLevel())
    add("PlaceId: " .. tostring(game.PlaceId))
    add("Sea: " .. getSea())
    add("JobId: " .. tostring(game.JobId))
    add("Character loaded: " .. tostring(LocalPlayer.Character ~= nil))
    add("")

    add("--- PLAYER DATA / GUI TEXT ---")
    local playerGui = safeGet(function() return LocalPlayer:FindFirstChildOfClass("PlayerGui") end)
    local guiCount = 0
    if playerGui then
        for _, obj in ipairs(playerGui:GetDescendants()) do
            if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
                local value = safeGet(function() return obj.Text end, "")
                if value ~= "" and matchesKeyword(value .. " " .. obj.Name) then
                    add("GUI: " .. obj:GetFullName() .. " = " .. string.sub(value, 1, 100))
                    guiCount = guiCount + 1
                    if guiCount >= 35 then break end
                end
            end
        end
    end
    if guiCount == 0 then add("Không thấy GUI text khớp từ khóa.") end

    add("")
    add("--- NPC / OBJECTS IN WORKSPACE ---")
    local worldCount = 0
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("Model") and matchesKeyword(obj.Name) then
            local pos = safeGet(function()
                local part = obj:FindFirstChild("HumanoidRootPart") or obj.PrimaryPart
                return part and tostring(part.Position) or "no-part"
            end, "unknown")
            add("MODEL: " .. obj:GetFullName() .. " | " .. pos)
            worldCount = worldCount + 1
            if worldCount >= 45 then break end
        end
    end
    if worldCount == 0 then add("Không thấy Model khớp từ khóa.") end

    add("")
    add("--- REMOTE NAMES (NO CALLS) ---")
    local remoteCount = 0
    for _, obj in ipairs(ReplicatedStorage:GetDescendants()) do
        if (obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction")) and matchesKeyword(obj.Name .. " " .. obj:GetFullName()) then
            add(obj.ClassName .. ": " .. obj:GetFullName())
            remoteCount = remoteCount + 1
            if remoteCount >= 35 then break end
        end
    end
    if remoteCount == 0 then add("Không thấy Remote có tên khớp từ khóa.") end

    add("")
    add("--- ISLAND / SECRET / PROGRESS VALUES ---")
    local valueCount = 0
    for _, obj in ipairs(LocalPlayer:GetDescendants()) do
        if obj:IsA("ValueBase") and matchesKeyword(obj.Name) then
            add("VALUE: " .. obj:GetFullName() .. " = " .. tostring(safeGet(function() return obj.Value end, "?")))
            valueCount = valueCount + 1
            if valueCount >= 25 then break end
        end
    end
    if valueCount == 0 then add("Không thấy ValueBase phù hợp trong Player.") end

    add("")
    add("--- LIMITATIONS ---")
    add("Client scan chi thay du lieu client dang replicate.")
    add("Khong the xac nhan trang thai server/an cua 40 secret neu game khong hien thi.")
    add("Khong goi remote, khong tu dong lam quest, khong thay doi tai khoan.")
    add("=== END ===")

    lastResults = table.concat(lines, "\n")
    output.Text = lastResults
    status.Text = "Quét xong • " .. tostring(#lines) .. " dòng"
end

scan.MouseButton1Click:Connect(function()
    status.Text = "Đang quét... vui lòng đợi"
    task.spawn(function()
        local ok, err = pcall(scanGame)
        if not ok then
            status.Text = "Lỗi quét: " .. tostring(err)
            output.Text = "SCAN ERROR:\n" .. tostring(err)
        end
    end)
end)

copy.MouseButton1Click:Connect(function()
    if lastResults == "" then
        status.Text = "Hãy bấm SCAN trước."
        return
    end
    local clipboard = setclipboard or toclipboard or (syn and syn.write_clipboard)
    if clipboard then
        local ok = pcall(function() clipboard(lastResults) end)
        status.Text = ok and "Đã copy kết quả." or "Executor từ chối clipboard; hãy copy thủ công."
    else
        status.Text = "Không hỗ trợ clipboard; giữ vào ô kết quả để copy."
    end
end)

status.Text = "Đã mở giao diện • Nhấn SCAN"
output.Text = "Giao diện đã chạy.\nNhấn SCAN để lấy thông tin cần cho Island Secrets.\nNếu không thấy giao diện, lỗi nằm ở bước tạo/parent ScreenGui hoặc loader chưa tải file mới."
