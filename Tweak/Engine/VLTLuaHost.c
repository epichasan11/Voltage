/*
 * VLTLuaHost.c - portable Lua 5.1 executor host API for Voltage.
 *
 * Implements: getgenv, HttpGet (global and game:HttpGet), Instance.new,
 * wait / task.wait, hookfunction, game / workspace / services, typeof,
 * print / warn, tick / time and a small Voltage table for metrics and memory
 * cleanup.
 *
 * Instance objects are host-side Lua tables. They are intentionally isolated
 * from Roblox's engine data (see README: "Host-API und Grenzen").
 */
#include "VLTLuaHost.h"

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "lauxlib.h"
#include "lualib.h"

#define VLT_INSTANCE_MT "Voltage.Instance"
#define VLT_REGISTRY_BRIDGE "Voltage.bridge"
#define VLT_REGISTRY_METHODS "Voltage.instance.methods"
#define VLT_MAX_WAIT_SECONDS 30.0

typedef struct {
	VLTLuaHostCallbacks callbacks;
	double start_time;
} VLTBridgeState;

/* Unique addresses used as hidden table keys. Lua code cannot forge them. */
static const char vlt_key_class;
static const char vlt_key_name;
static const char vlt_key_parent;
static const char vlt_key_children;
static const char vlt_key_props;
static const char vlt_key_destroyed;

static int vlt_abs(lua_State *L, int idx) {
	return (idx > 0 || idx <= LUA_REGISTRYINDEX) ? idx : (lua_gettop(L) + idx + 1);
}

static double vlt_monotonic(void) {
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (double)ts.tv_sec + (double)ts.tv_nsec / 1000000000.0;
}

static VLTBridgeState *vlt_state(lua_State *L) {
	VLTBridgeState *state;
	lua_getfield(L, LUA_REGISTRYINDEX, VLT_REGISTRY_BRIDGE);
	state = (VLTBridgeState *)lua_touserdata(L, -1);
	lua_pop(L, 1);
	return state;
}

static void vlt_emit_log(lua_State *L, VLTLuaLogLevel level, const char *message) {
	VLTBridgeState *state = vlt_state(L);
	if (state && state->callbacks.log) {
		state->callbacks.log(state->callbacks.context, level, message ? message : "");
	}
}

static void vlt_push_hidden(lua_State *L, int table_idx, const void *key) {
	table_idx = vlt_abs(L, table_idx);
	lua_pushlightuserdata(L, (void *)key);
	lua_rawget(L, table_idx);
}

static void vlt_set_hidden(lua_State *L, int table_idx, const void *key) {
	/* Pops the value on top of the stack. */
	table_idx = vlt_abs(L, table_idx);
	lua_pushlightuserdata(L, (void *)key);
	lua_insert(L, -2);
	lua_rawset(L, table_idx);
}

static int vlt_is_instance(lua_State *L, int idx) {
	int equal;
	idx = vlt_abs(L, idx);
	if (!lua_istable(L, idx)) return 0;
	if (!lua_getmetatable(L, idx)) return 0;
	luaL_getmetatable(L, VLT_INSTANCE_MT);
	equal = lua_rawequal(L, -1, -2);
	lua_pop(L, 2);
	return equal;
}

static const char *vlt_instance_name(lua_State *L, int idx) {
	const char *name;
	idx = vlt_abs(L, idx);
	vlt_push_hidden(L, idx, &vlt_key_name);
	name = lua_tostring(L, -1);
	if (!name) name = "Instance";
	/* The string stays referenced on the stack until the caller pops it. */
	return name;
}

static void vlt_pop_name(lua_State *L) {
	lua_pop(L, 1);
}

static int vlt_class_is_a(const char *cls, const char *target) {
	static const char *const part_aliases[] = {"BasePart", "PVInstance", "Instance", NULL};
	static const char *const model_aliases[] = {"PVInstance", "Instance", NULL};
	static const char *const workspace_aliases[] = {"Model", "PVInstance", "Instance", NULL};
	static const char *const gui_aliases[] = {"LayerCollector", "GuiBase2D", "Instance", NULL};
	const char *const *aliases = NULL;
	int i;
	if (!cls || !target) return 0;
	if (strcmp(cls, target) == 0 || strcmp(target, "Instance") == 0) return 1;
	if (strcmp(cls, "Part") == 0 || strcmp(cls, "WedgePart") == 0 ||
		strcmp(cls, "MeshPart") == 0 || strcmp(cls, "SpawnLocation") == 0 ||
		strcmp(cls, "Seat") == 0 || strcmp(cls, "CornerWedgePart") == 0 ||
		strcmp(cls, "TrussPart") == 0 || strcmp(cls, "UnionOperation") == 0 ||
		strcmp(cls, "IntersectOperation") == 0 || strcmp(cls, "PartOperation") == 0) {
		aliases = part_aliases;
	} else if (strcmp(cls, "BasePart") == 0) {
		aliases = part_aliases + 1;
	} else if (strcmp(cls, "Workspace") == 0) {
		aliases = workspace_aliases;
	} else if (strcmp(cls, "Model") == 0) {
		aliases = model_aliases;
	} else if (strcmp(cls, "ScreenGui") == 0 || strcmp(cls, "BillboardGui") == 0 ||
			   strcmp(cls, "SurfaceGui") == 0) {
		aliases = gui_aliases;
	}
	if (!aliases) return 0;
	for (i = 0; aliases[i]; i++) {
		if (strcmp(aliases[i], target) == 0) return 1;
	}
	return 0;
}

