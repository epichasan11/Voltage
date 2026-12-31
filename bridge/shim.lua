-- VoltageBridge executor shim (v1.0.0).
-- The bridge prepends this wrapper to user code and replaces the marker line
-- below with the snippet. It runs in the real Luau VM of the target context
-- (Studio MCP: Client/Server/Edit, or the Studio plugin).
local __vb_state = rawget(_G, "__VOLTAGE_BRIDGE_STATE")
if type(__vb_state) ~= "table" then
	__vb_state = { oldprint = print, oldwarn = warn, genv = {} }
	rawset(_G, "__VOLTAGE_BRIDGE_STATE", __vb_state)
end

local __vb_lines = {}
local __vb_emit
__vb_emit = function(level, ...)
	local parts = {}
	for index = 1, select("#", ...) do
		local value = select(index, ...)
		local kind = type(value)
		if kind == "string" then
			parts[#parts + 1] = value
		elseif kind == "number" or kind == "boolean" or kind == "nil" then
			parts[#parts + 1] = tostring(value)
		else
			local ok, text = pcall(tostring, value)
			parts[#parts + 1] = ok and text or "<value>"
		end
	end
	__vb_lines[#__vb_lines + 1] = level .. "\t" .. table.concat(parts, " ")
end

__vb_state.oldprint = __vb_state.oldprint or print
__vb_state.oldwarn = __vb_state.oldwarn or warn

local function __vb_print(...)
	__vb_emit("OUT", ...)
	if __vb_state.oldprint then pcall(__vb_state.oldprint, ...) end
end

local function __vb_warn(...)
	__vb_emit("WARN", ...)
	if __vb_state.oldwarn then pcall(__vb_state.oldwarn, ...) end
end

local __vb_real_typeof = typeof
local function __vb_typeof(value)
	if type(value) == "table" and rawget(value, "__voltage_instance") == true then
		return "Instance"
	end
	return __vb_real_typeof(value)
end

local __vb_real_game = game

local function __vb_request_async(options)
	local ok, result = pcall(function()
		return __vb_real_game:GetService("HttpService"):RequestAsync(options)
	end)
	if not ok then return nil, tostring(result) end
	return result
end

local function __vb_http(method, url, body, headers)
	if type(url) ~= "string" or url == "" then return nil, "HttpGet: URL fehlt" end
	local options = { Url = url, Method = method }
	if body ~= nil then options.Body = body end
	if type(headers) == "table" then options.Headers = headers end
	if method == "GET" and body == nil and headers == nil then
		local ok, result = pcall(function()
			return __vb_real_game:GetService("HttpService"):GetAsync(url)
		end)
		if not ok then return nil, tostring(result) end
		return result
	end
	local result, errorMessage = __vb_request_async(options)
	if not result then return nil, errorMessage end
	return result.Body, result
end

local function __vb_request(options)
	options = type(options) == "table" and options or {}
	local url = options.Url or options.url
	if type(url) ~= "string" or url == "" then
		return { Success = false, StatusCode = 0, Body = "", Headers = {}, Error = "URL fehlt" }
	end
	local method = options.Method or options.method or "GET"
	local body = options.Body or options.body
	local headers = options.Headers or options.headers
	local request = { Url = url, Method = method }
	if body ~= nil then request.Body = body end
	if type(headers) == "table" then request.Headers = headers end
	local response, errorMessage = __vb_request_async(request)
	if not response then
		return { Success = false, StatusCode = 0, Body = "", Headers = {}, Error = errorMessage }
	end
	return {
		Success = response.Success,
		StatusCode = response.StatusCode,
		StatusMessage = response.StatusMessage,
		Body = response.Body,
		Headers = response.Headers,
	}
end

local function __vb_game_proxy()
	local real = __vb_real_game
	return setmetatable({ __voltage_instance = true }, {
		__index = function(_, key)
			if key == "HttpGet" or key == "HttpGetAsync" then
				return function(a, b)
					local url = b
					if url == nil then url = a end
					return __vb_http("GET", url, nil, nil)
				end
			elseif key == "HttpPost" or key == "HttpPostAsync" then
				return function(a, b, c)
					if type(a) == "string" then
						return __vb_http("POST", a, b, nil)
					end
					return __vb_http("POST", b, c, nil)
				end
			end
			local value = real[key]
			if type(value) == "function" then
				return function(_, ...)
					return value(real, ...)
				end
			end
			return value
		end,
		__newindex = function(_, key, value)
			real[key] = value
		end,
		__tostring = function()
			return tostring(real)
		end,
	})
end

local __vb_game = __vb_game_proxy()

local function __vb_identifyexecutor()
	return "VoltageBridge", "1.0.0"
end

local function __vb_getgenv()
	return __vb_state.genv
end

local function __vb_gethui()
	local ok, value = pcall(function()
		return __vb_real_game:GetService("CoreGui")
	end)
	if ok and value then return value end
	ok, value = pcall(function()
		return __vb_real_game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
	end)
	if ok then return value end
	return nil
end

local function __vb_parent_env()
	local ok, env = pcall(getfenv, 1)
	if ok and type(env) == "table" then return env end
	if type(_G) == "table" then return _G end
	return {}
end

local __vb_base_env = __vb_parent_env()
local __vb_compiler = __vb_base_env.loadstring or __vb_base_env.load or loadstring or load
local __vb_loadstring

local function __vb_make_env()
	local env = setmetatable({}, { __index = __vb_base_env })
	env.game = __vb_game
	env.print = __vb_print
	env.warn = __vb_warn
	env.typeof = __vb_typeof
	env.getgenv = __vb_getgenv
	env.getrenv = __vb_getgenv
	env.identifyexecutor = __vb_identifyexecutor
	env.getexecutorname = __vb_identifyexecutor
	env.gethui = __vb_gethui
	env.isstudio = function() return true end
	env.loadstring = __vb_loadstring
	env.load = __vb_loadstring
	env.request = __vb_request
	env.http_request = __vb_request
	env.syn = { request = __vb_request }
	return env
end

__vb_loadstring = function(source, chunkname)
	if type(source) ~= "string" then
		return nil, "loadstring: Quelltext muss ein String sein"
	end
	if not __vb_compiler then
		return nil, "loadstring ist in diesem Kontext nicht verfuegbar (Client-Kontext: loadstring ist gesperrt)"
	end
	local ok, fn, err = pcall(__vb_compiler, source, chunkname or "=VoltageBridge")
	if not ok then return nil, tostring(fn) end
	if type(fn) ~= "function" then return nil, tostring(err or "Syntaxfehler") end
	pcall(setfenv, fn, __vb_make_env())
	return fn
end

local __vb_env = __vb_make_env()

-- Shadow the globals that executor scripts expect. Everything else resolves
-- through the real environment of the target DataModel.
local game = __vb_game
local print = __vb_print
local warn = __vb_warn
local typeof = __vb_typeof
local getgenv = __vb_getgenv
local getrenv = __vb_getgenv
local identifyexecutor = __vb_identifyexecutor
local getexecutorname = __vb_identifyexecutor
local gethui = __vb_gethui
local loadstring = __vb_loadstring
local load = __vb_loadstring
local request = __vb_request
local http_request = __vb_request
local syn = { request = __vb_request }

local function __vb_traceback(err)
	local ok, text = pcall(function()
		if debug and debug.traceback then
			return debug.traceback(tostring(err), 2)
		end
		return tostring(err)
	end)
	if ok and type(text) == "string" then return text end
	return tostring(err)
end

local function __vb_user(...)
-- __VOLTAGE_USER_CODE__
end

if type(setfenv) == "function" then
	pcall(setfenv, __vb_user, __vb_env)
end

local __vb_ok, __vb_err = xpcall(__vb_user, __vb_traceback)
if not __vb_ok then
	__vb_emit("ERROR", __vb_err)
end

return "\n__VOLTAGE_BEGIN__\n" .. table.concat(__vb_lines, "\n") .. "\n__VOLTAGE_END__\n"
