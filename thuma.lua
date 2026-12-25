
local RS = game:GetService("ReplicatedStorage")
local LP = game:GetService("Players").LocalPlayer
local PG = LP:FindFirstChild("PlayerGui")

print("===== HRB ISLAND SECRET DIAGNOSTIC =====")
print("PlaceId:", game.PlaceId)

local data = LP:FindFirstChild("Data")
local level = data and data:FindFirstChild("Level")
print("Level:", level and level.Value or "unknown")

print("===== REMOTES =====")
local remotes = RS:FindFirstChild("Remotes")
if remotes then
    for _, v in ipairs(remotes:GetChildren()) do
        if v:IsA("RemoteFunction") or v:IsA("RemoteEvent") then
            print(v.Name, v.ClassName)
        end
    end
end

print("===== GUI MATCHES =====")
local count = 0
if PG then
    for _, v in ipairs(PG:GetDescendants()) do
        local n = string.lower(v.Name)
        local txt = ""
        if v:IsA("TextLabel") or v:IsA("TextButton") then
            txt = string.lower(v.Text)
        end

        if n:find("secret") or n:find("star")
            or n:find("worldmap") or n:find("world_map")
            or n:find("progress") or n:find("rumor")
            or txt:find("secret") or txt:find("star") then
            count += 1
            print(v:GetFullName(), v.ClassName, txt)
            if count >= 100 then break end
        end
    end
end

print("===== MAP / NPC CONTAINERS =====")
local map = workspace:FindFirstChild("Map")
local npcs = workspace:FindFirstChild("NPCs")
print("Map:", map and map:GetFullName() or "missing")
print("NPCs:", npcs and npcs:GetFullName() or "missing")

if map then
    for _, v in ipairs(map:GetChildren()) do
        print("MAP:", v.Name, v.ClassName)
    end
end

print("===== END DIAGNOSTIC =====")
