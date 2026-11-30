import Darwin
import Foundation
import NotOverModels

public struct CodesignInspectionResult: Sendable, Equatable {
    public let binaryPath: String
    public let isSigned: Bool
    public let grantedEntitlements: Set<String>
    public let hasQuarantineAttribute: Bool

    public init(
        binaryPath: String,
        isSigned: Bool,
        grantedEntitlements: Set<String>,
        hasQuarantineAttribute: Bool
    ) {
        self.binaryPath = binaryPath
        self.isSigned = isSigned
        self.grantedEntitlements = grantedEntitlements
        self.hasQuarantineAttribute = hasQuarantineAttribute
    }
}

public struct CodesignVerifier: Sendable {
    public init() {}

    public func inspectBinary(at binaryURL: URL) throws -> CodesignInspectionResult {
        let path = binaryURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            throw NotOverError.fileNotFound(path: path)
        }

        let hasQuarantine = getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-d", "--entitlements", ":-", path]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let stderrText = String(data: stderrData, encoding: .utf8) ?? ""
            if stderrText.localizedCaseInsensitiveContains("not signed") {
                return CodesignInspectionResult(
                    binaryPath: path,
                    isSigned: false,
                    grantedEntitlements: [],
                    hasQuarantineAttribute: hasQuarantine
                )
            }
            throw NotOverError.signatureVerificationFailed(
                binaryPath: path,
                details: stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        var granted: Set<String> = []
        if !stdoutData.isEmpty,
           let plist = try? PropertyListSerialization.propertyList(from: stdoutData, options: [], format: nil) as? [String: Any] {
            for (key, value) in plist {
                if let boolVal = value as? Bool, boolVal {
                    granted.insert(key)
                }
            }
        }

        return CodesignInspectionResult(
            binaryPath: path,
            isSigned: true,
            grantedEntitlements: granted,
            hasQuarantineAttribute: hasQuarantine
        )
    }

    public func verifyRuntimeBinary(
        at binaryURL: URL,
        requiredEntitlements: [RuntimeEntitlement]
    ) throws -> CodesignInspectionResult {
        let result = try inspectBinary(at: binaryURL)
        guard result.isSigned else {
            throw NotOverError.signatureVerificationFailed(
                binaryPath: binaryURL.path,
                details: "Binary is unsigned"
            )
        }
        for req in requiredEntitlements {
            if !result.grantedEntitlements.contains(req.rawValue) {
                throw NotOverError.missingRequiredEntitlement(
                    binaryPath: binaryURL.path,
                    entitlement: req.rawValue
                )
            }
        }
        return result
    }

    public func repairAdHocSignature(at binaryURL: URL, entitlementsPlistURL: URL) throws {
        let path = binaryURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            throw NotOverError.fileNotFound(path: path)
        }
        guard FileManager.default.fileExists(atPath: entitlementsPlistURL.path) else {
            throw NotOverError.fileNotFound(path: entitlementsPlistURL.path)
        }

        _ = removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = [
            "--force",
            "--sign", "-",
            "--options", "runtime",
            "--timestamp=none",
            "--entitlements", entitlementsPlistURL.path,
            path
        ]
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        try process.run()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errText = String(data: stderrData, encoding: .utf8) ?? "codesign exited \(process.terminationStatus)"
            throw NotOverError.signatureVerificationFailed(
                binaryPath: path,
                details: errText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }
}
