import Darwin
import Foundation

public struct SteamShimRequest: Codable, Sendable, Equatable {
    public let command: String
    public let appId: Int?

    public init(command: String, appId: Int? = nil) {
        self.command = command
        self.appId = appId
    }
}

public struct SteamShimResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let steamId64: UInt64
    public let appId: Int
    public let message: String

    public init(ok: Bool, steamId64: UInt64, appId: Int, message: String) {
        self.ok = ok
        self.steamId64 = steamId64
        self.appId = appId
        self.message = message
    }
}

/// Lightweight AF_UNIX IPC bridge backing NotOverSteamShim without Windows steamwebhelper.exe overhead.
public final class SteamShimBridge: @unchecked Sendable {
    public let socketURL: URL
    public let steamId64: UInt64
    public let activeAppId: Int

    private var serverFD: Int32 = -1
    private var isRunning = false
    private let queue = DispatchQueue(label: "dev.notover.steamshim.bridge")

    public init(
        socketURL: URL? = nil,
        steamId64: UInt64 = 76561198000000001,
        activeAppId: Int = 0
    ) {
        if let socketURL {
            self.socketURL = socketURL
        } else {
            let uid = getuid()
            self.socketURL = URL(fileURLWithPath: "/tmp/notover-steam-shim-\(uid).sock")
        }
        self.steamId64 = steamId64
        self.activeAppId = activeAppId
    }

    public func start() throws {
        unlink(socketURL.path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            throw POSIXError(.ENAMETOOLONG)
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: pathBytes.count) { dst in
                for (index, byte) in pathBytes.enumerated() {
                    dst[index] = byte
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            let err = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EADDRINUSE)
        }

        guard listen(fd, 16) == 0 else {
            let err = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }

        serverFD = fd
        isRunning = true

        queue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    public func stop() {
        isRunning = false
        if serverFD >= 0 {
            close(serverFD)
            serverFD = -1
        }
        unlink(socketURL.path)
    }

    public func handle(request: SteamShimRequest) -> SteamShimResponse {
        switch request.command {
        case "ping":
            return SteamShimResponse(ok: true, steamId64: steamId64, appId: activeAppId, message: "pong")
        case "get_session":
            let resolvedApp = request.appId ?? activeAppId
            return SteamShimResponse(ok: true, steamId64: steamId64, appId: resolvedApp, message: "session_ready")
        case "run_callbacks":
            return SteamShimResponse(ok: true, steamId64: steamId64, appId: activeAppId, message: "callbacks_flushed")
        default:
            return SteamShimResponse(ok: false, steamId64: steamId64, appId: activeAppId, message: "unknown_command")
        }
    }

    private func acceptLoop() {
        while isRunning && serverFD >= 0 {
            let clientFD = accept(serverFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }

            var buffer = [UInt8](repeating: 0, count: 4096)
            let bytesRead = read(clientFD, &buffer, buffer.count)
            if bytesRead > 0 {
                let reqData = Data(buffer[0..<bytesRead])
                let response: SteamShimResponse
                if let req = try? JSONDecoder().decode(SteamShimRequest.self, from: reqData) {
                    response = handle(request: req)
                } else {
                    response = SteamShimResponse(ok: false, steamId64: steamId64, appId: activeAppId, message: "invalid_json")
                }

                if let outData = try? JSONEncoder().encode(response) {
                    _ = outData.withUnsafeBytes { rawPtr in
                        if let base = rawPtr.baseAddress {
                            return write(clientFD, base, outData.count)
                        }
                        return 0
                    }
                }
            }
            close(clientFD)
        }
    }
}
