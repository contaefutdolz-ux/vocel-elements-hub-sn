--// arena voxel elements — v3 (Delta-compatible)
--// follow + kill aura + aimbot + esquiva por estado + auto farm + UI minimizável
--// bolha "M" abre/fecha | botão "parar" desliga tudo | End descarrega (PC)

if getgenv().MilkUnload then pcall(getgenv().MilkUnload) end

local cloneref = cloneref or function(x) return x end
local Players = cloneref(game:GetService("Players"))
local RunService = cloneref(game:GetService("RunService"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local TweenService = cloneref(game:GetService("TweenService"))
local Workspace = cloneref(game:GetService("Workspace"))

local VIM = nil
pcall(function() VIM = game:GetService("VirtualInputManager") end)

local hasKeypress = (type(keypress) == "function")
local hasKeyrelease = (type(keyrelease) == "function")
local hasMouse1click = (type(mouse1click) == "function")
local hasFiretouch = (type(firetouchinterest) == "function")

local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

local cfg = {
	follow = false,
	killAura = true,
	aimbot = true,
	teamCheck = true,
	autoNext = true,
	dodge = true,
	autoFarm = false,
	useSkills = true,
	masterEnabled = true,

	offset = CFrame.new(0, 0, 4),
	auraRange = 14,
	farmRange = 18,
	attackDelay = 0.1,
	aimPart = "HumanoidRootPart",
	predict = 0.09,

	dodgeHeight = 120,
	dodgeRange = 90,
	dodgeBuffer = 0.25,
	dodgeMinTime = 0.3,
	dodgeMaxHold = 3,
	dodgeRearm = 0.15,

	skillKeys = { Enum.KeyCode.Z, Enum.KeyCode.X, Enum.KeyCode.C, Enum.KeyCode.V },
	skillDelay = 0.35,

	toggleKey = Enum.KeyCode.RightShift,
	unloadKey = Enum.KeyCode.End,
	attackRemote = nil :: RemoteEvent?,
}

local conns: { RBXScriptConnection } = {}
local current: Player? = nil
local lastAttack, lastClick, lastSkill = 0, 0, 0
local skillIdx = 1

local dodging = false
local skyCFrame: CFrame? = nil
local originCFrame: CFrame? = nil
local skyEnter = 0
local threatUntil = 0
local rearmUntil = 0
local lastHealth = 0

local refreshList: () -> () = function() end
local refreshToggles: () -> () = function() end

--// ---------- helpers ----------

local function alive(plr: Player?): (Model?, Humanoid?, BasePart?)
	if not plr then return nil end
	local char = plr.Character
	if not char then return nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or hum.Health <= 0 or not root then return nil end
	return char, hum, root
end

local function isEnemy(plr: Player): boolean
	if plr == LocalPlayer then return false end
	if not cfg.teamCheck then return true end
	if plr.Team == nil or LocalPlayer.Team == nil then return true end
	return plr.Team ~= LocalPlayer.Team
end

local function nextTarget()
	local _, _, myRoot = alive(LocalPlayer)
	local list: { Player } = {}
	for _, plr in Players:GetPlayers() do
		if isEnemy(plr) and alive(plr) then table.insert(list, plr) end
	end

	if cfg.autoFarm and myRoot then
		table.sort(list, function(a, b)
			local _, _, ra = alive(a)
			local _, _, rb = alive(b)
			if not ra or not rb then return false end
			return (ra.Position - myRoot.Position).Magnitude < (rb.Position - myRoot.Position).Magnitude
		end)
		current = list[1]
	else
		table.sort(list, function(a, b) return a.Name < b.Name end)
		local last = getgenv().MilkLastTarget
		current = nil
		for _, plr in list do
			if plr ~= last then current = plr break end
		end
		if not current then current = list[1] end
	end
	getgenv().MilkLastTarget = current
	refreshList()
end

local function nearestEnemy(from: Vector3): Player?
	local best, bestDist = nil, math.huge
	for _, plr in Players:GetPlayers() do
		if isEnemy(plr) then
			local _, _, root = alive(plr)
			if root then
				local d = (root.Position - from).Magnitude
				if d < bestDist then best, bestDist = plr, d end
			end
		end
	end
	return best
end

--// ---------- ataque ----------

local function attack(targetChar: Model, targetRoot: BasePart)
	if not cfg.masterEnabled then return end
	local now = os.clock()
	if now - lastAttack < cfg.attackDelay then return end
	lastAttack = now

	local myChar = LocalPlayer.Character
	if not myChar then return end

	if cfg.attackRemote then
		pcall(function() cfg.attackRemote:FireServer(targetChar, targetRoot.Position) end)
	end

	local tool = myChar:FindFirstChildOfClass("Tool")
	if tool then
		pcall(function() tool:Activate() end)
		local handle = tool:FindFirstChild("Handle") :: BasePart?
		if handle and hasFiretouch then
			pcall(function()
				firetouchinterest(handle, targetRoot, 0)
				firetouchinterest(handle, targetRoot, 1)
			end)
		end
	end
end

local function ensureTool()
	local char = LocalPlayer.Character
	if not char or char:FindFirstChildOfClass("Tool") then return end
	local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
	local first = bp and bp:FindFirstChildOfClass("Tool")
	local hum = char:FindFirstChildOfClass("Humanoid")
	if first and hum then pcall(function() hum:EquipTool(first) end) end
end

local function tapKey(key: Enum.KeyCode)
	task.spawn(function()
		if hasKeypress and hasKeyrelease then
			pcall(keypress, key)
			task.wait(0.03)
			pcall(keyrelease, key)
		elseif VIM then
			pcall(function() VIM:SendKeyEvent(true, key, false, game) end)
			task.wait(0.03)
			pcall(function() VIM:SendKeyEvent(false, key, false, game) end)
		end
	end)
end

local function clickScreen()
	local c = Camera.ViewportSize / 2
	task.spawn(function()
		if hasMouse1click then
			pcall(mouse1click)
		elseif VIM then
			pcall(function() VIM:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 0) end)
			task.wait(0.03)
			pcall(function() VIM:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 0) end)
		end
	end)
