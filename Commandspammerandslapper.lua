if type(getgenv) == "function" then
	if type(getgenv().PhalanxCIWS_Cleanup) == "function" then
		pcall(getgenv().PhalanxCIWS_Cleanup)
	end
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TeleportService = game:GetService("TeleportService")
local GuiService = game:GetService("GuiService")
local VirtualUser = game:GetService("VirtualUser")
local SoundService = game:GetService("SoundService")
local ChatService = game:GetService("Chat")
local TextChatService = game:GetService("TextChatService")

local LocalPlayer = Players.LocalPlayer

local TOOL_NAME = "Phalanx ciws"
local SLAP_TOOL_NAME = "GreenSlap"
local REQUEST_COMMAND_REMOTE_NAME = "requestcommand"
local FIRE_SOUND_IDS = {
	"rbxassetid://6031075932",
	"rbxassetid://138186576",
	"rbxassetid://169380219",
	"rbxassetid://9114221580",
	"rbxassetid://12222208",
}
local SOUND_REPEAT_INTERVAL = 0.032
local FIRE_SOUND_SPEED = 2.15
local SPIN_DOWN_DURATION = 0.85
local LOOP_DELAY = 0.05
local SLAP_COOLDOWN = 0.05
local COMMAND_COOLDOWN = 0.16
local MAX_SLAP_TARGETS_PER_TICK = 5
local BARREL_SPIN_SPEED = 56
local MOVE_SPEED = 24
local FALLBACK_VEC = Vector3.new(-2.67, -4.03, -3.55)
local YPOS_TOLERANCE = 3.0
local TOUCH_PROXIMITY_RADIUS = 5.5
local AIM_BEAM_TOUCH_RADIUS = 2.8
local MIN_GUN_PITCH = -1.48
local MAX_GUN_PITCH = 1.48
local SMOKE_DELAY = 3.0
local SHELL_LIFETIME = 0.85
local MAX_FIRE_STREAM_LENGTH = 260

-- Authentic US Navy Mk 15 Phalanx CIWS Color Palette
local COLOR_NAVY_HAZE_GRAY = Color3.fromRGB(154, 162, 170)
local COLOR_NAVY_DARK_GRAY = Color3.fromRGB(118, 126, 135)
local COLOR_NAVY_SEAM_GRAY = Color3.fromRGB(98, 105, 114)
local COLOR_NAVY_NAIL_GRAY = Color3.fromRGB(82, 88, 96)
local COLOR_RADOME_WHITE = Color3.fromRGB(242, 245, 248)
local COLOR_GUN_HOUSING = Color3.fromRGB(108, 115, 124)
local COLOR_GUNMETAL_DARK = Color3.fromRGB(34, 37, 42)

local BASE_TARGET_MODES = { "RANDOM", "ALL", "AIM", "AURA", "PLAYER", "YPOS", "TOUCH" }
local ESCAPED_TARGET_MODES = { "RANDOM", "ALL", "AIM", "AURA", "PLAYER", "YPOS", "TOUCH", "OTHERS" }

local MULTI_BEAM_MODES = {
	ALL = true,
	YPOS = true,
	AIM = true,
	TOUCH = true,
	OTHERS = true,
	AURA = true,
}

local COMMAND_PREFIX_CANDIDATES = { ";", ":", "/" }
local detectedCommandPrefix = nil
local isHdAdminDetected = false
local prefixProbeIndex = 1
local lastPrefixProbeTime = 0
local blockedBubbleRemotes = {}
local internalCommandBypass = false

local scriptActive = true
local equipped = false
local holdingFire = false
local autoFireEnabled = false
local escapedFromTurret = false
local followMoveEnabled = false
local lastFollowedRootPos = nil
local fireStartTime = nil
local barrelSmokeEnabled = false
local lastSlapTime = 0
local lastCommandTime = 0
local slapCursorIndex = 1
local commandCursorIndex = 1
local multiAimCursorIndex = 1
local lastMultiAimSwitchTime = 0
local lastSoundPulseTime = 0
local lastSpinDownPulseTime = 0
local spinDownStartTime = nil
local spinDownFinished = true
local lastRandomSwitchTime = 0
local pendingShellCount = 0
local activeRandomTargetPlr = nil
local aimHitPlayerNames = {}
local activeBeamSegments = {}
local touchedPlayerNames = {}
local auraRadius = 16
local yPosInputValue = 0
local activeYPosTarget = nil
local rejoiningNow = false
local savedVisibility = {}
local savedSoundVolumes = {}
local soundSuppressConn = nil
local cachedSlapEvent = nil
local lastSlapLookupTime = 0
local cachedCommandRemote = nil
local lastCommandLookupTime = 0

local targetModeIndex = 1
local selectedPlayerNames = {}

local turretFolder = nil
local turretParts = {}
local barrelItems = {}
local barrelRingItems = {}
local pitchedDetailItems = {}
local yawDetailItems = {}
local baseDetailItems = {}
local spinAngle = 0
local turretPos = nil
local turretYaw = 0
local upperYaw = 0
local gunPitch = 0
local activeSoundIdIndex = 1
local soundPool = {}
local soundPoolSet = {}
local soundPoolIdx = 1
local fireGui = nil
local equipBtn = nil
local holdBtn = nil
local modeBtn = nil
local autoFireBtn = nil
local escapeBtn = nil
local followBtn = nil
local pickerFrame = nil
local auraFrame = nil
local yPosFrame = nil
local connections = {}
local globalConnections = {}

local openPlayerPickerGui
local setEquippedState

local function trackConn(conn)
	table.insert(connections, conn)
	return conn
end

local function trackGlobalConn(conn)
	table.insert(globalConnections, conn)
	return conn
end

local function clearConnections()
	for _, conn in ipairs(connections) do
		if conn.Connected then
			conn:Disconnect()
		end
	end
	table.clear(connections)
end

local function getChar()
	return LocalPlayer.Character
end

local function getRoot()
	local char = getChar()
	return char and char:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
	local char = getChar()
	return char and char:FindFirstChildOfClass("Humanoid")
end

local function getActiveModeList()
	return escapedFromTurret and ESCAPED_TARGET_MODES or BASE_TARGET_MODES
end

local function getCurrentTargetMode()
	local modes = getActiveModeList()
	if targetModeIndex < 1 or targetModeIndex > #modes then
		targetModeIndex = 1
	end
	return modes[targetModeIndex] or "RANDOM"
end

local function updateModeButtonText()
	if modeBtn then
		modeBtn.Text = "^ (" .. getCurrentTargetMode() .. ")"
	end
end

local function isAnyFireActive()
	return scriptActive and equipped and (holdingFire or autoFireEnabled)
end

local function isOwnCiwsSound(inst)
	return soundPoolSet[inst] == true
end

local function isSlapRelatedInstance(inst)
	if not inst then
		return false
	end
	local n = string.lower(inst.Name or "")
	if string.find(n, "slap", 1, true)
		or string.find(n, "slash", 1, true)
		or string.find(n, "hit", 1, true)
		or string.find(n, "swing", 1, true)
		or string.find(n, "impact", 1, true)
		or string.find(n, "punch", 1, true)
	then
		return true
	end
	local anc = inst.Parent
	while anc and anc ~= game do
		local an = string.lower(anc.Name or "")
		if string.find(an, "slap", 1, true)
			or string.find(an, "slash", 1, true)
			or string.find(an, "greenslap", 1, true)
		then
			return true
		end
		anc = anc.Parent
	end
	return false
end

local function silenceSoundInstance(inst, forceStop)
	if not scriptActive or not inst or isOwnCiwsSound(inst) then
		return
	end
	if inst:IsA("Sound") then
		if savedSoundVolumes[inst] == nil then
			savedSoundVolumes[inst] = inst.Volume
		end
		pcall(function()
			inst.Volume = 0
			if forceStop or isSlapRelatedInstance(inst) then
				inst:Stop()
			end
		end)
	elseif inst:IsA("AudioPlayer") or inst:IsA("AudioEmitter") then
		if savedSoundVolumes[inst] == nil then
			local ok, vol = pcall(function()
				return inst.Volume
			end)
			savedSoundVolumes[inst] = ok and vol or 1
		end
		pcall(function()
			inst.Volume = 0
		end)
	end
end

local function suppressSlapAndOtherSounds(enable)
	if enable and scriptActive then
		local char = getChar()
		if char then
			for _, desc in ipairs(char:GetDescendants()) do
				if desc:IsA("Sound") or desc:IsA("AudioPlayer") or desc:IsA("AudioEmitter") then
					silenceSoundInstance(desc, isSlapRelatedInstance(desc))
				end
			end
		end
		if not soundSuppressConn then
			soundSuppressConn = game.DescendantAdded:Connect(function(desc)
				if scriptActive and equipped then
					if desc:IsA("Sound") or desc:IsA("AudioPlayer") or desc:IsA("AudioEmitter") then
						silenceSoundInstance(desc, true)
					end
				end
			end)
		end
	else
		if soundSuppressConn then
			soundSuppressConn:Disconnect()
			soundSuppressConn = nil
		end
		for inst, origVol in pairs(savedSoundVolumes) do
			if inst and inst.Parent and not isOwnCiwsSound(inst) then
				pcall(function()
					inst.Volume = origVol
				end)
			end
		end
		table.clear(savedSoundVolumes)
	end
end

-- HD Admin Detection (;) + Auto Respawn Word Suppressor (blocks/clears anything containing "respawn" even if not chatted by you)
local function checkForHdAdmin()
	if isHdAdminDetected then
		detectedCommandPrefix = ";"
		return true
	end

	for _, child in ipairs(ReplicatedStorage:GetChildren()) do
		local n = string.lower(child.Name or "")
		if string.find(n, "hdadmin", 1, true) or string.find(n, "hd admin", 1, true) or n == "hd_admin" then
			isHdAdminDetected = true
			detectedCommandPrefix = ";"
			return true
		end
	end

	local chatChannels = TextChatService:FindFirstChild("TextChannels")
	if chatChannels and chatChannels:FindFirstChild("HDAdminCommandChannel") then
		isHdAdminDetected = true
		detectedCommandPrefix = ";"
		return true
	end

	return false
end

local function hasRespawnWord(text)
	if type(text) ~= "string" or text == "" then
		return false
	end
	return string.find(string.lower(text), "respawn", 1, true) ~= nil
end

local function isBubbleChatRemoteName(name)
	if type(name) ~= "string" then
		return false
	end
	local lower = string.lower(name)
	return lower == "forcebublechat"
		or lower == "forcebubblechat"
		or lower == "bubblechat"
		or lower == "bublechat"
		or lower == "chatbubble"
		or string.find(lower, "forcebuble", 1, true) ~= nil
		or string.find(lower, "forcebubble", 1, true) ~= nil
		or string.find(lower, "bubblechat", 1, true) ~= nil
		or string.find(lower, "bublechat", 1, true) ~= nil
		or string.find(lower, "chatbubble", 1, true) ~= nil
end

local function isChatSendRemoteName(name)
	if type(name) ~= "string" then
		return false
	end
	local lower = string.lower(name)
	return lower == "saymessagerequest"
		or string.find(lower, "saymessage", 1, true) ~= nil
		or string.find(lower, "sendchat", 1, true) ~= nil
		or string.find(lower, "chatmessage", 1, true) ~= nil
end

local function containsRespawnChatPayload(...)
	for i = 1, select("#", ...) do
		local arg = select(i, ...)
		if type(arg) == "string" and hasRespawnWord(arg) then
			return true
		end
	end
	return false
end

