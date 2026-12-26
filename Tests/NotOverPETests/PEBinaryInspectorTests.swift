import Foundation
import Testing
import NotOverModels
@testable import NotOverPE

@Suite("PEBinaryInspector Synthetic & Companion Suite")
struct PEBinaryInspectorTests {

    @Test("Parses 32-bit PE32 i386 executable with D3D9, D3DX9, Steamworks32, and DirectInput8")
    func inspectPE32I386Executable() throws {
        let peData = SyntheticPEBuilder.build(
            machine: 0x014C,
            optionalMagic: 0x010B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["D3D9.DLL", "d3dx9_43.dll", "steam_api.dll", "dinput8.dll", "KERNEL32.dll"]
        )

        let inspector = PEBinaryInspector()
        let metadata = try inspector.inspect(data: peData)

        #expect(metadata.machine == .i386)
        #expect(metadata.is64Bit == false)
        #expect(metadata.subsystem == .windowsGui)
        #expect(metadata.sectionAlignmentBytes == 4096)
        #expect(metadata.importedGraphicsApis == [.d3d9])
        #expect(metadata.detectedRuntimeTags.contains(.steamworks32))
        #expect(metadata.detectedRuntimeTags.contains(.dinput8))
        #expect(metadata.detectedRuntimeTags.contains(.customNative))
    }

    @Test("Parses 64-bit PE32+ x86_64 Pico Park Classic profile (D3D9 + Steamworks64 + XInput)")
    func inspectPE32PlusPicoParkProfile() throws {
        let peData = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["d3d9.dll", "steam_api64.dll", "xinput1_4.dll", "USER32.dll", "GDI32.dll"]
        )

        let inspector = PEBinaryInspector()
        let metadata = try inspector.inspect(data: peData)

