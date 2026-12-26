/*
 * NotOver Synthetic Win32 Probe: suspend_spinloop_smoke.c
 * SPDX-License-Identifier: MIT
 *
 * Verifies SuspendThread + GetThreadContext succeeds without deadlocking while
 * the target x86_64 thread spins in a tight backward conditional branch loop
 * under ARM64EC FEX cooperative suspension (TASK-612).
 */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

static volatile LONG g_ready = 0;
static volatile LONG g_hold = 1;

static DWORD WINAPI spin_worker(LPVOID unused) {
    (void)unused;
    InterlockedExchange(&g_ready, 1);
    while (g_hold != 0) {
        /* Intentional syscall-free tight backward conditional loop. */
    }
    return 0;
}

int main(void) {
    HANDLE thread = CreateThread(NULL, 0, spin_worker, NULL, 0, NULL);
    if (!thread) {
        fprintf(stderr, "[FAIL] CreateThread failed (%lu)\n", (unsigned long)GetLastError());
        return 1;
    }

    DWORD wait_ready = 0;
    while (g_ready == 0 && wait_ready < 500) {
        Sleep(10);
        wait_ready++;
    }
    if (g_ready == 0) {
        fprintf(stderr, "[FAIL] worker thread did not start within 5s\n");
        g_hold = 0;
        TerminateThread(thread, 1);
        CloseHandle(thread);
        return 2;
    }

    /* Yield slightly so worker enters its steady-state spin loop. */
    Sleep(20);

    for (int i = 0; i < 10; ++i) {
        DWORD susp = SuspendThread(thread);
        if (susp == (DWORD)-1) {
            fprintf(stderr, "[FAIL] SuspendThread failed on iter %d (%lu)\n", i, (unsigned long)GetLastError());
            g_hold = 0;
            TerminateThread(thread, 1);
            CloseHandle(thread);
            return 3;
        }

        CONTEXT ctx;
        ZeroMemory(&ctx, sizeof(ctx));
        ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;
        if (!GetThreadContext(thread, &ctx)) {
            fprintf(stderr, "[FAIL] GetThreadContext failed on iter %d (%lu)\n", i, (unsigned long)GetLastError());
            ResumeThread(thread);
            g_hold = 0;
            TerminateThread(thread, 1);
            CloseHandle(thread);
            return 4;
        }

        if (ResumeThread(thread) == (DWORD)-1) {
            fprintf(stderr, "[FAIL] ResumeThread failed on iter %d (%lu)\n", i, (unsigned long)GetLastError());
            g_hold = 0;
            TerminateThread(thread, 1);
            CloseHandle(thread);
            return 5;
        }
    }

    InterlockedExchange(&g_hold, 0);
    DWORD waited = WaitForSingleObject(thread, 5000);
    CloseHandle(thread);
    if (waited != WAIT_OBJECT_0) {
        fprintf(stderr, "[FAIL] worker did not exit cleanly after ResumeThread (wait=%lu)\n",
                (unsigned long)waited);
        return 6;
    }

    printf("[PASS] suspend_spinloop 10x SuspendThread+GetThreadContext completed\n");
    fflush(stdout);
    return 0;
}
