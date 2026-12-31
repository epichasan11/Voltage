--!nocheck
-- VoltageBridge Studio plugin (v1.1.0).
--
-- 1. Polls the local VoltageBridge (http://127.0.0.1:8787) every 100 ms for
--    plugin-context jobs and runs them with load()/loadstring() in the real
--    plugin Luau VM (the Edit DataModel).
-- 2. Installs the two bootstrap scripts into ServerScriptService and
--    StarterPlayer.StarterPlayerScripts. They signal Play starts and provide
--    a server fallback when the Studio MCP server is not available.
--
-- Server/client execution itself runs through Roblox Studio's built-in MCP
-- server (execute_luau with datamodel_type Client/Server) because Roblox
-- blocks loadstring() on the client and plugins cannot reach the play
-- DataModels directly. The bridge handles that automatically.

local HttpService = game:GetService("HttpService")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayer = game:GetService("StarterPlayer")

local BASE_URL = "http://127.0.0.1:8787"
local POLL_INTERVAL = 0.1
local SESSION_ID = string.format("%d-%d-%d", os.time(), math.random(100000, 999999), math.floor(os.clock() * 1000000) % 1000000)

local function log(message)
	print("[VoltageBridge] " .. tostring(message))
end

local function warnLog(message)
	warn("[VoltageBridge] " .. tostring(message))
end

local function httpRequest(method, path, body, expectJson)
	if not HttpService.HttpEnabled then
		return nil, "HttpService.HttpEnabled ist aus (Startseite > Game Settings > Security > Allow HTTP Requests)"
	end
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
		return nil, string.format("HTTP %d: %s", response.StatusCode, tostring(response.Body):sub(1, 200))
	end
	if not expectJson then
		return response.Body or ""
	end
	if response.Body == nil or response.Body == "" then
		return {}
	end
	local decodedOk, decoded = pcall(function()
		return HttpService:JSONDecode(response.Body)
	end)
	if not decodedOk then return nil, "JSON-Fehler: " .. tostring(decoded) end
	return decoded
end

local function httpJson(method, path, body)
	return httpRequest(method, path, body, true)
end

local function httpText(path)
	return httpRequest("GET", path, nil, false)
end

local function setSource(instance, source)
	local ok, err = pcall(function()
		instance.Source = source
	end)
	if ok then return true end
	local okEditor, result = pcall(function()
		local scriptEditorService = game:GetService("ScriptEditorService")
		return scriptEditorService:UpdateSourceAsync(instance, function()
			return source
		end)
	end)
	if okEditor then return true end
	return false, tostring(err) .. " / " .. tostring(result)
end

local function findOrCreate(parent, className, name)
	local existing = parent:FindFirstChild(name)
	if existing then
		if existing:IsA(className) then
			return existing
		end
		existing:Destroy()
	end
	local instance = Instance.new(className)
	instance.Name = name
	instance.Parent = parent
	return instance
end

local function installBootstraps()
	local serverSource, serverError = httpText("/install/bootstrap/server")
	if not serverSource or serverSource == "" then
		warnLog("Bootstrap-Server nicht ladbar: " .. tostring(serverError or "leere Antwort"))
		return
	end
	local clientSource, clientError = httpText("/install/bootstrap/client")
	if not clientSource or clientSource == "" then
		warnLog("Bootstrap-Client nicht ladbar: " .. tostring(clientError or "leere Antwort"))
		return
	end

	local serverScript = findOrCreate(ServerScriptService, "Script", "VoltageBridgeServer")
	local serverOk, serverWriteError = setSource(serverScript, serverSource)
	if not serverOk then
		warnLog("VoltageBridgeServer konnte nicht geschrieben werden (Script im Editor schliessen?): " .. tostring(serverWriteError))
		return
	end

	local starterPlayerScripts = StarterPlayer:FindFirstChild("StarterPlayerScripts")
	if not starterPlayerScripts then
		warnLog("StarterPlayer.StarterPlayerScripts nicht gefunden.")
		return
	end
	local clientScript = findOrCreate(starterPlayerScripts, "LocalScript", "VoltageBridgeClient")
	local clientOk, clientWriteError = setSource(clientScript, clientSource)
	if not clientOk then
		warnLog("VoltageBridgeClient konnte nicht geschrieben werden (Script im Editor schliessen?): " .. tostring(clientWriteError))
		return
	end

	local loadOk = pcall(function()
		ServerScriptService.LoadStringEnabled = true
	end)
	if loadOk then
		log("LoadStringEnabled auf ServerScriptService aktiviert (Server-Fallback).")
	else
		log("LoadStringEnabled konnte nicht gesetzt werden. Bei Bedarf ServerScriptService > LoadStringEnabled manuell aktivieren.")
	end
	log("Bootstrap installiert: ServerScriptService.VoltageBridgeServer + StarterPlayer.StarterPlayerScripts.VoltageBridgeClient")
end

local toolbar = plugin:CreateToolbar("VoltageBridge")
local installButton = toolbar:CreateButton("Bootstrap installieren", "Kopiert VoltageBridgeServer und VoltageBridgeClient ins Place", "download")
installButton.Click:Connect(function()
	installBootstraps()
end)

local function runJob(job)
	local started = os.clock()
	local compiler = loadstring or load
	local fn, loadError = nil, nil
	if type(compiler) ~= "function" then
		loadError = "load()/loadstring() ist in diesem Plugin-Kontext nicht verfuegbar."
	else
		local ok, result, err = pcall(compiler, job.code, "=VoltageBridge")
		if ok then
			fn = result
			loadError = err
		else
			loadError = tostring(result)
		end
	end
	local success = false
	local output = ""
	if type(fn) == "function" then
		local results = table.pack(pcall(fn))
		success = results[1] == true
		if success then
			output = type(results[2]) == "string" and results[2] or ""
		else
			output = debug.traceback(tostring(results[2]), 2)
		end
	else
		output = tostring(loadError or "Compile-Fehler")
	end
	return success, output, (os.clock() - started) * 1000
end

if not HttpService.HttpEnabled then
	warnLog("Allow HTTP Requests ist aus. VoltageBridge kann nicht pollen. Startseite > Game Settings > Security > Allow HTTP Requests aktivieren.")
end

task.spawn(function()
	local wasConnected = false
	local warnedDisabled = false
	while true do
		if not HttpService.HttpEnabled then
			if not warnedDisabled then
				warnedDisabled = true
				warnLog("Warte auf HttpEnabled (Game Settings > Security > Allow HTTP Requests).")
			end
			task.wait(1)
		else
			warnedDisabled = false
			local query = string.format("/plugin/poll?session=%s&place_id=%s&name=%s",
				SESSION_ID, tostring(game.PlaceId), HttpService:UrlEncode(game.Name or ""))
			local response, err = httpJson("GET", query)
			if type(response) == "table" then
				if not wasConnected then
					wasConnected = true
					log("Bridge verbunden: " .. BASE_URL)
				end
				local job = response.job
				if type(job) == "table" and type(job.code) == "string" then
					local ok, output, durationMs = runJob(job)
					local sent, sendError = httpJson("POST", "/plugin/result", {
						job_id = job.id,
						ok = ok,
						output = output,
						duration_ms = durationMs,
					})
					if not sent then
						warnLog("Ergebnis konnte nicht gesendet werden: " .. tostring(sendError))
					end
				else
					task.wait(POLL_INTERVAL)
				end
			else
				if wasConnected then
					wasConnected = false
					warnLog("Bridge nicht erreichbar: " .. tostring(err))
				end
				task.wait(1)
			end
		end
	end
end)
