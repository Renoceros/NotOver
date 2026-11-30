/*
 * NotOver Synthetic Win32 Probe: pe_exit.c
 * SPDX-License-Identifier: MIT
 *
 * Copyright-free Win32 PE32 / PE32+ validation probe for Rung 0 smoke gates.
 * Exercises:
 *   1. Sub-16KB (4 KB) and 64 KB VirtualAlloc + VirtualProtect transitions
 *      to validate Darwin 16 KB host page mapping invariants.
 *   2. Win32 CreateFileA / WriteFile / ReadFile / DeleteFileA round-trip I/O.
 *   3. Clean stdout reporting and deterministic exit code 0.
 */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static int test_virtual_alloc_region(SIZE_T size_bytes, uint8_t seed) {
    uint8_t *buf = (uint8_t *)VirtualAlloc(
        NULL,
        size_bytes,
        MEM_RESERVE | MEM_COMMIT,
        PAGE_READWRITE
    );
    if (buf == NULL) {
        fprintf(stderr, "[FAIL] VirtualAlloc(%llu) failed: err=%lu\n",
                (unsigned long long)size_bytes, (unsigned long)GetLastError());
        return -1;
    }

    for (SIZE_T i = 0; i < size_bytes; ++i) {
        buf[i] = (uint8_t)((seed + (i & 0xFFu) + (i >> 8)) & 0xFFu);
    }

    DWORD old_prot = 0;
    if (!VirtualProtect(buf, size_bytes, PAGE_READONLY, &old_prot)) {
        fprintf(stderr, "[FAIL] VirtualProtect(PAGE_READONLY, %llu) failed: err=%lu\n",
                (unsigned long long)size_bytes, (unsigned long)GetLastError());
        VirtualFree(buf, 0, MEM_RELEASE);
        return -1;
    }

    for (SIZE_T i = 0; i < size_bytes; i += 257) {
        uint8_t expected = (uint8_t)((seed + (i & 0xFFu) + (i >> 8)) & 0xFFu);
        if (buf[i] != expected) {
            fprintf(stderr, "[FAIL] Memory verification mismatch at offset %llu\n",
                    (unsigned long long)i);
            VirtualFree(buf, 0, MEM_RELEASE);
            return -1;
        }
    }

    if (!VirtualProtect(buf, size_bytes, PAGE_READWRITE, &old_prot)) {
        fprintf(stderr, "[FAIL] VirtualProtect(PAGE_READWRITE, %llu) failed: err=%lu\n",
                (unsigned long long)size_bytes, (unsigned long)GetLastError());
        VirtualFree(buf, 0, MEM_RELEASE);
        return -1;
    }

    if (!VirtualFree(buf, 0, MEM_RELEASE)) {
        fprintf(stderr, "[FAIL] VirtualFree(%llu) failed: err=%lu\n",
                (unsigned long long)size_bytes, (unsigned long)GetLastError());
        return -1;
    }

    return 0;
}

static int test_file_roundtrip(void) {
    char temp_dir[MAX_PATH];
    char temp_file[MAX_PATH];
    DWORD len = GetTempPathA(MAX_PATH, temp_dir);
    if (len == 0 || len >= MAX_PATH) {
        fprintf(stderr, "[FAIL] GetTempPathA failed: err=%lu\n",
                (unsigned long)GetLastError());
        return -1;
    }

    snprintf(temp_file, sizeof(temp_file), "%snotover_pe_probe_%lu.tmp",
             temp_dir, (unsigned long)GetCurrentProcessId());

    const char payload[] = "NotOver-Rung0-FileIO-Check-OK";
    DWORD written = 0;

    HANDLE h_write = CreateFileA(
        temp_file,
        GENERIC_WRITE,
        0,
        NULL,
        CREATE_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        NULL
    );
    if (h_write == INVALID_HANDLE_VALUE) {
        fprintf(stderr, "[FAIL] CreateFileA(write) failed for %s: err=%lu\n",
                temp_file, (unsigned long)GetLastError());
        return -1;
    }

    BOOL ok_write = WriteFile(h_write, payload, (DWORD)sizeof(payload), &written, NULL);
    CloseHandle(h_write);
    if (!ok_write || written != (DWORD)sizeof(payload)) {
        fprintf(stderr, "[FAIL] WriteFile incomplete: written=%lu\n",
                (unsigned long)written);
        DeleteFileA(temp_file);
        return -1;
    }

    HANDLE h_read = CreateFileA(
        temp_file,
        GENERIC_READ,
        FILE_SHARE_READ,
        NULL,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        NULL
    );
    if (h_read == INVALID_HANDLE_VALUE) {
        fprintf(stderr, "[FAIL] CreateFileA(read) failed for %s: err=%lu\n",
                temp_file, (unsigned long)GetLastError());
        DeleteFileA(temp_file);
        return -1;
    }

    char read_buf[64];
    memset(read_buf, 0, sizeof(read_buf));
    DWORD bytes_read = 0;
    BOOL ok_read = ReadFile(h_read, read_buf, (DWORD)sizeof(payload), &bytes_read, NULL);
    CloseHandle(h_read);
    DeleteFileA(temp_file);

    if (!ok_read || bytes_read != (DWORD)sizeof(payload) ||
        memcmp(read_buf, payload, sizeof(payload)) != 0) {
        fprintf(stderr, "[FAIL] ReadFile content mismatch\n");
        return -1;
    }

    return 0;
}

int main(void) {
    SYSTEM_INFO sys_info;
    GetSystemInfo(&sys_info);

    fprintf(stdout, "[INFO] pe_exit starting (ptr_bits=%u, alloc_granularity=%lu, page_size=%lu)\n",
            (unsigned)(sizeof(void *) * 8u),
            (unsigned long)sys_info.dwAllocationGranularity,
            (unsigned long)sys_info.dwPageSize);
    fflush(stdout);

    if (test_virtual_alloc_region(4096u, 0x3Au) != 0) {
        return 1;
    }
    if (test_virtual_alloc_region(65536u, 0x7Cu) != 0) {
        return 2;
    }
    if (test_file_roundtrip() != 0) {
        return 3;
    }

    fprintf(stdout, "[PASS] pe_exit\n");
    fflush(stdout);
    return 0;
}