end

local function farmStep(tChar: Model, tRoot: BasePart, myRoot: BasePart)
	ensureTool()
	if (tRoot.Position - myRoot.Position).Magnitude > cfg.farmRange then return end
	attack(tChar, tRoot)
	local now = os.clock()
	if now - lastClick >= cfg.attackDelay then
		lastClick = now
		clickScreen()
	end
	if cfg.useSkills and #cfg.skillKeys > 0 and now - lastSkill >= cfg.skillDelay then
		lastSkill = now
		tapKey(cfg.skillKeys[skillIdx])
		skillIdx = skillIdx % #cfg.skillKeys + 1
	end
end

--// ---------- esquiva ----------

local function pushThreat(seconds: number)
	local t = os.clock() + math.min(seconds, cfg.dodgeMaxHold + 1)
	if t > threatUntil then threatUntil = t end
end

local IGNORE = { "idle", "walk", "run", "jump", "fall", "land", "sit", "climb", "swim", "pose", "emote", "dance", "wave", "laugh", "cheer", "point", "salute", "toolnone" }
local KEYWORDS = { "attack", "slash", "swing", "punch", "kick", "cast", "skill", "ability", "shoot", "fire", "hit", "m1", "combo", "strike", "slam", "ult", "spell", "beam", "blast" }

local function isThreat(track: AnimationTrack): boolean
	local n = string.lower(track.Name)
	for _, w in IGNORE do
		if string.find(n, w, 1, true) then return false end
	end
	local p = track.Priority
	if p == Enum.AnimationPriority.Action or p == Enum.AnimationPriority.Action2
		or p == Enum.AnimationPriority.Action3 or p == Enum.AnimationPriority.Action4 then
		return true
	end
	for _, w in KEYWORDS do
		if string.find(n, w, 1, true) then return true end
	end
	return (not track.Looped) and track.Length < 3
end

local function scanThreats(myRoot: BasePart)
	for _, plr in Players:GetPlayers() do
		if isEnemy(plr) then
			local char, hum, root = alive(plr)
			if char and hum and root and (root.Position - myRoot.Position).Magnitude <= cfg.dodgeRange then
				local animator = hum:FindFirstChildOfClass("Animator")
				if animator then
					for _, tr in animator:GetPlayingAnimationTracks() do
						if isThreat(tr) then
							local len = tr.Length > 0 and tr.Length or 0.5
							local remain = math.max((len - tr.TimePosition) / math.max(tr.Speed, 0.1), 0.3)
							pushThreat(remain + cfg.dodgeBuffer)
						end
					end
				end
			end
		end
	end
end

local function enterSky(myRoot: BasePart)
	dodging = true
	skyEnter = os.clock()
	originCFrame = myRoot.CFrame
	skyCFrame = myRoot.CFrame + Vector3.new(0, cfg.dodgeHeight, 0)
	myRoot.CFrame = skyCFrame :: CFrame
	myRoot.AssemblyLinearVelocity = Vector3.zero