local function clearPlayerBubblesNow()
	if not scriptActive then
		return
	end
	local char = getChar()
	if char then
		for _, desc in ipairs(char:GetDescendants()) do
			if desc:IsA("BillboardGui") then
				pcall(function()
					desc.Enabled = false
					desc:Destroy()
				end)
			end
		end
	end

	local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui and char then
		for _, child in ipairs(playerGui:GetChildren()) do
			if child:IsA("BillboardGui") and child ~= fireGui then
				local adornee = child.Adornee
				if adornee == char or (adornee and adornee:IsDescendantOf(char)) then
					pcall(function()
						child.Enabled = false
						child:Destroy()
					end)
				end
			end
		end
	end
end

local function registerBubbleChatRemote(inst)
	if not inst or not inst:IsA("RemoteEvent") then
		return
	end
	if not isBubbleChatRemoteName(inst.Name) then
		return
	end
	if blockedBubbleRemotes[inst] then
		return
	end
	blockedBubbleRemotes[inst] = true

	pcall(function()
		trackGlobalConn(inst.OnClientEvent:Connect(function(...)
			if not scriptActive then
				return
			end
			clearPlayerBubblesNow()
			task.defer(clearPlayerBubblesNow)
		end))
	end)
end

local function hookTextChatRespawnFilter()
	pcall(function()
		TextChatService.OnIncomingMessage = function(message)
			if scriptActive and message and hasRespawnWord(message.Text) then
				local props = Instance.new("TextChatMessageProperties")
				props.Text = ""
				return props
			end
			return nil
		end
	end)

	pcall(function()
		trackGlobalConn(TextChatService.SendingMessage:Connect(function(textChatMessage)
			if scriptActive and textChatMessage and hasRespawnWord(textChatMessage.Text) then
				pcall(function()
					textChatMessage.Text = ""
				end)
			end
		end))
	end)

	local function hookChannel(channel)
		if not channel or not channel:IsA("TextChannel") then
			return
		end
		trackGlobalConn(channel.MessageReceived:Connect(function(textChatMessage)
			if scriptActive and textChatMessage and hasRespawnWord(textChatMessage.Text) then
				pcall(function()
					textChatMessage.Text = ""
				end)
				clearPlayerBubblesNow()
			end
		end))
	end

	local channelsFolder = TextChatService:FindFirstChild("TextChannels")
	if channelsFolder then
		for _, ch in ipairs(channelsFolder:GetChildren()) do
			hookChannel(ch)
		end
		trackGlobalConn(channelsFolder.ChildAdded:Connect(hookChannel))
	end
end

local function hookBubbleChatAndRespawnChat()
	checkForHdAdmin()
	hookTextChatRespawnFilter()

	for _, desc in ipairs(ReplicatedStorage:GetDescendants()) do
		if desc:IsA("RemoteEvent") and isBubbleChatRemoteName(desc.Name) then
			registerBubbleChatRemote(desc)
		end
	end

	trackGlobalConn(ReplicatedStorage.DescendantAdded:Connect(function(desc)
		if not scriptActive then
			return
		end
		if desc:IsA("RemoteEvent") and isBubbleChatRemoteName(desc.Name) then
			registerBubbleChatRemote(desc)
		end
		local n = string.lower(desc.Name or "")
		if string.find(n, "hdadmin", 1, true) or string.find(n, "hd admin", 1, true) then
			isHdAdminDetected = true
			detectedCommandPrefix = ";"
		end
	end))

	if typeof(hookmetamethod) == "function" and not (type(getgenv) == "function" and getgenv().PhalanxCIWS_NamecallHooked) then
		if type(getgenv) == "function" then
			getgenv().PhalanxCIWS_NamecallHooked = true
			getgenv().PhalanxCIWS_Instance = nil
		end
		pcall(function()
			local oldNamecall
			oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
				local activeInst = type(getgenv) == "function" and getgenv().PhalanxCIWS_Instance or nil
				if activeInst and activeInst.active then
					local method = getnamecallmethod()
					if method == "FireServer" or method == "InvokeServer" then
						local remoteName = tostring(self)
						if activeInst.blockedBubbleRemotes[self] or isBubbleChatRemoteName(remoteName) then
							activeInst.clearBubbles()
							return nil
						end
						if not activeInst.internalCommandBypass and isChatSendRemoteName(remoteName) and containsRespawnChatPayload(...) then
							return nil
						end
						if not activeInst.internalCommandBypass and not string.find(string.lower(remoteName), "requestcommand", 1, true) and containsRespawnChatPayload(...) then
							return nil
						end
					end
				end
				return oldNamecall(self, ...)
			end)
		end)
	end
end

local function isBlockedRespawnAlertText(text)
	if type(text) ~= "string" or text == "" then
		return false
	end
	local lower = string.lower(text)
	return string.find(lower, "respawn", 1, true) ~= nil
		or string.find(lower, "sending command", 1, true) ~= nil
		or string.find(lower, "too fast", 1, true) ~= nil
end

local function checkAndDestroyBillboard(billboard)
	if not scriptActive or not billboard or not billboard.Parent then
		return false
	end
	if billboard == fireGui or (fireGui and billboard:IsDescendantOf(fireGui)) then
		return false
	end
	local char = getChar()
	local adornee = billboard.Adornee
	if char and (billboard:IsDescendantOf(char) or adornee == char or (adornee and adornee:IsDescendantOf(char))) then
		pcall(function()
			billboard.Enabled = false
			billboard:Destroy()
		end)
		return true
	end
	return false
end

local function handleGuiOrBubbleAdded(desc)
	if not scriptActive or not desc or not desc.Parent then
		return
	end
	if desc == fireGui or (fireGui and desc:IsDescendantOf(fireGui)) then
		return
	end

	if desc:IsA("BillboardGui") then
		if checkAndDestroyBillboard(desc) then
			return
		end
		desc:GetPropertyChangedSignal("Adornee"):Connect(function()
			checkAndDestroyBillboard(desc)
		end)
		task.defer(function()
			checkAndDestroyBillboard(desc)
		end)
		return
	end

	local billboard = desc:FindFirstAncestorWhichIsA("BillboardGui")
	if billboard then
		if checkAndDestroyBillboard(billboard) then
			return
		end
		if desc:IsA("TextLabel") and isBlockedRespawnAlertText(desc.Text) then
			pcall(function()
				billboard.Enabled = false
				billboard:Destroy()
			end)
		end
		return
	end

	-- Only remove popup toast cards for respawn/HD Admin alerts, never touch TextBoxes/chat bars
	if desc:IsA("TextLabel") and isBlockedRespawnAlertText(desc.Text) then
		local card = desc:FindFirstAncestorWhichIsA("Frame")
		if card and card ~= fireGui and not (fireGui and card:IsDescendantOf(fireGui)) then
			if not card:FindFirstChildWhichIsA("TextBox", true) and not card:FindFirstChildWhichIsA("ScrollingFrame", true) then
				pcall(function()
					card.Visible = false
					card:Destroy()
				end)
			end
		end
	end
end

local function setupBubbleAndNotificationBlockers()
	hookBubbleChatAndRespawnChat()

	local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		trackGlobalConn(playerGui.DescendantAdded:Connect(function(desc)
			if not scriptActive then
				return
			end
			handleGuiOrBubbleAdded(desc)
			if desc:IsA("TextLabel") then
				desc:GetPropertyChangedSignal("Text"):Connect(function()
					handleGuiOrBubbleAdded(desc)
				end)
			end
		end))
	end

	local function watchCharacter(char)
		if not char or not scriptActive then
			return
		end
		char.DescendantAdded:Connect(function(desc)
			if not scriptActive then
				return
			end
			if desc:IsA("BillboardGui") then
				pcall(function()
					desc.Enabled = false
					desc:Destroy()
				end)
			elseif desc:IsA("TextLabel") and isBlockedRespawnAlertText(desc.Text) then
				local bb = desc:FindFirstAncestorWhichIsA("BillboardGui")
				if bb then
					pcall(function()
						bb.Enabled = false
						bb:Destroy()
					end)
				end
			end
		end)
	end

	if getChar() then
		watchCharacter(getChar())
	end
	trackGlobalConn(LocalPlayer.CharacterAdded:Connect(watchCharacter))

	pcall(function()
		trackGlobalConn(ChatService.Chatted:Connect(function(part, message)
			if scriptActive and type(message) == "string" and hasRespawnWord(message) then
				clearPlayerBubblesNow()
				task.defer(clearPlayerBubblesNow)
			end
		end))
	end)
end

setupBubbleAndNotificationBlockers()

local function getCurrentSoundId()
	if activeSoundIdIndex < 1 or activeSoundIdIndex > #FIRE_SOUND_IDS then
		activeSoundIdIndex = 1
	end
	return FIRE_SOUND_IDS[activeSoundIdIndex]
end

local function ensureSoundPool()
	local currentId = getCurrentSoundId()
	local audioParent = workspace.CurrentCamera or SoundService
	if #soundPool == 0 then
		for i = 1, 12 do
			local s = Instance.new("Sound")
			s.Name = "PhalanxFireSound_" .. i
			s.SoundId = currentId
			s.Volume = 3
			s.PlaybackSpeed = FIRE_SOUND_SPEED
			s.Looped = false
			soundPoolSet[s] = true
			s.Parent = audioParent
			pcall(function()
				if not s.IsLoaded then
					s:Load()
				end
			end)
			table.insert(soundPool, s)
		end
	else
		for _, s in ipairs(soundPool) do
			if s then
				soundPoolSet[s] = true
				if s.Parent ~= audioParent then
					s.Parent = audioParent
				end
				if s.SoundId ~= currentId then
					s.SoundId = currentId
				end
			end
		end
	end
	return soundPool
end

local function destroySoundPool()
	spinDownStartTime = nil
	spinDownFinished = true
	for _, s in ipairs(soundPool) do
		if s then
			pcall(function()
				s:Stop()
				s:Destroy()
			end)
		end
	end
	table.clear(soundPool)
	table.clear(soundPoolSet)
end

local function stopFireSoundImmediate()
	spinDownStartTime = nil
	spinDownFinished = true
	for _, s in ipairs(soundPool) do
		if s then
			pcall(function()
				s:Stop()
				s.Volume = 0
				s.PlaybackSpeed = FIRE_SOUND_SPEED
			end)
		end
	end
end

