/*
 * NotOver Synthetic Win32 Probe: d3d9_smoke.c
 * SPDX-License-Identifier: MIT
 *
 * Copyright-free Direct3D 9 smoke probe for Rung 0 hardware gates (DXVK + KosmicKrisp).
 * Creates a 640x480 Win32 window, initializes Direct3DCreate9(D3D_SDK_VERSION),
 * creates a HAL hardware device, renders 30 animated color-cycling frames
 * (or runs interactively at 60 FPS until ESC / close when --interactive is passed),
 * prints "[PASS] d3d9_smoke presented <N> frames", and exits 0.
 */

#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <d3d9.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile int g_running = 1;

static LRESULT CALLBACK smoke_wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
    switch (msg) {
        case WM_KEYDOWN:
            if (wparam == VK_ESCAPE) {
                g_running = 0;
                PostQuitMessage(0);
                return 0;
            }
            break;
        case WM_CLOSE:
            g_running = 0;
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            g_running = 0;
            PostQuitMessage(0);
            return 0;
        default:
            break;
    }
    return DefWindowProcA(hwnd, msg, wparam, lparam);
}

static D3DCOLOR compute_cycle_color(unsigned int frame) {
    float t = (float)frame * 0.12f;
    int r = (int)((sinf(t) * 0.5f + 0.5f) * 220.0f) + 25;
    int g = (int)((sinf(t + 2.0943951f) * 0.5f + 0.5f) * 220.0f) + 25;
    int b = (int)((sinf(t + 4.1887902f) * 0.5f + 0.5f) * 220.0f) + 25;
    return D3DCOLOR_XRGB(r, g, b);
}

