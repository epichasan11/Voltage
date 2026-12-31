--!nocheck
-- VoltageBridge client bootstrap (v1.1.0).
-- Copied to StarterPlayer.StarterPlayerScripts by the VoltageBridge plugin.
--
-- Tells the server bootstrap (via the VoltageBridgeBoot RemoteEvent) that the
-- local test client finished loading and which LocalPlayer is active. The
-- bridge uses that signal to run Autoexec scripts through Studio MCP in the
-- Client DataModel.
--
-- Client Luau code itself cannot use loadstring() (Roblox disables it on the
-- client), so code execution in the client runs through the official Studio
-- MCP execute_luau tool instead of this LocalScript.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

local player = Players.LocalPlayer
if not player then
	return
end

task.spawn(function()
	local bootRemote = ReplicatedStorage:WaitForChild("VoltageBridgeBoot", 20)
	if not bootRemote then
		return
	end
	-- Give the client a moment to finish loading before Autoexec runs.
	task.wait(0.5)
	for attempt = 1, 4 do
		local ok, err = pcall(function()
			bootRemote:FireServer(player.Name)
		end)
		if ok then
			print("[VoltageBridge] Client-Bootstrap bereit: " .. player.Name)
			return
		end
		if attempt == 4 then
			warn("[VoltageBridge] Client-Bootstrap konnte sich nicht melden: " .. tostring(err))
		end
		task.wait(1)
	end
end)
