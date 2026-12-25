local frame = Instance.new("Frame")
frame.Size = UDim2.new(0.92, 0, 0.78, 0)
frame.Position = UDim2.new(0.04, 0, 0.11, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 24, 30)
frame.BorderSizePixel = 0
frame.Parent = gui

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -16, 0, 34)
title.Position = UDim2.new(0, 8, 0, 4)
title.BackgroundTransparency = 1
title.Text = "HRB - READ-ONLY DIAGNOSTIC"
title.TextColor3 = Color3.new(1, 1, 1)
title.TextScaled = true
title.Font = Enum.Font.GothamBold
title.Parent = frame

local output = Instance.new("TextLabel")
output.Size = UDim2.new(1, -16, 1, -92)
output.Position = UDim2.new(0, 8, 0, 42)
output.BackgroundColor3 = Color3.fromRGB(10, 12, 16)
output.BorderSizePixel = 0
output.TextColor3 = Color3.fromRGB(220, 230, 240)
output.TextXAlignment = Enum.TextXAlignment.Left
output.TextYAlignment = Enum.TextYAlignment.Top
output.TextWrapped = true
output.TextSize = 13
output.Font = Enum.Font.Code
output.Text = table.concat(lines, "\n")
output.Parent = frame

local copy = Instance.new("TextButton")
copy.Size = UDim2.new(0.58, -8, 0, 36)
copy.Position = UDim2.new(0, 8, 1, -42)
copy.BackgroundColor3 = Color3.fromRGB(35, 110, 75)
copy.TextColor3 = Color3.new(1, 1, 1)
copy.Text = "COPY RESULTS"
copy.TextScaled = true
copy.Font = Enum.Font.GothamBold
copy.Parent = frame
copy.Activated:Connect(function()
    if type(setclipboard) == "function" then
        local ok = pcall(setclipboard, table.concat(lines, "\n"))
        copy.Text = ok and "COPIED" or "COPY FAILED"
    else
        copy.Text = "NO CLIPBOARD"
    end
end)

local close = Instance.new("TextButton")
close.Size = UDim2.new(0.42, -8, 0, 36)
close.Position = UDim2.new(0.58, 8, 1, -42)
close.BackgroundColor3 = Color3.fromRGB(130, 45, 45)
close.TextColor3 = Color3.new(1, 1, 1)
close.Text = "CLOSE"
close.TextScaled = true
close.Font = Enum.Font.GothamBold
close.Parent = frame
close.Activated:Connect(function() gui:Destroy() end)

print("[HRB Diagnostic] Bang ket qua da hien tren man hinh.")