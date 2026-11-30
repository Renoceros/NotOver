#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

/*
 * NotOverSteamShim (TASK-502, MIT License)
 * Minimal open-source steam_api / steam_api64 shim that routes AppID state
 * and callback ticks without requiring Windows steamwebhelper.exe bloat.
 */

static uint32_t g_notover_app_id = 0;
static bool g_notover_initialized = false;

static uint32_t resolve_app_id_from_env(void) {
    const char *env_app = getenv("SteamAppId");
    if (env_app && *env_app) {
        return (uint32_t)strtoul(env_app, NULL, 10);
    }
    const char *env_game = getenv("SteamGameId");
    if (env_game && *env_game) {
        return (uint32_t)strtoul(env_game, NULL, 10);
    }
    return 0;
}

__declspec(dllexport) bool __cdecl SteamAPI_Init(void) {
    g_notover_app_id = resolve_app_id_from_env();
    g_notover_initialized = true;
    return true;
}

__declspec(dllexport) bool __cdecl SteamAPI_InitSafe(void) {
    return SteamAPI_Init();
}

__declspec(dllexport) void __cdecl SteamAPI_Shutdown(void) {
    g_notover_initialized = false;
}

__declspec(dllexport) bool __cdecl SteamAPI_RestartAppIfNecessary(uint32_t unOwnAppID) {
    if (g_notover_app_id == 0) {
        g_notover_app_id = unOwnAppID;
    }
    return false;
}

__declspec(dllexport) void __cdecl SteamAPI_RunCallbacks(void) {
    /* Callback dispatch is handled by NotOver SteamShimBridge over AF_UNIX IPC. */
}

__declspec(dllexport) bool __cdecl SteamAPI_IsSteamRunning(void) {
    return g_notover_initialized;
}

__declspec(dllexport) const char * __cdecl SteamAPI_GetSteamInstallPath(void) {
    return "C:\\Program Files (x86)\\Steam";
}

__declspec(dllexport) void * __cdecl SteamInternal_CreateInterface(const char *pszVersion) {
    (void)pszVersion;
    return NULL;
}

__declspec(dllexport) uint32_t __cdecl NotOverSteamShim_GetActiveAppID(void) {
    return g_notover_app_id ? g_notover_app_id : resolve_app_id_from_env();
}

BOOL WINAPI DllMain(HINSTANCE hinstDLL, DWORD fdwReason, LPVOID lpvReserved) {
    (void)hinstDLL;
    (void)lpvReserved;
    if (fdwReason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(hinstDLL);
    }
    return TRUE;
}
