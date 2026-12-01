-- Chaos Mode 0.3: standalone Roblox Studio entity test.
-- Install as a Script in ServerScriptService in your own experience.
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local SPEED = 45 -- studs per second
local HIT_RADIUS = 12
local SINK_DEPTH = 18
local SINK_TIME = 0.8
local entity = workspace:WaitForChild("monika", 10)
assert(entity and entity:IsA("BasePart"), "Expected a BasePart named monika in Workspace")

-- Explicit test destination takes priority. Otherwise find the nearest door
-- in the experience, regardless of capitalization (Door, door, etc.).
local function resolveDestination()
    local marker = workspace:FindFirstChild("EntityDestination")
    if marker and marker:IsA("BasePart") then
        return marker, true
    end

    local nearest, nearestDistance = nil, math.huge
    for _, object in workspace:GetDescendants() do
        if string.lower(object.Name) == "door"
            and (object:IsA("BasePart") or object:IsA("Model"))
            and not object:IsDescendantOf(entity) then
            local distance = (object:GetPivot().Position - entity.Position).Magnitude
            if distance < nearestDistance then
                nearest = object
                nearestDistance = distance
            end
        end
    end
    return nearest, false
end

local destination, isMarker = resolveDestination()
assert(destination, "No EntityDestination, Door or door found")
local destinationPosition = destination:GetPivot().Position
print("monika: destination = " .. destination:GetFullName())

local function getSound(name)
    local sound = entity:FindFirstChild(name, true)
    assert(sound and sound:IsA("Sound"), "Missing Sound: " .. name)
    return sound
end
local arrival = getSound("arrival")
local rushing = getSound("rushing")
local leave = getSound("leave")
local scare = getSound("jumpscare")
arrival.Looped = false
rushing.Looped = true
leave.Looped = false
entity.Anchored = true
entity.CanCollide = false
entity.CanTouch = false

local floorParams = RaycastParams.new()
floorParams.FilterType = Enum.RaycastFilterType.Exclude
floorParams.RespectCanCollide = true
local function floorAt(position)
    local exclude = {entity, destination}
    for _, player in Players:GetPlayers() do
        if player.Character then table.insert(exclude, player.Character) end
    end
    floorParams.FilterDescendantsInstances = exclude
    return workspace:Raycast(position + Vector3.new(0, 3, 0), Vector3.new(0, -100, 0), floorParams)
end
local startFloor = floorAt(entity.Position)
local endFloor = floorAt(destinationPosition)
assert(startFloor and endFloor, "Both entity and destination must be above a floor")
local height = entity.Position.Y - startFloor.Position.Y
local orientation = entity.CFrame.Rotation
local lastFloorY = startFloor.Position.Y

local path = PathfindingService:CreatePath({
    AgentRadius = 1.5, AgentHeight = 5, AgentCanJump = false,
    WaypointSpacing = 3,
})
local function compute()
    local floor = floorAt(entity.Position)
    if not floor then return nil end
    local ok, err = pcall(function()
        path:ComputeAsync(floor.Position + Vector3.new(0, 2, 0),
            endFloor.Position + Vector3.new(0, 2, 0))
    end)
    if not ok or path.Status ~= Enum.PathStatus.Success then
        warn("monika: no walkable path", err)
        return nil
    end
    return path:GetWaypoints()
end

local caught = {}
local function jumpscare(player, humanoid)
    if caught[humanoid] then return end
    caught[humanoid] = true
    local audio = scare:Clone()
    task.spawn(function()
        local playerGui = player:FindFirstChildOfClass("PlayerGui")
        if not playerGui or not humanoid.Parent or humanoid.Health <= 0 then
            audio:Destroy()
            return
        end
        local gui = Instance.new("ScreenGui")
        gui.Name = "MonikaJumpscare"
        gui.IgnoreGuiInset = true
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 99999
        gui.Enabled = false
        gui.Parent = playerGui

        local bg = Instance.new("Frame")
        bg.Size = UDim2.fromScale(1, 1)
        bg.BackgroundColor3 = Color3.new(0, 0, 0)
        bg.BorderSizePixel = 0
        bg.Parent = gui

        local image = Instance.new("ImageLabel")
        image.Image = "rbxassetid://2940721159"
        image.BackgroundTransparency = 1
        image.AnchorPoint = Vector2.new(0.5, 0.5)
        image.Position = UDim2.fromScale(0.5, 0.5)
        image.Size = UDim2.fromScale(0.1, 0.1)
        image.ScaleType = Enum.ScaleType.Fit
        image.Parent = bg

        audio.Looped = false
        audio.Parent = gui
        -- Reveal immediately rather than showing a black loading screen.
        if not humanoid.Parent or humanoid.Health <= 0 then
            gui:Destroy()
            return
        end
        gui.Enabled = true
        audio:Play()

        local zoom = TweenService:Create(
            image,
            TweenInfo.new(0.18, Enum.EasingStyle.Exponential, Enum.EasingDirection.Out),
            {Size = UDim2.fromScale(1.45, 1.45)}
        )
        zoom:Play()
        zoom.Completed:Wait()
        if humanoid.Parent and humanoid.Health > 0 then
            humanoid.Health = 0
        end
        local untilTime = os.clock() + 0.25
        while gui.Parent and os.clock() < untilTime do
            image.Position = UDim2.fromScale(
                0.5 + math.random(-20, 20) / 1000,
                0.5 + math.random(-20, 20) / 1000
            )
            image.Rotation = math.random(-7, 7)
            task.wait(0.05)
        end
        gui:Destroy()
    end)