end

local function exitSky(myRoot: BasePart)
	local _, _, tRoot = alive(current)
	if cfg.follow and tRoot then
		myRoot.CFrame = tRoot.CFrame * cfg.offset
	elseif originCFrame then
		myRoot.CFrame = originCFrame
	end
	myRoot.AssemblyLinearVelocity = Vector3.zero
	dodging = false
	skyCFrame = nil
end

table.insert(conns, Workspace.DescendantAdded:Connect(function(inst)
	if not cfg.dodge or not inst:IsA("BasePart") then return end
	task.defer(function()
		local _, _, myRoot = alive(LocalPlayer)
		if not myRoot or not inst.Parent then return end
		if LocalPlayer.Character and inst:IsDescendantOf(LocalPlayer.Character) then return end
		for _, plr in Players:GetPlayers() do
			if plr.Character and inst:IsDescendantOf(plr.Character) then return end
		end
		local vel = inst.AssemblyLinearVelocity
		if vel.Magnitude < 25 then return end
		local toMe = myRoot.Position - inst.Position
		if toMe.Magnitude > 120 or toMe.Magnitude < 1 then return end
		if vel.Unit:Dot(toMe.Unit) > 0.7 then
			pushThreat(math.clamp(toMe.Magnitude / vel.Magnitude, 0.3, 2) + cfg.dodgeBuffer)
		end
	end)
end))

--// ---------- loops ----------

table.insert(conns, Players.PlayerAdded:Connect(function() task.defer(refreshList) end))

table.insert(conns, Players.PlayerRemoving:Connect(function(plr)
	if plr == current then
		current = nil
		if (cfg.autoNext or cfg.autoFarm) and cfg.follow then nextTarget() end
	end
	task.defer(refreshList)
end))

table.insert(conns, RunService.Heartbeat:Connect(function()
	Camera = Workspace.CurrentCamera
	local _, myHum, myRoot = alive(LocalPlayer)
	if not myRoot or not myHum then return end
	local now = os.clock()

	if cfg.dodge then
		if lastHealth > 0 and myHum.Health < lastHealth - 0.5 then
			pushThreat(cfg.dodgeBuffer + 0.7)
		end
		scanThreats(myRoot)
	end
	lastHealth = myHum.Health

	if dodging then
		local over = now >= threatUntil and now - skyEnter >= cfg.dodgeMinTime
		local capped = now - skyEnter >= cfg.dodgeMaxHold
		if not cfg.dodge or over or capped then
			if capped and not over then rearmUntil = now + cfg.dodgeRearm end
			exitSky(myRoot)
		else
			myRoot.CFrame = skyCFrame :: CFrame
			myRoot.AssemblyLinearVelocity = Vector3.zero
			return
		end
	elseif cfg.dodge and now < threatUntil and now >= rearmUntil then
		enterSky(myRoot)
		return
	end

	if not cfg.masterEnabled then return end

	if cfg.killAura then
		for _, plr in Players:GetPlayers() do
			if isEnemy(plr) then
				local char, _, root = alive(plr)
				if char and root and (root.Position - myRoot.Position).Magnitude <= cfg.auraRange then
					attack(char, root)
				end
			end
		end
	end

	if not cfg.follow then return end

	local tChar, _, tRoot = alive(current)
	if not tChar or not tRoot then
		if cfg.autoNext or cfg.autoFarm then
			nextTarget()
			tChar, _, tRoot = alive(current)
		end
		if not tChar or not tRoot then return end
	end

	myRoot.CFrame = tRoot.CFrame * cfg.offset
	myRoot.AssemblyLinearVelocity = Vector3.zero

	if cfg.autoFarm then farmStep(tChar, tRoot, myRoot) end
end))

table.insert(conns, RunService.RenderStepped:Connect(function()
	if not cfg.aimbot or not cfg.masterEnabled then return end
	local _, _, myRoot = alive(LocalPlayer)
	if not myRoot then return end

	local target = current
	if not alive(target) then target = nearestEnemy(myRoot.Position) end
	local char, _, root = alive(target)
	if not char or not root then return end

	local part = (char:FindFirstChild(cfg.aimPart) or root) :: BasePart
	local aimPos = part.Position + part.AssemblyLinearVelocity * cfg.predict
	Camera.CFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
end))

--// ---------- UI ----------

