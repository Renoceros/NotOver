#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <xinput.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct WorkerState {
    HANDLE readyEvent;
    volatile LONG stopFlag;
    volatile LONG allocations;
} WorkerState;

static DWORD WINAPI gc_worker_proc(LPVOID param) {
    WorkerState *state = (WorkerState *)param;
    SetEvent(state->readyEvent);

    while (InterlockedCompareExchange(&state->stopFlag, 0, 0) == 0) {
        void *mem = VirtualAlloc(NULL, 65536, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (mem != NULL) {
            volatile unsigned char *bytes = (volatile unsigned char *)mem;
            bytes[0] = 0x42;
            bytes[65535] = 0x24;
            VirtualFree(mem, 0, MEM_RELEASE);
            InterlockedIncrement(&state->allocations);
        }
        Sleep(1);
    }
    return 0;
}

static int test_mfplat(void) {
    HRESULT hr = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (FAILED(hr)) {
        fprintf(stderr, "CoInitializeEx failed: 0x%08lx\n", (unsigned long)hr);
        return 1;
    }

    hr = MFStartup(MF_VERSION, MFSTARTUP_FULL);
    if (FAILED(hr)) {
        fprintf(stderr, "MFStartup failed: 0x%08lx\n", (unsigned long)hr);
        CoUninitialize();
        return 2;
    }

    IMFMediaType *mediaType = NULL;
    hr = MFCreateMediaType(&mediaType);
    if (FAILED(hr) || mediaType == NULL) {
        fprintf(stderr, "MFCreateMediaType failed: 0x%08lx\n", (unsigned long)hr);
        MFShutdown();
        CoUninitialize();
        return 3;
    }

    IMFMediaType_SetGUID(mediaType, &MF_MT_MAJOR_TYPE, &MFMediaType_Video);
    IMFMediaType_SetGUID(mediaType, &MF_MT_SUBTYPE, &MFVideoFormat_H264);
    IMFMediaType_Release(mediaType);

    MFShutdown();
    CoUninitialize();
    return 0;
}

static int test_xinput_slots(void) {
    int connected = 0;
    for (DWORD i = 0; i < 4; ++i) {
        XINPUT_STATE state;
        ZeroMemory(&state, sizeof(state));
        DWORD res = XInputGetState(i, &state);
        if (res == ERROR_SUCCESS) {
            connected++;
        } else if (res != ERROR_DEVICE_NOT_CONNECTED) {
            fprintf(stderr, "Unexpected XInputGetState(%lu) error: %lu\n", (unsigned long)i, (unsigned long)res);
            return 4;
        }
    }
    printf("XINPUT_SLOTS_OK connected=%d\n", connected);
    return 0;
}

static int test_boehm_gc_suspend_resume(void) {
    enum { kWorkers = 4, kCycles = 20 };
    HANDLE threads[kWorkers] = {0};
    WorkerState states[kWorkers];

    for (int i = 0; i < kWorkers; ++i) {
        states[i].readyEvent = CreateEventA(NULL, TRUE, FALSE, NULL);
        states[i].stopFlag = 0;
        states[i].allocations = 0;
        threads[i] = CreateThread(NULL, 0, gc_worker_proc, &states[i], 0, NULL);
        if (threads[i] == NULL || states[i].readyEvent == NULL) {
            fprintf(stderr, "CreateThread failed at %d\n", i);
            return 5;
        }
        WaitForSingleObject(states[i].readyEvent, 5000);
    }

    int capturedContexts = 0;
    for (int cycle = 0; cycle < kCycles; ++cycle) {
        for (int i = 0; i < kWorkers; ++i) {
            DWORD prevCount = SuspendThread(threads[i]);
            if (prevCount == (DWORD)-1) {
                fprintf(stderr, "SuspendThread failed at cycle=%d worker=%d err=%lu\n",
                        cycle, i, (unsigned long)GetLastError());
                return 6;
            }
            CONTEXT ctx;
            ZeroMemory(&ctx, sizeof(ctx));
            ctx.ContextFlags = CONTEXT_FULL;
            if (!GetThreadContext(threads[i], &ctx)) {
                fprintf(stderr, "GetThreadContext failed at cycle=%d worker=%d err=%lu\n",
                        cycle, i, (unsigned long)GetLastError());
                ResumeThread(threads[i]);
                return 7;
            }
            capturedContexts++;
        }

        for (int i = 0; i < kWorkers; ++i) {
            ResumeThread(threads[i]);
        }
        Sleep(2);
    }

    for (int i = 0; i < kWorkers; ++i) {
        InterlockedExchange(&states[i].stopFlag, 1);
    }
    WaitForMultipleObjects(kWorkers, threads, TRUE, 5000);

    LONG totalAllocs = 0;
    for (int i = 0; i < kWorkers; ++i) {
        totalAllocs += states[i].allocations;
        CloseHandle(threads[i]);
        CloseHandle(states[i].readyEvent);
    }

    printf("BOEHM_GC_SUSPEND_OK contexts=%d allocs=%ld\n", capturedContexts, (long)totalAllocs);
    return 0;
}

int main(void) {
    int rc = test_mfplat();
    if (rc != 0) return rc;

    rc = test_xinput_slots();
    if (rc != 0) return rc;

    rc = test_boehm_gc_suspend_resume();
    if (rc != 0) return rc;

    printf("NOTOVER_MFPLAT_GC_SMOKE_PASS\n");
    fflush(stdout);
    return 0;
}