end

local function damageCheck()
    for _, player in Players:GetPlayers() do
        local character = player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        -- Your own closet controller should set character attribute Hiding.
        if root and humanoid and humanoid.Health > 0 and not caught[humanoid] and not character:GetAttribute("Hiding") then
            local delta = root.Position - entity.Position
            if delta.Magnitude <= HIT_RADIUS then
                local params = RaycastParams.new()
                params.FilterType = Enum.RaycastFilterType.Exclude
                params.FilterDescendantsInstances = isMarker and {entity, destination, character} or {entity, character}
                params.RespectCanCollide = true
                if not workspace:Raycast(entity.Position, delta, params) then
                    jumpscare(player, humanoid)
                end
            end
        end
    end
end

local function moveTo(target, blocked)
    while entity.Parent do
        if blocked() then return false end
        local dt = RunService.Heartbeat:Wait()
        local pos = entity.Position
        local delta = Vector3.new(target.X - pos.X, 0, target.Z - pos.Z)
        if delta.Magnitude < 0.08 then return true end
        local step = math.min(SPEED * math.min(dt, 0.05), delta.Magnitude)
        local nextPos = pos + delta.Unit * step
        -- Sample the floor under the next point, not the sprite center.
        local floor = floorAt(Vector3.new(nextPos.X, lastFloorY + 2, nextPos.Z))
        if floor then lastFloorY = floor.Position.Y end
        entity.CFrame = CFrame.new(nextPos.X, lastFloorY + height, nextPos.Z) * orientation
        damageCheck()
    end
    return false
end

local function waitForArrival()
    -- Bound the wait in case audio is unavailable or not permitted.
    local deadline = os.clock() + 8
    while not arrival.IsLoaded and os.clock() < deadline do task.wait(0.1) end
    if not arrival.IsLoaded then
        warn("monika: arrival audio not loaded; using 5 second warning")
        task.wait(5)
        return
    end
    local finished = false
    local connection = arrival.Ended:Connect(function() finished = true end)
    arrival:Play()
    local stopAt = os.clock() + arrival.TimeLength / math.max(arrival.PlaybackSpeed, 0.05) + 1
    while not finished and os.clock() < stopAt do task.wait(0.05) end
    connection:Disconnect()
    arrival:Stop()
end

task.wait(2)
local waypoints = compute()
if not waypoints then return end
waitForArrival()
rushing:Play()
local completed = false
for attempt = 1, 3 do
    local blockedIndex = math.huge
    local connection = path.Blocked:Connect(function(index)
        blockedIndex = math.min(blockedIndex, index)
    end)
    completed = true
    for i, waypoint in ipairs(waypoints) do
        if not moveTo(waypoint.Position, function() return blockedIndex >= i and blockedIndex ~= math.huge end) then
            completed = false
            break
        end
    end
    connection:Disconnect()
    if completed then break end
    waypoints = compute()
    if not waypoints then break end
end
rushing:Stop()
if not completed then warn("monika: path blocked; ending encounter safely") end
-- No damage checks during the exit animation.
leave:Play()
local tween = TweenService:Create(entity, TweenInfo.new(SINK_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
    CFrame = entity.CFrame - Vector3.new(0, SINK_DEPTH, 0)
})
tween:Play()
tween.Completed:Wait()
-- Keep the sound alive until its tail ends, within a bounded time.
local deadline = os.clock() + 10
while leave.IsPlaying and os.clock() < deadline do task.wait(0.1) end
entity:Destroy()
