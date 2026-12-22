import Foundation
import NotOverModels

public struct PEBinaryInspector: Sendable {
    private static let dosMagicMZ: UInt16 = 0x5A4D
    private static let dosLfanewOffset: Int = 0x3C
    private static let minDosHeaderSize: Int = 0x40
    private static let peSignature: UInt32 = 0x00004550

    private static let coffHeaderSize: Int = 20
    private static let sectionHeaderSize: Int = 40
    private static let importDescriptorSize: Int = 20
    private static let delayImportDescriptorSize: Int = 32
    private static let maxDescriptorCount: Int = 4096
    private static let maxCompanionEntries: Int = 500

    private static let machineI386: UInt16 = 0x014C
    private static let machineX86_64: UInt16 = 0x8664
    private static let machineArm64: UInt16 = 0xAA64
    private static let machineArm64EC: UInt16 = 0xA641

    private static let optionalMagicPE32: UInt16 = 0x010B
    private static let optionalMagicPE32Plus: UInt16 = 0x020B

    private static let dataDirIndexImport: Int = 1
    private static let dataDirIndexLoadConfig: Int = 10
    private static let dataDirIndexDelayImport: Int = 13

    private static let loadConfig64ChpeOffset: Int = 200
    private static let loadConfig64MinChpeSize: Int = 208

    public init() {}

    public func inspect(executableURL: URL, scanCompanionDirectory: Bool = true) throws -> PEMetadata {
        let standardizedURL = executableURL.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardizedURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw NotOverError.fileNotFound(path: standardizedURL.path)
        }

        let data: Data
        do {
            data = try Data(contentsOf: standardizedURL, options: [.mappedIfSafe])
        } catch {
            throw NotOverError.fileNotFound(path: standardizedURL.path)
        }

        var parsed = try parsePEBinary(data: data)
        var companionNames: [String] = []

        if scanCompanionDirectory {
            let parentDir = standardizedURL.deletingLastPathComponent()
            let scanResult = scanCompanionEntries(
                in: parentDir,
                excludingExecutableName: standardizedURL.lastPathComponent
            )
            companionNames = scanResult.relativeEntries

            if let unityPlayerURL = scanResult.unityPlayerURL,
               unityPlayerURL.standardizedFileURL != standardizedURL,
               let unityData = try? Data(contentsOf: unityPlayerURL, options: [.mappedIfSafe]),
               let unityParsed = try? parsePEBinary(data: unityData) {
                parsed.importedDLLs.formUnion(unityParsed.importedDLLs)
            }
        }

