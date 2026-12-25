local result = table.concat(lines, "\n")
    if setclipboard then
        local ok = pcall(setclipboard, result)
        status.Text = ok and "COPIED!" or "COPY FAILED"
    else
        status.Text = "NO CLIPBOARD API"
    end
end)

local function scan()
    log("===== HRB DIAGNOSTIC =====")
    log("PlaceId: " .. tostring(game.PlaceId))
    log("Player: " .. LP.Name)

    local data = LP:FindFirstChild("Data")
    local level = data and data:FindFirstChild("Level")
    log("Level: " .. tostring(level and level.Value or "unknown"))

    local sea = ({
        [2753915549] = "Sea 1",
        [4442272183] = "Sea 2",
        [7449423635] = "Sea 3"
    })[game.PlaceId] or "Unknown"
    log("Sea: " .. sea)

    log("\n===== REMOTES =====")
    local remotes = RS:FindFirstChild("Remotes")
    if remotes then
        for _, v in ipairs(remotes:GetChildren()) do
            if v:IsA("RemoteFunction") or v:IsA("RemoteEvent") then
                log(v.Name .. " [" .. v.ClassName .. "]")
            end
        end
    else
        log("Remotes folder missing")
    end

    log("\n===== GUI MATCHES =====")
    local count = 0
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
            log(v:GetFullName() .. " [" .. v.ClassName .. "] " .. txt)
            if count >= 100 then
                log("GUI result limit reached")
                break
            end
        end
    end
    if count == 0 then log("No matching GUI found") end

    log("\n===== MAP / NPC CONTAINERS =====")
    local map = workspace:FindFirstChild("Map")
    local npcs = workspace:FindFirstChild("NPCs")
    log("Map: " .. tostring(map and map:GetFullName() or "missing"))
    log("NPCs: " .. tostring(npcs and npcs:GetFullName() or "missing"))

    if map then
        for _, v in ipairs(map:GetChildren()) do
            log("MAP: " .. v.Name .. " [" .. v.ClassName .. "]")
        end
    end

    log("\n===== END DIAGNOSTIC =====")
    status.Text = "SCAN COMPLETE"
end

task.spawn(function()
    local ok, err = pcall(scan)
    if not ok then
        log("SCAN ERROR: " .. tostring(err))
        status.Text = "SCAN ERROR"
    end
end)
