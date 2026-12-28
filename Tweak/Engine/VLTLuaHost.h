#ifndef VLTLuaHost_h
#define VLTLuaHost_h

#include "lua.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
	VLTLuaLogOutput = 0,
	VLTLuaLogInfo = 1,
	VLTLuaLogWarn = 2,
	VLTLuaLogError = 3,
} VLTLuaLogLevel;

typedef struct {
	char *body;
	size_t length;
	char *error;
} VLTLuaHttpResult;

/* Native hooks used by the Lua host. All callbacks are optional. */
typedef struct {
	void *context;
	VLTLuaHttpResult (*http_get)(void *context, const char *url);
	void (*http_free)(void *context, VLTLuaHttpResult *result);
	void (*log)(void *context, VLTLuaLogLevel level, const char *message);
	int (*clean_memory)(void *context);
	double (*get_metric)(void *context, const char *name);
	const char *version;
} VLTLuaHostCallbacks;

/*
 * Opens the Lua standard libraries, locks down unsafe modules, installs the
 * Voltage host API, and returns the persistent global environment via getgenv().
 * The state must only be used from one thread at a time.
 */
void vlt_lua_host_install(lua_State *L, const VLTLuaHostCallbacks *callbacks);

#ifdef __cplusplus
}
#endif

#endif