static void vlt_remove_child(lua_State *L, int parent_idx, int child_idx) {
	int i, count, top = lua_gettop(L);
	parent_idx = vlt_abs(L, parent_idx);
	child_idx = vlt_abs(L, child_idx);
	vlt_push_hidden(L, parent_idx, &vlt_key_children);
	count = (int)lua_objlen(L, -1);
	for (i = 1; i <= count; i++) {
		lua_rawgeti(L, -1, i);
		if (lua_rawequal(L, -1, child_idx)) {
			int children_idx = lua_gettop(L) - 1;
			if (i != count) {
				lua_rawgeti(L, children_idx, count);
				lua_rawseti(L, children_idx, i);
			}
			lua_pushnil(L);
			lua_rawseti(L, children_idx, count);
			lua_pop(L, 1);
			break;
		}
		lua_pop(L, 1);
	}
	lua_settop(L, top);
}

/* Sets or clears Parent. inst_idx and parent_idx must be absolute. */
static void vlt_set_parent(lua_State *L, int inst_idx, int parent_idx) {
	int top = lua_gettop(L), cur, depth = 0;
	inst_idx = vlt_abs(L, inst_idx);
	parent_idx = vlt_abs(L, parent_idx);

	vlt_push_hidden(L, inst_idx, &vlt_key_parent);
	if (lua_istable(L, -1)) {
		int old_parent = lua_gettop(L);
		vlt_remove_child(L, old_parent, inst_idx);
	}
	lua_pop(L, 1);

	if (!lua_isnil(L, parent_idx)) {
		if (!vlt_is_instance(L, parent_idx)) {
			luaL_error(L, "Parent must be an Instance or nil");
		}
		/* Refuse cycles: the new parent must not be self or below self. */
		cur = parent_idx;
		while (cur != 0) {
			if (lua_rawequal(L, cur, inst_idx)) {
				luaL_error(L, "Attempt to set parent would create a cycle");
			}
			vlt_push_hidden(L, cur, &vlt_key_parent);
			if (lua_istable(L, -1)) {
				cur = lua_gettop(L);
				if (++depth > 512) luaL_error(L, "Instance hierarchy is too deep");
			} else {
				lua_pop(L, 1);
				cur = 0;
			}
		}
		lua_settop(L, top);

		vlt_push_hidden(L, parent_idx, &vlt_key_children);
		{
			int children_idx = lua_gettop(L);
			int count = (int)lua_objlen(L, children_idx);
			lua_pushvalue(L, inst_idx);
			lua_rawseti(L, children_idx, count + 1);
		}
		lua_pop(L, 1);
		lua_pushlightuserdata(L, (void *)&vlt_key_parent);
		lua_pushvalue(L, parent_idx);
		lua_rawset(L, inst_idx);
	} else {
		lua_pushlightuserdata(L, (void *)&vlt_key_parent);
		lua_pushnil(L);
		lua_rawset(L, inst_idx);
	}
	lua_settop(L, top);
}

/* Pushes a new instance table. If parent_idx is non-zero, it must be absolute. */
static void vlt_push_new_instance(lua_State *L, const char *class_name,
								  const char *name, int parent_idx) {
	int inst;
	lua_createtable(L, 0, 6);
	inst = lua_gettop(L);
	lua_pushlightuserdata(L, (void *)&vlt_key_class);
	lua_pushstring(L, class_name);
	lua_rawset(L, inst);
	lua_pushlightuserdata(L, (void *)&vlt_key_name);
	lua_pushstring(L, name && *name ? name : class_name);
	lua_rawset(L, inst);
	lua_pushlightuserdata(L, (void *)&vlt_key_children);
	lua_newtable(L);
	lua_rawset(L, inst);
	lua_pushlightuserdata(L, (void *)&vlt_key_props);
	lua_newtable(L);
	lua_rawset(L, inst);
	lua_pushlightuserdata(L, (void *)&vlt_key_destroyed);
	lua_pushboolean(L, 0);
	lua_rawset(L, inst);
	lua_pushlightuserdata(L, (void *)&vlt_key_parent);
	lua_pushnil(L);
	lua_rawset(L, inst);
	luaL_getmetatable(L, VLT_INSTANCE_MT);
	lua_setmetatable(L, inst);
	if (parent_idx != 0 && !lua_isnil(L, parent_idx)) {
		vlt_set_parent(L, inst, parent_idx);
	}
}

