/*
 * NotOver Synthetic Win32 Probe: kuser_shared_data_smoke.c
 * SPDX-License-Identifier: MIT
 *
 * Verifies raw reads from legacy low KUSER_SHARED_DATA (0x7FFE0000..0x7FFE0FFF)
 * succeed without raising user-visible access violations under both Rosetta 2
 * and ARM64EC highmem builds (TASK-610).
 */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>

static volatile uintptr_t g_kuser_base = 0x7FFE0000ULL;
static volatile LONG g_veh_hits = 0;

static LONG CALLBACK veh_handler(PEXCEPTION_POINTERS info) {
    DWORD code = info->ExceptionRecord->ExceptionCode;
    if (code == EXCEPTION_ACCESS_VIOLATION &&
        info->ExceptionRecord->NumberParameters >= 2) {
        ULONG_PTR addr = info->ExceptionRecord->ExceptionInformation[1];
        if (addr >= 0x7FFE0000ULL && addr < 0x7FFE1000ULL) {
            InterlockedIncrement(&g_veh_hits);
        }
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

int main(void) {
    PVOID veh = AddVectoredExceptionHandler(1, veh_handler);
    if (!veh) {
        fprintf(stderr, "[FAIL] AddVectoredExceptionHandler failed (%lu)\n",
                (unsigned long)GetLastError());
        return 1;
    }

    uintptr_t base = g_kuser_base;
    uint32_t nt_build = *(const volatile uint32_t *)(base + 0x0260ULL);
    uint32_t nt_major = *(const volatile uint32_t *)(base + 0x026CULL);
    uint32_t nt_minor = *(const volatile uint32_t *)(base + 0x0270ULL);
    uint16_t nt_build_lo = *(const volatile uint16_t *)(base + 0x0260ULL);
    uint8_t nt_major_byte = *(const volatile uint8_t *)(base + 0x026CULL);
    uint64_t qpc_or_sys_time = *(const volatile uint64_t *)(base + 0x0014ULL);

    RemoveVectoredExceptionHandler(veh);

    if (g_veh_hits != 0) {
        fprintf(stderr, "[FAIL] kuser_shared_data read leaked %ld AV(s) to VEH\n",
                (long)g_veh_hits);
        return 2;
    }
    if (nt_major < 5 || nt_build == 0 ||
        nt_build_lo != (uint16_t)(nt_build & 0xFFFFu) ||
        nt_major_byte != (uint8_t)(nt_major & 0xFFu)) {
        fprintf(stderr,
                "[FAIL] unexpected KUSER_SHARED_DATA values: major=%u minor=%u build=%u lo=%u byte=%u\n",
                nt_major, nt_minor, nt_build, nt_build_lo, nt_major_byte);
        return 3;
    }

    printf("[PASS] kuser_shared_data nt_major=%u nt_minor=%u build=%u systime=0x%llx\n",
           nt_major, nt_minor, nt_build, (unsigned long long)qpc_or_sys_time);
    fflush(stdout);
    return 0;
}
