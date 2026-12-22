/*
 * NotOver Synthetic Win32 Probe: wow64_seh_smoke32.c
 * SPDX-License-Identifier: MIT
 *
 * 32-bit WoW64 Vectored Exception Handler (VEH) + PAGE_GUARD + VirtualProtect
 * write-barrier fault-recovery probe for GitHub issue #4.
 */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

static volatile uint8_t *g_guard_page = NULL;
static volatile uint8_t *g_wp_page = NULL;
static volatile LONG g_guard_hits = 0;
static volatile LONG g_wp_hits = 0;

static LONG CALLBACK veh_handler(PEXCEPTION_POINTERS info) {
    DWORD code = info->ExceptionRecord->ExceptionCode;

    if (code == EXCEPTION_GUARD_PAGE && g_guard_page != NULL) {
        ULONG_PTR addr = info->ExceptionRecord->ExceptionInformation[1];
        ULONG_PTR base = (ULONG_PTR)g_guard_page;
        if (addr >= base && addr < base + 0x10000u) {
            InterlockedIncrement(&g_guard_hits);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
    }

    if (code == EXCEPTION_ACCESS_VIOLATION && g_wp_page != NULL &&
        info->ExceptionRecord->NumberParameters >= 2 &&
        info->ExceptionRecord->ExceptionInformation[0] == 1) {
        ULONG_PTR addr = info->ExceptionRecord->ExceptionInformation[1];
        ULONG_PTR base = (ULONG_PTR)g_wp_page;
        if (addr >= base && addr < base + 0x10000u) {
            DWORD old_prot = 0;
            if (VirtualProtect((LPVOID)g_wp_page, 4096, PAGE_READWRITE, &old_prot)) {
                InterlockedIncrement(&g_wp_hits);
                return EXCEPTION_CONTINUE_EXECUTION;
            }
        }
    }

    return EXCEPTION_CONTINUE_SEARCH;
}

static DWORD WINAPI worker_guard_thread(LPVOID unused) {
    (void)unused;
    for (int i = 0; i < 8; ++i) {
        DWORD old_prot = 0;
        if (!VirtualProtect((LPVOID)g_guard_page, 4096, PAGE_READWRITE | PAGE_GUARD, &old_prot)) {
            return 2;
        }
        g_guard_page[i] = (uint8_t)(0x40 + i);
    }
    return 0;
}

int main(void) {
    PVOID handle = AddVectoredExceptionHandler(1, veh_handler);
    if (!handle) {
        fprintf(stderr, "[FAIL] AddVectoredExceptionHandler failed: err=%lu\n",
                (unsigned long)GetLastError());
        return 1;
    }

    g_guard_page = (volatile uint8_t *)VirtualAlloc(
        NULL, 0x10000u, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
    g_wp_page = (volatile uint8_t *)VirtualAlloc(
        NULL, 0x10000u, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
    if (!g_guard_page || !g_wp_page) {
        fprintf(stderr, "[FAIL] VirtualAlloc failed: err=%lu\n",
                (unsigned long)GetLastError());
        RemoveVectoredExceptionHandler(handle);
        return 1;
    }

    for (int round = 0; round < 16; ++round) {
        DWORD old_prot = 0;
        if (!VirtualProtect((LPVOID)g_guard_page, 4096, PAGE_READWRITE | PAGE_GUARD, &old_prot)) {
            fprintf(stderr, "[FAIL] VirtualProtect(PAGE_GUARD) failed: err=%lu\n",
                    (unsigned long)GetLastError());
            return 1;
        }
        g_guard_page[round] = (uint8_t)(round + 1);

        if (!VirtualProtect((LPVOID)g_wp_page, 4096, PAGE_READONLY, &old_prot)) {
            fprintf(stderr, "[FAIL] VirtualProtect(PAGE_READONLY) failed: err=%lu\n",
                    (unsigned long)GetLastError());
            return 1;
        }
        g_wp_page[round] = (uint8_t)(0xA0 + round);
    }

    HANDLE thread = CreateThread(NULL, 0, worker_guard_thread, NULL, 0, NULL);
    if (!thread) {
        fprintf(stderr, "[FAIL] CreateThread failed: err=%lu\n",
                (unsigned long)GetLastError());
        return 1;
    }
    WaitForSingleObject(thread, 10000);
    DWORD thread_rc = 1;
    GetExitCodeThread(thread, &thread_rc);
    CloseHandle(thread);

    RemoveVectoredExceptionHandler(handle);
    VirtualFree((LPVOID)g_guard_page, 0, MEM_RELEASE);
    VirtualFree((LPVOID)g_wp_page, 0, MEM_RELEASE);

    if (thread_rc != 0 || g_guard_hits < 24 || g_wp_hits < 16) {
        fprintf(stderr, "[FAIL] Unexpected VEH counts: thread_rc=%lu guard_hits=%ld wp_hits=%ld\n",
                (unsigned long)thread_rc, (long)g_guard_hits, (long)g_wp_hits);
        return 1;
    }

    printf("[PASS] wow64_seh_smoke32 guard_hits=%ld wp_hits=%ld\n",
           (long)g_guard_hits, (long)g_wp_hits);
    return 0;
}