        return buildMetadata(from: parsed, companionFileNames: companionNames)
    }

    public func inspect(data: Data, companionFileNames: [String] = []) throws -> PEMetadata {
        let parsed = try parsePEBinary(data: data)
        return buildMetadata(from: parsed, companionFileNames: companionFileNames)
    }

    // MARK: - Internal Parsing Structures

    private struct DataDirectoryEntry: Sendable {
        let rva: UInt32
        let size: UInt32
    }

    private struct SectionHeader: Sendable {
        let virtualSize: UInt32
        let virtualAddress: UInt32
        let sizeOfRawData: UInt32
        let pointerToRawData: UInt32
    }

    private struct ParsedPEImage: Sendable {
        var machine: PEMachine
        let is64Bit: Bool
        let subsystem: PESubsystem
        let sectionAlignmentBytes: Int
        var importedDLLs: Set<String>
        let hasBindSection: Bool
    }

    private struct CompanionScanResult: Sendable {
        let relativeEntries: [String]
        let unityPlayerURL: URL?
    }

    private struct ByteSliceReader: Sendable {
        let data: Data
        let baseIndex: Data.Index
        let count: Int

        init(data: Data) {
            self.data = data
            self.baseIndex = data.startIndex
            self.count = data.count
        }

        func readUInt8(at offset: Int) throws -> UInt8 {
            guard offset >= 0, offset < count else {
                throw NotOverError.invalidPEHeader(reason: "Unexpected EOF reading UInt8 at offset \(offset)")
            }
            return data[baseIndex + offset]
        }

        func readUInt16LE(at offset: Int) throws -> UInt16 {
            guard offset >= 0, offset <= count - 2 else {
                throw NotOverError.invalidPEHeader(reason: "Unexpected EOF reading UInt16 at offset \(offset)")
            }
            let idx = baseIndex + offset
            let b0 = UInt16(data[idx])
            let b1 = UInt16(data[idx + 1]) << 8
            return b0 | b1
        }

        func readUInt32LE(at offset: Int) throws -> UInt32 {
            guard offset >= 0, offset <= count - 4 else {
                throw NotOverError.invalidPEHeader(reason: "Unexpected EOF reading UInt32 at offset \(offset)")
            }
            let idx = baseIndex + offset
            let b0 = UInt32(data[idx])
            let b1 = UInt32(data[idx + 1]) << 8
            let b2 = UInt32(data[idx + 2]) << 16
            let b3 = UInt32(data[idx + 3]) << 24
            return b0 | b1 | b2 | b3
        }

        func readUInt64LE(at offset: Int) throws -> UInt64 {
            guard offset >= 0, offset <= count - 8 else {
                throw NotOverError.invalidPEHeader(reason: "Unexpected EOF reading UInt64 at offset \(offset)")
            }
            let low = UInt64(try readUInt32LE(at: offset))
            let high = UInt64(try readUInt32LE(at: offset + 4)) << 32
            return low | high
        }

        func readNullTerminatedASCII(at offset: Int, maxLength: Int = 260) -> String? {
            guard offset >= 0, offset < count else {
                return nil
            }
            let limit = min(count, offset + maxLength)
            var bytes: [UInt8] = []
            bytes.reserveCapacity(32)

            var foundTerminator = false
            var cursor = offset
            while cursor < limit {
                let byte = data[baseIndex + cursor]
                if byte == 0 {
                    foundTerminator = true
                    break
                }
                guard byte >= 0x20, byte <= 0x7E else {
                    return nil
                }
                bytes.append(byte)
                cursor += 1
            }

            guard foundTerminator, !bytes.isEmpty else {
                return nil
            }
            return String(bytes: bytes, encoding: .ascii)
        }
    }

    // MARK: - Core PE Header & Import Table Parser

    private func parsePEBinary(data: Data) throws -> ParsedPEImage {
        let reader = ByteSliceReader(data: data)
        guard reader.count >= Self.minDosHeaderSize else {
            throw NotOverError.invalidPEHeader(reason: "File smaller than 64-byte DOS header (\(reader.count) bytes)")
        }

        let dosMagic = try reader.readUInt16LE(at: 0)
        guard dosMagic == Self.dosMagicMZ else {
            throw NotOverError.invalidPEHeader(
                reason: String(format: "Missing DOS MZ magic (found 0x%04X)", dosMagic)
            )
        }

        let rawLfanew = try reader.readUInt32LE(at: Self.dosLfanewOffset)
        guard rawLfanew >= 2, UInt64(rawLfanew) + 4 + UInt64(Self.coffHeaderSize) <= UInt64(reader.count) else {
            throw NotOverError.invalidPEHeader(reason: "Invalid or out-of-bounds e_lfanew offset (\(rawLfanew))")
        }
        let peOffset = Int(rawLfanew)

        let ntSignature = try reader.readUInt32LE(at: peOffset)
        guard ntSignature == Self.peSignature else {
            throw NotOverError.invalidPEHeader(
                reason: String(format: "Missing PE\\0\\0 signature at 0x%X (found 0x%08X)", peOffset, ntSignature)
            )
        }

        let coffOffset = peOffset + 4
        let rawMachine = try reader.readUInt16LE(at: coffOffset)
        var machine: PEMachine
        switch rawMachine {
        case Self.machineX86_64:
            machine = .x86_64
        case Self.machineI386:
            machine = .i386
        case Self.machineArm64:
            machine = .arm64
        case Self.machineArm64EC:
            machine = .arm64ec
        default:
            throw NotOverError.invalidPEHeader(
                reason: String(format: "Unsupported COFF Machine type 0x%04X", rawMachine)
            )
        }

        let numberOfSections = Int(try reader.readUInt16LE(at: coffOffset + 2))
        let sizeOfOptionalHeader = Int(try reader.readUInt16LE(at: coffOffset + 16))

        let optionalHeaderOffset = coffOffset + Self.coffHeaderSize
        guard sizeOfOptionalHeader >= 96,
              optionalHeaderOffset + sizeOfOptionalHeader <= reader.count else {
            throw NotOverError.invalidPEHeader(
                reason: "Optional header size (\(sizeOfOptionalHeader)) is truncated or exceeds file bounds"
            )
        }

        let optionalMagic = try reader.readUInt16LE(at: optionalHeaderOffset)
        let is64Bit: Bool
        let rvaCountOffset: Int
        let dataDirectoriesOffset: Int

        switch optionalMagic {
        case Self.optionalMagicPE32:
            is64Bit = false
            rvaCountOffset = optionalHeaderOffset + 92
            dataDirectoriesOffset = optionalHeaderOffset + 96
        case Self.optionalMagicPE32Plus:
            guard sizeOfOptionalHeader >= 112 else {
                throw NotOverError.invalidPEHeader(
                    reason: "PE32+ optional header smaller than minimum 112 bytes (\(sizeOfOptionalHeader))"
                )
            }
            is64Bit = true
            rvaCountOffset = optionalHeaderOffset + 108
            dataDirectoriesOffset = optionalHeaderOffset + 112
        default:
            throw NotOverError.invalidPEHeader(
                reason: String(format: "Unsupported OptionalHeader Magic 0x%04X", optionalMagic)
            )
        }

        let sectionAlignment = try reader.readUInt32LE(at: optionalHeaderOffset + 32)
        let rawSubsystem = try reader.readUInt16LE(at: optionalHeaderOffset + 68)
        let subsystem: PESubsystem
        switch rawSubsystem {
        case 2:
            subsystem = .windowsGui
        case 3:
            subsystem = .windowsCui
        default:
            subsystem = .other
        }

        let rawNumberOfRvaAndSizes = try reader.readUInt32LE(at: rvaCountOffset)
        let optionalHeaderEnd = optionalHeaderOffset + sizeOfOptionalHeader
        let maxFittableDirs = max(0, (optionalHeaderEnd - dataDirectoriesOffset) / 8)
        let dataDirCount = min(Int(min(rawNumberOfRvaAndSizes, 16)), maxFittableDirs)

        var dataDirectories: [DataDirectoryEntry] = []
        dataDirectories.reserveCapacity(dataDirCount)
        for index in 0..<dataDirCount {
            let entryOffset = dataDirectoriesOffset + (index * 8)
            let rva = try reader.readUInt32LE(at: entryOffset)
            let size = try reader.readUInt32LE(at: entryOffset + 4)
            dataDirectories.append(DataDirectoryEntry(rva: rva, size: size))
        }

        let sectionTableOffset = optionalHeaderEnd
        let sectionTableBytes = UInt64(numberOfSections) * UInt64(Self.sectionHeaderSize)
        guard UInt64(sectionTableOffset) + sectionTableBytes <= UInt64(reader.count) else {
            throw NotOverError.invalidPEHeader(
                reason: "Section header table (\(numberOfSections) sections) exceeds file bounds"
            )
        }

        var sections: [SectionHeader] = []
        sections.reserveCapacity(numberOfSections)
        var hasBindSection = false
        for index in 0..<numberOfSections {
            let secOffset = sectionTableOffset + (index * Self.sectionHeaderSize)
            var nameBytes: [UInt8] = []
            for byteIndex in 0..<8 {
                let b = try reader.readUInt8(at: secOffset + byteIndex)
                if b == 0 { break }
                nameBytes.append(b)
            }
            if let secName = String(bytes: nameBytes, encoding: .ascii)?.lowercased(), secName == ".bind" {
                hasBindSection = true
            }
            let virtualSize = try reader.readUInt32LE(at: secOffset + 8)
            let virtualAddress = try reader.readUInt32LE(at: secOffset + 12)
            let sizeOfRawData = try reader.readUInt32LE(at: secOffset + 16)
            let pointerToRawData = try reader.readUInt32LE(at: secOffset + 20)
            sections.append(
                SectionHeader(
                    virtualSize: virtualSize,
                    virtualAddress: virtualAddress,
                    sizeOfRawData: sizeOfRawData,
                    pointerToRawData: pointerToRawData
                )
            )
        }

        func rvaToFileOffset(_ rva: UInt32) -> Int? {
            guard rva != 0 else { return nil }
            let rva64 = UInt64(rva)
            for section in sections {
                let va64 = UInt64(section.virtualAddress)
                guard rva64 >= va64 else { continue }
                let delta = rva64 - va64
                let rawSize64 = UInt64(section.sizeOfRawData)
                let mappedSpan64 = UInt64(max(section.virtualSize, section.sizeOfRawData))
                if delta < mappedSpan64 && delta < rawSize64 {
                    let fileOffset64 = UInt64(section.pointerToRawData) + delta
                    if fileOffset64 < UInt64(reader.count) {
                        return Int(fileOffset64)
                    }
                }
            }
            return nil
        }

        // Check Load Config Directory for ARM64EC CHPE metadata pointer when Machine is x86_64 or arm64.
        if is64Bit,
           machine == .x86_64 || machine == .arm64,
           Self.dataDirIndexLoadConfig < dataDirectories.count {
            let loadConfigDir = dataDirectories[Self.dataDirIndexLoadConfig]
            if loadConfigDir.rva != 0,
               let loadConfigOffset = rvaToFileOffset(loadConfigDir.rva),
               loadConfigOffset + Self.loadConfig64MinChpeSize <= reader.count,
               let declaredSize = try? reader.readUInt32LE(at: loadConfigOffset),
               Int(declaredSize) >= Self.loadConfig64MinChpeSize,
               let chpeMetadataPointer = try? reader.readUInt64LE(at: loadConfigOffset + Self.loadConfig64ChpeOffset),
               chpeMetadataPointer != 0 {
                machine = .arm64ec
            }
        }

        var importedDLLs: Set<String> = []

        // Standard Import Descriptors (IMAGE_IMPORT_DESCRIPTOR, 20 bytes each)
        if Self.dataDirIndexImport < dataDirectories.count {
            let importDir = dataDirectories[Self.dataDirIndexImport]
            if importDir.rva != 0, let tableOffset = rvaToFileOffset(importDir.rva) {
                var cursor = tableOffset
                var count = 0
                while cursor + Self.importDescriptorSize <= reader.count, count < Self.maxDescriptorCount {
                    let originalFirstThunk = try reader.readUInt32LE(at: cursor)
                    let timeDateStamp = try reader.readUInt32LE(at: cursor + 4)
                    let forwarderChain = try reader.readUInt32LE(at: cursor + 8)
                    let nameRva = try reader.readUInt32LE(at: cursor + 12)
                    let firstThunk = try reader.readUInt32LE(at: cursor + 16)

                    if originalFirstThunk == 0 && timeDateStamp == 0 && forwarderChain == 0 && nameRva == 0 && firstThunk == 0 {
                        break
                    }

                    if nameRva != 0,
                       let nameOffset = rvaToFileOffset(nameRva),
                       let dllName = reader.readNullTerminatedASCII(at: nameOffset) {
                        importedDLLs.insert(dllName.lowercased())
                    }

                    cursor += Self.importDescriptorSize
                    count += 1
                }
            }
        }

        // Delay-Load Import Descriptors (ImgDelayDescr, 32 bytes each, rvaDLLName at +4)
        if Self.dataDirIndexDelayImport < dataDirectories.count {
            let delayDir = dataDirectories[Self.dataDirIndexDelayImport]
            if delayDir.rva != 0, let tableOffset = rvaToFileOffset(delayDir.rva) {
                var cursor = tableOffset
                var count = 0
                while cursor + Self.delayImportDescriptorSize <= reader.count, count < Self.maxDescriptorCount {
                    var allZero = true
                    for wordIdx in 0..<8 {
                        if (try reader.readUInt32LE(at: cursor + (wordIdx * 4))) != 0 {
                            allZero = false
                            break
                        }
                    }
                    if allZero {
                        break
                    }

                    let dllNameRva = try reader.readUInt32LE(at: cursor + 4)
                    if dllNameRva != 0,
                       let nameOffset = rvaToFileOffset(dllNameRva),
                       let dllName = reader.readNullTerminatedASCII(at: nameOffset) {
                        importedDLLs.insert(dllName.lowercased())
                    }

                    cursor += Self.delayImportDescriptorSize
                    count += 1
                }
            }
        }

        return ParsedPEImage(
            machine: machine,
            is64Bit: is64Bit,
            subsystem: subsystem,
            sectionAlignmentBytes: Int(sectionAlignment),
            importedDLLs: importedDLLs,
            hasBindSection: hasBindSection
        )
    }

    // MARK: - Companion Directory Scanner

    private func scanCompanionEntries(in directoryURL: URL, excludingExecutableName: String) -> CompanionScanResult {
        let fm = FileManager.default
        let excludedLower = excludingExecutableName.lowercased()
        var entries: [String] = []
        entries.reserveCapacity(64)
        var unityPlayerURL: URL?
        var scannedCount = 0

        let resourceKeys: [URLResourceKey] = [.isDirectoryKey]
        guard let level1URLs = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            return CompanionScanResult(relativeEntries: [], unityPlayerURL: nil)
        }

        let sortedLevel1 = level1URLs.sorted { $0.lastPathComponent < $1.lastPathComponent }

        for itemURL in sortedLevel1 {
            if scannedCount >= Self.maxCompanionEntries {
                break
            }
            scannedCount += 1

            let name = itemURL.lastPathComponent
            let nameLower = name.lowercased()
            if nameLower == excludedLower {
                continue
            }

            entries.append(name)

            if nameLower == "unityplayer.dll", unityPlayerURL == nil {
                unityPlayerURL = itemURL
            }

            let isDir = (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir, scannedCount < Self.maxCompanionEntries {
                guard let level2URLs = try? fm.contentsOfDirectory(
                    at: itemURL,
                    includingPropertiesForKeys: resourceKeys,
                    options: [.skipsHiddenFiles]
                ) else {
                    continue
                }
                let sortedLevel2 = level2URLs.sorted { $0.lastPathComponent < $1.lastPathComponent }
                for subURL in sortedLevel2 {
                    if scannedCount >= Self.maxCompanionEntries {
                        break
                    }
                    scannedCount += 1
                    let subName = subURL.lastPathComponent
                    let relPath = "\(name)/\(subName)"
                    entries.append(relPath)

                    // Check Unreal Engine's canonical Engine/Binaries/Win64 marker cleanly within cap.
                    if nameLower == "engine",
                       subName.lowercased() == "binaries",
                       scannedCount < Self.maxCompanionEntries {
                        let win64URL = subURL.appendingPathComponent("Win64", isDirectory: true)
                        scannedCount += 1
                        if fm.fileExists(atPath: win64URL.path) {
                            entries.append("\(name)/\(subName)/Win64")
                        }
                    }
                }
            }
        }

        // Also inspect parent path segments if executable itself lives inside Engine/Binaries/Win64.
        let normalizedParentPath = directoryURL.path.replacingOccurrences(of: "\\", with: "/").lowercased()
        if normalizedParentPath.contains("engine/binaries/win64") {
            entries.append("Engine/Binaries/Win64")
        }

        return CompanionScanResult(relativeEntries: entries, unityPlayerURL: unityPlayerURL)
    }

    // MARK: - Graphics API & Runtime Tag Classification

    private func buildMetadata(from parsed: ParsedPEImage, companionFileNames: [String]) -> PEMetadata {
        let normalizedPaths = companionFileNames.map {
            $0.replacingOccurrences(of: "\\", with: "/").lowercased()
        }
        let companionBasenames: Set<String> = Set(
            normalizedPaths.compactMap { path in
                path.split(separator: "/").last.map(String.init)
            }
        )

        let importedDLLs = parsed.importedDLLs
        let combinedTokenFiles = importedDLLs.union(companionBasenames)

        // 1. Graphics API Classification
        var graphicsSet: Set<GraphicsAPI> = []
        for dll in importedDLLs {
            switch dll {
            case "d3d8.dll":
                graphicsSet.insert(.d3d8)
            case "d3d9.dll":
                graphicsSet.insert(.d3d9)
            case "d3d10.dll", "d3d10core.dll":
                graphicsSet.insert(.d3d10)
            case "d3d11.dll":
                graphicsSet.insert(.d3d11)
            case "d3d12.dll", "d3d12core.dll":
                graphicsSet.insert(.d3d12)
            case "dxgi.dll":
                graphicsSet.insert(.dxgi)
            case "vulkan-1.dll":
                graphicsSet.insert(.vulkan)
            case "opengl32.dll":
                graphicsSet.insert(.opengl)
            default:
                if dll.hasPrefix("d3dx9_"), dll.hasSuffix(".dll") {
                    graphicsSet.insert(.d3d9)
                }
            }
        }

        let orderedGraphicsCandidates: [GraphicsAPI] = [
            .d3d8, .d3d9, .d3d10, .d3d11, .d3d12, .dxgi, .vulkan, .opengl
        ]
        var importedGraphicsApis = orderedGraphicsCandidates.filter { graphicsSet.contains($0) }
        if importedGraphicsApis.isEmpty {
            importedGraphicsApis = [.gdiOnly]
        }

        // 2. Runtime & Engine Tag Classification
        var tagSet: Set<RuntimeTag> = []
        var matchedEngineTag = false

        let hasUnityDataFiles = normalizedPaths.contains { path in
            path.hasSuffix("_data/globalgamemanagers")
                || path.hasSuffix("_data/boot.config")
                || path.hasSuffix("_data/data.unity3d")
        }
        let hasUnityPlayer = combinedTokenFiles.contains("unityplayer.dll") || hasUnityDataFiles
        let hasGameAssembly = combinedTokenFiles.contains("gameassembly.dll")
            || normalizedPaths.contains { path in
                path.hasSuffix("_data/il2cpp_data") || path.contains("_data/il2cpp_data/")
            }
        let hasUnityMono = normalizedPaths.contains { path in
            path == "monobleedingedge"
                || path.hasPrefix("monobleedingedge/")
                || path.contains("/monobleedingedge/")
                || path.hasSuffix("/monobleedingedge")
                || path == "mono"
                || path.hasPrefix("mono/")
                || path.contains("/mono/")
                || path.hasSuffix("/mono")
                || path.hasSuffix("_data/managed")
                || path.contains("_data/managed/")
        } || combinedTokenFiles.contains("mono.dll") || combinedTokenFiles.contains("mono-2.0-bdwgc.dll")

        if hasUnityPlayer && hasGameAssembly {
            tagSet.insert(.unityIl2cpp)
            matchedEngineTag = true
        }
        if hasUnityPlayer && hasUnityMono {
            tagSet.insert(.unityMono)
            matchedEngineTag = true
        }

        let hasUnrealMarker = normalizedPaths.contains { path in
            path.contains("engine/binaries/win64") || path.contains("unrealengine")
        } || importedDLLs.contains { dll in
            dll.contains("unrealengine")
        }
        if hasUnrealMarker {
            tagSet.insert(.unrealEngine)
            matchedEngineTag = true
        }

        if companionBasenames.contains("data.win") {
            tagSet.insert(.gamemaker)
            matchedEngineTag = true
        }

        let chromiumMarkers: Set<String> = [
            "libcef.dll",
            "chrome_elf.dll",
            "qt5webenginecore.dll",
            "qt6webenginecore.dll",
            "webview2loader.dll",
            "msedgewebview2.exe"
        ]
        let hasChromiumMarker = !combinedTokenFiles.isDisjoint(with: chromiumMarkers)
            || (combinedTokenFiles.contains("libegl.dll") && combinedTokenFiles.contains("libglesv2.dll"))
        if hasChromiumMarker {
            tagSet.insert(.chromiumEmbedded)
        }

        if !matchedEngineTag {
            tagSet.insert(.customNative)
        }

        if combinedTokenFiles.contains("steam_api64.dll") {
            tagSet.insert(.steamworks64)
        }
        if combinedTokenFiles.contains("steam_api.dll") {
            tagSet.insert(.steamworks32)
        }

        if importedDLLs.contains("xinput1_3.dll")
            || importedDLLs.contains("xinput1_4.dll")
            || importedDLLs.contains("xinput9_1_0.dll")
            || combinedTokenFiles.contains("xinputinterface32.dll")
            || combinedTokenFiles.contains("xinputinterface64.dll") {
            tagSet.insert(.xinput)
        }

        if importedDLLs.contains("dinput8.dll") {
            tagSet.insert(.dinput8)
        }

        if importedDLLs.contains("mfplat.dll") || importedDLLs.contains("mfreadwrite.dll") {
            tagSet.insert(.mfplatVideo)
        }

        if parsed.hasBindSection {
            tagSet.insert(.steamstubDrm)
        }

        // Kernel anti-cheats known to fail under Wine/Proton (Vanguard, EAC, BattlEye, etc.)
        let anticheatMarkers = [
            "easyanticheat",
            "beservice",
            "vgk.sys",
            "eaanticheat",
            "mhyprot",
            "ace-game",
            "neacsafe"
        ]
        let hasKernelAnticheat = normalizedPaths.contains { path in
            anticheatMarkers.contains { marker in path.contains(marker) }
        } || importedDLLs.contains { dll in
            anticheatMarkers.contains { marker in dll.contains(marker) }
        }
        if hasKernelAnticheat {
            tagSet.insert(.kernelAnticheatUnsupported)
        }

        // Titles using HoYoKProtect / MHYPBase run user-mode in Proton when launched via steam.exe
        // with SteamOS/SteamDeck signals (`umu-genshin`).
        let protonSteamWrapperMarkers = [
            "hoyokprotect",
            "mhypbase"
        ]
        let needsProtonSteamWrapper = normalizedPaths.contains { path in
            protonSteamWrapperMarkers.contains { marker in path.contains(marker) }
        } || importedDLLs.contains { dll in
            protonSteamWrapperMarkers.contains { marker in dll.contains(marker) }
        }
        if needsProtonSteamWrapper {
            tagSet.insert(.protonSteamWrapper)
        }

        let orderedTagCandidates: [RuntimeTag] = [
            .unityMono,
            .unityIl2cpp,
            .unrealEngine,
            .gamemaker,
            .chromiumEmbedded,
            .customNative,
            .steamworks64,
            .steamworks32,
            .xinput,
            .dinput8,
            .mfplatVideo,
            .steamstubDrm,
            .protonSteamWrapper,
            .kernelAnticheatUnsupported
        ]
        let detectedRuntimeTags = orderedTagCandidates.filter { tagSet.contains($0) }

        // Windows UnityPlayer.dll and Chromium/CEF ANGLE dynamically load Direct3D 11 (d3d11.dll + dxgi.dll)
        // at runtime even when the launcher executable only statically imports GDI or OpenGL.
        let usesDynamicD3D11 = tagSet.contains(.unityIl2cpp)
            || tagSet.contains(.unityMono)
            || (tagSet.contains(.chromiumEmbedded) && !graphicsSet.contains(.vulkan) && !graphicsSet.contains(.d3d12))
        if usesDynamicD3D11 {
            graphicsSet.insert(.d3d11)
            graphicsSet.insert(.dxgi)
            importedGraphicsApis = orderedGraphicsCandidates.filter { graphicsSet.contains($0) }
        }

        return PEMetadata(
            machine: parsed.machine,
            is64Bit: parsed.is64Bit,
            subsystem: parsed.subsystem,
            sectionAlignmentBytes: parsed.sectionAlignmentBytes,
            importedGraphicsApis: importedGraphicsApis,
            detectedRuntimeTags: detectedRuntimeTags
        )
    }
}
