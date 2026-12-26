#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <winhttp.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct {
    SOCKET listen_sock;
    HANDLE send_data_event;
    HANDLE client_connected_event;
    volatile LONG stop_requested;
} server_ctx_t;

static DWORD WINAPI http_server_thread(LPVOID param) {
    server_ctx_t *ctx = (server_ctx_t *)param;
    char req_buf[2048];
    char payload[8192];
    memset(payload, 'A', sizeof(payload));

    while (!ctx->stop_requested) {
        SOCKET client = accept(ctx->listen_sock, NULL, NULL);
        if (client == INVALID_SOCKET) {
            break;
        }
        SetEvent(ctx->client_connected_event);

        /* Drain HTTP request headers */
        recv(client, req_buf, sizeof(req_buf), 0);

        const char *hdr =
            "HTTP/1.1 200 OK\r\n"
            "Content-Type: application/octet-stream\r\n"
            "Content-Length: 16384\r\n"
            "Connection: close\r\n\r\n";
        send(client, hdr, (int)strlen(hdr), 0);

        /* Wait until client issues async WinHttpReadData, closes handle, and frees buf */
        WaitForSingleObject(ctx->send_data_event, 2000);
        send(client, payload, sizeof(payload), 0);
        Sleep(20);
        send(client, payload, sizeof(payload), 0);
        closesocket(client);
    }
    return 0;
}

static volatile LONG g_headers_ready = 0;
static volatile LONG g_send_done = 0;
static volatile LONG g_handle_closed = 0;
static HANDLE g_step_event = NULL;

static void CALLBACK winhttp_cb(
    HINTERNET hInternet,
    DWORD_PTR dwContext,
    DWORD dwInternetStatus,
    LPVOID lpvStatusInformation,
    DWORD dwStatusInformationLength
) {
    (void)hInternet;
    (void)dwContext;
    (void)lpvStatusInformation;
    (void)dwStatusInformationLength;
    if (dwInternetStatus == WINHTTP_CALLBACK_STATUS_SENDREQUEST_COMPLETE) {
        InterlockedExchange(&g_send_done, 1);
        SetEvent(g_step_event);
    } else if (dwInternetStatus == WINHTTP_CALLBACK_STATUS_HEADERS_AVAILABLE) {
        InterlockedExchange(&g_headers_ready, 1);
        SetEvent(g_step_event);
    } else if (dwInternetStatus == WINHTTP_CALLBACK_STATUS_HANDLE_CLOSING) {
        InterlockedExchange(&g_handle_closed, 1);
    }
}