static void vlt_destroy_instance(lua_State *L, int inst_idx) {
	int top = lua_gettop(L), snapshot, count, i;
	inst_idx = vlt_abs(L, inst_idx);
	lua_settop(L, top);

	vlt_push_hidden(L, inst_idx, &vlt_key_destroyed);
	if (lua_toboolean(L, -1)) {
		lua_settop(L, top);
		return;
	}
	lua_pop(L, 1);

	/* Snapshot children before detaching, because detaching mutates the array. */
	vlt_push_hidden(L, inst_idx, &vlt_key_children);
	lua_newtable(L);
	snapshot = lua_gettop(L);
	count = (int)lua_objlen(L, top + 2 - 1); /* children table is right below snapshot */
	for (i = 1; i <= count; i++) {
		lua_rawgeti(L, top + 1, i);
		lua_rawseti(L, snapshot, i);
	}
	lua_pop(L, 1); /* children array */

	lua_pushnil(L);
	vlt_set_parent(L, inst_idx, lua_gettop(L));
	lua_pop(L, 1);

	for (i = 1; i <= count; i++) {
		lua_rawgeti(L, snapshot, i);
		if (lua_istable(L, -1)) {
			vlt_destroy_instance(L, lua_gettop(L));
		}
		lua_pop(L, 1);
	}

	lua_pushlightuserdata(L, (void *)&vlt_key_destroyed);
	lua_pushboolean(L, 1);
	lua_rawset(L, inst_idx);
	lua_settop(L, top);
}

/* Finds a direct or (optionally) recursive child. Mode: 0=name, 1=class, 2=IsA. */
static int vlt_push_find(lua_State *L, int inst_idx, const char *needle,
						 int mode, int recursive) {
	int top = lua_gettop(L), i, count, children_idx;
	inst_idx = vlt_abs(L, inst_idx);
	lua_settop(L, top);
	vlt_push_hidden(L, inst_idx, &vlt_key_children);
	children_idx = lua_gettop(L);
	count = (int)lua_objlen(L, children_idx);
	for (i = 1; i <= count; i++) {
		int child_idx, match = 0;
		lua_rawgeti(L, children_idx, i);
		child_idx = lua_gettop(L);
		if (lua_istable(L, child_idx)) {
			if (mode == 0) {
				vlt_push_hidden(L, child_idx, &vlt_key_name);
				match = (lua_isstring(L, -1) && strcmp(lua_tostring(L, -1), needle) == 0);
				lua_pop(L, 1);
			} else {
				vlt_push_hidden(L, child_idx, &vlt_key_class);
				if (lua_isstring(L, -1)) {
					const char *cls = lua_tostring(L, -1);
					match = (mode == 1) ? (strcmp(cls, needle) == 0) : vlt_class_is_a(cls, needle);
				}
				lua_pop(L, 1);
			}
		}
		if (match) {
			lua_remove(L, children_idx); /* leaves the matched child on top */
			return 1;
		}
		if (recursive && lua_istable(L, child_idx)) {
			if (vlt_push_find(L, child_idx, needle, mode, 1)) {
				lua_remove(L, child_idx);
				lua_remove(L, children_idx);
				return 1;
			}
		}
		lua_pop(L, 1);
	}
	lua_settop(L, top);
	return 0;
}

static void vlt_gather_descendants(lua_State *L, int inst_idx, int out_idx) {
	int top = lua_gettop(L), i, count;
	inst_idx = vlt_abs(L, inst_idx);
	out_idx = vlt_abs(L, out_idx);
	lua_settop(L, top);
	vlt_push_hidden(L, inst_idx, &vlt_key_children);
	count = (int)lua_objlen(L, -1);
	for (i = 1; i <= count; i++) {
		int n;
		lua_rawgeti(L, -1, i);
		n = (int)lua_objlen(L, out_idx);
		lua_pushvalue(L, -1);
		lua_rawseti(L, out_idx, n + 1);
		if (lua_istable(L, -1)) {
			vlt_gather_descendants(L, lua_gettop(L), out_idx);
		}
		lua_pop(L, 1);
	}
	lua_pop(L, 1);
	lua_settop(L, top);
}

static int vlt_check_self(lua_State *L) {
	if (!vlt_is_instance(L, 1)) {
		luaL_error(L, "Expected an Instance as self (use method: colon syntax)");
	}
	return 1;
}

static int vlt_instance_new(lua_State *L) {
	const char *class_name = luaL_checkstring(L, 1);
	if (!*class_name) luaL_error(L, "Instance.new: ClassName must not be empty");
	if (!lua_isnoneornil(L, 2) && !vlt_is_instance(L, 2)) {
		luaL_error(L, "Instance.new: Parent must be an Instance or nil");
	}
	vlt_push_new_instance(L, class_name, class_name, lua_isnoneornil(L, 2) ? 0 : 2);
	return 1;
}

static int vlt_instance_index(lua_State *L) {
	const char *key;
	vlt_check_self(L);
	if (lua_type(L, 2) != LUA_TSTRING) {
		lua_pushnil(L);
		return 1;
	}
	key = lua_tostring(L, 2);
	if (strcmp(key, "ClassName") == 0) {
		vlt_push_hidden(L, 1, &vlt_key_class);
		return 1;
	}
	if (strcmp(key, "Name") == 0) {
		vlt_push_hidden(L, 1, &vlt_key_name);
		return 1;
	}
	if (strcmp(key, "Parent") == 0) {
		vlt_push_hidden(L, 1, &vlt_key_destroyed);
		if (lua_toboolean(L, -1)) {
			lua_pop(L, 1);
			lua_pushnil(L);
			return 1;
		}
		lua_pop(L, 1);
		vlt_push_hidden(L, 1, &vlt_key_parent);
		return 1;
	}
	lua_getfield(L, LUA_REGISTRYINDEX, VLT_REGISTRY_METHODS);
	lua_getfield(L, -1, key);
	if (!lua_isnil(L, -1)) {
		lua_remove(L, -2);
		return 1;
	}
	lua_pop(L, 2);
	vlt_push_hidden(L, 1, &vlt_key_props);
	lua_pushvalue(L, 2);
	lua_rawget(L, -2);
	lua_remove(L, -2);
	return 1;
}