local function playFireSoundPulse(speed, volume)
	if not scriptActive or not equipped then
		return
	end
	local pool = ensureSoundPool()
	local s = pool[soundPoolIdx]
	soundPoolIdx = (soundPoolIdx % #pool) + 1
	if not s or not s.Parent then
		return
	end

	if not s.IsLoaded and s.TimeLength == 0 and #FIRE_SOUND_IDS > 1 then
		activeSoundIdIndex = (activeSoundIdIndex % #FIRE_SOUND_IDS) + 1
		ensureSoundPool()
		s = pool[soundPoolIdx]
	end

	pcall(function()
		s.Volume = volume or 3
		s.PlaybackSpeed = speed or FIRE_SOUND_SPEED
		s:Play()
	end)
end

local function tickFireSound()
	if not scriptActive or not equipped then
		stopFireSoundImmediate()
		return
	end

	local now = os.clock()
	if isAnyFireActive() then
		spinDownStartTime = nil
		spinDownFinished = false
		if (now - lastSoundPulseTime) >= SOUND_REPEAT_INTERVAL then
			lastSoundPulseTime = now
			playFireSoundPulse(FIRE_SOUND_SPEED, 3)
		end
		return
	end

	if spinDownFinished then
		return
	end

	if not spinDownStartTime then
		spinDownStartTime = now
		lastSpinDownPulseTime = now - 0.05
	end

	local elapsed = now - spinDownStartTime
	local progress = math.clamp(elapsed / SPIN_DOWN_DURATION, 0, 1)
	if progress >= 1 then
		stopFireSoundImmediate()
		return
	end

	local currentSpeed = FIRE_SOUND_SPEED * ((1 - progress) ^ 1.8) + 0.12 * progress
	local currentVolume = 3 * (1 - progress)
	local currentInterval = SOUND_REPEAT_INTERVAL + (0.28 - SOUND_REPEAT_INTERVAL) * (progress ^ 1.5)

	for _, s in ipairs(soundPool) do
		if s and s.IsPlaying then
			pcall(function()
				s.PlaybackSpeed = currentSpeed
				s.Volume = currentVolume
			end)
		end
	end

	if (now - lastSpinDownPulseTime) >= currentInterval and currentVolume > 0.08 then
		lastSpinDownPulseTime = now
		playFireSoundPulse(currentSpeed, currentVolume)
	end
end

local function setBarrelSmokeActive(active)
	if barrelSmokeEnabled == active then
		return
	end
	barrelSmokeEnabled = active
	for _, bItem in ipairs(barrelItems) do
		if bItem and bItem.smoke then
			bItem.smoke.Enabled = active
		end
	end
end

local function tickBarrelSmoke()
	if not isAnyFireActive() then
		fireStartTime = nil
		setBarrelSmokeActive(false)
		return
	end

	local now = os.clock()
	if not fireStartTime then
		fireStartTime = now
	end

	if (now - fireStartTime) >= SMOKE_DELAY then
		setBarrelSmokeActive(true)
	end
end

local function spawnEjectedShell(originPos, ejectDir)
	if not scriptActive or not turretFolder or not turretFolder.Parent then
		return
	end

	local shell = Instance.new("Part")
	shell.Name = "CIWS_EjectedShell"
	shell.Size = Vector3.new(0.09, 0.09, 0.34)
	shell.Color = Color3.fromRGB(214, 172, 62)
	shell.Material = Enum.Material.Metal
	shell.CanCollide = false
	shell.CanTouch = false
	shell.CanQuery = false
	shell.CFrame = CFrame.lookAt(originPos, originPos + ejectDir)
	shell.AssemblyLinearVelocity = ejectDir * math.random(11, 16) + Vector3.new(0, math.random(1, 3), 0)
	shell.AssemblyAngularVelocity = Vector3.new(math.random(-20, 20), math.random(-20, 20), math.random(-20, 20))
	shell.Parent = turretFolder

	task.delay(SHELL_LIFETIME, function()
		if shell and shell.Parent then
			shell:Destroy()
		end
	end)
end

local function flushEjectedShells()
	if pendingShellCount <= 0 or not turretParts.ejectHole or not turretParts.ejectHole.Parent then
		pendingShellCount = 0
		return
	end

	local countToSpawn = math.min(pendingShellCount, 3)
	pendingShellCount = 0

	local holeCF = turretParts.ejectHole.CFrame
	local outDir = -holeCF.LookVector
	local baseDir = (outDir + Vector3.new(0, 0.12, 0)).Unit
	local spawnOrigin = holeCF.Position + outDir * 0.45

	for _ = 1, countToSpawn do
		local spread = Vector3.new(
			(math.random() - 0.5) * 0.22,
			(math.random() - 0.5) * 0.14,
			(math.random() - 0.5) * 0.22
		)
		spawnEjectedShell(spawnOrigin, (baseDir + spread).Unit)
	end
end

local function triggerInstantRejoin()
	if not scriptActive or rejoiningNow then
		return
	end
	rejoiningNow = true

	local function attemptTeleport()
		if not scriptActive then
			return
		end
		local ok = pcall(function()
			if game.JobId and game.JobId ~= "" then
				TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
			else
				TeleportService:Teleport(game.PlaceId, LocalPlayer)
			end
		end)
		if not ok then
			pcall(function()
				TeleportService:Teleport(game.PlaceId, LocalPlayer)
			end)
		end
	end

	attemptTeleport()
	task.spawn(function()
		while scriptActive and rejoiningNow do
			task.wait(0.35)
			attemptTeleport()
		end
	end)
end

local function sendAntiAfkInput()
	if not scriptActive then
		return
	end
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new(0, 0))
	end)
end

trackGlobalConn(LocalPlayer.Idled:Connect(function()
	if scriptActive then
		sendAntiAfkInput()
	end
end))

trackGlobalConn(GuiService.ErrorMessageChanged:Connect(function(msg)
	if scriptActive and msg and msg ~= "" then
		triggerInstantRejoin()
	end
end))

task.spawn(function()
	while scriptActive do
		sendAntiAfkInput()
		task.wait(45)
	end
end)

local function setClientCharacterInvisible(makeInvisible)
	local char = getChar()
	if not char then
		return
	end

	if makeInvisible then
		table.clear(savedVisibility)
		for _, desc in ipairs(char:GetDescendants()) do
			if desc:IsA("BasePart") or desc:IsA("Decal") then
				savedVisibility[desc] = {
					Transparency = desc.Transparency,
					LocalTransparencyModifier = desc:IsA("BasePart") and desc.LocalTransparencyModifier or nil,
				}
				desc.Transparency = 1
				if desc:IsA("BasePart") then
					desc.LocalTransparencyModifier = 1
				end
			elseif desc:IsA("BillboardGui") or desc:IsA("SurfaceGui") then
				savedVisibility[desc] = {
					Enabled = desc.Enabled,
				}
				desc.Enabled = false
			end
		end
	else
		for inst, state in pairs(savedVisibility) do
			if inst and inst.Parent then
				if (inst:IsA("BasePart") or inst:IsA("Decal")) and state.Transparency ~= nil then
					inst.Transparency = state.Transparency
					if inst:IsA("BasePart") and state.LocalTransparencyModifier ~= nil then
						inst.LocalTransparencyModifier = state.LocalTransparencyModifier
					end
				elseif (inst:IsA("BillboardGui") or inst:IsA("SurfaceGui")) and state.Enabled ~= nil then
					inst.Enabled = state.Enabled
				end
			end
		end
		table.clear(savedVisibility)
	end
end

local function findEventInTool(tool)
	if not tool then
		return nil
	end
	local ev = tool:FindFirstChild("Event")
	if ev and ev:IsA("RemoteEvent") then
		return ev
	end
	for _, desc in ipairs(tool:GetDescendants()) do
		if desc:IsA("RemoteEvent") then
			return desc
		end
	end
	return nil
end

local function getSlapEvent()
	if cachedSlapEvent and cachedSlapEvent.Parent and (os.clock() - lastSlapLookupTime) < 4.0 then
		return cachedSlapEvent
	end
	lastSlapLookupTime = os.clock()

	local char = getChar()
	if char then
		local ev = findEventInTool(char:FindFirstChild(SLAP_TOOL_NAME))
		if ev then
			cachedSlapEvent = ev
			return ev
		end
	end

	local backpack = LocalPlayer:FindFirstChildOfClass("Backpack")
	if backpack then
		local ev = findEventInTool(backpack:FindFirstChild(SLAP_TOOL_NAME))
		if ev then
			cachedSlapEvent = ev
			return ev
		end
	end

	local directInRS = ReplicatedStorage:FindFirstChild(SLAP_TOOL_NAME, true)
	if directInRS then
		local ev = findEventInTool(directInRS)
		if ev then
			cachedSlapEvent = ev
			return ev
		end
	end

	return cachedSlapEvent
end

