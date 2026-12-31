--!nocheck
-- VoltageBridge server bootstrap (v1.1.0).
-- Copied to ServerScriptService by the VoltageBridge Studio plugin.
--
-- In Studio Play mode it:
--  * tells the local bridge that a Play session started (boot id),
--  * reports when the local client loaded (RemoteEvent from the client bootstrap)
--    so Autoexec can be dispatched,
--  * runs server-context jobs with loadstring() as a fallback when the Studio
--    MCP server is not available. loadstring() on the server needs
--    ServerScriptService.LoadStringEnabled = true.

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BASE_URL = "http://127.0.0.1:8787"

if not RunService:IsStudio() then
	return
end
if not HttpService.HttpEnabled then
	warn("[VoltageBridge] Server-Bootstrap: Allow HTTP Requests ist aus; Client/Server-Bridge inaktiv.")
	return
end

local BOOT_ID = string.format("%d-%d", os.time(), math.random(1000000, 9999999))
local clientReady = false
local clientName = ""

local bootRemote = ReplicatedStorage:FindFirstChild("VoltageBridgeBoot")
if not bootRemote then
	bootRemote = Instance.new("RemoteEvent")
	bootRemote.Name = "VoltageBridgeBoot"
	bootRemote.Parent = ReplicatedStorage
end

bootRemote.OnServerEvent:Connect(function(player, reportedName)
	clientReady = true
	if type(reportedName) == "string" and reportedName ~= "" then
		clientName = reportedName
	elseif player then
		clientName = player.Name
	end
end)

local function httpJson(method, path, body)
	local options = { Url = BASE_URL .. path, Method = method }
	if body ~= nil then
		options.Headers = { ["Content-Type"] = "application/json" }
		options.Body = HttpService:JSONEncode(body)
	end
	local ok, response = pcall(function()
		return HttpService:RequestAsync(options)
	end)
	if not ok then return nil, tostring(response) end
	if not response.Success then
		return nil, string.format("HTTP %d: %s", response.StatusCode, tostring(response.Body):sub(1, 160))
	end
	if response.Body == nil or response.Body == "" then return {} end
	local decodedOk, decoded = pcall(function()
		return HttpService:JSONDecode(response.Body)
	end)
	if not decodedOk then return nil, "JSON-Fehler: " .. tostring(decoded) end
	return decoded
end

local compiler = loadstring
local function executeJob(job)
	local started = os.clock()
	if type(compiler) ~= "function" then
		return false, "Server-Bootstrap: loadstring ist deaktiviert. ServerScriptService.LoadStringEnabled im Place aktivieren.", 0
	end
	local ok, fn, err = pcall(compiler, job.code, "=VoltageBridge")
	if not ok then
		return false, tostring(fn), (os.clock() - started) * 1000
	end
	if type(fn) ~= "function" then
		return false, tostring(err or "Syntaxfehler"), (os.clock() - started) * 1000
	end
	local results = table.pack(pcall(fn))
	local success = results[1] == true
	local output
	if success then
		output = type(results[2]) == "string" and results[2] or ""
	else
		output = debug.traceback(tostring(results[2]), 2)
	end
	return success, output, (os.clock() - started) * 1000
end

task.spawn(function()
	local wasConnected = false
	while true do
		local query = string.format("/bootstrap/poll?target=server&place_id=%s&boot=%s&client_ready=%d&client_name=%s",
			tostring(game.PlaceId), HttpService:UrlEncode(BOOT_ID),
			clientReady and 1 or 0, HttpService:UrlEncode(clientName))
		local response, err = httpJson("GET", query)
		if type(response) == "table" then
			if not wasConnected then
				wasConnected = true
				print("[VoltageBridge] Server-Bootstrap verbunden (Play-Sitzung " .. BOOT_ID .. ").")
			end
			local job = response.job
			if type(job) == "table" and type(job.code) == "string" then
				local ok, output, durationMs = executeJob(job)
				httpJson("POST", "/bootstrap/result", {
					job_id = job.id,
					ok = ok,
					output = output,
					duration_ms = durationMs,
				})
			else
				task.wait(0.1)
			end
		else
			if wasConnected then
				wasConnected = false
				warn("[VoltageBridge] Server-Bootstrap: Bridge nicht erreichbar: " .. tostring(err))
			end
			task.wait(1)
		end
	end
end)