int main(int argc, char **argv) {
    int interactive = 0;
    unsigned int target_frames = 30u;

    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "--interactive") == 0) {
            interactive = 1;
        } else if (strcmp(argv[i], "--frames") == 0 && i + 1 < argc) {
            int parsed = atoi(argv[++i]);
            if (parsed > 0) {
                target_frames = (unsigned int)parsed;
            }
        }
    }

    HINSTANCE hinst = GetModuleHandleA(NULL);
    WNDCLASSEXA wc;
    memset(&wc, 0, sizeof(wc));
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = smoke_wndproc;
    wc.hInstance = hinst;
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);
    wc.lpszClassName = "NotOverD3D9SmokeWindow";

    if (!RegisterClassExA(&wc)) {
        fprintf(stderr, "[FAIL] RegisterClassExA failed: err=%lu\n",
                (unsigned long)GetLastError());
        return 1;
    }

    RECT rect = { 0, 0, 640, 480 };
    AdjustWindowRect(&rect, WS_OVERLAPPEDWINDOW, FALSE);

    HWND hwnd = CreateWindowExA(
        0,
        wc.lpszClassName,
        "NotOver D3D9 Smoke Probe",
        WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        rect.right - rect.left,
        rect.bottom - rect.top,
        NULL,
        NULL,
        hinst,
        NULL
    );
    if (hwnd == NULL) {
        fprintf(stderr, "[FAIL] CreateWindowExA failed: err=%lu\n",
                (unsigned long)GetLastError());
        return 1;
    }

    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    IDirect3D9 *d3d9 = Direct3DCreate9(D3D_SDK_VERSION);
    if (d3d9 == NULL) {
        fprintf(stderr, "[FAIL] Direct3DCreate9(%u) returned NULL\n", (unsigned)D3D_SDK_VERSION);
        DestroyWindow(hwnd);
        return 2;
    }

    D3DADAPTER_IDENTIFIER9 ident;
    memset(&ident, 0, sizeof(ident));
    if (SUCCEEDED(IDirect3D9_GetAdapterIdentifier(d3d9, D3DADAPTER_DEFAULT, 0, &ident))) {
        fprintf(stdout, "[INFO] d3d9 adapter: %s (vendor=0x%04lx, device=0x%04lx)\n",
                ident.Description,
                (unsigned long)ident.VendorId,
                (unsigned long)ident.DeviceId);
        fflush(stdout);
    }

    D3DPRESENT_PARAMETERS pp;
    memset(&pp, 0, sizeof(pp));
    pp.Windowed = TRUE;
    pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
    pp.BackBufferFormat = D3DFMT_X8R8G8B8;
    pp.BackBufferWidth = 640;
    pp.BackBufferHeight = 480;
    pp.BackBufferCount = 1;
    pp.hDeviceWindow = hwnd;
    pp.PresentationInterval = interactive ? D3DPRESENT_INTERVAL_ONE : D3DPRESENT_INTERVAL_IMMEDIATE;

    IDirect3DDevice9 *device = NULL;
    HRESULT hr = IDirect3D9_CreateDevice(
        d3d9,
        D3DADAPTER_DEFAULT,
        D3DDEVTYPE_HAL,
        hwnd,
        D3DCREATE_HARDWARE_VERTEXPROCESSING,
        &pp,
        &device
    );
    if (FAILED(hr) || device == NULL) {
        hr = IDirect3D9_CreateDevice(
            d3d9,
            D3DADAPTER_DEFAULT,
            D3DDEVTYPE_HAL,
            hwnd,
            D3DCREATE_SOFTWARE_VERTEXPROCESSING,
            &pp,
            &device
        );
    }
    if (FAILED(hr) || device == NULL) {
        fprintf(stderr, "[FAIL] IDirect3D9_CreateDevice failed: hr=0x%08lx\n",
                (unsigned long)hr);
        IDirect3D9_Release(d3d9);
        DestroyWindow(hwnd);
        return 3;
    }

    unsigned int presented = 0;
    MSG msg;
    while (g_running && (interactive || presented < target_frames)) {
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
                g_running = 0;
                break;
            }
            TranslateMessage(&msg);
            DispatchMessageA(&msg);
        }
        if (!g_running && !interactive) {
            break;
        }
        if (!g_running && interactive) {
            break;
        }

        D3DCOLOR bg = compute_cycle_color(presented);
        hr = IDirect3DDevice9_Clear(device, 0, NULL, D3DCLEAR_TARGET, bg, 1.0f, 0);
        if (FAILED(hr)) {
            fprintf(stderr, "[FAIL] IDirect3DDevice9_Clear failed at frame %u: hr=0x%08lx\n",
                    presented, (unsigned long)hr);
            IDirect3DDevice9_Release(device);
            IDirect3D9_Release(d3d9);
            DestroyWindow(hwnd);
            return 4;
        }

        hr = IDirect3DDevice9_BeginScene(device);
        if (SUCCEEDED(hr)) {
            D3DRECT bar;
            int x_pos = (int)((presented * 16u) % 560u);
            bar.x1 = x_pos;
            bar.y1 = 210;
            bar.x2 = x_pos + 80;
            bar.y2 = 270;
            IDirect3DDevice9_Clear(device, 1, &bar, D3DCLEAR_TARGET, D3DCOLOR_XRGB(255, 255, 255), 1.0f, 0);
            IDirect3DDevice9_EndScene(device);
        }

        hr = IDirect3DDevice9_Present(device, NULL, NULL, NULL, NULL);
        if (FAILED(hr)) {
            fprintf(stderr, "[FAIL] IDirect3DDevice9_Present failed at frame %u: hr=0x%08lx\n",
                    presented, (unsigned long)hr);
            IDirect3DDevice9_Release(device);
            IDirect3D9_Release(d3d9);
            DestroyWindow(hwnd);
            return 5;
        }

        ++presented;
        if (interactive) {
            Sleep(16);
        }
    }

    IDirect3DDevice9_Release(device);
    IDirect3D9_Release(d3d9);
    if (IsWindow(hwnd)) {
        DestroyWindow(hwnd);
    }

    fprintf(stdout, "[PASS] d3d9_smoke presented %u frames\n", presented);
    fflush(stdout);
    return 0;
}