int main(void) {
    WSADATA wsa;
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
        fprintf(stderr, "[FAIL] WSAStartup failed\n");
        return 1;
    }

    SOCKET ls = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (ls == INVALID_SOCKET) {
        fprintf(stderr, "[FAIL] socket failed\n");
        return 1;
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0;
    if (bind(ls, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(ls, 8) != 0) {
        fprintf(stderr, "[FAIL] bind/listen failed\n");
        return 1;
    }
    int addrlen = sizeof(addr);
    if (getsockname(ls, (struct sockaddr *)&addr, &addrlen) != 0) {
        fprintf(stderr, "[FAIL] getsockname failed\n");
        return 1;
    }
    INTERNET_PORT port = ntohs(addr.sin_port);

    g_step_event = CreateEventW(NULL, FALSE, FALSE, NULL);

    server_ctx_t sctx;
    sctx.listen_sock = ls;
    sctx.send_data_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    sctx.client_connected_event = CreateEventW(NULL, FALSE, FALSE, NULL);
    sctx.stop_requested = 0;

    HANDLE sthread = CreateThread(NULL, 0, http_server_thread, &sctx, 0, NULL);
    if (!sthread) {
        fprintf(stderr, "[FAIL] CreateThread failed\n");
        return 1;
    }

    /* Repeat 20 iterations covering both queued and in-flight netconn_recv races */
    for (int iter = 0; iter < 20; ++iter) {
        InterlockedExchange(&g_send_done, 0);
        InterlockedExchange(&g_headers_ready, 0);
        InterlockedExchange(&g_handle_closed, 0);
        ResetEvent(g_step_event);
        ResetEvent(sctx.send_data_event);

        HINTERNET hSession = WinHttpOpen(L"NotOverProbe/1.0", WINHTTP_ACCESS_TYPE_NO_PROXY, NULL, NULL, WINHTTP_FLAG_ASYNC);
        if (!hSession) {
            fprintf(stderr, "[FAIL] WinHttpOpen failed: %lu\n", GetLastError());
            return 1;
        }
        WinHttpSetStatusCallback(hSession, winhttp_cb, WINHTTP_CALLBACK_FLAG_ALL_NOTIFICATIONS, 0);

        HINTERNET hConnect = WinHttpConnect(hSession, L"127.0.0.1", port, 0);
        if (!hConnect) {
            fprintf(stderr, "[FAIL] WinHttpConnect failed: %lu\n", GetLastError());
            return 1;
        }
        HINTERNET hRequest = WinHttpOpenRequest(hConnect, L"GET", L"/stream.usm", NULL, NULL, NULL, 0);
        if (!hRequest) {
            fprintf(stderr, "[FAIL] WinHttpOpenRequest failed: %lu\n", GetLastError());
            return 1;
        }

        if (!WinHttpSendRequest(hRequest, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)) {
            fprintf(stderr, "[FAIL] WinHttpSendRequest failed: %lu\n", GetLastError());
            return 1;
        }
        for (int w = 0; w < 200 && !g_send_done; ++w) {
            WaitForSingleObject(g_step_event, 20);
        }
        if (!g_send_done) {
            fprintf(stderr, "[FAIL] Timed out waiting for SENDREQUEST_COMPLETE\n");
            return 1;
        }

        if (!WinHttpReceiveResponse(hRequest, NULL)) {
            fprintf(stderr, "[FAIL] WinHttpReceiveResponse failed: %lu\n", GetLastError());
            return 1;
        }
        for (int w = 0; w < 200 && !g_headers_ready; ++w) {
            WaitForSingleObject(g_step_event, 20);
        }
        if (!g_headers_ready) {
            fprintf(stderr, "[FAIL] Timed out waiting for HEADERS_AVAILABLE\n");
            return 1;
        }

        /* Allocate strictly bounded 8192-byte page region that turns unmapped immediately on VirtualFree */
        void *read_buf = VirtualAlloc(NULL, 8192, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (!read_buf) {
            fprintf(stderr, "[FAIL] VirtualAlloc failed\n");
            return 1;
        }

        if (!WinHttpReadData(hRequest, read_buf, 8192, NULL) && GetLastError() != ERROR_IO_PENDING) {
            fprintf(stderr, "[FAIL] WinHttpReadData failed: %lu\n", GetLastError());
            return 1;
        }

        /* Stagger close timing between 0ms (queued race) and 15ms (in-flight netconn_recv race) */
        if (iter % 2 == 1) {
            Sleep(15);
        }

        WinHttpCloseHandle(hRequest);
        VirtualFree(read_buf, 0, MEM_RELEASE);

        /* Release server payload right after handle close + buffer unmap */
        SetEvent(sctx.send_data_event);
        Sleep(30);

        WinHttpCloseHandle(hConnect);
        WinHttpCloseHandle(hSession);
    }

    sctx.stop_requested = 1;
    closesocket(ls);
    SetEvent(sctx.send_data_event);
    WaitForSingleObject(sthread, 2000);
    CloseHandle(sthread);
    CloseHandle(sctx.send_data_event);
    CloseHandle(sctx.client_connected_event);
    CloseHandle(g_step_event);
    WSACleanup();

    printf("[PASS] winhttp_cancel_smoke completed 20 async abort+close cycles cleanly.\n");
    return 0;
}