local function isRequestCommandRemote(inst)
	if not inst or not (inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction")) then
		return false
	end
	local n = string.lower(inst.Name or "")
	return n == REQUEST_COMMAND_REMOTE_NAME or string.find(n, "requestcommand", 1, true) ~= nil
end

local function getRequestCommandRemote()
	if cachedCommandRemote and cachedCommandRemote.Parent and (os.clock() - lastCommandLookupTime) < 4.0 then
		return cachedCommandRemote
	end
	lastCommandLookupTime = os.clock()

	for _, desc in ipairs(ReplicatedStorage:GetDescendants()) do
		if isRequestCommandRemote(desc) then
			cachedCommandRemote = desc
			return desc
		end
	end

	return cachedCommandRemote
end

local function invokeCommandRemote(cmdRemote, cmdText)
	if not scriptActive or not cmdRemote then
		return
	end
	internalCommandBypass = true
	if cmdRemote:IsA("RemoteEvent") then
		pcall(function()
			cmdRemote:FireServer(cmdText)
		end)
	elseif cmdRemote:IsA("RemoteFunction") then
		task.spawn(function()
			pcall(function()
				cmdRemote:InvokeServer(cmdText)
			end)
		end)
	end
	internalCommandBypass = false
	clearPlayerBubblesNow()
	task.defer(clearPlayerBubblesNow)
end

local function getSupportedCommandPrefix(cmdRemote, targetName)
	if checkForHdAdmin() or detectedCommandPrefix == ";" then
		detectedCommandPrefix = ";"
		return ";"
	end
	if detectedCommandPrefix then
		return detectedCommandPrefix
	end

	local now = os.clock()
	if (now - lastPrefixProbeTime) < 0.35 then
		return nil
	end
	lastPrefixProbeTime = now

	local candidatePrefix = COMMAND_PREFIX_CANDIDATES[prefixProbeIndex]
	prefixProbeIndex = (prefixProbeIndex % #COMMAND_PREFIX_CANDIDATES) + 1

	local targetChar = nil
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Name == targetName then
			targetChar = plr.Character
			break
		end
	end

	local prevRoot = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
	local prevPos = prevRoot and prevRoot.Position

	invokeCommandRemote(cmdRemote, candidatePrefix .. "respawn " .. targetName)

	if prevPos then
		task.delay(0.28, function()
			if not scriptActive or detectedCommandPrefix then
				return
			end
			local curRoot = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
			if not curRoot or not curRoot.Parent or (curRoot.Position - prevPos).Magnitude > 12 then
				detectedCommandPrefix = candidatePrefix
			end
		end)
	end

	return candidatePrefix
end

local function getTargetRoot(targetChar)
	if not targetChar then
		return nil
	end
	return targetChar:FindFirstChild("HumanoidRootPart")
		or targetChar:FindFirstChild("Torso")
		or targetChar:FindFirstChild("UpperTorso")
end

local function isPlayerAliveAndValid(plr, allowSelf)
	if not plr or not plr.Character or not plr.Character.Parent then
		return false
	end
	if plr == LocalPlayer and not allowSelf then
		return false
	end
	local hum = plr.Character:FindFirstChildOfClass("Humanoid")
	local tRoot = getTargetRoot(plr.Character)
	return tRoot ~= nil and (not hum or hum.Health > 0)
end

local function distancePointToSegment(pt, a, b)
	local ab = b - a
	local lenSq = ab:Dot(ab)
	if lenSq <= 0.00001 then
		return (pt - a).Magnitude
	end
	local t = math.clamp((pt - a):Dot(ab) / lenSq, 0, 1)
	local closest = a + ab * t
	return (pt - closest).Magnitude
end

local function updateAimBeamTouchPlayers()
	if not isAnyFireActive() or #activeBeamSegments == 0 then
		return
	end
	local allowSelf = escapedFromTurret
	for _, plr in ipairs(Players:GetPlayers()) do
		if isPlayerAliveAndValid(plr, allowSelf) then
			local tRoot = getTargetRoot(plr.Character)
			if tRoot then
				local pos = tRoot.Position
				for _, seg in ipairs(activeBeamSegments) do
					if distancePointToSegment(pos, seg.a, seg.b) <= AIM_BEAM_TOUCH_RADIUS then
						aimHitPlayerNames[plr.Name] = true
						break
					end
				end
			end
		end
	end
end

local function getYPosPlayers()
	local matched = {}
	if activeYPosTarget == nil then
		return matched
	end
	local allowSelf = escapedFromTurret
	for _, plr in ipairs(Players:GetPlayers()) do
		if isPlayerAliveAndValid(plr, allowSelf) then
			local tRoot = getTargetRoot(plr.Character)
			if tRoot and math.abs(tRoot.Position.Y - activeYPosTarget) <= YPOS_TOLERANCE then
				table.insert(matched, plr)
			end
		end
	end
	return matched
end

local function getProximityOrigin()
	if escapedFromTurret then
		local r = getRoot()
		return (r and r.Position) or turretPos
	end
	return turretPos or (getRoot() and getRoot().Position)
end

local function updateTouchedPlayers()
	local origin = getProximityOrigin()
	if not origin then
		return
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if isPlayerAliveAndValid(plr, false) then
			local tRoot = getTargetRoot(plr.Character)
			if tRoot and (tRoot.Position - origin).Magnitude <= TOUCH_PROXIMITY_RADIUS then
				touchedPlayerNames[plr.Name] = true
			end
		end
	end
end

local function getTouchPlayers()
	updateTouchedPlayers()
	local matched = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if touchedPlayerNames[plr.Name] and isPlayerAliveAndValid(plr, false) then
			table.insert(matched, plr)
		end
	end
	return matched
end

local function pickRandomPlayer()
	local candidates = {}
	local allowSelf = escapedFromTurret
	for _, plr in ipairs(Players:GetPlayers()) do
		if isPlayerAliveAndValid(plr, allowSelf) then
			table.insert(candidates, plr)
		end
	end
	if #candidates == 0 then
		return nil
	end
	if #candidates == 1 then
		return candidates[1]
	end
	local filtered = {}
	for _, plr in ipairs(candidates) do
		if plr ~= activeRandomTargetPlr then
			table.insert(filtered, plr)
		end
	end
	local pool = (#filtered > 0) and filtered or candidates
	return pool[math.random(1, #pool)]
end

local function getAuraPlayers()
	local inAura = {}
	local origin = getProximityOrigin()
	if not origin then
		return inAura
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		if isPlayerAliveAndValid(plr, false) then
			local tRoot = getTargetRoot(plr.Character)
			if tRoot then
				local dist = (tRoot.Position - origin).Magnitude
				if dist >= 0 and dist <= auraRadius then
					table.insert(inAura, plr)
				end
			end
		end
	end

	return inAura
end

local function getOtherPlayersOnly()
	local others = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if isPlayerAliveAndValid(plr, false) then
			table.insert(others, plr)
		end
	end
	return others
end

local function getActiveTargetPlayers()
	local mode = getCurrentTargetMode()
	local list = {}

	if mode == "RANDOM" then
		local now = os.clock()
		if not isPlayerAliveAndValid(activeRandomTargetPlr, escapedFromTurret) or (now - lastRandomSwitchTime >= 1.25) then
			activeRandomTargetPlr = pickRandomPlayer()
			lastRandomSwitchTime = now
		end
		if isPlayerAliveAndValid(activeRandomTargetPlr, escapedFromTurret) then
			table.insert(list, activeRandomTargetPlr)
		end
		return list
	elseif mode == "PLAYER" then
		local allowSelf = escapedFromTurret
		for _, plr in ipairs(Players:GetPlayers()) do
			if selectedPlayerNames[plr.Name] and isPlayerAliveAndValid(plr, allowSelf) then
				table.insert(list, plr)
			end
		end
		return list
	elseif mode == "AIM" then
		updateAimBeamTouchPlayers()
		local allowSelf = escapedFromTurret
		for _, plr in ipairs(Players:GetPlayers()) do
			if aimHitPlayerNames[plr.Name] and isPlayerAliveAndValid(plr, allowSelf) then
				table.insert(list, plr)
			end
		end
		return list
	elseif mode == "AURA" then
		return getAuraPlayers()
	elseif mode == "YPOS" then
		return getYPosPlayers()
	elseif mode == "TOUCH" then
		return getTouchPlayers()
	elseif mode == "OTHERS" then
		if not escapedFromTurret then
			return list
		end
		return getOtherPlayersOnly()
	else
		local allowSelf = escapedFromTurret
		for _, plr in ipairs(Players:GetPlayers()) do
			if isPlayerAliveAndValid(plr, allowSelf) then
				table.insert(list, plr)
			end
		end
		return list
	end
end

local function getAllTargetRoots()
	local roots = {}
	for _, plr in ipairs(getActiveTargetPlayers()) do
		local tRoot = getTargetRoot(plr.Character)
		if tRoot then
			table.insert(roots, tRoot)
		end
	end
	return roots
end

local function getPrimaryAimTargetRoot()
	local mode = getCurrentTargetMode()
	local activePlayers = getActiveTargetPlayers()
	if #activePlayers == 0 then
		return nil
	end

	if MULTI_BEAM_MODES[mode] then
		local now = os.clock()
		if (now - lastMultiAimSwitchTime) >= 0.06 then
			lastMultiAimSwitchTime = now
			multiAimCursorIndex = (multiAimCursorIndex % #activePlayers) + 1
		else
			multiAimCursorIndex = ((multiAimCursorIndex - 1) % #activePlayers) + 1
		end
		local plr = activePlayers[multiAimCursorIndex]
		return plr and getTargetRoot(plr.Character) or nil
	end

	local myRoot = getRoot()
	local bestRoot = nil
	local bestDist = math.huge

	for _, plr in ipairs(activePlayers) do
		local tRoot = getTargetRoot(plr.Character)
		if tRoot then
			if myRoot then
				local d = (tRoot.Position - myRoot.Position).Magnitude
				if d < bestDist then
					bestDist = d
					bestRoot = tRoot
				end
			else
				return tRoot
			end
		end
	end

	return bestRoot
end

local function getTargetVector(targetChar)
	local myRoot = getRoot()
	local tRoot = getTargetRoot(targetChar)
	if myRoot and tRoot then
		if targetChar == getChar() then
			local angle = os.clock() * 9
			return Vector3.new(math.cos(angle) * 4.5, 4.5, math.sin(angle) * 4.5)
		end
		local delta = tRoot.Position - myRoot.Position
		if delta.Magnitude > 0.001 then
			return delta.Unit * 5
		end
	end
	return FALLBACK_VEC
end

local function fireRespawnCommands(targets)
	if not targets or #targets == 0 then
		return
	end
	local now = os.clock()
	if (now - lastCommandTime) < COMMAND_COOLDOWN then
		return
	end
	local cmdRemote = getRequestCommandRemote()
	if not cmdRemote then
		return
	end
	lastCommandTime = now

	local plr = targets[commandCursorIndex]
	commandCursorIndex = (commandCursorIndex % #targets) + 1
	if not plr or not plr.Name then
		return
	end

	local targetName = plr.Name
	local prefixToUse = getSupportedCommandPrefix(cmdRemote, targetName)
	if prefixToUse then
		invokeCommandRemote(cmdRemote, prefixToUse .. "respawn " .. targetName)
	end
end

local function triggerSlapRemote()
	if not scriptActive then
		return
	end
	local now = os.clock()
	if now - lastSlapTime < SLAP_COOLDOWN then
		return
	end

	local event = getSlapEvent()
	lastSlapTime = now

	local mode = getCurrentTargetMode()
	local targets = (mode == "AURA") and getAuraPlayers() or getActiveTargetPlayers()
	local totalTargets = #targets
	if totalTargets == 0 then
		return
	end

	fireRespawnCommands(targets)

	local batchCount = math.min(totalTargets, MAX_SLAP_TARGETS_PER_TICK)
	local repeatCount = 0

	for step = 0, batchCount - 1 do
		if not isAnyFireActive() then
			break
		end
		local idx = ((slapCursorIndex + step - 1) % totalTargets) + 1
		local plr = targets[idx]
		local targetChar = plr and plr.Character
		if targetChar and targetChar.Parent then
			local vecArg = getTargetVector(targetChar)
			if event then
				pcall(function()
					event:FireServer("slash", targetChar, vecArg)
				end)
			end
			repeatCount += 1
		end
	end

	slapCursorIndex = (slapCursorIndex % totalTargets) + 1

	if isAnyFireActive() then
		pendingShellCount += math.max(1, repeatCount)
	end
end

local function refreshFollowButtonVisuals()
	if not followBtn then
		return
	end
	followBtn.Visible = equipped and escapedFromTurret
	if followMoveEnabled then
		followBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 85)
		followBtn.Text = "Follow: ON"
	else
		followBtn.BackgroundColor3 = Color3.fromRGB(65, 70, 80)
		followBtn.Text = "Follow: OFF"
	end
end

local function refreshEscapeButtonVisuals()
	if escapeBtn then
		if escapedFromTurret then
			escapeBtn.BackgroundColor3 = Color3.fromRGB(220, 145, 30)
			escapeBtn.Text = "unescape"
		else
			escapeBtn.BackgroundColor3 = Color3.fromRGB(55, 110, 185)
			escapeBtn.Text = "escaped"
		end
	end
	refreshFollowButtonVisuals()
end

local function toggleEscapedState()
	if not equipped then
		return
	end

	escapedFromTurret = not escapedFromTurret
	local hum = getHumanoid()
	local root = getRoot()

	if escapedFromTurret then
		followMoveEnabled = false
		lastFollowedRootPos = root and root.Position or nil
		setClientCharacterInvisible(false)
		if hum then
			hum.Sit = false
			hum.PlatformStand = false
		end
		local basePos = turretPos or (root and root.Position) or Vector3.new(0, 5, 0)
		if root then
			root.CFrame = CFrame.new(basePos + Vector3.new(6.5, 1.5, 0))
			lastFollowedRootPos = root.Position
		end
	else
		followMoveEnabled = false
		lastFollowedRootPos = nil
		selectedPlayerNames[LocalPlayer.Name] = nil
		aimHitPlayerNames[LocalPlayer.Name] = nil
		if getCurrentTargetMode() == "OTHERS" then
			targetModeIndex = 1
		end
		setClientCharacterInvisible(true)
		if hum and hum.Health > 0 then
			hum.Sit = true
		end
		if root and turretPos then
			local yawCF = CFrame.new(turretPos) * CFrame.Angles(0, turretYaw, 0)
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			root.CFrame = yawCF * CFrame.new(0, 1.75, 2.0)
		end
	end

	updateModeButtonText()
	refreshEscapeButtonVisuals()
	if pickerFrame and pickerFrame.Parent and getCurrentTargetMode() == "PLAYER" then
		openPlayerPickerGui()
	end
end

local function hideAllFireStreams()
	table.clear(activeBeamSegments)
	for _, bItem in ipairs(barrelItems) do
		if bItem and bItem.streamPart then
			bItem.streamPart.Transparency = 1
		end
	end
end

local function updateContinuousFireStreams(aimRoot, allTargetRoots)
	if not isAnyFireActive() then
		hideAllFireStreams()
		return
	end

	table.clear(activeBeamSegments)
	local mode = getCurrentTargetMode()
	local rootList = (MULTI_BEAM_MODES[mode] and allTargetRoots and #allTargetRoots > 0) and allTargetRoots or nil

	for idx, bItem in ipairs(barrelItems) do
		local barrelPart = bItem and bItem.part
		local streamPart = bItem and bItem.streamPart
		if barrelPart and barrelPart.Parent and streamPart and streamPart.Parent then
			local startPos = barrelPart.CFrame:PointToWorldSpace(Vector3.new(3.0, 0, 0))
			local endPos = startPos + barrelPart.CFrame.RightVector * MAX_FIRE_STREAM_LENGTH

			local chosenRoot = aimRoot
			if rootList then
				chosenRoot = rootList[((multiAimCursorIndex + idx - 2) % #rootList) + 1]
			end

			if chosenRoot and chosenRoot.Parent then
				local delta = chosenRoot.Position - startPos
				local dist = math.min(delta.Magnitude, MAX_FIRE_STREAM_LENGTH)
				if dist > 0.1 then
					endPos = startPos + delta.Unit * dist
				end
			end

			local beamVec = endPos - startPos
			local length = math.max(0.5, beamVec.Magnitude)
			local midPos = startPos + beamVec * 0.5
			streamPart.Size = Vector3.new(0.26, 0.26, length)
			streamPart.CFrame = CFrame.lookAt(midPos, endPos)
			streamPart.Transparency = 0.08
			table.insert(activeBeamSegments, { a = startPos, b = endPos })
		end
	end

	if mode == "AIM" then
		updateAimBeamTouchPlayers()
	end
end

local function destroyTurret()
	hideAllFireStreams()
	setBarrelSmokeActive(false)
	fireStartTime = nil
	lastFollowedRootPos = nil
	pendingShellCount = 0
	if not escapedFromTurret then
		selectedPlayerNames[LocalPlayer.Name] = nil
		aimHitPlayerNames[LocalPlayer.Name] = nil
	end
	if turretFolder and turretFolder.Parent then
		turretFolder:Destroy()
	end
	turretFolder = nil
	table.clear(turretParts)
	table.clear(barrelItems)
	table.clear(barrelRingItems)
	table.clear(pitchedDetailItems)
	table.clear(yawDetailItems)
	table.clear(baseDetailItems)
	spinAngle = 0
	turretPos = nil
	turretYaw = 0
	upperYaw = 0
	gunPitch = 0
	activeRandomTargetPlr = nil
end

local function makeVisiblePart(parent, name, size, color, material, shape, canCollide)
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.Metal
	p.Transparency = 0
	p.LocalTransparencyModifier = 0
	p.Anchored = true
	p.CanCollide = canCollide == true
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function addPanelNailsAndSeams(folder, detailList, centerCF, boxSize, seamColor, nailColor)
	local hx, hy, hz = boxSize.X * 0.5, boxSize.Y * 0.5, boxSize.Z * 0.5
	local nailCols = math.max(2, math.floor(boxSize.Z / 0.95))
	local nailRows = math.max(2, math.floor(boxSize.Y / 0.85))
	local frontCols = math.max(2, math.floor(boxSize.X / 0.95))

	for _, sideSign in ipairs({ -1, 1 }) do
		local xFace = sideSign * (hx + 0.015)
		for c = 0, nailCols do
			local zPos = -hz + 0.25 + (c / nailCols) * (boxSize.Z - 0.5)
			if c % 2 == 0 then
				local seam = makeVisiblePart(folder, "PanelSeamSide", Vector3.new(0.03, boxSize.Y - 0.2, 0.045), seamColor, Enum.Material.Metal)
				table.insert(detailList, { part = seam, relCF = centerCF * CFrame.new(xFace, 0, zPos) })
			else
				for r = 0, nailRows do
					local yPos = -hy + 0.22 + (r / nailRows) * (boxSize.Y - 0.44)
					local nail = makeVisiblePart(folder, "PanelNailSide", Vector3.new(0.09, 0.09, 0.09), nailColor, Enum.Material.Metal, Enum.PartType.Ball)
					table.insert(detailList, { part = nail, relCF = centerCF * CFrame.new(xFace, yPos, zPos) })
				end
			end
		end
	end

	for _, fbSign in ipairs({ -1, 1 }) do
		local zFace = fbSign * (hz + 0.015)
		for c = 0, frontCols do
			local xPos = -hx + 0.25 + (c / frontCols) * (boxSize.X - 0.5)
			if c % 2 == 0 then
				local seam = makeVisiblePart(folder, "PanelSeamFB", Vector3.new(0.045, boxSize.Y - 0.2, 0.03), seamColor, Enum.Material.Metal)
				table.insert(detailList, { part = seam, relCF = centerCF * CFrame.new(xPos, 0, zFace) })
			else
				for r = 0, nailRows do
					local yPos = -hy + 0.22 + (r / nailRows) * (boxSize.Y - 0.44)
					local nail = makeVisiblePart(folder, "PanelNailFB", Vector3.new(0.09, 0.09, 0.09), nailColor, Enum.Material.Metal, Enum.PartType.Ball)
					table.insert(detailList, { part = nail, relCF = centerCF * CFrame.new(xPos, yPos, zFace) })
				end
			end
		end
	end

	for c = 0, nailCols do
		local zPos = -hz + 0.25 + (c / nailCols) * (boxSize.Z - 0.5)
		for _, sideSign in ipairs({ -1, 1 }) do
			local nail = makeVisiblePart(folder, "PanelNailTop", Vector3.new(0.09, 0.09, 0.09), nailColor, Enum.Material.Metal, Enum.PartType.Ball)
			table.insert(detailList, { part = nail, relCF = centerCF * CFrame.new(sideSign * (hx - 0.2), hy + 0.015, zPos) })
		end
	end
end

local function createTurret(startPos, startYaw)
	destroyTurret()

	turretPos = startPos
	turretYaw = startYaw
	upperYaw = startYaw
	gunPitch = 0

	local folder = Instance.new("Folder")
	folder.Name = "VisiblePhalanxCIWS"
	folder.Parent = workspace

	local chassis = makeVisiblePart(folder, "Chassis", Vector3.new(6.8, 1.55, 7.0), COLOR_NAVY_DARK_GRAY, Enum.Material.Metal, nil, true)
	local pitchArmL = makeVisiblePart(folder, "PitchArmL", Vector3.new(0.9, 3.6, 3.8), COLOR_NAVY_HAZE_GRAY, Enum.Material.Metal, nil, true)
	local pitchArmR = makeVisiblePart(folder, "PitchArmR", Vector3.new(0.9, 3.6, 3.8), COLOR_NAVY_HAZE_GRAY, Enum.Material.Metal, nil, true)
	local body = makeVisiblePart(folder, "TurretHousing", Vector3.new(4.2, 2.7, 4.4), COLOR_NAVY_HAZE_GRAY, Enum.Material.Metal, nil, true)
	local ejectHole = makeVisiblePart(folder, "EjectHole", Vector3.new(0.85, 0.65, 0.3), Color3.fromRGB(22, 24, 28), Enum.Material.Metal, nil, false)
	local radomeCyl = makeVisiblePart(folder, "RadomeCylinder", Vector3.new(3.8, 4.0, 3.8), COLOR_RADOME_WHITE, Enum.Material.SmoothPlastic, Enum.PartType.Cylinder, false)
	local radomeCap = makeVisiblePart(folder, "RadomeCap", Vector3.new(3.8, 3.0, 3.8), COLOR_RADOME_WHITE, Enum.Material.SmoothPlastic, Enum.PartType.Ball, false)
	local gunHousing = makeVisiblePart(folder, "GunHousing", Vector3.new(2.2, 1.5, 2.4), COLOR_GUN_HOUSING, Enum.Material.Metal, nil, true)

	turretParts = {
		chassis = chassis,
		pitchArmL = pitchArmL,
		pitchArmR = pitchArmR,
		body = body,
		ejectHole = ejectHole,
		radomeCyl = radomeCyl,
		radomeCap = radomeCap,
		gunHousing = gunHousing,
	}

	pitchedDetailItems = {}
	yawDetailItems = {}
	baseDetailItems = {}

	local radomeCenterY = 2.85
	local radomeCenterZ = -0.05
	local radomeRadius = 1.905
	local numColumns = 16
	for col = 0, numColumns - 1 do
		local theta = (col / numColumns) * (math.pi * 2)
		local sinT = math.sin(theta)
		local cosT = math.cos(theta)
		if col % 2 == 0 then
			local seam = makeVisiblePart(folder, "RadomeSeam_" .. col, Vector3.new(0.05, 3.75, 0.05), COLOR_NAVY_SEAM_GRAY, Enum.Material.Metal)
			local relCF = CFrame.new(sinT * radomeRadius, radomeCenterY, radomeCenterZ + cosT * radomeRadius)
				* CFrame.Angles(0, theta, 0)
			table.insert(pitchedDetailItems, { part = seam, relCF = relCF })
		else
			for _, yOff in ipairs({ -1.35, -0.45, 0.45, 1.35 }) do
				local nail = makeVisiblePart(folder, "RadomeNail_" .. col, Vector3.new(0.11, 0.11, 0.11), COLOR_NAVY_NAIL_GRAY, Enum.Material.Metal, Enum.PartType.Ball)
				local relCF = CFrame.new(sinT * (radomeRadius + 0.015), radomeCenterY + yOff, radomeCenterZ + cosT * (radomeRadius + 0.015))
				table.insert(pitchedDetailItems, { part = nail, relCF = relCF })
			end
		end
	end

	addPanelNailsAndSeams(folder, pitchedDetailItems, CFrame.new(0, 0, 0), Vector3.new(4.2, 2.7, 4.4), COLOR_NAVY_SEAM_GRAY, COLOR_NAVY_NAIL_GRAY)
	addPanelNailsAndSeams(folder, pitchedDetailItems, CFrame.new(0, 0.2, -2.05), Vector3.new(2.2, 1.5, 2.4), COLOR_NAVY_SEAM_GRAY, COLOR_NAVY_NAIL_GRAY)
	addPanelNailsAndSeams(folder, yawDetailItems, CFrame.new(-2.55, 1.75, -0.2), Vector3.new(0.9, 3.6, 3.8), COLOR_NAVY_SEAM_GRAY, COLOR_NAVY_NAIL_GRAY)
	addPanelNailsAndSeams(folder, yawDetailItems, CFrame.new(2.55, 1.75, -0.2), Vector3.new(0.9, 3.6, 3.8), COLOR_NAVY_SEAM_GRAY, COLOR_NAVY_NAIL_GRAY)
	addPanelNailsAndSeams(folder, baseDetailItems, CFrame.new(0, -1.85, -1.6), Vector3.new(6.8, 1.55, 7.0), COLOR_NAVY_SEAM_GRAY, COLOR_NAVY_NAIL_GRAY)

	barrelRingItems = {}
	local ringSpecs = {
		{ zOff = -2.45, length = 0.42, diameter = 1.48, color = Color3.fromRGB(52, 57, 64) },
		{ zOff = -3.85, length = 0.30, diameter = 1.38, color = Color3.fromRGB(42, 46, 52) },
		{ zOff = -5.35, length = 0.32, diameter = 1.32, color = COLOR_GUNMETAL_DARK },
	}
	for idx, spec in ipairs(ringSpecs) do
		local ring = makeVisiblePart(
			folder,
			"BarrelCircleRing_" .. idx,
			Vector3.new(spec.length, spec.diameter, spec.diameter),
			spec.color,
			Enum.Material.Metal,
			Enum.PartType.Cylinder
		)
		table.insert(barrelRingItems, { part = ring, zOff = spec.zOff })
	end

	local barrelOffsets = {
		Vector3.new(0, 0.52, 0),
		Vector3.new(0.45, 0.26, 0),
		Vector3.new(0.45, -0.26, 0),
		Vector3.new(0, -0.52, 0),
		Vector3.new(-0.45, -0.26, 0),
		Vector3.new(-0.45, 0.26, 0),
	}

	barrelItems = {}
	for i, off in ipairs(barrelOffsets) do
		local b = makeVisiblePart(folder, "Barrel_" .. i, Vector3.new(5.8, 0.22, 0.22), COLOR_GUNMETAL_DARK, Enum.Material.Metal, Enum.PartType.Cylinder)
		local smoke = Instance.new("Smoke")
		smoke.Name = "BarrelSmoke"
		smoke.Color = Color3.fromRGB(190, 195, 202)
		smoke.Size = 2.4
		smoke.RiseVelocity = 6
		smoke.Opacity = 0.55
		smoke.Enabled = false
		smoke.Parent = b

		local streamPart = Instance.new("Part")
		streamPart.Name = "CIWS_ContinuousFireStream_" .. i
		streamPart.Size = Vector3.new(0.26, 0.26, 10)
		streamPart.Color = Color3.fromRGB(255, 215, 70)
		streamPart.Material = Enum.Material.Neon
		streamPart.Transparency = 1
		streamPart.Anchored = true
		streamPart.CanCollide = false
		streamPart.CanTouch = false
		streamPart.CanQuery = false
		streamPart.CastShadow = false
		streamPart.Parent = folder

		table.insert(barrelItems, { part = b, offset = off, smoke = smoke, streamPart = streamPart })
	end

	turretFolder = folder
end

local function getMoveInputVector()
	local moveX = 0
	local moveZ = 0

	if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then
		moveZ -= 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then
		moveZ += 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then
		moveX -= 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then
		moveX += 1
	end

	local hum = getHumanoid()
	if hum and hum.MoveDirection.Magnitude > 0.05 then
		local cam = workspace.CurrentCamera
		if cam then
			local camLook = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
			local camRight = Vector3.new(cam.CFrame.RightVector.X, 0, cam.CFrame.RightVector.Z)
			if camLook.Magnitude > 0.001 and camRight.Magnitude > 0.001 then
				local rel = camRight.Unit * hum.MoveDirection.X + camLook.Unit * (-hum.MoveDirection.Z)
				return rel.Magnitude > 1 and rel.Unit or rel
			end
		end
	end

	local vec = Vector3.new(moveX, 0, moveZ)
	if vec.Magnitude > 0.001 then
		local cam = workspace.CurrentCamera
		if cam then
			local camLook = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
			local camRight = Vector3.new(cam.CFrame.RightVector.X, 0, cam.CFrame.RightVector.Z)
			if camLook.Magnitude > 0.001 and camRight.Magnitude > 0.001 then
				local worldMove = (camRight.Unit * vec.X) + (camLook.Unit * (-vec.Z))
				return worldMove.Magnitude > 1 and worldMove.Unit or worldMove
			end
		end
		return vec.Unit
	end

	return Vector3.zero
end

local function updateTurret(dt)
	if not scriptActive or not turretFolder or not turretFolder.Parent or not turretPos then
		return
	end

	local root = getRoot()
	local hum = getHumanoid()

	if root and hum and hum.Health > 0 then
		if escapedFromTurret then
			if followMoveEnabled then
				local currentRootPos = root.Position
				if lastFollowedRootPos then
					local delta = currentRootPos - lastFollowedRootPos
					if delta.Magnitude > 0.0001 then
						turretPos = turretPos + delta
						local flatDelta = Vector3.new(delta.X, 0, delta.Z)
						if flatDelta.Magnitude > 0.01 then
							turretYaw = math.atan2(-flatDelta.X, -flatDelta.Z)
							if not isAnyFireActive() then
								upperYaw = turretYaw
								gunPitch = 0
							end
						end
					end
				end
				lastFollowedRootPos = currentRootPos
			else
				lastFollowedRootPos = root.Position
			end
		else
			lastFollowedRootPos = nil
			if not hum.Sit then
				hum.Sit = true
			end

			local effectiveMoveSpeed = (hum.WalkSpeed and hum.WalkSpeed > 0) and hum.WalkSpeed or MOVE_SPEED
			local moveDir = getMoveInputVector()
			if moveDir.Magnitude > 0.001 then
				local stepVec = moveDir * effectiveMoveSpeed * dt
				turretPos = Vector3.new(turretPos.X + stepVec.X, turretPos.Y, turretPos.Z + stepVec.Z)
				turretYaw = math.atan2(-moveDir.X, -moveDir.Z)
				if not isAnyFireActive() then
					upperYaw = turretYaw
					gunPitch = 0
				end
			end
		end
	end

	local mode = getCurrentTargetMode()
	if mode == "TOUCH" then
		updateTouchedPlayers()
	end

	local baseCF = CFrame.new(turretPos) * CFrame.Angles(0, turretYaw, 0)
	local chassisOffset = Vector3.new(0, -1.85, -1.6)
	local chassisWorldPos = (baseCF * CFrame.new(chassisOffset)).Position

	local aimRoot = nil
	local allTargetRoots = nil
	if isAnyFireActive() then
		spinAngle = (spinAngle + BARREL_SPIN_SPEED * dt) % (math.pi * 2)
		if MULTI_BEAM_MODES[mode] then
			allTargetRoots = getAllTargetRoots()
		end
		aimRoot = getPrimaryAimTargetRoot()
		if aimRoot then
			local gunPivotPos = chassisWorldPos + Vector3.new(0, 3.65, -0.3)
			local toTarget = aimRoot.Position - gunPivotPos
			local flatToTarget = Vector3.new(toTarget.X, 0, toTarget.Z)
			if flatToTarget.Magnitude > 0.05 then
				upperYaw = math.atan2(-flatToTarget.X, -flatToTarget.Z)
			end
			local rawPitch = math.atan2(toTarget.Y, math.max(flatToTarget.Magnitude, 0.05))
			gunPitch = math.clamp(rawPitch, MIN_GUN_PITCH, MAX_GUN_PITCH)
		else
			upperYaw = turretYaw
			gunPitch = 0
		end
	else
		upperYaw = turretYaw
		gunPitch = 0
	end

	local yawCF = CFrame.new(chassisWorldPos + Vector3.new(0, 0.7, 0)) * CFrame.Angles(0, upperYaw, 0)
	local pivotOriginCF = yawCF * CFrame.new(0, 3.15, -0.2)
	local pitchedUpperCF = pivotOriginCF * CFrame.Angles(gunPitch, 0, 0)

	turretParts.chassis.CFrame = baseCF * CFrame.new(chassisOffset)
	turretParts.pitchArmL.CFrame = yawCF * CFrame.new(-2.55, 1.75, -0.2)
	turretParts.pitchArmR.CFrame = yawCF * CFrame.new(2.55, 1.75, -0.2)

	if not escapedFromTurret and root and hum and hum.Health > 0 then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.CFrame = yawCF * CFrame.new(0, 1.75, 2.0)
	end

	turretParts.body.CFrame = pitchedUpperCF
	turretParts.ejectHole.CFrame = pitchedUpperCF * CFrame.new(0, -0.15, 2.22)
	turretParts.radomeCyl.CFrame = pitchedUpperCF * CFrame.new(0, 2.85, -0.05) * CFrame.Angles(0, 0, math.rad(90))
	turretParts.radomeCap.CFrame = pitchedUpperCF * CFrame.new(0, 4.85, -0.05)
	turretParts.gunHousing.CFrame = pitchedUpperCF * CFrame.new(0, 0.2, -2.05)

	for _, detail in ipairs(pitchedDetailItems) do
		detail.part.CFrame = pitchedUpperCF * detail.relCF
	end
	for _, detail in ipairs(yawDetailItems) do
		detail.part.CFrame = yawCF * detail.relCF
	end
	for _, detail in ipairs(baseDetailItems) do
		detail.part.CFrame = baseCF * detail.relCF
	end

	for _, ringItem in ipairs(barrelRingItems) do
		ringItem.part.CFrame = pitchedUpperCF * CFrame.new(0, 0.2, ringItem.zOff) * CFrame.Angles(0, 0, spinAngle) * CFrame.Angles(0, math.pi / 2, 0)
	end

	local spinCF = CFrame.Angles(0, 0, spinAngle)
	for _, bItem in ipairs(barrelItems) do
		local rotOff = spinCF * bItem.offset
		bItem.part.CFrame = pitchedUpperCF * CFrame.new(rotOff.X, rotOff.Y + 0.2, -4.1) * CFrame.Angles(0, math.pi / 2, 0)
	end

	updateContinuousFireStreams(aimRoot, allTargetRoots)
	flushEjectedShells()
end

local function refreshFireButtonVisuals()
	if equipBtn then
		if equipped then
			equipBtn.BackgroundColor3 = Color3.fromRGB(35, 145, 225)
			equipBtn.Text = "Unequip phalanx"
		else
			equipBtn.BackgroundColor3 = Color3.fromRGB(65, 70, 80)
			equipBtn.Text = "Equip phalanx: OFF"
		end
	end
	if holdBtn then
		holdBtn.Visible = equipped
		if holdingFire or autoFireEnabled then
			holdBtn.BackgroundColor3 = Color3.fromRGB(240, 135, 25)
			holdBtn.Text = "FIRING..."
		else
			holdBtn.BackgroundColor3 = Color3.fromRGB(190, 40, 40)
			holdBtn.Text = "Hold to Fire"
		end
	end
	if modeBtn then
		modeBtn.Visible = equipped
		updateModeButtonText()
	end
	if autoFireBtn then
		autoFireBtn.Visible = equipped
		if autoFireEnabled then
			autoFireBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 85)
			autoFireBtn.Text = "Auto: ON"
		else
			autoFireBtn.BackgroundColor3 = Color3.fromRGB(65, 70, 80)
			autoFireBtn.Text = "Auto: OFF"
		end
	end
	if escapeBtn then
		escapeBtn.Visible = equipped
	end
	refreshEscapeButtonVisuals()
	if not isAnyFireActive() then
		pendingShellCount = 0
		hideAllFireStreams()
		tickBarrelSmoke()
	end
end

local function closeSubGuis()
	if pickerFrame and pickerFrame.Parent then
		pickerFrame:Destroy()
	end
	pickerFrame = nil
	if auraFrame and auraFrame.Parent then
		auraFrame:Destroy()
	end
	auraFrame = nil
	if yPosFrame and yPosFrame.Parent then
		yPosFrame:Destroy()
	end
	yPosFrame = nil
end

local function openYPosGui()
	closeSubGuis()
	if not equipped or not fireGui or not fireGui.Parent then
		return
	end

	local panel = Instance.new("Frame")
	panel.Name = "YPosTargetPanel"
	panel.Size = UDim2.new(0, 250, 0, 178)
	panel.Position = UDim2.new(0.5, -125, 0.5, -145)
	panel.BackgroundColor3 = Color3.fromRGB(28, 30, 36)
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.ZIndex = 10
	panel.Parent = fireGui
	Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 10)

	local infoText = Instance.new("TextLabel")
	infoText.Size = UDim2.new(1, -16, 0, 24)
	infoText.Position = UDim2.new(0, 8, 0, 6)
	infoText.BackgroundTransparency = 1
	infoText.TextColor3 = Color3.fromRGB(255, 255, 255)
	infoText.Font = Enum.Font.GothamBold
	infoText.TextSize = 12
	infoText.Text = activeYPosTarget and ("Active YPos: " .. string.format("%.2f", activeYPosTarget)) or "Set Y Coordinate Target"
	infoText.ZIndex = 11
	infoText.Parent = panel

	local yBox = Instance.new("TextBox")
	yBox.Name = "YPosInputBox"
	yBox.Size = UDim2.new(1, -16, 0, 34)
	yBox.Position = UDim2.new(0, 8, 0, 34)
	yBox.BackgroundColor3 = Color3.fromRGB(20, 22, 26)
	yBox.TextColor3 = Color3.fromRGB(255, 255, 255)
	yBox.PlaceholderText = "Enter Y coordinate (e.g. 25)"
	yBox.Text = string.format("%.2f", yPosInputValue)
	yBox.Font = Enum.Font.GothamSemibold
	yBox.TextSize = 14
	yBox.ClearTextOnFocus = false
	yBox.BorderSizePixel = 0
	yBox.ZIndex = 12
	yBox.Parent = panel
	Instance.new("UICorner", yBox).CornerRadius = UDim.new(0, 6)

	local activateBtn = Instance.new("TextButton")
	activateBtn.Name = "ActivateYPosButton"
	activateBtn.Size = UDim2.new(1, -16, 0, 36)
	activateBtn.Position = UDim2.new(0, 8, 0, 76)
	activateBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 85)
	activateBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	activateBtn.Font = Enum.Font.GothamBold
	activateBtn.TextSize = 13
	activateBtn.Text = "Activate Ypos Target"
	activateBtn.BorderSizePixel = 0
	activateBtn.ZIndex = 12
	activateBtn.Parent = panel
	Instance.new("UICorner", activateBtn).CornerRadius = UDim.new(0, 8)

	local myYBtn = Instance.new("TextButton")
	myYBtn.Name = "UseMyYPosButton"
	myYBtn.Size = UDim2.new(1, -16, 0, 36)
	myYBtn.Position = UDim2.new(0, 8, 0, 120)
	myYBtn.BackgroundColor3 = Color3.fromRGB(35, 125, 225)
	myYBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	myYBtn.Font = Enum.Font.GothamBold
	myYBtn.TextSize = 13
	myYBtn.Text = "Set My Current Y"
	myYBtn.BorderSizePixel = 0
	myYBtn.ZIndex = 12
	myYBtn.Parent = panel
	Instance.new("UICorner", myYBtn).CornerRadius = UDim.new(0, 8)

	trackConn(myYBtn.MouseButton1Click:Connect(function()
		local r = getRoot()
		local currentY = r and r.Position.Y or (turretPos and turretPos.Y) or 0
		yPosInputValue = currentY
		yBox.Text = string.format("%.2f", currentY)
		infoText.Text = "Loaded My Y: " .. string.format("%.2f", currentY)
	end))

	trackConn(activateBtn.MouseButton1Click:Connect(function()
		local parsed = tonumber(yBox.Text)
		if parsed then
			yPosInputValue = parsed
			activeYPosTarget = parsed
			if yPosFrame and yPosFrame.Parent then
				yPosFrame:Destroy()
				yPosFrame = nil
			end
		else
			infoText.Text = "Invalid Y number!"
		end
	end))

	yPosFrame = panel
end

local function openAuraStudGui()
	closeSubGuis()
	if not equipped or not fireGui or not fireGui.Parent then
		return
	end

	local panel = Instance.new("Frame")
	panel.Name = "AuraStudPanel"
	panel.Size = UDim2.new(0, 230, 0, 130)
	panel.Position = UDim2.new(0.5, -115, 0.5, -110)
	panel.BackgroundColor3 = Color3.fromRGB(28, 30, 36)
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.ZIndex = 10
	panel.Parent = fireGui
	Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 10)

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -16, 0, 24)
	title.Position = UDim2.new(0, 8, 0, 6)
	title.BackgroundTransparency = 1
	title.TextColor3 = Color3.fromRGB(255, 255, 255)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.Text = "Aura Range (0 to Studs): " .. tostring(auraRadius)
	title.ZIndex = 11
	title.Parent = panel

	local studBox = Instance.new("TextBox")
	studBox.Name = "StudInputBox"
	studBox.Size = UDim2.new(1, -16, 0, 34)
	studBox.Position = UDim2.new(0, 8, 0, 36)
	studBox.BackgroundColor3 = Color3.fromRGB(20, 22, 26)
	studBox.TextColor3 = Color3.fromRGB(255, 255, 255)
	studBox.PlaceholderText = "Enter studs (e.g. 16)"
	studBox.Text = tostring(auraRadius)
	studBox.Font = Enum.Font.GothamSemibold
	studBox.TextSize = 14
	studBox.ClearTextOnFocus = false
	studBox.BorderSizePixel = 0
	studBox.ZIndex = 12
	studBox.Parent = panel
	Instance.new("UICorner", studBox).CornerRadius = UDim.new(0, 6)

	local confirmBtn = Instance.new("TextButton")
	confirmBtn.Name = "ConfirmStudButton"
	confirmBtn.Size = UDim2.new(1, -16, 0, 36)
	confirmBtn.Position = UDim2.new(0, 8, 1, -44)
	confirmBtn.BackgroundColor3 = Color3.fromRGB(35, 125, 225)
	confirmBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	confirmBtn.Font = Enum.Font.GothamBold
	confirmBtn.TextSize = 14
	confirmBtn.Text = "Confirm Stud"
	confirmBtn.BorderSizePixel = 0
	confirmBtn.ZIndex = 12
	confirmBtn.Parent = panel
	Instance.new("UICorner", confirmBtn).CornerRadius = UDim.new(0, 8)

	trackConn(confirmBtn.MouseButton1Click:Connect(function()
		local parsed = tonumber(studBox.Text)
		if parsed and parsed >= 0 then
			auraRadius = parsed
			title.Text = "Aura Range (0 to Studs): " .. tostring(auraRadius)
		end
		if auraFrame and auraFrame.Parent then
			auraFrame:Destroy()
			auraFrame = nil
		end
	end))

	auraFrame = panel
end

openPlayerPickerGui = function()
	closeSubGuis()
	if not equipped or not fireGui or not fireGui.Parent then
		return
	end

	if not escapedFromTurret then
		selectedPlayerNames[LocalPlayer.Name] = nil
	end

	local panel = Instance.new("Frame")
	panel.Name = "TargetPlayerPicker"
	panel.Size = UDim2.new(0, 250, 0, 280)
	panel.Position = UDim2.new(0.5, -125, 0.5, -195)
	panel.BackgroundColor3 = Color3.fromRGB(28, 30, 36)
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.ZIndex = 10
	panel.Parent = fireGui
	Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 10)

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -16, 0, 28)
	title.Position = UDim2.new(0, 8, 0, 6)
	title.BackgroundTransparency = 1
	title.TextColor3 = Color3.fromRGB(255, 255, 255)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 14
	title.Text = "Select Target Players"
	title.ZIndex = 11
	title.Parent = panel

	local scroll = Instance.new("ScrollingFrame")
	scroll.Size = UDim2.new(1, -16, 1, -86)
	scroll.Position = UDim2.new(0, 8, 0, 38)
	scroll.BackgroundColor3 = Color3.fromRGB(20, 22, 26)
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 6
	scroll.ZIndex = 11
	scroll.Parent = panel
	Instance.new("UICorner", scroll).CornerRadius = UDim.new(0, 8)

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = scroll

	local function refreshRowVisual(btn, plrName)
		local picked = selectedPlayerNames[plrName] == true
		btn.BackgroundColor3 = picked and Color3.fromRGB(45, 155, 85) or Color3.fromRGB(50, 54, 62)
		btn.Text = (picked and "[✓] " or "[ ] ") .. plrName
	end

	local candidatePlayers = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer or escapedFromTurret then
			table.insert(candidatePlayers, plr)
		end
	end
	table.sort(candidatePlayers, function(a, b)
		return string.lower(a.Name) < string.lower(b.Name)
	end)

	for idx, plr in ipairs(candidatePlayers) do
		local rowBtn = Instance.new("TextButton")
		rowBtn.Name = "Player_" .. plr.Name
		rowBtn.LayoutOrder = idx
		rowBtn.Size = UDim2.new(1, -10, 0, 32)
		rowBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
		rowBtn.Font = Enum.Font.GothamSemibold
		rowBtn.TextSize = 13
		rowBtn.BorderSizePixel = 0
		rowBtn.ZIndex = 12
		rowBtn.Parent = scroll
		Instance.new("UICorner", rowBtn).CornerRadius = UDim.new(0, 6)
		refreshRowVisual(rowBtn, plr.Name)

		trackConn(rowBtn.MouseButton1Click:Connect(function()
			selectedPlayerNames[plr.Name] = not selectedPlayerNames[plr.Name] or nil
			refreshRowVisual(rowBtn, plr.Name)
		end))
	end

	scroll.CanvasSize = UDim2.new(0, 0, 0, math.max(0, #candidatePlayers * 36 + 4))

	local confirmBtn = Instance.new("TextButton")
	confirmBtn.Name = "ConfirmTargetsButton"
	confirmBtn.Size = UDim2.new(1, -16, 0, 36)
	confirmBtn.Position = UDim2.new(0, 8, 1, -42)
	confirmBtn.BackgroundColor3 = Color3.fromRGB(35, 125, 225)
	confirmBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	confirmBtn.Font = Enum.Font.GothamBold
	confirmBtn.TextSize = 14
	confirmBtn.Text = "Confirm Targets"
	confirmBtn.BorderSizePixel = 0
	confirmBtn.ZIndex = 12
	confirmBtn.Parent = panel
	Instance.new("UICorner", confirmBtn).CornerRadius = UDim.new(0, 8)

	trackConn(confirmBtn.MouseButton1Click:Connect(function()
		if pickerFrame and pickerFrame.Parent then
			pickerFrame:Destroy()
			pickerFrame = nil
		end
	end))

	pickerFrame = panel
end

local function clearAnyStrayToolInstance()
	local backpack = LocalPlayer:FindFirstChildOfClass("Backpack")
	local char = getChar()
	for _, container in ipairs({ backpack, char }) do
		if container then
			for _, child in ipairs(container:GetChildren()) do
				if child:IsA("Tool") and child.Name == TOOL_NAME then
					child:Destroy()
				end
			end
		end
	end
end

local function makeButtonDraggable(btn, onTap)
	local dragging = false
	local moved = false
	local dragStartPos = nil
	local startButtonPos = nil
	local activeInput = nil

	trackConn(btn.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			moved = false
			activeInput = input
			dragStartPos = input.Position
			startButtonPos = btn.Position
		end
	end))

	trackConn(UserInputService.InputChanged:Connect(function(input)
		if not dragging or input ~= activeInput then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local delta = input.Position - dragStartPos
			if delta.Magnitude > 6 then
				moved = true
			end
			if moved then
				btn.Position = UDim2.new(
					startButtonPos.X.Scale,
					startButtonPos.X.Offset + delta.X,
					startButtonPos.Y.Scale,
					startButtonPos.Y.Offset + delta.Y
				)
			end
		end
	end))

	trackConn(UserInputService.InputEnded:Connect(function(input)
		if input == activeInput then
			local wasMoved = moved
			dragging = false
			moved = false
			activeInput = nil
			if not wasMoved and onTap then
				onTap()
			end
		end
	end))
end

local function destroyFireGui()
	clearConnections()
	closeSubGuis()
	if fireGui and fireGui.Parent then
		fireGui:Destroy()
	end
	fireGui = nil
	equipBtn = nil
	holdBtn = nil
	modeBtn = nil
	autoFireBtn = nil
	escapeBtn = nil
	followBtn = nil
end

local function createFireGui()
	if not scriptActive then
		return
	end
	if fireGui and fireGui.Parent then
		refreshFireButtonVisuals()
		return
	end

	clearConnections()

	local playerGui = LocalPlayer:WaitForChild("PlayerGui")
	local existing = playerGui:FindFirstChild("PhalanxHoldToFireGui")
	if existing then
		existing:Destroy()
	end

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "PhalanxHoldToFireGui"
	screenGui.ResetOnSpawn = false
	screenGui.DisplayOrder = 999
	screenGui.Parent = playerGui

	local eqBtn = Instance.new("TextButton")
	eqBtn.Name = "EquipToggleButton"
	eqBtn.Size = UDim2.new(0, 148, 0, 36)
	eqBtn.Position = UDim2.new(0.5, -135, 0.76, -88)
	eqBtn.BackgroundColor3 = Color3.fromRGB(65, 70, 80)
	eqBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	eqBtn.Font = Enum.Font.GothamBold
	eqBtn.TextSize = 13
	eqBtn.Text = "Equip phalanx: OFF"
	eqBtn.BorderSizePixel = 0
	eqBtn.Active = true
	eqBtn.Parent = screenGui
	Instance.new("UICorner", eqBtn).CornerRadius = UDim.new(0, 8)

	local btn = Instance.new("TextButton")
	btn.Name = "HoldToFireButton"
	btn.Size = UDim2.new(0, 175, 0, 56)
	btn.Position = UDim2.new(0.5, -135, 0.76, 0)
	btn.BackgroundColor3 = Color3.fromRGB(190, 40, 40)
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 16
	btn.Text = "Hold to Fire"
	btn.BorderSizePixel = 0
	btn.Active = true
	btn.Visible = false
	btn.Parent = screenGui
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 10)

	local arrowBtn = Instance.new("TextButton")
	arrowBtn.Name = "TargetModeButton"
	arrowBtn.Size = UDim2.new(0, 86, 0, 56)
	arrowBtn.Position = UDim2.new(0.5, 48, 0.76, 0)
	arrowBtn.BackgroundColor3 = Color3.fromRGB(45, 50, 60)
	arrowBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	arrowBtn.Font = Enum.Font.GothamBold
	arrowBtn.TextSize = 13
	arrowBtn.Text = "^ (" .. getCurrentTargetMode() .. ")"
	arrowBtn.BorderSizePixel = 0
	arrowBtn.Active = true
	arrowBtn.Visible = false
	arrowBtn.Parent = screenGui
	Instance.new("UICorner", arrowBtn).CornerRadius = UDim.new(0, 10)

	local toggleAutoBtn = Instance.new("TextButton")
	toggleAutoBtn.Name = "AutoFireToggleButton"
	toggleAutoBtn.Size = UDim2.new(0, 110, 0, 38)
	toggleAutoBtn.Position = UDim2.new(0.5, -116, 0.76, -46)
	toggleAutoBtn.BackgroundColor3 = Color3.fromRGB(65, 70, 80)
	toggleAutoBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	toggleAutoBtn.Font = Enum.Font.GothamBold
	toggleAutoBtn.TextSize = 13
	toggleAutoBtn.Text = "Auto: OFF"
	toggleAutoBtn.BorderSizePixel = 0
	toggleAutoBtn.Active = true
	toggleAutoBtn.Visible = false
	toggleAutoBtn.Parent = screenGui
	Instance.new("UICorner", toggleAutoBtn).CornerRadius = UDim.new(0, 8)

	local escBtn = Instance.new("TextButton")
	escBtn.Name = "EscapedToggleButton"
	escBtn.Size = UDim2.new(0, 110, 0, 38)
	escBtn.Position = UDim2.new(0.5, 4, 0.76, -46)
	escBtn.BackgroundColor3 = Color3.fromRGB(55, 110, 185)
	escBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	escBtn.Font = Enum.Font.GothamBold
	escBtn.TextSize = 13
	escBtn.Text = "escaped"
	escBtn.BorderSizePixel = 0
	escBtn.Active = true
	escBtn.Visible = false
	escBtn.Parent = screenGui
	Instance.new("UICorner", escBtn).CornerRadius = UDim.new(0, 8)

	local flwBtn = Instance.new("TextButton")
	flwBtn.Name = "FollowTurretToggleButton"
	flwBtn.Size = UDim2.new(0, 110, 0, 36)
	flwBtn.Position = UDim2.new(0.5, 20, 0.76, -88)
	flwBtn.BackgroundColor3 = Color3.fromRGB(65, 70, 80)
	flwBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	flwBtn.Font = Enum.Font.GothamBold
	flwBtn.TextSize = 13
	flwBtn.Text = "Follow: OFF"
	flwBtn.BorderSizePixel = 0
	flwBtn.Active = true
	flwBtn.Visible = false
	flwBtn.Parent = screenGui
	Instance.new("UICorner", flwBtn).CornerRadius = UDim.new(0, 8)

	makeButtonDraggable(eqBtn, function()
		setEquippedState(not equipped)
	end)

	trackConn(flwBtn.MouseButton1Click:Connect(function()
		if not equipped or not escapedFromTurret then
			return
		end
		followMoveEnabled = not followMoveEnabled
		local r = getRoot()
		lastFollowedRootPos = r and r.Position or nil
		refreshFollowButtonVisuals()
	end))

	trackConn(escBtn.MouseButton1Click:Connect(function()
		toggleEscapedState()
	end))

	trackConn(toggleAutoBtn.MouseButton1Click:Connect(function()
		if not equipped then
			return
		end
		autoFireEnabled = not autoFireEnabled
		refreshFireButtonVisuals()
	end))

	trackConn(arrowBtn.MouseButton1Click:Connect(function()
		if not equipped then
			return
		end
		local modes = getActiveModeList()
		targetModeIndex = (targetModeIndex % #modes) + 1
		local mode = getCurrentTargetMode()
		if mode == "RANDOM" then
			activeRandomTargetPlr = pickRandomPlayer()
			lastRandomSwitchTime = os.clock()
		elseif MULTI_BEAM_MODES[mode] then
			multiAimCursorIndex = 1
			slapCursorIndex = 1
		end
		if mode == "TOUCH" then
			table.clear(touchedPlayerNames)
		end
		updateModeButtonText()
		if mode == "PLAYER" then
			openPlayerPickerGui()
		elseif mode == "AURA" then
			openAuraStudGui()
		elseif mode == "YPOS" then
			openYPosGui()
		else
			closeSubGuis()
		end
	end))

	trackConn(btn.InputBegan:Connect(function(input)
		if not equipped then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			holdingFire = true
			refreshFireButtonVisuals()
		end
	end))

	trackConn(btn.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			holdingFire = false
			refreshFireButtonVisuals()
		end
	end))

	trackConn(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			holdingFire = false
			refreshFireButtonVisuals()
		end
	end))

	fireGui = screenGui
	equipBtn = eqBtn
	holdBtn = btn
	modeBtn = arrowBtn
	autoFireBtn = toggleAutoBtn
	escapeBtn = escBtn
	followBtn = flwBtn
	refreshFireButtonVisuals()
end

local function attachCharacterToTurret(char)
	if not scriptActive or not equipped or not char or not char.Parent then
		return
	end
	local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 8)
	local root = char:FindFirstChild("HumanoidRootPart") or char:WaitForChild("HumanoidRootPart", 8)
	if not hum or not root then
		return
	end

	clearAnyStrayToolInstance()
	ensureSoundPool()
	suppressSlapAndOtherSounds(true)

	if not turretFolder or not turretFolder.Parent or not turretPos then
		local startPos = root.Position
		local look = root.CFrame.LookVector
		local startYaw = math.atan2(-look.X, -look.Z)
		createTurret(startPos, startYaw)
	end

	if escapedFromTurret then
		setClientCharacterInvisible(false)
		hum.Sit = false
		hum.PlatformStand = false
		root.CFrame = CFrame.new(turretPos + Vector3.new(6.5, 1.5, 0))
		lastFollowedRootPos = root.Position
	else
		setClientCharacterInvisible(true)
		hum.Sit = true
		local yawCF = CFrame.new(turretPos) * CFrame.Angles(0, turretYaw, 0)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.CFrame = yawCF * CFrame.new(0, 1.75, 2.0)
	end

	refreshFireButtonVisuals()
end

setEquippedState = function(enable)
	if enable and scriptActive then
		if equipped then
			refreshFireButtonVisuals()
			return
		end
		equipped = true
		pendingShellCount = 0
		fireStartTime = nil
		lastFollowedRootPos = nil
		stopFireSoundImmediate()
		setBarrelSmokeActive(false)
		clearAnyStrayToolInstance()
		createFireGui()
		attachCharacterToTurret(getChar())
		refreshFireButtonVisuals()
	else
		equipped = false
		holdingFire = false
		autoFireEnabled = false
		escapedFromTurret = false
		followMoveEnabled = false
		lastFollowedRootPos = nil
		pendingShellCount = 0
		fireStartTime = nil
		setBarrelSmokeActive(false)
		hideAllFireStreams()
		stopFireSoundImmediate()
		suppressSlapAndOtherSounds(false)
		setClientCharacterInvisible(false)
		closeSubGuis()
		clearAnyStrayToolInstance()
		destroyTurret()

		local hum = getHumanoid()
		if hum then
			hum.Sit = false
		end
		if scriptActive then
			createFireGui()
			refreshFireButtonVisuals()
		end
	end
end

local instanceState = {
	active = true,
	blockedBubbleRemotes = blockedBubbleRemotes,
	internalCommandBypass = false,
	clearBubbles = clearPlayerBubblesNow,
}

if type(getgenv) == "function" then
	getgenv().PhalanxCIWS_Instance = instanceState
	getgenv().PhalanxCIWS_Cleanup = function()
		scriptActive = false
		instanceState.active = false
		rejoiningNow = false
		setEquippedState(false)
		destroySoundPool()
		for _, conn in ipairs(globalConnections) do
			if conn.Connected then
				conn:Disconnect()
			end
		end
		table.clear(globalConnections)
		destroyFireGui()
		local leftoverTurret = workspace:FindFirstChild("VisiblePhalanxCIWS")
		if leftoverTurret then
			leftoverTurret:Destroy()
		end
	end
end

trackGlobalConn(RunService.RenderStepped:Connect(function(dt)
	if not scriptActive then
		return
	end
	if not equipped then
		stopFireSoundImmediate()
		setBarrelSmokeActive(false)
		return
	end
	tickFireSound()
	updateTurret(dt)
	tickBarrelSmoke()
end))

task.spawn(function()
	while scriptActive do
		if equipped then
			local mode = getCurrentTargetMode()
			local shouldFire = holdingFire
				or autoFireEnabled
				or (mode == "YPOS" and #getYPosPlayers() > 0)
				or (mode == "TOUCH" and #getTouchPlayers() > 0)
			if shouldFire then
				triggerSlapRemote()
			end
		end
		task.wait(LOOP_DELAY)
	end
end)

clearAnyStrayToolInstance()
createFireGui()

trackGlobalConn(LocalPlayer.CharacterAdded:Connect(function(newChar)
	if not scriptActive then
		return
	end
	table.clear(savedVisibility)
	if not equipped then
		return
	end

	newChar:WaitForChild("Humanoid", 8)
	newChar:WaitForChild("HumanoidRootPart", 8)
	task.wait(0.05)

	if scriptActive and equipped then
		attachCharacterToTurret(newChar)
	end
end))
