/*
 * NotOver Synthetic Win32 Probe: d3d12_smoke.c
 * SPDX-License-Identifier: MIT
 *
 * Copyright-free Direct3D 12 smoke probe for Rung 4 hardware gates
 * (vkd3d-proton -> KosmicKrisp Vulkan 1.4 -> Metal 4).
 * Creates a 640x480 Win32 window, initializes D3D12CreateDevice + SwapChain,
 * clears and presents 30 color-cycling frames, prints
 * "[PASS] d3d12_smoke presented <N> frames", and exits 0.
 */

#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS
#include <windows.h>
#include <initguid.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile int g_running = 1;

static LRESULT CALLBACK smoke12_wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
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

static void wait_for_gpu(ID3D12CommandQueue *queue, ID3D12Fence *fence, HANDLE fence_event, UINT64 *fence_value) {
    const UINT64 val = (*fence_value)++;
    if (SUCCEEDED(ID3D12CommandQueue_Signal(queue, fence, val))) {
        if (ID3D12Fence_GetCompletedValue(fence) < val) {
            ID3D12Fence_SetEventOnCompletion(fence, val, fence_event);
            WaitForSingleObject(fence_event, 5000);
        }
    }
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
    wc.lpfnWndProc = smoke12_wndproc;
    wc.hInstance = hinst;
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);
    wc.lpszClassName = "NotOverD3D12SmokeWindow";

    if (!RegisterClassExA(&wc)) {
        fprintf(stderr, "[FAIL] RegisterClassExA failed: err=%lu\n", (unsigned long)GetLastError());
        return 1;
    }

    RECT rect = { 0, 0, 640, 480 };
    AdjustWindowRect(&rect, WS_OVERLAPPEDWINDOW, FALSE);

    HWND hwnd = CreateWindowExA(
        0,
        wc.lpszClassName,
        "NotOver D3D12 Smoke Probe",
        WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT, CW_USEDEFAULT,
        rect.right - rect.left,
        rect.bottom - rect.top,
        NULL, NULL, hinst, NULL
    );
    if (!hwnd) {
        fprintf(stderr, "[FAIL] CreateWindowExA failed: err=%lu\n", (unsigned long)GetLastError());
        return 1;
    }

    ShowWindow(hwnd, SW_SHOWDEFAULT);
    UpdateWindow(hwnd);

    IDXGIFactory4 *factory = NULL;
    HRESULT hr = CreateDXGIFactory1(&IID_IDXGIFactory4, (void **)&factory);
    if (FAILED(hr) || !factory) {
        fprintf(stderr, "[FAIL] CreateDXGIFactory1 failed: hr=0x%08lx\n", (unsigned long)hr);
        return 2;
    }

    IDXGIAdapter1 *adapter = NULL;
    ID3D12Device *device = NULL;
    for (UINT idx = 0; IDXGIFactory4_EnumAdapters1(factory, idx, &adapter) != DXGI_ERROR_NOT_FOUND; ++idx) {
        DXGI_ADAPTER_DESC1 desc;
        IDXGIAdapter1_GetDesc1(adapter, &desc);
        if (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) {
            IDXGIAdapter1_Release(adapter);
            adapter = NULL;
            continue;
        }
        hr = D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device);
        if (SUCCEEDED(hr) && device) {
            char desc_utf8[128] = {0};
            WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1, desc_utf8, sizeof(desc_utf8), NULL, NULL);
            printf("[INFO] d3d12 adapter: %s (vendor=0x%04x, device=0x%04x)\n",
                   desc_utf8, desc.VendorId, desc.DeviceId);
            IDXGIAdapter1_Release(adapter);
            adapter = NULL;
            break;
        }
        IDXGIAdapter1_Release(adapter);
        adapter = NULL;
    }

    if (!device) {
        fprintf(stderr, "[FAIL] D3D12CreateDevice failed across all adapters (hr=0x%08lx)\n", (unsigned long)hr);
        IDXGIFactory4_Release(factory);
        return 3;
    }

    D3D12_COMMAND_QUEUE_DESC qdesc;
    memset(&qdesc, 0, sizeof(qdesc));
    qdesc.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
    ID3D12CommandQueue *queue = NULL;
    hr = ID3D12Device_CreateCommandQueue(device, &qdesc, &IID_ID3D12CommandQueue, (void **)&queue);
    if (FAILED(hr) || !queue) {
        fprintf(stderr, "[FAIL] CreateCommandQueue failed: hr=0x%08lx\n", (unsigned long)hr);
        ID3D12Device_Release(device);
        IDXGIFactory4_Release(factory);
        return 4;
    }

    DXGI_SWAP_CHAIN_DESC1 sc_desc;
    memset(&sc_desc, 0, sizeof(sc_desc));
    sc_desc.BufferCount = 2;
    sc_desc.Width = 640;
    sc_desc.Height = 480;
    sc_desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    sc_desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sc_desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    sc_desc.SampleDesc.Count = 1;

    IDXGISwapChain1 *sc1 = NULL;
    hr = IDXGIFactory4_CreateSwapChainForHwnd(factory, (IUnknown *)queue, hwnd, &sc_desc, NULL, NULL, &sc1);
    if (FAILED(hr) || !sc1) {
        fprintf(stderr, "[FAIL] CreateSwapChainForHwnd failed: hr=0x%08lx\n", (unsigned long)hr);
        ID3D12CommandQueue_Release(queue);
        ID3D12Device_Release(device);
        IDXGIFactory4_Release(factory);
        return 5;
    }

    IDXGISwapChain3 *swapchain = NULL;
    IDXGISwapChain1_QueryInterface(sc1, &IID_IDXGISwapChain3, (void **)&swapchain);
    IDXGISwapChain1_Release(sc1);

    D3D12_DESCRIPTOR_HEAP_DESC rtv_heap_desc;
    memset(&rtv_heap_desc, 0, sizeof(rtv_heap_desc));
    rtv_heap_desc.NumDescriptors = 2;
    rtv_heap_desc.Type = D3D12_DESCRIPTOR_HEAP_TYPE_RTV;
    ID3D12DescriptorHeap *rtv_heap = NULL;
    hr = ID3D12Device_CreateDescriptorHeap(device, &rtv_heap_desc, &IID_ID3D12DescriptorHeap, (void **)&rtv_heap);
    if (FAILED(hr) || !rtv_heap) {
        fprintf(stderr, "[FAIL] CreateDescriptorHeap failed: hr=0x%08lx\n", (unsigned long)hr);
        return 6;
    }

    UINT rtv_stride = ID3D12Device_GetDescriptorHandleIncrementSize(device, D3D12_DESCRIPTOR_HEAP_TYPE_RTV);
    D3D12_CPU_DESCRIPTOR_HANDLE rtv_base = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(rtv_heap);

    ID3D12Resource *render_targets[2] = { NULL, NULL };
    for (UINT i = 0; i < 2; ++i) {
        hr = IDXGISwapChain3_GetBuffer(swapchain, i, &IID_ID3D12Resource, (void **)&render_targets[i]);
        if (FAILED(hr)) {
            fprintf(stderr, "[FAIL] GetBuffer(%u) failed: hr=0x%08lx\n", i, (unsigned long)hr);
            return 7;
        }
        D3D12_CPU_DESCRIPTOR_HANDLE handle = rtv_base;
        handle.ptr += (SIZE_T)i * rtv_stride;
        ID3D12Device_CreateRenderTargetView(device, render_targets[i], NULL, handle);
    }

    ID3D12CommandAllocator *allocator = NULL;
    hr = ID3D12Device_CreateCommandAllocator(device, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&allocator);
    if (FAILED(hr) || !allocator) {
        fprintf(stderr, "[FAIL] CreateCommandAllocator failed: hr=0x%08lx\n", (unsigned long)hr);
        return 8;
    }

    ID3D12GraphicsCommandList *cmd_list = NULL;
    hr = ID3D12Device_CreateCommandList(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocator, NULL, &IID_ID3D12GraphicsCommandList, (void **)&cmd_list);
    if (FAILED(hr) || !cmd_list) {
        fprintf(stderr, "[FAIL] CreateCommandList failed: hr=0x%08lx\n", (unsigned long)hr);
        return 9;
    }
    ID3D12GraphicsCommandList_Close(cmd_list);

    ID3D12Fence *fence = NULL;
    hr = ID3D12Device_CreateFence(device, 0, D3D12_FENCE_FLAG_NONE, &IID_ID3D12Fence, (void **)&fence);
    if (FAILED(hr) || !fence) {
        fprintf(stderr, "[FAIL] CreateFence failed: hr=0x%08lx\n", (unsigned long)hr);
        return 10;
    }
    HANDLE fence_event = CreateEventA(NULL, FALSE, FALSE, NULL);
    UINT64 fence_value = 1;

    unsigned int presented = 0u;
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
        if (!g_running) break;

        UINT back_idx = IDXGISwapChain3_GetCurrentBackBufferIndex(swapchain);
        ID3D12CommandAllocator_Reset(allocator);
        ID3D12GraphicsCommandList_Reset(cmd_list, allocator, NULL);

        D3D12_RESOURCE_BARRIER barrier;
        memset(&barrier, 0, sizeof(barrier));
        barrier.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
        barrier.Transition.pResource = render_targets[back_idx];
        barrier.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
        barrier.Transition.StateBefore = D3D12_RESOURCE_STATE_PRESENT;
        barrier.Transition.StateAfter = D3D12_RESOURCE_STATE_RENDER_TARGET;
        ID3D12GraphicsCommandList_ResourceBarrier(cmd_list, 1, &barrier);

        D3D12_CPU_DESCRIPTOR_HANDLE rtv = rtv_base;
        rtv.ptr += (SIZE_T)back_idx * rtv_stride;

        float phase = (float)presented * 0.1f;
        float clear_color[4] = {
            0.5f + 0.5f * sinf(phase),
            0.5f + 0.5f * sinf(phase + 2.094f),
            0.5f + 0.5f * sinf(phase + 4.188f),
            1.0f
        };
        ID3D12GraphicsCommandList_ClearRenderTargetView(cmd_list, rtv, clear_color, 0, NULL);

        barrier.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET;
        barrier.Transition.StateAfter = D3D12_RESOURCE_STATE_PRESENT;
        ID3D12GraphicsCommandList_ResourceBarrier(cmd_list, 1, &barrier);
        ID3D12GraphicsCommandList_Close(cmd_list);

        ID3D12CommandList *lists[] = { (ID3D12CommandList *)cmd_list };
        ID3D12CommandQueue_ExecuteCommandLists(queue, 1, lists);
        hr = IDXGISwapChain3_Present(swapchain, 1, 0);
        if (FAILED(hr)) {
            fprintf(stderr, "[FAIL] Present failed at frame %u: hr=0x%08lx\n", presented, (unsigned long)hr);
            return 11;
        }

        wait_for_gpu(queue, fence, fence_event, &fence_value);
        ++presented;
    }

    printf("[PASS] d3d12_smoke presented %u frames\n", presented);
    fflush(stdout);

    CloseHandle(fence_event);
    ID3D12Fence_Release(fence);
    ID3D12GraphicsCommandList_Release(cmd_list);
    ID3D12CommandAllocator_Release(allocator);
    ID3D12Resource_Release(render_targets[0]);
    ID3D12Resource_Release(render_targets[1]);
    ID3D12DescriptorHeap_Release(rtv_heap);
    IDXGISwapChain3_Release(swapchain);
    ID3D12CommandQueue_Release(queue);
    ID3D12Device_Release(device);
    IDXGIFactory4_Release(factory);
    DestroyWindow(hwnd);
    return 0;
}