local function guiParent(): Instance
	local ok, hui = pcall(function() return gethui and gethui() end)
	if ok and hui then return hui end
	local ok2, core = pcall(function() return cloneref(game:GetService("CoreGui")) end)
	if ok2 and core then return core end
	return LocalPlayer:WaitForChild("PlayerGui")
end

local gui = Instance.new("ScreenGui")
gui.Name = "MilkArenaUI"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = guiParent()

local BG = Color3.fromRGB(18, 18, 22)
local PANEL = Color3.fromRGB(28, 28, 34)
local ACCENT = Color3.fromRGB(92, 140, 255)
local TEXT = Color3.fromRGB(235, 235, 240)
local DIM = Color3.fromRGB(140, 140, 150)

local function corner(inst: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = inst
end

local function makeDraggable(handle: GuiObject, target: GuiObject, onTap: (() -> ())?)
	local dragging, dragStart, startPos, moved = false, Vector2.zero, target.Position, 0
	handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			moved = 0
			dragStart = Vector2.new(input.Position.X, input.Position.Y)
			startPos = target.Position
		end
	end)
	table.insert(conns, UserInputService.InputChanged:Connect(function(input)
		if not dragging then return end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local d = Vector2.new(input.Position.X, input.Position.Y) - dragStart
			moved = math.max(moved, d.Magnitude)
			target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))
	table.insert(conns, UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			if onTap and moved < 6 then onTap() end
		end
	end))
end

local FULL_H = 480
local BAR_H = 34

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(300, FULL_H)
main.Position = UDim2.new(0, 70, 0.5, -FULL_H / 2)
main.BackgroundColor3 = BG
main.BorderSizePixel = 0
main.ClipsDescendants = true
main.Parent = gui
corner(main, 10)

local bar = Instance.new("Frame")
bar.Size = UDim2.new(1, 0, 0, BAR_H)
bar.BackgroundColor3 = PANEL
bar.BorderSizePixel = 0
bar.Parent = main

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -74, 1, 0)
title.Position = UDim2.fromOffset(12, 0)
title.BackgroundTransparency = 1
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.TextColor3 = TEXT
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "milk  |  arena voxel"
title.Parent = bar
makeDraggable(title, main)

local function barButton(text: string, xFromRight: number): TextButton
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(26, 22)
	b.Position = UDim2.new(1, -xFromRight, 0, 6)
	b.BackgroundColor3 = BG
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.Font = Enum.Font.GothamBold
	b.TextSize = 14
	b.TextColor3 = TEXT
	b.Text = text
	b.Parent = bar
	corner(b, 6)
	return b
end
local minBtn = barButton("–", 62)
local closeBtn = barButton("×", 32)

local body = Instance.new("Frame")
body.Size = UDim2.new(1, 0, 1, -BAR_H)
body.Position = UDim2.fromOffset(0, BAR_H)
body.BackgroundTransparency = 1
body.Parent = main

local bubble = Instance.new("TextButton")
bubble.Size = UDim2.fromOffset(44, 44)
bubble.Position = UDim2.new(0, 14, 0.5, -22)
bubble.BackgroundColor3 = ACCENT
bubble.BorderSizePixel = 0
bubble.AutoButtonColor = false
bubble.Font = Enum.Font.GothamBold
bubble.TextSize = 18
bubble.TextColor3 = Color3.new(1, 1, 1)
bubble.Text = "M"
bubble.ZIndex = 10
bubble.Parent = gui
corner(bubble, 22)

local minimized = false

local function setMinimized(v: boolean)
	minimized = v
	minBtn.Text = v and "+" or "–"
	if v then
		body.Visible = false
		TweenService:Create(main, TweenInfo.new(0.15), { Size = UDim2.fromOffset(300, BAR_H) }):Play()
	else
		TweenService:Create(main, TweenInfo.new(0.15), { Size = UDim2.fromOffset(300, FULL_H) }):Play()
		task.delay(0.16, function()
			if not minimized then body.Visible = true end
		end)
	end
end

local function setOpen(v: boolean)
	main.Visible = v
	bubble.BackgroundColor3 = v and ACCENT or PANEL
end

minBtn.MouseButton1Click:Connect(function() setMinimized(not minimized) end)
closeBtn.MouseButton1Click:Connect(function() setOpen(false) end)
makeDraggable(bubble, bubble, function() setOpen(not main.Visible) end)

local toggleDefs = {
	{ "seguir alvo", "follow" },
	{ "aimbot", "aimbot" },
	{ "kill aura", "killAura" },
	{ "esquivar", "dodge" },
	{ "auto farm", "autoFarm" },
	{ "usar skills", "useSkills" },
	{ "auto próximo", "autoNext" },
	{ "team check", "teamCheck" },
}
local toggleButtons: { [string]: TextButton } = {}

