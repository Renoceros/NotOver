/*
 * NotOver Synthetic Win32 Probe: opengl_smoke.c
 * SPDX-License-Identifier: MIT
 *
 * Copyright-free OpenGL smoke probe for Rung 2 hardware gates
 * (Wine opengl32 / Mesa Zink -> KosmicKrisp -> Metal 4).
 * Creates a 640x480 Win32 window, initializes a WGL OpenGL context,
 * clears and swaps 30 color-cycling frames, prints
 * "[PASS] opengl_smoke presented <N> frames", and exits 0.
 */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <GL/gl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static volatile int g_running = 1;

static LRESULT CALLBACK smoke_gl_wndproc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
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
    wc.style = CS_HREDRAW | CS_VREDRAW | CS_OWNDC;
    wc.lpfnWndProc = smoke_gl_wndproc;
    wc.hInstance = hinst;
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);
    wc.lpszClassName = "NotOverOpenGLSmokeWindow";

    if (!RegisterClassExA(&wc)) {
        fprintf(stderr, "[FAIL] RegisterClassExA failed: err=%lu\n", (unsigned long)GetLastError());
        return 1;
    }

    RECT rect = { 0, 0, 640, 480 };
    AdjustWindowRect(&rect, WS_OVERLAPPEDWINDOW, FALSE);

    HWND hwnd = CreateWindowExA(
        0,
        wc.lpszClassName,
        "NotOver OpenGL Smoke Probe",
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

    HDC hdc = GetDC(hwnd);
    PIXELFORMATDESCRIPTOR pfd;
    memset(&pfd, 0, sizeof(pfd));
    pfd.nSize = sizeof(pfd);
    pfd.nVersion = 1;
    pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
    pfd.iPixelType = PFD_TYPE_RGBA;
    pfd.cColorBits = 32;
    pfd.cDepthBits = 24;
    pfd.iLayerType = PFD_MAIN_PLANE;

    int pf = ChoosePixelFormat(hdc, &pfd);
    if (pf == 0 || !SetPixelFormat(hdc, pf, &pfd)) {
        fprintf(stderr, "[FAIL] SetPixelFormat failed: err=%lu\n", (unsigned long)GetLastError());
        ReleaseDC(hwnd, hdc);
        DestroyWindow(hwnd);
        return 2;
    }

    HGLRC hglrc = wglCreateContext(hdc);
    if (!hglrc || !wglMakeCurrent(hdc, hglrc)) {
        fprintf(stderr, "[FAIL] wglCreateContext/wglMakeCurrent failed: err=%lu\n", (unsigned long)GetLastError());
        if (hglrc) wglDeleteContext(hglrc);
        ReleaseDC(hwnd, hdc);
        DestroyWindow(hwnd);
        return 3;
    }

    const char *vendor = (const char *)glGetString(GL_VENDOR);
    const char *renderer = (const char *)glGetString(GL_RENDERER);
    const char *version = (const char *)glGetString(GL_VERSION);
    printf("[INFO] opengl: vendor=%s | renderer=%s | version=%s\n",
           vendor ? vendor : "unknown",
           renderer ? renderer : "unknown",
           version ? version : "unknown");

    ShowWindow(hwnd, SW_SHOWDEFAULT);
    UpdateWindow(hwnd);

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

        float phase = (float)presented * 0.1f;
        glClearColor(
            0.5f + 0.5f * sinf(phase),
            0.5f + 0.5f * sinf(phase + 2.094f),
            0.5f + 0.5f * sinf(phase + 4.188f),
            1.0f
        );
        glClear(GL_COLOR_BUFFER_BIT);
        SwapBuffers(hdc);
        ++presented;
    }

    printf("[PASS] opengl_smoke presented %u frames\n", presented);
    fflush(stdout);

    wglMakeCurrent(NULL, NULL);
    wglDeleteContext(hglrc);
    ReleaseDC(hwnd, hdc);
    DestroyWindow(hwnd);
    return 0;
}