static int vlt_instance_newindex(lua_State *L) {
	const char *key;
	vlt_check_self(L);
	if (lua_type(L, 2) != LUA_TSTRING) {
		luaL_error(L, "Instance properties must use string keys");
	}
	key = lua_tostring(L, 2);
	if (strcmp(key, "ClassName") == 0) {
		luaL_error(L, "ClassName is read-only");
	}
	if (strcmp(key, "Name") == 0) {
		lua_pushvalue(L, 3);
		if (!lua_isstring(L, -1)) {
			luaL_error(L, "Name must be a string");
		}
		lua_tostring(L, -1);
		vlt_set_hidden(L, 1, &vlt_key_name);
		return 0;
	}
	if (strcmp(key, "Parent") == 0) {
		vlt_push_hidden(L, 1, &vlt_key_destroyed);
		if (lua_toboolean(L, -1) && !lua_isnil(L, 3)) {
			luaL_error(L, "The Parent property is locked after Destroy()");
		}
		lua_pop(L, 1);
		vlt_set_parent(L, 1, 3);
		return 0;
	}
	vlt_push_hidden(L, 1, &vlt_key_props);
	lua_pushvalue(L, 2);
	lua_pushvalue(L, 3);
	lua_rawset(L, -3);
	return 0;
}

static int vlt_instance_tostring(lua_State *L) {
	const char *name;
	vlt_check_self(L);
	name = vlt_instance_name(L, 1);
	lua_pushstring(L, name);
	vlt_pop_name(L);
	return 1;
}

static int vlt_method_destroy(lua_State *L) {
	vlt_check_self(L);
	vlt_destroy_instance(L, 1);
	return 0;
}

static int vlt_method_get_children(lua_State *L) {
	int i, count, result_idx;
	vlt_check_self(L);
	lua_newtable(L);
	result_idx = lua_gettop(L);
	vlt_push_hidden(L, 1, &vlt_key_children);
	count = (int)lua_objlen(L, -1);
	for (i = 1; i <= count; i++) {
		lua_rawgeti(L, -1, i);
		lua_rawseti(L, result_idx, i);
	}
	lua_pop(L, 1);
	return 1;
}

static int vlt_method_get_descendants(lua_State *L) {
	vlt_check_self(L);
	lua_newtable(L);
	vlt_gather_descendants(L, 1, 2);
	return 1;
}

static int vlt_method_find_first_child(lua_State *L) {
	const char *name;
	int recursive;
	vlt_check_self(L);
	name = luaL_checkstring(L, 2);
	recursive = lua_toboolean(L, 3);
	if (vlt_push_find(L, 1, name, 0, recursive)) return 1;
	lua_pushnil(L);
	return 1;
}

static int vlt_method_find_first_child_of_class(lua_State *L) {
	const char *name;
	int recursive;
	vlt_check_self(L);
	name = luaL_checkstring(L, 2);
	recursive = lua_toboolean(L, 3);
	if (vlt_push_find(L, 1, name, 1, recursive)) return 1;
	lua_pushnil(L);
	return 1;
}

static int vlt_method_find_first_child_which_is_a(lua_State *L) {
	const char *name;
	int recursive;
	vlt_check_self(L);
	name = luaL_checkstring(L, 2);
	recursive = lua_toboolean(L, 3);
	if (vlt_push_find(L, 1, name, 2, recursive)) return 1;
	lua_pushnil(L);
	return 1;
}

static int vlt_method_is_a(lua_State *L) {
	const char *cls, *target;
	int result;
	vlt_check_self(L);
	target = luaL_checkstring(L, 2);
	vlt_push_hidden(L, 1, &vlt_key_class);
	cls = lua_tostring(L, -1);
	result = vlt_class_is_a(cls, target);
	lua_pop(L, 1);
	lua_pushboolean(L, result);
	return 1;
}

static int vlt_method_is_descendant_of(lua_State *L) {
	int cur = 1, top = lua_gettop(L);
	vlt_check_self(L);
	if (!lua_isnil(L, 2) && !vlt_is_instance(L, 2)) {
		luaL_error(L, "IsDescendantOf expects an Instance");
	}
	if (lua_isnil(L, 2)) {
		lua_pushboolean(L, 0);
		return 1;
	}
	lua_settop(L, top);
	for (;;) {
		vlt_push_hidden(L, cur, &vlt_key_parent);
		if (!lua_istable(L, -1)) {
			lua_settop(L, top);
			lua_pushboolean(L, 0);
			return 1;
		}
		cur = lua_gettop(L);
		if (lua_rawequal(L, cur, 2)) {
			lua_settop(L, top);
			lua_pushboolean(L, 1);
			return 1;
		}
	}
}