local grid = Instance.new("Frame")
grid.Size = UDim2.new(1, -20, 0, 152)
grid.Position = UDim2.fromOffset(10, 8)
grid.BackgroundTransparency = 1
grid.Parent = body
local gl = Instance.new("UIGridLayout")
gl.CellSize = UDim2.new(0.5, -4, 0, 32)
gl.CellPadding = UDim2.fromOffset(8, 6)
gl.Parent = grid

refreshToggles = function()
	for _, def in toggleDefs do
		local btn = toggleButtons[def[2]]
		if btn then
			local on = cfg[def[2]]
			btn.BackgroundColor3 = on and ACCENT or PANEL
			btn.TextColor3 = on and Color3.new(1, 1, 1) or DIM
		end
	end
end

for _, def in toggleDefs do
	local btn = Instance.new("TextButton")
	btn.AutoButtonColor = false
	btn.Font = Enum.Font.GothamMedium
	btn.TextSize = 12
	btn.Text = def[1]
	btn.BorderSizePixel = 0
	btn.Parent = grid
	corner(btn, 8)
	toggleButtons[def[2]] = btn
	btn.MouseButton1Click:Connect(function()
		local key = def[2]
		cfg[key] = not cfg[key]
		if key == "autoFarm" then
			if cfg.autoFarm then
				cfg.follow, cfg.killAura, cfg.aimbot, cfg.autoNext = true, true, true, true
				nextTarget()
			else
				cfg.follow = false
				current = nil
				refreshList()
			end
		elseif key == "follow" and cfg.follow and not alive(current) then
			nextTarget()
		end
		refreshToggles()
	end)
end

local listTitle = Instance.new("TextLabel")
listTitle.Size = UDim2.new(1, -20, 0, 22)
listTitle.Position = UDim2.fromOffset(10, 168)
listTitle.BackgroundTransparency = 1
listTitle.Font = Enum.Font.GothamMedium
listTitle.TextSize = 12
listTitle.TextColor3 = DIM
listTitle.TextXAlignment = Enum.TextXAlignment.Left
listTitle.Text = "jogadores — clique pra dar tp e seguir"
listTitle.Parent = body

local list = Instance.new("ScrollingFrame")
list.Size = UDim2.new(1, -20, 1, -246)
list.Position = UDim2.fromOffset(10, 192)
list.BackgroundColor3 = PANEL
list.BorderSizePixel = 0
list.ScrollBarThickness = 4
list.CanvasSize = UDim2.new()
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.Parent = body
corner(list, 8)
local ll = Instance.new("UIListLayout")
ll.Padding = UDim.new(0, 4)
ll.Parent = list
local lp = Instance.new("UIPadding")
lp.PaddingTop, lp.PaddingLeft, lp.PaddingRight, lp.PaddingBottom = UDim.new(0, 4), UDim.new(0, 4), UDim.new(0, 4), UDim.new(0, 4)
lp.Parent = list

local stopBtn = Instance.new("TextButton")
stopBtn.Size = UDim2.new(1, -20, 0, 30)
stopBtn.Position = UDim2.new(0, 10, 1, -38)
stopBtn.BackgroundColor3 = PANEL
stopBtn.BorderSizePixel = 0
stopBtn.Font = Enum.Font.GothamMedium
stopBtn.TextSize = 12
stopBtn.TextColor3 = TEXT
stopBtn.Text = "parar de seguir"
stopBtn.Parent = body
corner(stopBtn, 8)
stopBtn.MouseButton1Click:Connect(function()
	cfg.follow = false
	cfg.autoFarm = false
	current = nil
	refreshToggles()
	refreshList()
end)

local playerButtons: { [Player]: TextButton } = {}

local function selectPlayer(plr: Player)
	current = plr
	getgenv().MilkLastTarget = plr
	cfg.follow = true
	refreshToggles()
	refreshList()
end

refreshList = function()
	local existing = {}
	for plr, btn in playerButtons do
		if not plr.Parent then
			btn:Destroy()
			existing[plr] = nil
		end
	end
	for _, plr in Players:GetPlayers() do
		if plr ~= LocalPlayer and not playerButtons[plr] then
			local btn = Instance.new("TextButton")
			btn.Size = UDim2.new(1, 0, 0, 28)
			btn.BackgroundColor3 = BG
