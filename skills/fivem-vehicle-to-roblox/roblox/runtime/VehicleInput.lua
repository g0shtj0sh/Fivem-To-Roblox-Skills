--!nonstrict
-- FiveMVehicles/VehicleInput (ModuleScript, client)
-- Contrôles du véhicule façon GTA : clavier, manette, tactile.
-- Ne fait AUCUNE physique : ton moteur physique lit simplement VehicleInput.Controls.
--
--   local Input = require(ReplicatedStorage.FiveMVehicles.VehicleInput)
--   RunService.Heartbeat:Connect(function(dt)
--       local c = Input.Controls   -- Throttle 0..1, Brake 0..1, Steer -1..1, Handbrake bool, ...
--   end)
--   Input.Action.Event:Connect(function(name, value) ... end) -- "Horn", "Headlights", "GearUp"...

local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local Input = {}

-- Modifiable librement (ou depuis ton propre menu d'options)
Input.Bindings = {
	Throttle = { Enum.KeyCode.W, Enum.KeyCode.ButtonR2 },
	Brake = { Enum.KeyCode.S, Enum.KeyCode.ButtonL2 },
	SteerLeft = { Enum.KeyCode.A },
	SteerRight = { Enum.KeyCode.D },
	Handbrake = { Enum.KeyCode.Space, Enum.KeyCode.ButtonR1 },
	-- frein à main serré / desserré (bascule, demande de l'utilisateur 2026-11-18) ; Espace reste le frein à main tenu
	ParkingBrake = { Enum.KeyCode.P },
	Horn = { Enum.KeyCode.E, Enum.KeyCode.ButtonL3 },
	Headlights = { Enum.KeyCode.H, Enum.KeyCode.DPadRight },
	IndicatorLeft = { Enum.KeyCode.Left },
	IndicatorRight = { Enum.KeyCode.Right },
	Hazard = { Enum.KeyCode.Down },
	Siren = { Enum.KeyCode.Q, Enum.KeyCode.DPadLeft },
	SirenTone = { Enum.KeyCode.R },
	Engine = { Enum.KeyCode.Z },
	GearUp = { Enum.KeyCode.LeftShift, Enum.KeyCode.DPadUp }, -- Y (manette) = monter / descendre
	GearDown = { Enum.KeyCode.LeftControl, Enum.KeyCode.ButtonX },
	LookBack = { Enum.KeyCode.C, Enum.KeyCode.ButtonR3 },
	-- RP (2026-11-16) : régulateur et limiteur de vitesse, vitres avant
	Cruise = { Enum.KeyCode.Y },
	Limiter = { Enum.KeyCode.U },
	Windows = { Enum.KeyCode.K },
	InteriorLight = { Enum.KeyCode.I },
}
-- Libellés des actions (panneau des touches du jeu, menus) : même ordre d'affichage que la liste
Input.Labels = {
	{ "Throttle", "Accélérer" }, { "Brake", "Freiner / marche arrière" }, { "SteerLeft", "Tourner à gauche" },
	{ "SteerRight", "Tourner à droite" }, { "Handbrake", "Frein à main (maintenu)" },
	{ "ParkingBrake", "Frein à main (serrer / desserrer)" }, { "GearUp", "Monter un rapport" },
	{ "GearDown", "Descendre un rapport" }, { "Cruise", "Régulateur de vitesse" }, { "Limiter", "Limiteur de vitesse" },
	{ "Headlights", "Phares (code / route / éteints)" }, { "IndicatorLeft", "Clignotant gauche" },
	{ "IndicatorRight", "Clignotant droit" }, { "Hazard", "Warnings" }, { "InteriorLight", "Plafonnier" }, { "Horn", "Klaxon" },
	{ "Engine", "Moteur (couper / démarrer)" }, { "Windows", "Vitres avant (baisser / monter)" },
	{ "Siren", "Sirène (véhicules d'urgence)" }, { "SirenTone", "Son de la sirène" }, { "LookBack", "Regarder derrière" },
}
Input.SteerSpeed = 4.0 -- vitesse de braquage clavier (unités/s)
Input.SteerReturn = 6.0 -- vitesse de retour au centre
Input.Deadzone = 0.12

Input.Controls = {
	Throttle = 0,
	Brake = 0,
	Steer = 0,
	Handbrake = false,
	LookBack = false,
}
Input.Action = Instance.new("BindableEvent") -- (actionName, value)
Input.Enabled = false

local held = {}
local analog = { throttle = 0, brake = 0, steer = 0 }
local stepConn

local function fire(name, value)
	Input.Action:Fire(name, value)
end

local function onAction(name, state, obj)
	local down = state == Enum.UserInputState.Begin
	local up = state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel
	if obj and obj.KeyCode == Enum.KeyCode.ButtonR2 then
		analog.throttle = obj.Position.Z
		return Enum.ContextActionResult.Sink
	elseif obj and obj.KeyCode == Enum.KeyCode.ButtonL2 then
		analog.brake = obj.Position.Z
		return Enum.ContextActionResult.Sink
	end
	if down then
		held[name] = true
	elseif up then
		held[name] = nil
	end
	if name == "Handbrake" or name == "LookBack" then
		Input.Controls[name] = held[name] == true
	elseif down and name ~= "Throttle" and name ~= "Brake" and name ~= "SteerLeft" and name ~= "SteerRight" then
		fire(name, true)
	elseif up and name == "Horn" then
		fire("Horn", false)
	end
	return Enum.ContextActionResult.Sink
end

local function onThumbstick(_, _, obj)
	if obj.KeyCode == Enum.KeyCode.Thumbstick1 then
		local x = obj.Position.X
		analog.steer = math.abs(x) > Input.Deadzone and x or 0
	end
	return Enum.ContextActionResult.Pass
end

-- Tactile / joystick dynamique : on lit le déplacement que les contrôles de Roblox calculent déjà.
-- Depuis 2025, le module de joueur de Roblox vit dans StarterPlayer.PlayerModule et passe par l'Input Action System :
-- le joystick alimente l'action CharacterContext.MoveAction (Direction2D, X = droite, Y = avant). Les anciennes places
-- gardent PlayerScripts.PlayerModule et GetControls():GetMoveVector(). On cherche sans jamais attendre : l'ancien
-- WaitForChild("PlayerModule") sur PlayerScripts attendait à l'infini à chaque image (le module n'y est plus), si bien
-- que Controls n'était jamais mis à jour sur téléphone et que la voiture n'avançait pas (constaté le 2026-11-28 sur
-- le profil Galaxy A06 de Studio).
local moveSource -- fonction qui rend le vecteur de déplacement (Z négatif = avant), ou nil tant que rien n'est trouvé
local nextLookup = 0

local function findMoveSource()
	-- pas de table { a, b } avec un a nil : ipairs s'arrêterait au premier trou et ne verrait jamais b
	local candidates = {}
	local scripts = Players.LocalPlayer:FindFirstChild("PlayerScripts")
	local legacy = scripts and scripts:FindFirstChild("PlayerModule")
	if legacy then
		table.insert(candidates, legacy)
	end
	local current = game:GetService("StarterPlayer"):FindFirstChild("PlayerModule")
	if current then
		table.insert(candidates, current)
	end
	for _, pm in ipairs(candidates) do
		local contexts = pm and pm:FindFirstChild("InputContexts")
		local action = contexts and contexts:FindFirstChild("MoveAction", true)
		if action and action:IsA("InputAction") then
			return function()
				local v = action:GetState()
				return typeof(v) == "Vector2" and Vector3.new(v.X, 0, -v.Y) or Vector3.zero
			end
		end
		if pm and pm:IsA("ModuleScript") then
			local ok, module = pcall(require, pm)
			if ok and type(module) == "table" and type(module.GetControls) == "function" then
				local controls = module:GetControls()
				return function()
					return controls:GetMoveVector()
				end
			end
		end
	end
	return nil
end

local function getMoveVector()
	if not moveSource and os.clock() >= nextLookup then
		nextLookup = os.clock() + 1 -- au plus une recherche par seconde tant que les contrôles ne sont pas prêts
		moveSource = findMoveSource()
	end
	if moveSource then
		local ok, vec = pcall(moveSource)
		if ok and typeof(vec) == "Vector3" then
			return vec
		end
	end
	return Vector3.zero
end

local function step(dt)
	local c = Input.Controls
	local keyThrottle = held.Throttle and 1 or 0
	local keyBrake = held.Brake and 1 or 0
	local keySteer = (held.SteerRight and 1 or 0) - (held.SteerLeft and 1 or 0)
	local move = UserInputService.TouchEnabled and getMoveVector() or Vector3.zero

	c.Throttle = math.max(keyThrottle, analog.throttle, math.max(0, -move.Z))
	c.Brake = math.max(keyBrake, analog.brake, math.max(0, move.Z))

	local target = keySteer ~= 0 and keySteer or (analog.steer ~= 0 and analog.steer or move.X)
	if keySteer ~= 0 then
		c.Steer = c.Steer + math.clamp(target - c.Steer, -Input.SteerSpeed * dt, Input.SteerSpeed * dt)
	elseif analog.steer ~= 0 or move.X ~= 0 then
		c.Steer = target
	else
		c.Steer = c.Steer + math.clamp(-c.Steer, -Input.SteerReturn * dt, Input.SteerReturn * dt)
	end
	c.Steer = math.clamp(c.Steer, -1, 1)
end

function Input.Enable()
	if Input.Enabled then
		return
	end
	Input.Enabled = true
	for name, keys in pairs(Input.Bindings) do
		ContextActionService:BindActionAtPriority("F2R_" .. name, function(_, state, obj)
			return onAction(name, state, obj)
		end, false, Enum.ContextActionPriority.High.Value, table.unpack(keys))
	end
	ContextActionService:BindAction("F2R_Thumbstick", onThumbstick, false, Enum.KeyCode.Thumbstick1)
	-- boutons tactiles (mobile)
	if UserInputService.TouchEnabled then
		for _, name in ipairs({ "Horn", "Headlights", "Handbrake" }) do
			ContextActionService:BindAction("F2R_Touch_" .. name, function(_, state, obj)
				return onAction(name, state, obj)
			end, true)
			ContextActionService:SetTitle("F2R_Touch_" .. name, ({ Horn = "Klaxon", Headlights = "Phares", Handbrake = "Frein à main" })[name])
		end
	end
	stepConn = RunService.RenderStepped:Connect(step)
end

function Input.Disable()
	if not Input.Enabled then
		return
	end
	Input.Enabled = false
	for name in pairs(Input.Bindings) do
		ContextActionService:UnbindAction("F2R_" .. name)
	end
	ContextActionService:UnbindAction("F2R_Thumbstick")
	for _, name in ipairs({ "Horn", "Headlights", "Handbrake" }) do
		ContextActionService:UnbindAction("F2R_Touch_" .. name)
	end
	if stepConn then
		stepConn:Disconnect()
		stepConn = nil
	end
	table.clear(held)
	analog.throttle, analog.brake, analog.steer = 0, 0, 0
	local c = Input.Controls
	c.Throttle, c.Brake, c.Steer, c.Handbrake, c.LookBack = 0, 0, 0, false, false
	fire("Horn", false)
end

return Input