static int vlt_method_get_full_name(lua_State *L) {
	int top = lua_gettop(L), cur = 1, count = 0, i;
	luaL_Buffer buffer;
	vlt_check_self(L);
	lua_settop(L, top);
	/* Push names root-first: collect from self up, then read the stack backwards. */
	for (;;) {
		vlt_push_hidden(L, cur, &vlt_key_name);
		if (!lua_isstring(L, -1)) {
			lua_pop(L, 1);
			lua_pushliteral(L, "Instance");
		}
		count++;
		vlt_push_hidden(L, cur, &vlt_key_parent);
		if (!lua_istable(L, -1)) {
			lua_pop(L, 1);
			break;
		}
		cur = lua_gettop(L);
		if (count > 512) luaL_error(L, "Instance hierarchy is too deep");
	}
	luaL_buffinit(L, &buffer);
	/* Stack: [base..., name_self, parent1, name_parent1, parent2, name_parent2, ...] */
	for (i = count; i >= 1; i--) {
		int name_idx = top + 2 * (i - 1) + 1;
		size_t len;
		const char *piece = lua_tolstring(L, name_idx, &len);
		if (i != count) luaL_addchar(&buffer, '.');
		if (piece) luaL_addlstring(&buffer, piece, len);
	}
	luaL_pushresult(&buffer);
	lua_replace(L, top + 1);
	lua_settop(L, top + 1);
	return 1;
}

static int vlt_method_wait_for_child(lua_State *L) {
	const char *name;
	int has_timeout;
	vlt_check_self(L);
	name = luaL_checkstring(L, 2);
	has_timeout = !lua_isnoneornil(L, 3);
	if (vlt_push_find(L, 1, name, 0, 0)) return 1;
	if (has_timeout) {
		if (!lua_isnumber(L, 3)) luaL_error(L, "WaitForChild: timeout must be a number");
		lua_pushnil(L);
		return 1;
	}
	luaL_error(L, "WaitForChild: '%s' was not found (host instances do not change asynchronously)", name);
	return 0;
}

static int vlt_method_get_service(lua_State *L) {
	const char *name;
	vlt_check_self(L);
	name = luaL_checkstring(L, 2);
	if (vlt_push_find(L, 1, name, 1, 0)) return 1;
	vlt_push_new_instance(L, name, name, 1);
	return 1;
}

static int vlt_method_find_service(lua_State *L) {
	const char *name;
	vlt_check_self(L);
	name = luaL_checkstring(L, 2);
	if (vlt_push_find(L, 1, name, 1, 0)) return 1;
	lua_pushnil(L);
	return 1;
}

static int vlt_method_clear_all_children(lua_State *L) {
	int top = lua_gettop(L), count, i, children_idx, snapshot;
	vlt_check_self(L);
	lua_settop(L, top);
	vlt_push_hidden(L, 1, &vlt_key_children);
	children_idx = lua_gettop(L);
	count = (int)lua_objlen(L, children_idx);
	lua_newtable(L);
	snapshot = lua_gettop(L);
	for (i = 1; i <= count; i++) {
		lua_rawgeti(L, children_idx, i);
		lua_rawseti(L, snapshot, i);
	}
	lua_remove(L, children_idx);
	snapshot = lua_gettop(L);
	for (i = 1; i <= count; i++) {
		lua_rawgeti(L, snapshot, i);
		if (lua_istable(L, -1)) vlt_destroy_instance(L, lua_gettop(L));
		lua_pop(L, 1);
	}
	lua_settop(L, top);
	return 0;
}

static void vlt_push_clone(lua_State *L, int src_idx) {
	int top = lua_gettop(L), clone_idx, src_children_idx, i, count;
	src_idx = vlt_abs(L, src_idx);
	lua_settop(L, top);
	vlt_push_hidden(L, src_idx, &vlt_key_class);
	vlt_push_hidden(L, src_idx, &vlt_key_name);
	{
		const char *cls = lua_tostring(L, top + 1);
		const char *name = lua_tostring(L, top + 2);
		if (!cls) cls = "Instance";
		if (!name) name = cls;
		vlt_push_new_instance(L, cls, name, 0);
	}
	clone_idx = top + 3;

	/* Copy properties (shallow). */
	vlt_push_hidden(L, src_idx, &vlt_key_props);
	vlt_push_hidden(L, clone_idx, &vlt_key_props);
	lua_pushnil(L);
	while (lua_next(L, top + 4)) {
		lua_pushvalue(L, -2);
		lua_pushvalue(L, -2);
		lua_rawset(L, top + 5);
		lua_pop(L, 1);
	}
	lua_pop(L, 2);

	/* Recursively clone children. */
	vlt_push_hidden(L, src_idx, &vlt_key_children);
	src_children_idx = lua_gettop(L);
	count = (int)lua_objlen(L, src_children_idx);
	for (i = 1; i <= count; i++) {
		lua_rawgeti(L, src_children_idx, i);
		if (lua_istable(L, -1)) {
			vlt_push_clone(L, lua_gettop(L));
			vlt_set_parent(L, lua_gettop(L), clone_idx);
			lua_pop(L, 1);
		}
		lua_pop(L, 1);
	}
	lua_pop(L, 1); /* children array */

	/* Move the clone to top + 1 and drop class/name temporaries. */
	lua_pushvalue(L, clone_idx);
	lua_remove(L, clone_idx);
	lua_remove(L, top + 2);
	lua_remove(L, top + 1);
}