        #expect(metadata.machine == .x86_64)
        #expect(metadata.is64Bit == true)
        #expect(metadata.subsystem == .windowsGui)
        #expect(metadata.sectionAlignmentBytes == 4096)
        #expect(metadata.importedGraphicsApis == [.d3d9])
        #expect(metadata.detectedRuntimeTags == [.customNative, .steamworks64, .xinput])
    }

    @Test("Inspects companion UnityPlayer.dll imports when Unity stub .exe only imports UnityPlayer.dll")
    func inspectUnityCompanionDirectoryAndSecondaryDLL() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotOverPETests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stubExeData = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["UnityPlayer.dll", "KERNEL32.dll"]
        )
        let unityPlayerData = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["d3d11.dll", "dxgi.dll", "xinput1_3.dll"],
            delayImports: ["mfplat.dll"]
        )

        let exeURL = tempDir.appendingPathComponent("HollowGame.exe")
        let unityURL = tempDir.appendingPathComponent("UnityPlayer.dll")
        let il2cppURL = tempDir.appendingPathComponent("GameAssembly.dll")

        try stubExeData.write(to: exeURL)
        try unityPlayerData.write(to: unityURL)
        try Data([0x00]).write(to: il2cppURL)

        let inspector = PEBinaryInspector()

        let withCompanion = try inspector.inspect(executableURL: exeURL, scanCompanionDirectory: true)
        #expect(withCompanion.importedGraphicsApis == [.d3d11, .dxgi])
        #expect(withCompanion.detectedRuntimeTags.contains(.unityIl2cpp))
        #expect(!withCompanion.detectedRuntimeTags.contains(.customNative))
        #expect(withCompanion.detectedRuntimeTags.contains(.xinput))
        #expect(withCompanion.detectedRuntimeTags.contains(.mfplatVideo))

        let withoutCompanion = try inspector.inspect(executableURL: exeURL, scanCompanionDirectory: false)
        #expect(withoutCompanion.importedGraphicsApis == [.gdiOnly])
        #expect(withoutCompanion.detectedRuntimeTags == [.customNative])
    }

    @Test("Detects Unity Mono, GameMaker, Unreal Engine, and Kernel Anti-Cheat companion markers")
    func inspectEngineAndAntiCheatCompanionMarkers() throws {
        let baseExe = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["d3d12.dll", "dxgi.dll"]
        )
        let inspector = PEBinaryInspector()

        let unityMono = try inspector.inspect(
            data: baseExe,
            companionFileNames: ["UnityPlayer.dll", "MonoBleedingEdge/EmbedRuntime/mono-2.0-bdwgc.dll"]
        )
        #expect(unityMono.detectedRuntimeTags.contains(.unityMono))
        #expect(!unityMono.detectedRuntimeTags.contains(.customNative))

        let gamemaker = try inspector.inspect(
            data: baseExe,
            companionFileNames: ["data.win", "options.ini"]
        )
        #expect(gamemaker.detectedRuntimeTags.contains(.gamemaker))

        let unreal = try inspector.inspect(
            data: baseExe,
            companionFileNames: ["Engine/Binaries/Win64/CrashReportClient.exe", "EasyAntiCheat/EasyAntiCheat_EOS.exe"]
        )
        #expect(unreal.importedGraphicsApis == [.d3d12, .dxgi])
        #expect(unreal.detectedRuntimeTags.contains(.unrealEngine))
        #expect(unreal.detectedRuntimeTags.contains(.kernelAnticheatUnsupported))

        let hoyo = try inspector.inspect(
            data: baseExe,
            companionFileNames: ["HoYoKProtect.sys", "mhypbase.dll"]
        )
        #expect(hoyo.detectedRuntimeTags.contains(.protonSteamWrapper))
        #expect(!hoyo.detectedRuntimeTags.contains(.kernelAnticheatUnsupported))

        let embeddedUnity = try inspector.inspect(
            data: baseExe,
            companionFileNames: ["MyGame_Data/globalgamemanagers", "MyGame_Data/Managed/Assembly-CSharp.dll"]
        )
        #expect(embeddedUnity.detectedRuntimeTags.contains(.unityMono))
        #expect(embeddedUnity.importedGraphicsApis.contains(.d3d11))
        #expect(embeddedUnity.importedGraphicsApis.contains(.dxgi))
    }

    @Test("Parses Delay-Load Import Descriptors and all remaining GraphicsAPI variants")
    func inspectDelayImportsAndGraphicsVariants() throws {
        let peData = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 3,
            sectionAlignment: 16384,
            standardImports: ["d3d8.dll", "d3d10core.dll"],
            delayImports: ["vulkan-1.dll", "opengl32.dll", "mfreadwrite.dll", "xinput9_1_0.dll"]
        )

        let inspector = PEBinaryInspector()
        let metadata = try inspector.inspect(data: peData)

        #expect(metadata.subsystem == .windowsCui)
        #expect(metadata.sectionAlignmentBytes == 16384)
        #expect(metadata.importedGraphicsApis == [.d3d8, .d3d10, .vulkan, .opengl])
        #expect(metadata.detectedRuntimeTags.contains(.mfplatVideo))
        #expect(metadata.detectedRuntimeTags.contains(.xinput))
    }

    @Test("Detects native ARM64, native ARM64EC (0xA641), and CHPE Load Config ARM64EC (0x8664 + CHPE)")
    func inspectArm64AndArm64ECVariants() throws {
        let inspector = PEBinaryInspector()

        let nativeArm64 = SyntheticPEBuilder.build(
            machine: 0xAA64,
            optionalMagic: 0x020B,
            subsystem: 1,
            sectionAlignment: 16384,
            standardImports: []
        )
        let arm64Meta = try inspector.inspect(data: nativeArm64)
        #expect(arm64Meta.machine == .arm64)
        #expect(arm64Meta.subsystem == .other)
        #expect(arm64Meta.importedGraphicsApis == [.gdiOnly])

        let explicitArm64EC = SyntheticPEBuilder.build(
            machine: 0xA641,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 16384,
            standardImports: ["d3d11.dll"]
        )
        #expect(try inspector.inspect(data: explicitArm64EC).machine == .arm64ec)

        let chpeHybridArm64EC = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 16384,
            standardImports: ["d3d11.dll"],
            chpeMetadataPointer: 0x0000_0001_4000_9000
        )
        let chpeMeta = try inspector.inspect(data: chpeHybridArm64EC)
        #expect(chpeMeta.machine == .arm64ec)
        #expect(chpeMeta.is64Bit == true)
    }

    @Test("Handles non-zero Data slice startIndex safely")
    func inspectNonZeroStartIndexSlice() throws {
        let prefixPadding = Data([0xDE, 0xAD, 0xBE, 0xEF, 0xCA, 0xFE])
        let pePayload = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["vulkan-1.dll"]
        )
        let combined = prefixPadding + pePayload
        let slice = combined[prefixPadding.count..<combined.count]

        let metadata = try PEBinaryInspector().inspect(data: slice)
        #expect(metadata.importedGraphicsApis == [.vulkan])
    }

    @Test("Rejects malformed, truncated, and non-PE byte buffers with NotOverError.invalidPEHeader")
    func rejectMalformedInputs() throws {
        let inspector = PEBinaryInspector()

        // 1. Empty Data
        #expect(throws: NotOverError.self) {
            _ = try inspector.inspect(data: Data())
        }

        // 2. Truncated < 64 bytes
        #expect(throws: NotOverError.self) {
            _ = try inspector.inspect(data: Data("MZ".utf8))
        }

        // 3. Mach-O 64-bit magic instead of MZ
        var machOBuffer = Data(repeating: 0, count: 128)
        machOBuffer[0] = 0xCF
        machOBuffer[1] = 0xFA
        machOBuffer[2] = 0xED
        machOBuffer[3] = 0xFE
        do {
            _ = try inspector.inspect(data: machOBuffer)
            Issue.record("Expected invalidPEHeader for Mach-O magic")
        } catch let error as NotOverError {
            if case .invalidPEHeader = error {} else {
                Issue.record("Unexpected error variant: \(error)")
            }
        }

        // 4. Out-of-bounds e_lfanew
        var badLfanew = Data(repeating: 0, count: 128)
        badLfanew[0] = 0x4D
        badLfanew[1] = 0x5A
        badLfanew[0x3C] = 0x00
        badLfanew[0x3D] = 0x10 // 0x1000 > 128
        #expect(throws: NotOverError.self) {
            _ = try inspector.inspect(data: badLfanew)
        }

        // 5. Invalid PE\0\0 signature
        var badNtSig = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: []
        )
        badNtSig[0x80] = 0x4E // 'N' instead of 'P'
        #expect(throws: NotOverError.self) {
            _ = try inspector.inspect(data: badNtSig)
        }

        // 6. Unknown COFF Machine
        let badMachine = SyntheticPEBuilder.build(
            machine: 0x9999,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: []
        )
        #expect(throws: NotOverError.self) {
            _ = try inspector.inspect(data: badMachine)
        }

        // 7. Truncated section table
        let validPE = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["d3d11.dll"]
        )
        let truncatedBeforeSectionEnd = validPE.prefix(0x80 + 4 + 20 + 240 + 10)
        #expect(throws: NotOverError.self) {
            _ = try inspector.inspect(data: truncatedBeforeSectionEnd)
        }

        // 8. Missing file throws fileNotFound
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nonexistent-\(UUID().uuidString).exe")
        #expect(throws: NotOverError.fileNotFound(path: missingURL.standardizedFileURL.path)) {
            _ = try inspector.inspect(executableURL: missingURL)
        }
    }

    @Test("Unity IL2CPP with only static opengl32.dll auto-adds D3D11 + DXGI")
    func unityIl2cppAddsD3d11AndDxgi() throws {
        let inspector = PEBinaryInspector()
        let unityStub = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["UnityPlayer.dll", "opengl32.dll"]
        )
        let meta = try inspector.inspect(
            data: unityStub,
            companionFileNames: ["UnityPlayer.dll", "GameAssembly.dll"]
        )
        #expect(meta.detectedRuntimeTags.contains(.unityIl2cpp))
        #expect(meta.importedGraphicsApis.contains(.d3d11))
        #expect(meta.importedGraphicsApis.contains(.dxgi))
    }

    @Test("Detects legacy Mono/EmbedRuntime, XInputInterface32, and .bind SteamStub DRM section")
    func legacyMonoAndSteamStubDrmDetection() throws {
        let inspector = PEBinaryInspector()
        var stubWithBind = SyntheticPEBuilder.build(
            machine: 0x014C,
            optionalMagic: 0x010B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["UnityPlayer.dll"]
        )
        // Patch section name from ".idata" to ".bind\0" inside the synthetic PE header
        let idataBytes = Array(".idata".utf8)
        if let range = stubWithBind.range(of: Data(idataBytes)) {
            stubWithBind.replaceSubrange(range, with: Data([0x2E, 0x62, 0x69, 0x6E, 0x64, 0x00]))
        }

        let meta = try inspector.inspect(
            data: stubWithBind,
            companionFileNames: [
                "UnityPlayer.dll",
                "Overcooked2_Data/Mono/EmbedRuntime/mono.dll",
                "Overcooked2_Data/Plugins/XInputInterface32.dll"
            ]
        )
        #expect(meta.detectedRuntimeTags.contains(.unityMono))
        #expect(meta.detectedRuntimeTags.contains(.xinput))
        #expect(meta.detectedRuntimeTags.contains(.steamstubDrm))
        #expect(meta.importedGraphicsApis.contains(.d3d11))
        #expect(meta.importedGraphicsApis.contains(.dxgi))
    }

    @Test("Detects nested CEF/Chromium runtimes and synthesizes dynamic D3D11/DXGI graphics APIs")
    func chromiumEmbeddedDetection() throws {
        let inspector = PEBinaryInspector()
        let stubLauncher = SyntheticPEBuilder.build(
            machine: 0x8664,
            optionalMagic: 0x020B,
            subsystem: 2,
            sectionAlignment: 4096,
            standardImports: ["KERNEL32.dll", "USER32.dll", "Qt5Gui.dll"]
        )
        let meta = try inspector.inspect(
            data: stubLauncher,
            companionFileNames: [
                "1.20.1.392/HYP.exe",
                "1.20.1.392/libcef.dll",
                "1.20.1.392/libEGL.dll",
                "1.20.1.392/libGLESv2.dll"
            ]
        )
        #expect(meta.detectedRuntimeTags.contains(.chromiumEmbedded))
        #expect(meta.importedGraphicsApis.contains(.d3d11))
        #expect(meta.importedGraphicsApis.contains(.dxgi))
    }
}

