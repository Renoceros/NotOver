/*
 * NotOver Verification Harness: notover_test.c (compiled to notover_test.exe)
 * SPDX-License-Identifier: MIT
 *
 * Compact (<32 KB) zero-dependency Win32 verification harness exercising:
 *   1. Win32 GUI window registration & creation
 *   2. Direct3D 11 device creation & SwapChain Present() (DXMT -> Metal)
 *   3. Steam wrapper environment signal inspection (SteamOS/SteamDeck/SteamGameId/SteamAppId)
 *   4. Scoped drive quarantine & SSD mount check (C:\, E:\, Z:\)
 *   5. Clean resource release & deterministic exit code 0
 */

#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile int g_running = 1;

static LRESULT CALLBACK test_wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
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

static int env_is_nonempty(const char *name) {
    char buf[64];
    DWORD len = GetEnvironmentVariableA(name, buf, (DWORD)sizeof(buf));
    return len > 0;
}

int main(int argc, char **argv) {
    int interactive = 0;
    int require_z_quarantine = env_is_nonempty("NOTOVER_REQUIRE_Z_QUARANTINE");
    unsigned int target_frames = 10u;

    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "--interactive") == 0) {
            interactive = 1;
        } else if (strcmp(argv[i], "--require-z-quarantine") == 0) {
            require_z_quarantine = 1;
        } else if (strcmp(argv[i], "--frames") == 0 && i + 1 < argc) {
            int parsed = atoi(argv[++i]);
            if (parsed > 0) {
                target_frames = (unsigned int)parsed;
            }
        }
    }

    int c_ok = (GetFileAttributesA("C:\\windows") != INVALID_FILE_ATTRIBUTES) ? 1 : 0;
    int e_present = (GetFileAttributesA("E:\\") != INVALID_FILE_ATTRIBUTES) ? 1 : 0;
    int z_present = (GetFileAttributesA("Z:\\etc") != INVALID_FILE_ATTRIBUTES ||
                     GetFileAttributesA("Z:\\") != INVALID_FILE_ATTRIBUTES) ? 1 : 0;

    if (!c_ok) {
        fprintf(stderr, "[FAIL] notover_test C:\\windows missing\n");
        return 2;
    }
    if (require_z_quarantine && z_present) {
        fprintf(stderr, "[FAIL] notover_test Z:\\ quarantine violated\n");
        return 3;
    }

    int steam_os = env_is_nonempty("SteamOS");
    int steam_deck = env_is_nonempty("SteamDeck");
    int steam_game = env_is_nonempty("SteamGameId");
    int steam_app = env_is_nonempty("SteamAppId");

    HINSTANCE hinst = GetModuleHandleA(NULL);
    WNDCLASSEXA wc;
    memset(&wc, 0, sizeof(wc));
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = test_wndproc;
    wc.hInstance = hinst;
    wc.hCursor = LoadCursorA(NULL, IDC_ARROW);
    wc.lpszClassName = "NotOverTestHarnessWindow";

    if (!RegisterClassExA(&wc)) {
        fprintf(stderr, "[FAIL] RegisterClassExA failed: err=%lu\n",
                (unsigned long)GetLastError());
        return 4;
    }

    RECT rect = { 0, 0, 320, 240 };
    AdjustWindowRect(&rect, WS_OVERLAPPEDWINDOW, FALSE);
    HWND hwnd = CreateWindowExA(
        0,
        wc.lpszClassName,
        "NotOver Test Harness",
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
    if (!hwnd) {
        fprintf(stderr, "[FAIL] CreateWindowExA failed: err=%lu\n",
                (unsigned long)GetLastError());
        return 5;
    }

    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    DXGI_SWAP_CHAIN_DESC scd;
    memset(&scd, 0, sizeof(scd));
    scd.BufferCount = 2;
    scd.BufferDesc.Width = 320;
    scd.BufferDesc.Height = 240;
    scd.BufferDesc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    scd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    scd.OutputWindow = hwnd;
    scd.SampleDesc.Count = 1;
    scd.Windowed = TRUE;
    scd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;

    D3D_FEATURE_LEVEL feature_levels[] = {
        D3D_FEATURE_LEVEL_11_1,
        D3D_FEATURE_LEVEL_11_0,
        D3D_FEATURE_LEVEL_10_1,
        D3D_FEATURE_LEVEL_10_0
    };
    D3D_FEATURE_LEVEL selected_level = D3D_FEATURE_LEVEL_11_0;
    IDXGISwapChain *swap_chain = NULL;
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *context = NULL;

    HRESULT hr = D3D11CreateDeviceAndSwapChain(
        NULL,
        D3D_DRIVER_TYPE_HARDWARE,
        NULL,
        0,
        feature_levels,
        (UINT)(sizeof(feature_levels) / sizeof(feature_levels[0])),
        D3D11_SDK_VERSION,
        &scd,
        &swap_chain,
        &device,
        &selected_level,
        &context
    );
    if (FAILED(hr) || !swap_chain || !device || !context) {
        fprintf(stderr, "[FAIL] D3D11CreateDeviceAndSwapChain failed: hr=0x%08lx\n",
                (unsigned long)hr);
        DestroyWindow(hwnd);
        return 6;
    }

    char adapter_name[128] = "unknown";
    unsigned int vendor_id = 0;
    IDXGIDevice *dxgi_dev = NULL;
    if (SUCCEEDED(ID3D11Device_QueryInterface(device, &IID_IDXGIDevice, (void **)&dxgi_dev)) && dxgi_dev) {
        IDXGIAdapter *adapter = NULL;
        if (SUCCEEDED(IDXGIDevice_GetAdapter(dxgi_dev, &adapter)) && adapter) {
            DXGI_ADAPTER_DESC desc;
            memset(&desc, 0, sizeof(desc));
            if (SUCCEEDED(IDXGIAdapter_GetDesc(adapter, &desc))) {
                vendor_id = desc.VendorId;
                WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1,
                                    adapter_name, (int)sizeof(adapter_name), NULL, NULL);
            }
            IDXGIAdapter_Release(adapter);
        }
        IDXGIDevice_Release(dxgi_dev);
    }

    ID3D11Texture2D *back_buffer = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    if (FAILED(IDXGISwapChain_GetBuffer(swap_chain, 0, &IID_ID3D11Texture2D, (void **)&back_buffer)) || !back_buffer) {
        fprintf(stderr, "[FAIL] IDXGISwapChain::GetBuffer failed\n");
        IDXGISwapChain_Release(swap_chain);
        ID3D11DeviceContext_Release(context);
        ID3D11Device_Release(device);
        DestroyWindow(hwnd);
        return 7;
    }
    if (FAILED(ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)back_buffer, NULL, &rtv)) || !rtv) {
        fprintf(stderr, "[FAIL] CreateRenderTargetView failed\n");
        ID3D11Texture2D_Release(back_buffer);
        IDXGISwapChain_Release(swap_chain);
        ID3D11DeviceContext_Release(context);
        ID3D11Device_Release(device);
        DestroyWindow(hwnd);
        return 8;
    }
    ID3D11Texture2D_Release(back_buffer);

    unsigned int frames = 0;
    MSG msg;
    while (g_running && (interactive || frames < target_frames)) {
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
                g_running = 0;
                break;
            }
            TranslateMessage(&msg);
            DispatchMessageA(&msg);
        }
        if (!g_running) break;

        const float clear_color[4] = { 0.08f, 0.24f, 0.42f, 1.0f };
        ID3D11DeviceContext_OMSetRenderTargets(context, 1, &rtv, NULL);
        ID3D11DeviceContext_ClearRenderTargetView(context, rtv, clear_color);
        hr = IDXGISwapChain_Present(swap_chain, 0, 0);
        if (FAILED(hr)) {
            fprintf(stderr, "[FAIL] IDXGISwapChain::Present failed: hr=0x%08lx\n",
                    (unsigned long)hr);
            ID3D11RenderTargetView_Release(rtv);
            IDXGISwapChain_Release(swap_chain);
            ID3D11DeviceContext_Release(context);
            ID3D11Device_Release(device);
            DestroyWindow(hwnd);
            return 9;
        }
        frames++;
    }

    ID3D11RenderTargetView_Release(rtv);
    IDXGISwapChain_Release(swap_chain);
    ID3D11DeviceContext_Release(context);
    ID3D11Device_Release(device);
    DestroyWindow(hwnd);

    printf(
        "[PASS] notover_test frames=%u adapter=\"%s\" vendor=0x%04x fl=0x%x "
        "c_ok=%d e_present=%d z_present=%d steam_signals=%d,%d,%d,%d\n",
        frames,
        adapter_name,
        vendor_id,
        (unsigned int)selected_level,
        c_ok,
        e_present,
        z_present,
        steam_os,
        steam_deck,
        steam_game,
        steam_app
    );
    fflush(stdout);
    return 0;
}