static int vlt_method_clone(lua_State *L) {
	vlt_check_self(L);
	vlt_push_clone(L, 1);
	return 1;
}

static int vlt_instance_http_get(lua_State *L);

static void vlt_set_method(lua_State *L, int table_idx, const char *name, lua_CFunction fn) {
	lua_pushstring(L, name);
	lua_pushcfunction(L, fn);
	lua_settable(L, table_idx);
}

static void vlt_install_instance(lua_State *L) {
	static const luaL_Reg methods[] = {
		{"Destroy", vlt_method_destroy},
		{"GetChildren", vlt_method_get_children},
		{"GetDescendants", vlt_method_get_descendants},
		{"FindFirstChild", vlt_method_find_first_child},
		{"FindFirstChildOfClass", vlt_method_find_first_child_of_class},
		{"FindFirstChildWhichIsA", vlt_method_find_first_child_which_is_a},
		{"IsA", vlt_method_is_a},
		{"IsDescendantOf", vlt_method_is_descendant_of},
		{"GetFullName", vlt_method_get_full_name},
		{"WaitForChild", vlt_method_wait_for_child},
		{"GetService", vlt_method_get_service},
		{"FindService", vlt_method_find_service},
		{"ClearAllChildren", vlt_method_clear_all_children},
		{"Clone", vlt_method_clone},
		{"HttpGet", vlt_instance_http_get},
		{"HttpGetAsync", vlt_instance_http_get},
		{NULL, NULL},
	};
	int i;
	luaL_newmetatable(L, VLT_INSTANCE_MT);
	lua_pushcfunction(L, vlt_instance_index);
	lua_setfield(L, -2, "__index");
	lua_pushcfunction(L, vlt_instance_newindex);
	lua_setfield(L, -2, "__newindex");
	lua_pushcfunction(L, vlt_instance_tostring);
	lua_setfield(L, -2, "__tostring");
	lua_pushliteral(L, "The metatable is locked");
	lua_setfield(L, -2, "__metatable");
	lua_pop(L, 1);

	lua_newtable(L);
	for (i = 0; methods[i].name; i++) {
		vlt_set_method(L, lua_gettop(L), methods[i].name, methods[i].func);
	}
	lua_setfield(L, LUA_REGISTRYINDEX, VLT_REGISTRY_METHODS);

	lua_newtable(L);
	vlt_set_method(L, lua_gettop(L), "new", vlt_instance_new);
	lua_setglobal(L, "Instance");
}

static int vlt_typeof(lua_State *L) {
	if (lua_gettop(L) < 1) luaL_error(L, "typeof expects one argument");
	if (vlt_is_instance(L, 1)) {
		lua_pushliteral(L, "Instance");
	} else {
		lua_pushstring(L, luaL_typename(L, 1));
	}
	return 1;
}

static int vlt_getgenv(lua_State *L) {
	lua_pushvalue(L, LUA_GLOBALSINDEX);
	return 1;
}

/* Appends a printable representation of the value at idx onto the stack. */
static void vlt_push_tostring(lua_State *L, int idx) {
	idx = vlt_abs(L, idx);
	if (luaL_callmeta(L, idx, "__tostring")) {
		if (lua_isstring(L, -1)) return;
		lua_pop(L, 1);
	}
	switch (lua_type(L, idx)) {
		case LUA_TNIL:
			lua_pushliteral(L, "nil");
			break;
		case LUA_TBOOLEAN:
			lua_pushstring(L, lua_toboolean(L, idx) ? "true" : "false");
			break;
		case LUA_TNUMBER:
		case LUA_TSTRING:
			lua_pushvalue(L, idx);
			lua_tostring(L, -1);
			break;
		default:
			lua_pushfstring(L, "%s: %p", luaL_typename(L, idx), lua_topointer(L, idx));
			break;
	}
}

static int vlt_print_impl(lua_State *L, VLTLuaLogLevel level) {
	int i, n = lua_gettop(L);
	luaL_Buffer buffer;
	const char *msg;
	luaL_buffinit(L, &buffer);
	for (i = 1; i <= n; i++) {
		size_t len = 0;
		const char *piece;
		if (i > 1) luaL_addchar(&buffer, '\t');
		vlt_push_tostring(L, i);
		piece = lua_tolstring(L, -1, &len);
		if (piece) luaL_addlstring(&buffer, piece, len);
		lua_pop(L, 1);
	}
	luaL_pushresult(&buffer);
	msg = lua_tostring(L, -1);
	vlt_emit_log(L, level, msg ? msg : "");
	lua_pop(L, 1);
	return 0;
}

static int vlt_print(lua_State *L) {
	return vlt_print_impl(L, VLTLuaLogOutput);
}

static int vlt_warn(lua_State *L) {
	return vlt_print_impl(L, VLTLuaLogWarn);
}

