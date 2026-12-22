#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <stdbool.h>
#include <stdlib.h>
#include <wchar.h>

/*
 * NotOver Proton Steam Wrapper (MIT License)
 * Clean-room Win32 steam.exe helper for Windows titles (e.g. HoYoPlay / Unity)
 * whose anti-cheat user-mode runtime expects a Proton/Steam parent process and
 * SteamOS environment signals to fall back to user-space initialization.
 */

static DWORD WINAPI steam_window_thread(void *arg) {
    (void)arg;
    WNDCLASSEXW wc;
    ZeroMemory(&wc, sizeof(wc));
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = L"vguiPopupWindow";
    RegisterClassExW(&wc);

    CreateWindowW(
        L"vguiPopupWindow",
        L"Steam",
        WS_POPUP,
        40,
        40,
        400,
        300,
        NULL,
        NULL,
        wc.hInstance,
        NULL
    );

    MSG msg;
    while (GetMessageW(&msg, NULL, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}

static void set_env_default(const WCHAR *name, const WCHAR *value) {
    if (GetEnvironmentVariableW(name, NULL, 0) == 0 && GetLastError() == ERROR_ENVVAR_NOT_FOUND) {
        SetEnvironmentVariableW(name, value);
    }
}

static void ensure_steam_directories(void) {
    CreateDirectoryW(L"C:\\Program Files (x86)", NULL);
    CreateDirectoryW(L"C:\\Program Files (x86)\\Steam", NULL);
    CreateDirectoryW(L"C:\\Program Files (x86)\\Steam\\config", NULL);
    CreateDirectoryW(L"C:\\Program Files (x86)\\Steam\\steamapps", NULL);
}

static void register_steam_state(void) {
    DWORD pid = GetCurrentProcessId();
    DWORD one = 1;
    static const WCHAR steam_exe[] = L"C:\\Program Files (x86)\\Steam\\steam.exe";
    static const WCHAR steam_path[] = L"C:\\Program Files (x86)\\Steam";

    RegSetKeyValueW(
        HKEY_CURRENT_USER,
        L"Software\\Valve\\Steam\\ActiveProcess",
        L"pid",
        REG_DWORD,
        &pid,
        sizeof(pid)
    );
    RegSetKeyValueW(
        HKEY_CURRENT_USER,
        L"Software\\Valve\\Steam\\ActiveProcess",
        L"ActiveUser",
        REG_DWORD,
        &one,
        sizeof(one)
    );
    RegSetKeyValueW(
        HKEY_CURRENT_USER,
        L"Software\\Valve\\Steam\\ActiveProcess",
        L"Universe",
        REG_DWORD,
        &one,
        sizeof(one)
    );
    RegSetKeyValueW(
        HKEY_CURRENT_USER,
        L"Software\\Valve\\Steam",
        L"SteamExe",
        REG_SZ,
        steam_exe,
        (DWORD)(wcslen(steam_exe) + 1) * sizeof(WCHAR)
    );
    RegSetKeyValueW(
        HKEY_CURRENT_USER,
        L"Software\\Valve\\Steam",
        L"SteamPath",
        REG_SZ,
        steam_path,
        (DWORD)(wcslen(steam_path) + 1) * sizeof(WCHAR)
    );
    RegSetKeyValueW(
        HKEY_LOCAL_MACHINE,
        L"SOFTWARE\\Valve\\Steam",
        L"InstallPath",
        REG_SZ,
        steam_path,
        (DWORD)(wcslen(steam_path) + 1) * sizeof(WCHAR)
    );
}

static void emit_quoted_char(WCHAR *dst, size_t cap, size_t *pos, WCHAR ch) {
    if (dst && (*pos) + 1 < cap) {
        dst[*pos] = ch;
    }
    (*pos)++;
}

static size_t append_quoted_arg(WCHAR *dst, size_t cap, size_t pos, const WCHAR *arg) {
    bool needs_quotes = (*arg == L'\0');
    for (const WCHAR *p = arg; *p; p++) {
        if (*p == L' ' || *p == L'\t' || *p == L'"') {
            needs_quotes = true;
            break;
        }
    }

    if (!needs_quotes) {
        for (const WCHAR *p = arg; *p; p++) {
            emit_quoted_char(dst, cap, &pos, *p);
        }
        return pos;
    }

    emit_quoted_char(dst, cap, &pos, L'"');
    size_t backslashes = 0;
    for (const WCHAR *p = arg; *p; p++) {
        if (*p == L'\\') {
            backslashes++;
        } else if (*p == L'"') {
            for (size_t i = 0; i < backslashes * 2 + 1; i++) {
                emit_quoted_char(dst, cap, &pos, L'\\');
            }
            emit_quoted_char(dst, cap, &pos, L'"');
            backslashes = 0;
        } else {
            for (size_t i = 0; i < backslashes; i++) {
                emit_quoted_char(dst, cap, &pos, L'\\');
            }
            backslashes = 0;
            emit_quoted_char(dst, cap, &pos, *p);
        }
    }
    for (size_t i = 0; i < backslashes * 2; i++) {
        emit_quoted_char(dst, cap, &pos, L'\\');
    }
    emit_quoted_char(dst, cap, &pos, L'"');
    return pos;
}

static WCHAR *build_command_line(int argc, WCHAR **argv) {
    size_t needed = 1;
    for (int i = 1; i < argc; i++) {
        if (i > 1) needed++;
        needed += append_quoted_arg(NULL, 0, 0, argv[i]);
    }
    WCHAR *buf = (WCHAR *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, needed * sizeof(WCHAR));
    if (!buf) return NULL;
    size_t pos = 0;
    for (int i = 1; i < argc; i++) {
        if (i > 1) {
            if (pos + 1 < needed) buf[pos] = L' ';
            pos++;
        }
        pos = append_quoted_arg(buf, needed, pos, argv[i]);
    }
    buf[pos] = L'\0';
    return buf;
}

static WCHAR *extract_parent_dir(const WCHAR *exe_path) {
    size_t len = wcslen(exe_path);
    const WCHAR *last_sep = NULL;
    for (size_t i = 0; i < len; i++) {
        if (exe_path[i] == L'\\' || exe_path[i] == L'/') {
            last_sep = &exe_path[i];
        }
    }
    if (!last_sep || last_sep == exe_path) return NULL;
    size_t dir_len = (size_t)(last_sep - exe_path);
    WCHAR *dir = (WCHAR *)HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, (dir_len + 2) * sizeof(WCHAR));
    if (!dir) return NULL;
    memcpy(dir, exe_path, dir_len * sizeof(WCHAR));
    if (dir_len == 2 && dir[1] == L':') {
        dir[2] = L'\\';
        dir[3] = L'\0';
    } else {
        dir[dir_len] = L'\0';
    }
    return dir;
}

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, LPWSTR lpCmdLine, int nCmdShow) {
    (void)hInstance;
    (void)hPrevInstance;
    (void)lpCmdLine;
    (void)nCmdShow;

    int argc = 0;
    WCHAR **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv || argc < 2) {
        if (argv) LocalFree(argv);
        return 2;
    }

    ensure_steam_directories();
    register_steam_state();

    set_env_default(L"SteamPath", L"C:\\Program Files (x86)\\Steam");
    set_env_default(L"SteamAppId", L"0");
    set_env_default(L"SteamGameId", L"umu-genshin");
    set_env_default(L"SteamOS", L"1");
    set_env_default(L"SteamDeck", L"1");
    set_env_default(L"SteamTenfoot", L"1");

    HANDLE master_lock = CreateEventW(NULL, FALSE, FALSE, L"Steam3Master_SharedMemLock");
    HANDLE ipc_event = CreateEventW(NULL, FALSE, FALSE, L"Global\\Valve_SteamIPC_Class");
    HANDLE win_thread = CreateThread(NULL, 0, steam_window_thread, NULL, 0, NULL);
    Sleep(150);

    WCHAR *child_cmdline = build_command_line(argc, argv);
    if (!child_cmdline) {
        LocalFree(argv);
        return 3;
    }
    WCHAR *work_dir = extract_parent_dir(argv[1]);

    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (job) {
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli;
        ZeroMemory(&jeli, sizeof(jeli));
        jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        SetInformationJobObject(job, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli));
    }

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));
    si.cb = sizeof(si);

    BOOL launched = CreateProcessW(
        NULL,
        child_cmdline,
        NULL,
        NULL,
        FALSE,
        0,
        NULL,
        work_dir,
        &si,
        &pi
    );

    DWORD exit_code = 1;
    if (launched) {
        if (job) {
            AssignProcessToJobObject(job, pi.hProcess);
        }
        CloseHandle(pi.hThread);
        WaitForSingleObject(pi.hProcess, INFINITE);
        GetExitCodeProcess(pi.hProcess, &exit_code);
        CloseHandle(pi.hProcess);
    }

    if (work_dir) HeapFree(GetProcessHeap(), 0, work_dir);
    HeapFree(GetProcessHeap(), 0, child_cmdline);
    LocalFree(argv);
    if (job) CloseHandle(job);
    if (win_thread) CloseHandle(win_thread);
    if (ipc_event) CloseHandle(ipc_event);
    if (master_lock) CloseHandle(master_lock);
    return (int)exit_code;
}
