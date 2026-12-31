/* Host tests for Tweak/Engine/VLTLuaHost.c. Built and run by Scripts/test-host.sh. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "VLTLuaHost.h"

static char g_logs[128][1024];
static int g_log_count = 0;
static int g_http_calls = 0;
static int g_clean_calls = 0;
static int g_failures = 0;

static char *dup_string(const char *value) {
	size_t length = strlen(value) + 1;
	char *copy = (char *)malloc(length);
	if (copy) memcpy(copy, value, length);
	return copy;
}

static void host_log(void *context, VLTLuaLogLevel level, const char *message) {
	const char *prefix = "OUT";
	(void)context;
	if (level == VLTLuaLogInfo) prefix = "INF";
	else if (level == VLTLuaLogWarn) prefix = "WRN";
	else if (level == VLTLuaLogError) prefix = "ERR";
	if (g_log_count < 128) {
		snprintf(g_logs[g_log_count], sizeof(g_logs[0]), "%s %s", prefix, message);
		g_log_count++;
	}
}

static VLTLuaHttpResult host_http_get(void *context, const char *url) {
	VLTLuaHttpResult result;
	(void)context;
	memset(&result, 0, sizeof(result));
	g_http_calls++;
	if (strcmp(url, "https://example.test/ok") == 0) {
		result.body = dup_string("pong");
		result.length = result.body ? strlen(result.body) : 0;
	} else if (strcmp(url, "https://example.test/binary") == 0) {
		result.body = (char *)malloc(4);
		memcpy(result.body, "a\0b", 3);
		result.length = 3;
	} else if (strcmp(url, "https://example.test/script") == 0) {
		result.body = dup_string("return 40 + 2");
		result.length = result.body ? strlen(result.body) : 0;
	} else {
		result.error = dup_string("boom: upstream failed");
	}
	return result;
}

static void host_http_free(void *context, VLTLuaHttpResult *result) {
	(void)context;
	free(result->body);
	free(result->error);
	result->body = NULL;
	result->error = NULL;
	result->length = 0;
}

static int host_clean_memory(void *context) {
	(void)context;
	g_clean_calls++;
	return 4096;
}

static double host_get_metric(void *context, const char *name) {
	(void)context;
	if (strcmp(name, "fps") == 0) return 120.0;
	if (strcmp(name, "frameTime") == 0) return 8.33;
	if (strcmp(name, "ramMB") == 0) return 256.0;
	if (strcmp(name, "pingMs") == 0) return 23.0;
	if (strcmp(name, "cpuPercent") == 0) return 42.5;
	return 0.0;
}

static int traceback_handler(lua_State *L) {
	const char *message = lua_tostring(L, 1);
	if (!message) {
		lua_pushliteral(L, "(error object is not a string)");
		return 1;
	}
	lua_getglobal(L, "debug");
	lua_getfield(L, -1, "traceback");
	lua_remove(L, -2);
	lua_pushstring(L, message);
	lua_pushinteger(L, 2);
	lua_call(L, 2, 1);
	return 1;
}

static int run_chunk(lua_State *L, const char *name, const char *code, int expect_ok,
					 const char *expect_in_error) {
	char chunk[160];
	char error_buf[2048];
	int base = lua_gettop(L);
	int status;
	snprintf(chunk, sizeof(chunk), "@%s", name);
	lua_pushcfunction(L, traceback_handler);
	if (luaL_loadbuffer(L, code, strlen(code), chunk) != 0) {
		snprintf(error_buf, sizeof(error_buf), "%s", lua_tostring(L, -1));
		fprintf(stderr, "load error in %s: %s\n", name, error_buf);
		lua_settop(L, base);
		if (!expect_ok || (expect_in_error && strstr(error_buf, expect_in_error) == NULL)) g_failures++;
		return 0;
	}
	status = lua_pcall(L, 0, 0, base + 1);
	if (status != 0) {
		snprintf(error_buf, sizeof(error_buf), "%s", lua_tostring(L, -1) ? lua_tostring(L, -1) : "(non-string error)");
		lua_settop(L, base);
		if (expect_ok) {
			fprintf(stderr, "runtime error in %s:\n%s\n", name, error_buf);
			g_failures++;
		} else if (expect_in_error && strstr(error_buf, expect_in_error) == NULL) {
			fprintf(stderr, "error in %s did not contain '%s':\n%s\n", name, expect_in_error, error_buf);
			g_failures++;
		}
		return 0;
	}
	lua_settop(L, base);
	if (!expect_ok) {
		fprintf(stderr, "expected error in %s but chunk succeeded\n", name);
		g_failures++;
	}
	return 1;
}

static int has_log(const char *needle) {
	int i;
	for (i = 0; i < g_log_count; i++) {
		if (strstr(g_logs[i], needle)) return 1;
	}
	return 0;
}

static void check(int condition, const char *message) {
	if (!condition) {
		fprintf(stderr, "FAIL: %s\n", message);
		g_failures++;
	}
}

int main(void) {
	lua_State *L = luaL_newstate();
	VLTLuaHostCallbacks callbacks;
	int i;
	if (!L) {
		fprintf(stderr, "could not create Lua state\n");
		return 1;
	}
	memset(&callbacks, 0, sizeof(callbacks));
	callbacks.http_get = host_http_get;
	callbacks.http_free = host_http_free;
	callbacks.log = host_log;
	callbacks.clean_memory = host_clean_memory;
	callbacks.get_metric = host_get_metric;
	callbacks.version = "1.0.0-test";
	vlt_lua_host_install(L, &callbacks);

	run_chunk(L, "basics",
		"x = 41\n"
		"getgenv().y = 1\n"
		"print('hello', 1, true, nil)\n"
		"warn('watch out')\n"
		"assert(getgenv() == _G)\n"
		"assert(getgenv() == getfenv())\n"
		"assert(typeof(1) == 'number')\n"
		"print('instance-type', typeof(game))\n",
		1, NULL);
	run_chunk(L, "persistence",
		"assert(x == 41)\n"
		"assert(getgenv().y == 1)\n",
		1, NULL);
	check(has_log("OUT hello\t1\ttrue\tnil"), "print joins values with tabs");
	check(has_log("WRN watch out"), "warn uses warn level");
	check(has_log("OUT instance-type\tInstance"), "typeof(game) is Instance");

	run_chunk(L, "world",
		"assert(game.ClassName == 'DataModel')\n"
		"assert(game.Name == 'Game')\n"
		"assert(game.Parent == nil)\n"
		"assert(workspace.ClassName == 'Workspace')\n"
		"assert(workspace == game:GetService('Workspace'))\n"
		"assert(game.Workspace == workspace)\n"
		"assert(game:GetService('Players').ClassName == 'Players')\n"
		"assert(game:FindService('Lighting') ~= nil)\n"
		"assert(game:FindService('NoSuchService') == nil)\n"
		"assert(workspace:IsA('Workspace'))\n"
		"assert(workspace:IsA('Model'))\n"
		"assert(workspace:IsA('PVInstance'))\n"
		"assert(workspace:IsA('Instance'))\n"
		"assert(not workspace:IsA('BasePart'))\n"
		"local ws = game:GetService('Workspace')\n"
		"assert(ws:FindFirstChildOfClass('Players') == nil)\n"
		"assert(game:FindFirstChild('Players') == game:GetService('Players'))\n"
		"local dyn = game:GetService('VoltageTestService')\n"
		"assert(dyn and dyn.ClassName == 'VoltageTestService' and dyn.Parent == game)\n"
		"assert(game:GetService('VoltageTestService') == dyn)\n",
		1, NULL);

	run_chunk(L, "instances",
		"local folder = Instance.new('Folder')\n"
		"folder.Name = 'VoltageDemo'\n"
		"folder.Custom = 'kept'\n"
		"assert(folder.Parent == nil and folder.ClassName == 'Folder')\n"
		"folder.Parent = workspace\n"
		"assert(folder.Parent == workspace)\n"
		"assert(folder:GetFullName() == 'Game.Workspace.VoltageDemo')\n"
		"assert(workspace:FindFirstChild('VoltageDemo') == folder)\n"
		"local part = Instance.new('Part', folder)\n"
		"part.Name = 'DemoPart'\n"
		"part.Transparency = 0.5\n"
		"part.Custom = 'kept'\n"
		"assert(part:GetFullName() == 'Game.Workspace.VoltageDemo.DemoPart')\n"
		"assert(tostring(part) == 'DemoPart')\n"
		"assert(part:IsA('Part') and part:IsA('BasePart') and part:IsA('PVInstance'))\n"
		"assert(part:IsDescendantOf(workspace) and part:IsDescendantOf(game))\n"
		"assert(not game:IsDescendantOf(workspace))\n"
		"assert(#workspace:GetChildren() >= 1)\n"
		"assert(#folder:GetChildren() == 1)\n"
		"local descendants = workspace:GetDescendants()\n"
		"local found = false\n"
		"for _, item in ipairs(descendants) do if item == part then found = true end end\n"
		"assert(found)\n"
		"assert(workspace:FindFirstChild('DemoPart') == nil)\n"
		"assert(workspace:FindFirstChild('DemoPart', true) == part)\n"
		"assert(workspace:FindFirstChildWhichIsA('BasePart', true) == part)\n"
		"assert(folder:WaitForChild('DemoPart') == part)\n"
		"assert(folder:WaitForChild('Missing', 1) == nil)\n"
		"local copy = folder:Clone()\n"
		"assert(copy.Parent == nil and copy.Name == 'VoltageDemo' and copy.Custom == 'kept')\n"
		"assert(#copy:GetChildren() == 1)\n"
		"local copiedPart = copy:FindFirstChild('DemoPart')\n"
		"assert(copiedPart and copiedPart ~= part and copiedPart.Transparency == 0.5)\n"
		"assert(copiedPart.Parent == copy)\n"
		"copy.Parent = workspace\n"
		"copy.Name = 'VoltageCopy'\n"
		"assert(copy:GetFullName() == 'Game.Workspace.VoltageCopy')\n"
		"-- reparent must move the child, not duplicate it\n"
		"part.Parent = copy\n"
		"assert(#folder:GetChildren() == 0)\n"
		"assert(part.Parent == copy and part:GetFullName() == 'Game.Workspace.VoltageCopy.DemoPart')\n"
		"assert(#copy:GetChildren() == 2)\n"
		"part.Parent = nil\n"
		"assert(part.Parent == nil and copy:FindFirstChild('DemoPart') == copiedPart and #copy:GetChildren() == 1)\n"
		"part.Parent = folder\n"
		"part:Destroy()\n"
		"assert(part.Parent == nil and folder:FindFirstChild('DemoPart') == nil)\n"
		"copy:ClearAllChildren()\n"
		"assert(#copy:GetChildren() == 0)\n"
		"copy:Destroy()\n"
		"assert(workspace:FindFirstChild('VoltageCopy') == nil)\n"
		"assert(#workspace:GetChildren() == 1)\n",
		1, NULL);

	run_chunk(L, "instance-errors",
		"local a = Instance.new('Folder')\n"
		"local ok, err = pcall(function() a.ClassName = 'Part' end)\n"
		"assert(not ok and err:match('read%-only'))\n"
		"local b = Instance.new('Folder', a)\n"
		"ok, err = pcall(function() a.Parent = b end)\n"
		"assert(not ok and err:match('cycle'))\n"
		"ok, err = pcall(function() a.Name = {} end)\n"
		"assert(not ok and err:match('must be a string'))\n"
		"ok, err = pcall(function() a.Parent = 5 end)\n"
		"assert(not ok and err:match('Instance'))\n"
		"b:Destroy()\n"
		"ok, err = pcall(function() b.Parent = a end)\n"
		"assert(not ok and err:match('locked'))\n",
		1, NULL);

	run_chunk(L, "http",
		"local body = HttpGet('https://example.test/ok')\n"
		"assert(body == 'pong')\n"
		"local bin = HttpGet('https://example.test/binary')\n"
		"assert(#bin == 3 and bin:byte(2) == 0)\n"
		"local missing, err = HttpGet('https://example.test/fail')\n"
		"assert(missing == nil and err:match('boom'))\n"
		"local ok = pcall(function() HttpGet() end)\n"
		"assert(not ok)\n"
		"-- executor-style aliases and the loadstring(game:HttpGet(...))() loader pattern\n"
		"local chunk = loadstring(game:HttpGet('https://example.test/script'))\n"
		"assert(type(chunk) == 'function' and chunk() == 42)\n"
		"assert(game:HttpGetAsync('https://example.test/ok') == 'pong')\n"
		"assert(game.HttpGet('https://example.test/ok') == 'pong')\n"
		"local mfail, merr = game:HttpGet('https://example.test/fail')\n"
		"assert(mfail == nil and merr:match('boom'))\n"
		"assert(not pcall(function() game:HttpGet() end))\n"
		"assert(not pcall(function() game:HttpGetAsync() end))\n",
		1, NULL);
	check(g_http_calls == 7, "HttpGet callback invoked for each request");

	run_chunk(L, "wait",
		"local elapsed = wait(0.03)\n"
		"assert(elapsed >= 0.02 and elapsed < 0.5)\n"
		"local t0 = time()\n"
		"task.wait(0.02)\n"
		"assert(time() > t0)\n"
		"assert(tick() > 1700000000)\n"
		"local ok = pcall(function() wait(60) end)\n"
		"assert(not ok)\n",
		1, NULL);

	run_chunk(L, "hookfunction",
		"function greet(name) return 'hi '..name end\n"
		"local original = hookfunction(greet, function(name) return 'HOOKED '..name end)\n"
		"assert(greet('x') == 'HOOKED x')\n"
		"assert(original('x') == 'hi x')\n"
		"assert(type(original) == 'function')\n"
		"local base = function() return 1 end\n"
		"holder = {call = base, nested = {again = base}}\n"
		"local kept = hookfunction(base, function() return 2 end)\n"
		"assert(holder.call() == 2 and holder.nested.again() == 2)\n"
		"assert(kept() == 1)\n"
		"function twice(v) return v * 2 end\n"
		"hookfunction(twice, function(v) return v * 3 end)\n"
		"hookfunction(twice, function(v) return v * 4 end)\n"
		"assert(twice(2) == 8)\n"
		"local ok = pcall(function() hookfunction(1, 2) end)\n"
		"assert(not ok)\n",
		1, NULL);

	run_chunk(L, "voltage",
		"assert(Voltage.version == '1.0.0-test')\n"
		"assert(Voltage.cleanMemory() == 4096)\n"
		"local m = Voltage.getMetrics()\n"
		"assert(m.fps == 120 and m.frameTime == 8.33 and m.ramMB == 256)\n"
		"assert(m.pingMs == 23 and m.cpuPercent == 42.5)\n"
		"assert(io == nil and package == nil and require == nil)\n"
		"assert(dofile == nil and loadfile == nil)\n"
		"assert(os.execute == nil and os.remove == nil and os.exit == nil)\n"
		"assert(type(math.sin) == 'function' and type(string.format) == 'function')\n"
		"assert(table.concat({1,2}, '-') == '1-2')\n",
		1, NULL);
	check(g_clean_calls == 1, "memory cleanup callback invoked");

	run_chunk(L, "line-error",
		"local a = 1\n"
		"error('deliberate failure')\n",
		0, "line-error:2: deliberate failure");
	check(1, "unreachable");

	lua_close(L);

	if (g_failures == 0) {
		printf("Lua host tests passed (%d log lines, %d HTTP calls).\n", g_log_count, g_http_calls);
		return 0;
	}
	fprintf(stderr, "%d Lua host test(s) failed\n", g_failures);
	for (i = 0; i < g_log_count; i++) fprintf(stderr, "  log[%d]: %s\n", i, g_logs[i]);
	return 1;
}