static int vlt_http_get_url(lua_State *L, int url_idx) {
	const char *url = luaL_checkstring(L, url_idx);
	VLTBridgeState *state = vlt_state(L);
	VLTLuaHttpResult result;
	if (!state || !state->callbacks.http_get) {
		lua_pushnil(L);
		lua_pushliteral(L, "HttpGet is not available in this host");
		return 2;
	}
	memset(&result, 0, sizeof(result));
	result = state->callbacks.http_get(state->callbacks.context, url);
	if (result.error || !result.body) {
		lua_pushnil(L);
		lua_pushstring(L, result.error ? result.error : "HTTP request failed");
		if (state->callbacks.http_free) state->callbacks.http_free(state->callbacks.context, &result);
		return 2;
	}
	lua_pushlstring(L, result.body, result.length);
	if (state->callbacks.http_free) state->callbacks.http_free(state->callbacks.context, &result);
	return 1;
}

static int vlt_http_get(lua_State *L) {
	return vlt_http_get_url(L, 1);
}

/* Executor convention: game:HttpGet(url), game.HttpGet(url), game:HttpGetAsync(url). */
static int vlt_instance_http_get(lua_State *L) {
	int url_idx = vlt_is_instance(L, 1) ? 2 : 1;
	return vlt_http_get_url(L, url_idx);
}

static int vlt_wait(lua_State *L) {
	double seconds = luaL_optnumber(L, 1, 0.016);
	double start, remaining;
	if (isnan(seconds) || seconds < 0.0) luaL_error(L, "wait: duration must be >= 0");
	if (seconds > VLT_MAX_WAIT_SECONDS) {
		luaL_error(L, "wait: duration is capped at %d seconds per call", (int)VLT_MAX_WAIT_SECONDS);
	}
	start = vlt_monotonic();
	remaining = seconds;
	while (remaining > 0.0005) {
		struct timespec request;
		double slice = remaining > 0.05 ? 0.05 : remaining;
		request.tv_sec = (time_t)slice;
		request.tv_nsec = (long)((slice - (double)request.tv_sec) * 1000000000.0);
		while (nanosleep(&request, &request) != 0 && errno == EINTR) { }
		remaining = seconds - (vlt_monotonic() - start);
	}
	lua_pushnumber(L, vlt_monotonic() - start);
	return 1;
}

static int vlt_tick(lua_State *L) {
	lua_pushnumber(L, (double)time(NULL));
	return 1;
}

static int vlt_time(lua_State *L) {
	VLTBridgeState *state = vlt_state(L);
	lua_pushnumber(L, state ? (vlt_monotonic() - state->start_time) : 0.0);
	return 1;
}

static int vlt_hook_replace_once(lua_State *L, int table_idx, int target_idx,
								 int replacement_idx, int depth) {
	table_idx = vlt_abs(L, table_idx);
	target_idx = vlt_abs(L, target_idx);
	replacement_idx = vlt_abs(L, replacement_idx);
	lua_pushnil(L);
	while (lua_next(L, table_idx) != 0) {
		int value_idx = lua_gettop(L);
		/* Stack is [key, value]. */
		if (lua_rawequal(L, value_idx, target_idx)) {
			lua_pushvalue(L, -2); /* [key, value, keycopy] */
			lua_remove(L, value_idx); /* [key, keycopy] */
			lua_pushvalue(L, replacement_idx); /* [key, keycopy, replacement] */
			lua_rawset(L, table_idx); /* [key] */
			lua_pop(L, 1);
			return 1;
		}
		if (depth > 0 && lua_istable(L, value_idx) && !vlt_is_instance(L, value_idx)) {
			if (vlt_hook_replace_once(L, value_idx, target_idx, replacement_idx, depth - 1)) {
				lua_pop(L, 2); /* found value, key, value */
				return 1;
			}
		}
		lua_pop(L, 1); /* value; key remains for the next lua_next */
	}
	return 0;
}

static int vlt_hookfunction(lua_State *L) {
	int replacements = 0;
	luaL_checktype(L, 1, LUA_TFUNCTION);
	luaL_checktype(L, 2, LUA_TFUNCTION);
	/* Keep the function arguments protected from stack shifts. */
	lua_settop(L, 2);
	for (;;) {
		int replaced = vlt_hook_replace_once(L, LUA_GLOBALSINDEX, 1, 2, 2);
		if (!replaced) break;
		replacements++;
		if (replacements > 10000) break;
	}
	/* Return the original function (locals already holding it keep old behavior). */
	lua_pushvalue(L, 1);
	return 1;
}

static int vlt_clean_memory(lua_State *L) {
	VLTBridgeState *state = vlt_state(L);
	int freed = 0;
	if (state && state->callbacks.clean_memory) {
		freed = state->callbacks.clean_memory(state->callbacks.context);
	}
	if (freed < 0) freed = 0;
	lua_pushnumber(L, (lua_Number)freed);
	return 1;
}

static int vlt_get_metrics(lua_State *L) {
	static const char *const keys[] = {"fps", "frameTime", "ramMB", "pingMs", "cpuPercent", NULL};
	VLTBridgeState *state = vlt_state(L);
	int i;
	lua_newtable(L);
	for (i = 0; keys[i]; i++) {
		double value = 0.0;
		if (state && state->callbacks.get_metric) {
			value = state->callbacks.get_metric(state->callbacks.context, keys[i]);
		}
		lua_pushnumber(L, value);
		lua_setfield(L, -2, keys[i]);
	}
	return 1;
}

static void vlt_remove_global(lua_State *L, const char *name) {
	lua_pushnil(L);
	lua_setglobal(L, name);
}