// MARK: - Deterministic Synthetic PE32 / PE32+ Binary Builder

private enum SyntheticPEBuilder {
    static func build(
        machine: UInt16,
        optionalMagic: UInt16,
        subsystem: UInt16,
        sectionAlignment: UInt32,
        standardImports: [String],
        delayImports: [String] = [],
        chpeMetadataPointer: UInt64? = nil
    ) -> Data {
        let is64 = (optionalMagic == 0x020B)
        let peOffset = 0x80
        let coffOffset = peOffset + 4
        let optOffset = coffOffset + 20
        let optSize = is64 ? 240 : 224
        let dataDirOffset = optOffset + (is64 ? 112 : 96)
        let sectionTableOffset = optOffset + optSize

        let idataVirtualAddress: UInt32 = 0x2000
        let idataRawOffset = 0x0400
        let idataRawSize = 0x1000
        let totalFileSize = idataRawOffset + idataRawSize

        var buf = Data(repeating: 0, count: totalFileSize)

        func writeU16(_ value: UInt16, at offset: Int) {
            buf[offset] = UInt8(truncatingIfNeeded: value)
            buf[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
        }

        func writeU32(_ value: UInt32, at offset: Int) {
            buf[offset] = UInt8(truncatingIfNeeded: value)
            buf[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
            buf[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
            buf[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
        }

        func writeU64(_ value: UInt64, at offset: Int) {
            writeU32(UInt32(truncatingIfNeeded: value), at: offset)
            writeU32(UInt32(truncatingIfNeeded: value >> 32), at: offset + 4)
        }

        // DOS Header
        writeU16(0x5A4D, at: 0x00)
        writeU32(UInt32(peOffset), at: 0x3C)

        // NT Signature "PE\0\0"
        writeU32(0x00004550, at: peOffset)

        // COFF Header (1 section: .idata)
        writeU16(machine, at: coffOffset + 0)
        writeU16(1, at: coffOffset + 2)
        writeU16(UInt16(optSize), at: coffOffset + 16)
        writeU16(0x0022, at: coffOffset + 18)

        // Optional Header
        writeU16(optionalMagic, at: optOffset + 0)
        writeU32(sectionAlignment, at: optOffset + 32)
        writeU32(0x0200, at: optOffset + 36)
        writeU16(subsystem, at: optOffset + 68)
        writeU32(16, at: optOffset + (is64 ? 108 : 92))

        // Build .idata payload
        var idataCursor = 0

        // 1. Standard Import Descriptors
        let importTableRVA: UInt32 = standardImports.isEmpty ? 0 : (idataVirtualAddress + UInt32(idataCursor))
        let importDescTableStart = idataCursor
        if !standardImports.isEmpty {
            idataCursor += (standardImports.count + 1) * 20
        }

        // 2. Delay Import Descriptors
        let delayTableRVA: UInt32 = delayImports.isEmpty ? 0 : (idataVirtualAddress + UInt32(idataCursor))
        let delayDescTableStart = idataCursor
        if !delayImports.isEmpty {
            idataCursor += (delayImports.count + 1) * 32
        }

        // 3. Optional Load Config Directory (64-bit CHPE)
        var loadConfigRVA: UInt32 = 0
        if let chpePtr = chpeMetadataPointer, is64 {
            // 8-byte align
            idataCursor = (idataCursor + 7) & ~7
            loadConfigRVA = idataVirtualAddress + UInt32(idataCursor)
            let lcFileOffset = idataRawOffset + idataCursor
            writeU32(208, at: lcFileOffset + 0)
            writeU64(chpePtr, at: lcFileOffset + 200)
            idataCursor += 208
        }

        // 4. Write DLL Name Strings and backpatch descriptors
        for (index, dllName) in standardImports.enumerated() {
            let nameRVA = idataVirtualAddress + UInt32(idataCursor)
            let nameBytes = Array(dllName.utf8) + [0]
            buf.replaceSubrange((idataRawOffset + idataCursor)..<(idataRawOffset + idataCursor + nameBytes.count), with: nameBytes)
            idataCursor += nameBytes.count

            let descOffset = idataRawOffset + importDescTableStart + (index * 20)
            writeU32(nameRVA, at: descOffset + 12)
            writeU32(0x2800, at: descOffset + 16)
        }

        for (index, dllName) in delayImports.enumerated() {
            let nameRVA = idataVirtualAddress + UInt32(idataCursor)
            let nameBytes = Array(dllName.utf8) + [0]
            buf.replaceSubrange((idataRawOffset + idataCursor)..<(idataRawOffset + idataCursor + nameBytes.count), with: nameBytes)
            idataCursor += nameBytes.count

            let descOffset = idataRawOffset + delayDescTableStart + (index * 32)
            writeU32(1, at: descOffset + 0) // dlattrRva
            writeU32(nameRVA, at: descOffset + 4) // rvaDLLName
        }

        // Data Directories
        if importTableRVA != 0 {
            let importEntryOffset = dataDirOffset + (1 * 8)
            writeU32(importTableRVA, at: importEntryOffset)
            writeU32(UInt32((standardImports.count + 1) * 20), at: importEntryOffset + 4)
        }
        if loadConfigRVA != 0 {
            let loadConfigEntryOffset = dataDirOffset + (10 * 8)
            writeU32(loadConfigRVA, at: loadConfigEntryOffset)
            writeU32(208, at: loadConfigEntryOffset + 4)
        }
        if delayTableRVA != 0 {
            let delayEntryOffset = dataDirOffset + (13 * 8)
            writeU32(delayTableRVA, at: delayEntryOffset)
            writeU32(UInt32((delayImports.count + 1) * 32), at: delayEntryOffset + 4)
        }

        // Section Header: .idata
        let nameBytes = Array(".idata".utf8)
        buf.replaceSubrange(sectionTableOffset..<(sectionTableOffset + nameBytes.count), with: nameBytes)
        writeU32(UInt32(max(idataCursor, 64)), at: sectionTableOffset + 8) // VirtualSize
        writeU32(idataVirtualAddress, at: sectionTableOffset + 12) // VirtualAddress
        writeU32(UInt32(idataRawSize), at: sectionTableOffset + 16) // SizeOfRawData
        writeU32(UInt32(idataRawOffset), at: sectionTableOffset + 20) // PointerToRawData
        writeU32(0x4000_0040, at: sectionTableOffset + 36) // Characteristics

        return buf
    }
}

@Suite("PEIconExtractor Tests")
struct PEIconExtractorTests {
    @Test("PEIconExtractor extracts RT_GROUP_ICON + RT_ICON into a valid multi-entry .ico payload")
    func extractIconFromSyntheticResourceSection() throws {
        let oneByOnePNG = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
            0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
            0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
            0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99,
            0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
            0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82
        ])

        let peOffset = 0x80
        let coffOffset = peOffset + 4
        let optOffset = coffOffset + 20
        let optSize = 240
        let sectionTableOffset = optOffset + optSize
        let rsrcRawOffset = 0x400
        let rsrcRVA: UInt32 = 0x3000

        var rsrc = Data(count: 1024)
        func w16(_ d: inout Data, _ val: UInt16, at off: Int) {
            d[off] = UInt8(val & 0xFF)
            d[off + 1] = UInt8(val >> 8)
        }
        func w32(_ d: inout Data, _ val: UInt32, at off: Int) {
            d[off] = UInt8(val & 0xFF)
            d[off + 1] = UInt8((val >> 8) & 0xFF)
            d[off + 2] = UInt8((val >> 16) & 0xFF)
            d[off + 3] = UInt8((val >> 24) & 0xFF)
        }

        // Layout inside .rsrc:
        // 0x000: Root dir (2 ID entries: type 3 RT_ICON, type 14 RT_GROUP_ICON) = 16 + 16 = 32 bytes
        // 0x020: Type 3 dir (1 ID entry: id 7) = 16 + 8 = 24 bytes
        // 0x038: Type 14 dir (1 ID entry: id 1) = 16 + 8 = 24 bytes
        // 0x050: Icon 7 data entry (16 bytes) -> RVA payload at 0x100
        // 0x060: Group 1 data entry (16 bytes) -> RVA payload at 0x080
        w16(&rsrc, 2, at: 0x000 + 14)
        w32(&rsrc, 3, at: 0x010)
        w32(&rsrc, 0x8000_0020, at: 0x014)
        w32(&rsrc, 14, at: 0x018)
        w32(&rsrc, 0x8000_0038, at: 0x01C)

        w16(&rsrc, 1, at: 0x020 + 14)
        w32(&rsrc, 7, at: 0x030)
        w32(&rsrc, 0x050, at: 0x034)

        w16(&rsrc, 1, at: 0x038 + 14)
        w32(&rsrc, 1, at: 0x048)
        w32(&rsrc, 0x060, at: 0x04C)

        w32(&rsrc, rsrcRVA + 0x100, at: 0x050)
        w32(&rsrc, UInt32(oneByOnePNG.count), at: 0x054)

        // GRPICONDIR (6 + 14 = 20 bytes)
        w16(&rsrc, 0, at: 0x080)
        w16(&rsrc, 1, at: 0x082)
        w16(&rsrc, 1, at: 0x084)
        rsrc[0x086] = 1 // w
        rsrc[0x087] = 1 // h
        w16(&rsrc, 1, at: 0x08A) // planes
        w16(&rsrc, 32, at: 0x08C) // bpp
        w32(&rsrc, UInt32(oneByOnePNG.count), at: 0x08E)
        w16(&rsrc, 7, at: 0x092) // nID

        w32(&rsrc, rsrcRVA + 0x080, at: 0x060)
        w32(&rsrc, 20, at: 0x064)

        rsrc.replaceSubrange(0x100..<(0x100 + oneByOnePNG.count), with: oneByOnePNG)

        var pe = Data(count: rsrcRawOffset + rsrc.count)
        w16(&pe, 0x5A4D, at: 0)
        w32(&pe, UInt32(peOffset), at: 0x3C)
        w32(&pe, 0x0000_4550, at: peOffset)
        w16(&pe, 0x8664, at: coffOffset)
        w16(&pe, 1, at: coffOffset + 2)
        w16(&pe, UInt16(optSize), at: coffOffset + 16)
        w16(&pe, 0x020B, at: optOffset)
        w32(&pe, 16, at: optOffset + 108)
        w32(&pe, rsrcRVA, at: optOffset + 112 + 2 * 8)
        w32(&pe, UInt32(rsrc.count), at: optOffset + 112 + 2 * 8 + 4)

        let secName = Array(".rsrc".utf8)
        pe.replaceSubrange(sectionTableOffset..<(sectionTableOffset + secName.count), with: secName)
        w32(&pe, UInt32(rsrc.count), at: sectionTableOffset + 8)
        w32(&pe, rsrcRVA, at: sectionTableOffset + 12)
        w32(&pe, UInt32(rsrc.count), at: sectionTableOffset + 16)
        w32(&pe, UInt32(rsrcRawOffset), at: sectionTableOffset + 20)
        pe.replaceSubrange(rsrcRawOffset..<(rsrcRawOffset + rsrc.count), with: rsrc)

        let ico = try #require(PEIconExtractor().extractICOData(from: pe))
        #expect(ico.prefix(6) == Data([0x00, 0x00, 0x01, 0x00, 0x01, 0x00]))
        #expect(ico.suffix(oneByOnePNG.count) == oneByOnePNG)
    }
}
