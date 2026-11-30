/*
 * NotOver Synthetic Win32 Probe: d3d11_smoke.c
 * SPDX-License-Identifier: MIT
 *
 * Copyright-free Direct3D 11 smoke probe for Rung 0 hardware gates (DXMT -> Metal 4).
 * Creates a 640x480 Win32 window, initializes D3D11CreateDeviceAndSwapChain,
 * clears and presents 30 animated color-cycling frames (or runs interactively
 * until ESC / close when --interactive is passed), prints
 * "[PASS] d3d11_smoke presented <N> frames", and exits 0.
 */

#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile int g_running = 1;

static LRESULT CALLBACK smoke11_wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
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
    wc.lpfnWndProc = smoke11_wndproc;
    wc.hInstance = hinst;
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);
    wc.lpszClassName = "NotOverD3D11SmokeWindow";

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
        "NotOver D3D11 Smoke Probe",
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

    DXGI_SWAP_CHAIN_DESC sd;
    memset(&sd, 0, sizeof(sd));
    sd.BufferCount = 2;
    sd.BufferDesc.Width = 640;
    sd.BufferDesc.Height = 480;
    sd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    sd.BufferDesc.RefreshRate.Numerator = 60;
    sd.BufferDesc.RefreshRate.Denominator = 1;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sd.OutputWindow = hwnd;
    sd.SampleDesc.Count = 1;
    sd.SampleDesc.Quality = 0;
    sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;

    const D3D_FEATURE_LEVEL levels[] = {
        D3D_FEATURE_LEVEL_11_0,
        D3D_FEATURE_LEVEL_10_1,
        D3D_FEATURE_LEVEL_10_0
    };
    D3D_FEATURE_LEVEL obtained_level = D3D_FEATURE_LEVEL_11_0;

    ID3D11Device *device = NULL;
    ID3D11DeviceContext *context = NULL;
    IDXGISwapChain *swap_chain = NULL;

    HRESULT hr = D3D11CreateDeviceAndSwapChain(
        NULL,
        D3D_DRIVER_TYPE_HARDWARE,
        NULL,
        0,
        levels,
        (UINT)(sizeof(levels) / sizeof(levels[0])),
        D3D11_SDK_VERSION,
        &sd,
        &swap_chain,
        &device,
        &obtained_level,
        &context
    );
    if (FAILED(hr) || device == NULL || context == NULL || swap_chain == NULL) {
        fprintf(stderr, "[FAIL] D3D11CreateDeviceAndSwapChain failed: hr=0x%08lx\n",
                (unsigned long)hr);
        DestroyWindow(hwnd);
        return 2;
    }

    IDXGIDevice *dxgi_dev = NULL;
    if (SUCCEEDED(ID3D11Device_QueryInterface(device, &IID_IDXGIDevice, (void **)&dxgi_dev)) && dxgi_dev != NULL) {
        IDXGIAdapter *adapter = NULL;
        if (SUCCEEDED(IDXGIDevice_GetAdapter(dxgi_dev, &adapter)) && adapter != NULL) {
            DXGI_ADAPTER_DESC adesc;
            memset(&adesc, 0, sizeof(adesc));
            if (SUCCEEDED(IDXGIAdapter_GetDesc(adapter, &adesc))) {
                char desc_utf8[256];
                WideCharToMultiByte(CP_UTF8, 0, adesc.Description, -1, desc_utf8, sizeof(desc_utf8), NULL, NULL);
                fprintf(stdout, "[INFO] d3d11 adapter: %s (vendor=0x%04x, device=0x%04x, feature_level=0x%04x)\n",
                        desc_utf8,
                        (unsigned)adesc.VendorId,
                        (unsigned)adesc.DeviceId,
                        (unsigned)obtained_level);
                fflush(stdout);
            }
            IDXGIAdapter_Release(adapter);
        }
        IDXGIDevice_Release(dxgi_dev);
    }

    ID3D11Texture2D *back_buffer = NULL;
    hr = IDXGISwapChain_GetBuffer(swap_chain, 0, &IID_ID3D11Texture2D, (void **)&back_buffer);
    if (FAILED(hr) || back_buffer == NULL) {
        fprintf(stderr, "[FAIL] IDXGISwapChain_GetBuffer failed: hr=0x%08lx\n", (unsigned long)hr);
        ID3D11DeviceContext_Release(context);
        IDXGISwapChain_Release(swap_chain);
        ID3D11Device_Release(device);
        DestroyWindow(hwnd);
        return 3;
    }

    ID3D11RenderTargetView *rtv = NULL;
    hr = ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)back_buffer, NULL, &rtv);
    ID3D11Texture2D_Release(back_buffer);
    if (FAILED(hr) || rtv == NULL) {
        fprintf(stderr, "[FAIL] CreateRenderTargetView failed: hr=0x%08lx\n", (unsigned long)hr);
        ID3D11DeviceContext_Release(context);
        IDXGISwapChain_Release(swap_chain);
        ID3D11Device_Release(device);
        DestroyWindow(hwnd);
        return 4;
    }

    ID3D11DeviceContext_OMSetRenderTargets(context, 1, &rtv, NULL);
    D3D11_VIEWPORT vp;
    vp.TopLeftX = 0.0f;
    vp.TopLeftY = 0.0f;
    vp.Width = 640.0f;
    vp.Height = 480.0f;
    vp.MinDepth = 0.0f;
    vp.MaxDepth = 1.0f;
    ID3D11DeviceContext_RSSetViewports(context, 1, &vp);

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
        if (!g_running) {
            break;
        }

        float t = (float)presented * 0.14f;
        FLOAT clear_color[4];
        clear_color[0] = (sinf(t) * 0.5f + 0.5f) * 0.85f + 0.10f;
        clear_color[1] = (sinf(t + 2.0943951f) * 0.5f + 0.5f) * 0.85f + 0.10f;
        clear_color[2] = (sinf(t + 4.1887902f) * 0.5f + 0.5f) * 0.85f + 0.10f;
        clear_color[3] = 1.0f;

        ID3D11DeviceContext_ClearRenderTargetView(context, rtv, clear_color);

        hr = IDXGISwapChain_Present(swap_chain, interactive ? 1u : 0u, 0u);
        if (FAILED(hr)) {
            fprintf(stderr, "[FAIL] IDXGISwapChain_Present failed at frame %u: hr=0x%08lx\n",
                    presented, (unsigned long)hr);
            ID3D11RenderTargetView_Release(rtv);
            ID3D11DeviceContext_Release(context);
            IDXGISwapChain_Release(swap_chain);
            ID3D11Device_Release(device);
            DestroyWindow(hwnd);
            return 5;
        }

        ++presented;
        if (interactive) {
            Sleep(16);
        }
    }

    ID3D11RenderTargetView_Release(rtv);
    ID3D11DeviceContext_Release(context);
    IDXGISwapChain_Release(swap_chain);
    ID3D11Device_Release(device);
    if (IsWindow(hwnd)) {
        DestroyWindow(hwnd);
    }

    fprintf(stdout, "[PASS] d3d11_smoke presented %u frames\n", presented);
    fflush(stdout);
    return 0;
}