static void vlt_remove_field(lua_State *L, const char *table, const char *field) {
	lua_getglobal(L, table);
	if (lua_istable(L, -1)) {
		lua_pushnil(L);
		lua_setfield(L, -2, field);
	}
	lua_pop(L, 1);
}

static void vlt_sandbox_libraries(lua_State *L) {
	vlt_remove_global(L, "io");
	vlt_remove_global(L, "package");
	vlt_remove_global(L, "require");
	vlt_remove_global(L, "dofile");
	vlt_remove_global(L, "loadfile");
	vlt_remove_field(L, "os", "execute");
	vlt_remove_field(L, "os", "remove");
	vlt_remove_field(L, "os", "rename");
	vlt_remove_field(L, "os", "tmpname");
	vlt_remove_field(L, "os", "exit");
	vlt_remove_field(L, "os", "setlocale");
}

static void vlt_install_task(lua_State *L) {
	int table_idx;
	lua_newtable(L);
	table_idx = lua_gettop(L);
	vlt_set_method(L, table_idx, "wait", vlt_wait);
	lua_setglobal(L, "task");
}

static void vlt_install_voltage_table(lua_State *L, const VLTLuaHostCallbacks *callbacks) {
	int table_idx;
	lua_newtable(L);
	table_idx = lua_gettop(L);
	vlt_set_method(L, table_idx, "cleanMemory", vlt_clean_memory);
	vlt_set_method(L, table_idx, "getMetrics", vlt_get_metrics);
	lua_pushstring(L, (callbacks && callbacks->version) ? callbacks->version : "Voltage");
	lua_setfield(L, table_idx, "version");
	lua_setglobal(L, "Voltage");
}

static void vlt_create_world(lua_State *L) {
	static const char *const services[] = {
		"Workspace", "Players", "Lighting", "ReplicatedStorage", "ReplicatedFirst",
		"ServerScriptService", "ServerStorage", "StarterGui", "StarterPack",
		"SoundService", "RunService", "TweenService", "Debris", "HttpService",
		"TextService", "UserInputService", "StarterPlayer", "Teams", "Chat",
		"LocalizationService", "MaterialService", "PathfindingService",
		"CollectionService", "ProximityPromptService", "MarketplaceService",
		"TeleportService", "DataStoreService", "PhysicsService", "GuiService",
		"ContentProvider", "InsertService", "SocialService", "GroupService",
		"BadgeService", "AdService", NULL,
	};
	int i, top = lua_gettop(L), game_idx, workspace_idx;
	vlt_push_new_instance(L, "DataModel", "Game", 0);
	game_idx = lua_gettop(L);
	lua_pushvalue(L, game_idx);
	lua_setglobal(L, "game");
	for (i = 0; services[i]; i++) {
		vlt_push_new_instance(L, services[i], services[i], game_idx);
		if (strcmp(services[i], "Workspace") == 0) {
			workspace_idx = lua_gettop(L);
			lua_pushvalue(L, workspace_idx);
			lua_setglobal(L, "workspace");
			/* game.Workspace alias, like Roblox's DataModel property. */
			vlt_push_hidden(L, game_idx, &vlt_key_props);
			lua_pushliteral(L, "Workspace");
			lua_pushvalue(L, workspace_idx);
			lua_rawset(L, -3);
			lua_pop(L, 1);
		}
		lua_pop(L, 1);
	}
	lua_settop(L, top);
}

void vlt_lua_host_install(lua_State *L, const VLTLuaHostCallbacks *callbacks) {
	VLTBridgeState *state;
	int base = lua_gettop(L);

	luaL_openlibs(L);

	state = (VLTBridgeState *)lua_newuserdata(L, sizeof(VLTBridgeState));
	memset(state, 0, sizeof(*state));
	if (callbacks) state->callbacks = *callbacks;
	state->start_time = vlt_monotonic();
	lua_setfield(L, LUA_REGISTRYINDEX, VLT_REGISTRY_BRIDGE);

	vlt_sandbox_libraries(L);

	vlt_install_instance(L);
	vlt_create_world(L);
	vlt_install_task(L);
	vlt_install_voltage_table(L, callbacks);

	lua_pushcfunction(L, vlt_print);
	lua_setglobal(L, "print");
	lua_pushcfunction(L, vlt_warn);
	lua_setglobal(L, "warn");
	lua_pushcfunction(L, vlt_getgenv);
	lua_setglobal(L, "getgenv");
	lua_pushcfunction(L, vlt_getgenv);
	lua_setglobal(L, "getrenv");
	lua_pushcfunction(L, vlt_http_get);
	lua_setglobal(L, "HttpGet");
	lua_pushcfunction(L, vlt_wait);
	lua_setglobal(L, "wait");
	lua_pushcfunction(L, vlt_tick);
	lua_setglobal(L, "tick");
	lua_pushcfunction(L, vlt_time);
	lua_setglobal(L, "time");
	lua_pushcfunction(L, vlt_time);
	lua_setglobal(L, "elapsedTime");
	lua_pushcfunction(L, vlt_hookfunction);
	lua_setglobal(L, "hookfunction");
	lua_pushcfunction(L, vlt_typeof);
	lua_setglobal(L, "typeof");

	lua_settop(L, base);
}
