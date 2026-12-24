// Test only: feeds swipes into a throwaway Hyprland the way a trackpad would.
extern "C" {
#include <lauxlib.h>
#include <lua.h>
}
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

// swipe(fingers, dx, dy, steps, cancelled)
static int luaSwipe(lua_State* L) {
    const auto fingers = static_cast<uint32_t>(luaL_checknumber(L, 1));
    const auto dx = luaL_checknumber(L, 2), dy = luaL_checknumber(L, 3);
    const int  steps = static_cast<int>(luaL_checknumber(L, 4));
    uint32_t   t     = 1000;
    g_pInputManager->onSwipeBegin(IPointer::SSwipeBeginEvent{.timeMs = t, .fingers = fingers});
    for (int i = 0; i < steps; ++i)
        g_pInputManager->onSwipeUpdate(IPointer::SSwipeUpdateEvent{.timeMs = t += 8, .fingers = fingers, .delta = {dx, dy}});
    g_pInputManager->onSwipeEnd(IPointer::SSwipeEndEvent{.timeMs = t + 8, .cancelled = static_cast<bool>(lua_toboolean(L, 5))});
    return 0;
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}
APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    HyprlandAPI::addLuaFunction(handle, "probe", "swipe", luaSwipe);
    return {.name = "liftoff-probe", .description = "test only", .author = "itskaitou", .version = "0"};
}
APICALL EXPORT void PLUGIN_EXIT() {}
