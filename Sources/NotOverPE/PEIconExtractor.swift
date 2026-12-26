import Foundation

/// Extracts the primary multi-resolution Windows `.ico` resource (`RT_GROUP_ICON` / `RT_ICON`)
/// directly from a PE32 or PE32+ executable's `.rsrc` section.
public struct PEIconExtractor: Sendable {
    private static let rtIcon: UInt32 = 3
    private static let rtGroupIcon: UInt32 = 14
    private static let resourceDataDirIndex = 2

    private struct SectionRange {
        let virtualAddress: UInt32
        let virtualSize: UInt32
        let rawSize: UInt32
        let rawOffset: UInt32
    }

    private struct GroupIconEntry {
        let width: UInt8
        let height: UInt8
        let colorCount: UInt8
        let reserved: UInt8
        let planes: UInt16
        let bitCount: UInt16
        let bytesInRes: UInt32
        let iconId: UInt16
    }

    public init() {}

    /// Extracts an `.ico`-formatted `Data` blob from the PE executable at `executableURL`, if present.
    public func extractICOData(from executableURL: URL) -> Data? {
        guard let data = try? Data(contentsOf: executableURL.standardizedFileURL, options: [.mappedIfSafe]) else {
            return nil
        }
        return extractICOData(from: data)
    }

    /// Extracts an `.ico`-formatted `Data` blob from raw PE binary `Data`, if present.
    public func extractICOData(from data: Data) -> Data? {
        guard data.count >= 0x40 else { return nil }
        guard readUInt16LE(data, at: 0) == 0x5A4D else { return nil }

        guard let lfanew = readUInt32LE(data, at: 0x3C) else { return nil }
        let peOffset = Int(lfanew)
        guard peOffset >= 2, peOffset + 24 <= data.count else { return nil }
        guard readUInt32LE(data, at: peOffset) == 0x00004550 else { return nil }

        let coffOffset = peOffset + 4
        guard let numberOfSections = readUInt16LE(data, at: coffOffset + 2),
              let sizeOfOptionalHeader = readUInt16LE(data, at: coffOffset + 16) else {
            return nil
        }

        let optionalOffset = coffOffset + 20
        guard sizeOfOptionalHeader >= 96,
              optionalOffset + Int(sizeOfOptionalHeader) <= data.count,
              let magic = readUInt16LE(data, at: optionalOffset) else {
            return nil
        }

        let isPE32Plus: Bool
        switch magic {
        case 0x010B: isPE32Plus = false
        case 0x020B: isPE32Plus = true
        default: return nil
        }

        let numRvaOffset = optionalOffset + (isPE32Plus ? 108 : 92)
        let dataDirBase = optionalOffset + (isPE32Plus ? 112 : 96)
        guard let numDataDirs = readUInt32LE(data, at: numRvaOffset),
              Int(numDataDirs) > Self.resourceDataDirIndex else {
            return nil
        }

        let rsrcDirEntryOffset = dataDirBase + Self.resourceDataDirIndex * 8
        guard let rsrcRVA = readUInt32LE(data, at: rsrcDirEntryOffset),
              let rsrcSize = readUInt32LE(data, at: rsrcDirEntryOffset + 4),
              rsrcRVA != 0,
              rsrcSize >= 16 else {
            return nil
        }

        let sectionTableOffset = optionalOffset + Int(sizeOfOptionalHeader)
        guard sectionTableOffset + Int(numberOfSections) * 40 <= data.count else {
            return nil
        }

        var sections: [SectionRange] = []
        sections.reserveCapacity(Int(numberOfSections))
        for i in 0..<Int(numberOfSections) {
            let entryOffset = sectionTableOffset + i * 40
            guard let virtualSize = readUInt32LE(data, at: entryOffset + 8),
                  let virtualAddress = readUInt32LE(data, at: entryOffset + 12),
                  let rawSize = readUInt32LE(data, at: entryOffset + 16),
                  let rawOffset = readUInt32LE(data, at: entryOffset + 20) else {
                continue
            }
            sections.append(SectionRange(
                virtualAddress: virtualAddress,
                virtualSize: virtualSize,
                rawSize: rawSize,
                rawOffset: rawOffset
            ))
        }

        guard let rsrcBaseOffset = rvaToFileOffset(rsrcRVA, sections: sections, fileSize: data.count) else {
            return nil
        }

        let rootEntries = readDirectoryEntries(data, rsrcBase: rsrcBaseOffset, dirRelOffset: 0)
        guard let groupTypeEntry = rootEntries.first(where: { !$0.isNamed && $0.id == Self.rtGroupIcon && $0.isSubdir }),
              let iconTypeEntry = rootEntries.first(where: { !$0.isNamed && $0.id == Self.rtIcon && $0.isSubdir }) else {
            return nil
        }

        // Collect all RT_ICON leaf payloads keyed by numeric icon ID.
        var iconPayloads: [UInt16: Data] = [:]
        let iconNameEntries = readDirectoryEntries(data, rsrcBase: rsrcBaseOffset, dirRelOffset: Int(iconTypeEntry.childOffset))
        for nameEntry in iconNameEntries where !nameEntry.isNamed && nameEntry.id <= UInt32(UInt16.max) {
            let iconId = UInt16(nameEntry.id)
            if let blob = readFirstLanguageData(
                data,
                rsrcBase: rsrcBaseOffset,
                nameOrLangRelOffset: Int(nameEntry.childOffset),
                isSubdir: nameEntry.isSubdir,
                sections: sections
            ) {
                iconPayloads[iconId] = blob
            }
        }
        guard !iconPayloads.isEmpty else { return nil }

        // Read the primary RT_GROUP_ICON directory entry (first entry in PE convention).
        let groupNameEntries = readDirectoryEntries(data, rsrcBase: rsrcBaseOffset, dirRelOffset: Int(groupTypeEntry.childOffset))
        for groupEntry in groupNameEntries {
            guard let groupData = readFirstLanguageData(
                data,
                rsrcBase: rsrcBaseOffset,
                nameOrLangRelOffset: Int(groupEntry.childOffset),
                isSubdir: groupEntry.isSubdir,
                sections: sections
            ) else {
                continue
            }
            if let icoData = buildICO(fromGroupData: groupData, iconPayloads: iconPayloads) {
                return icoData
            }
        }

        return nil
    }

    // MARK: - Resource Directory Traversal

    private struct DirEntry {
        let isNamed: Bool
        let id: UInt32
        let isSubdir: Bool
        let childOffset: UInt32
    }

    private func readDirectoryEntries(_ data: Data, rsrcBase: Int, dirRelOffset: Int) -> [DirEntry] {
        let headerOffset = rsrcBase + dirRelOffset
        guard headerOffset >= rsrcBase, headerOffset + 16 <= data.count,
              let namedCount = readUInt16LE(data, at: headerOffset + 12),
              let idCount = readUInt16LE(data, at: headerOffset + 14) else {
            return []
        }

        let total = min(512, Int(namedCount) + Int(idCount))
        var entries: [DirEntry] = []
        entries.reserveCapacity(total)

        for index in 0..<total {
            let entryOffset = headerOffset + 16 + index * 8
            guard entryOffset + 8 <= data.count,
                  let nameOrId = readUInt32LE(data, at: entryOffset),
                  let offsetToData = readUInt32LE(data, at: entryOffset + 4) else {
                break
            }
            entries.append(DirEntry(
                isNamed: (nameOrId & 0x8000_0000) != 0,
                id: nameOrId & 0x7FFF_FFFF,
                isSubdir: (offsetToData & 0x8000_0000) != 0,
                childOffset: offsetToData & 0x7FFF_FFFF
            ))
        }
        return entries
    }

    private func readFirstLanguageData(
        _ data: Data,
        rsrcBase: Int,
        nameOrLangRelOffset: Int,
        isSubdir: Bool,
        sections: [SectionRange]
    ) -> Data? {
        let dataEntryRelOffset: Int
        if isSubdir {
            let langEntries = readDirectoryEntries(data, rsrcBase: rsrcBase, dirRelOffset: nameOrLangRelOffset)
            guard let firstLang = langEntries.first(where: { !$0.isSubdir }) else {
                return nil
            }
            dataEntryRelOffset = Int(firstLang.childOffset)
        } else {
            dataEntryRelOffset = nameOrLangRelOffset
        }

        let dataEntryOffset = rsrcBase + dataEntryRelOffset
        guard dataEntryOffset >= rsrcBase,
              dataEntryOffset + 16 <= data.count,
              let payloadRVA = readUInt32LE(data, at: dataEntryOffset),
              let payloadSize = readUInt32LE(data, at: dataEntryOffset + 4),
              payloadSize > 0,
              payloadSize <= 32 * 1024 * 1024,
              let fileOffset = rvaToFileOffset(payloadRVA, sections: sections, fileSize: data.count),
              fileOffset + Int(payloadSize) <= data.count else {
            return nil
        }

        let start = data.startIndex + fileOffset
        let end = start + Int(payloadSize)
        return Data(data[start..<end])
    }

    private func buildICO(fromGroupData groupData: Data, iconPayloads: [UInt16: Data]) -> Data? {
        guard groupData.count >= 6,
              readUInt16LE(groupData, at: 0) == 0,
              readUInt16LE(groupData, at: 2) == 1,
              let rawCount = readUInt16LE(groupData, at: 4),
              rawCount > 0 else {
            return nil
        }

        var entries: [(meta: GroupIconEntry, payload: Data)] = []
        let count = min(Int(rawCount), 64)
        for index in 0..<count {
            let offset = 6 + index * 14
            guard offset + 14 <= groupData.count,
                  let planes = readUInt16LE(groupData, at: offset + 4),
                  let bitCount = readUInt16LE(groupData, at: offset + 6),
                  let declaredSize = readUInt32LE(groupData, at: offset + 8),
                  let iconId = readUInt16LE(groupData, at: offset + 12),
                  let payload = iconPayloads[iconId],
                  !payload.isEmpty else {
                continue
            }
            let meta = GroupIconEntry(
                width: groupData[groupData.startIndex + offset],
                height: groupData[groupData.startIndex + offset + 1],
                colorCount: groupData[groupData.startIndex + offset + 2],
                reserved: groupData[groupData.startIndex + offset + 3],
                planes: planes,
                bitCount: bitCount,
                bytesInRes: declaredSize == 0 ? UInt32(payload.count) : min(declaredSize, UInt32(payload.count)),
                iconId: iconId
            )
            entries.append((meta, payload))
        }

        guard !entries.isEmpty else { return nil }

        var ico = Data()
        appendUInt16LE(&ico, 0)
        appendUInt16LE(&ico, 1)
        appendUInt16LE(&ico, UInt16(entries.count))

        var currentOffset = UInt32(6 + entries.count * 16)
        for item in entries {
            ico.append(item.meta.width)
            ico.append(item.meta.height)
            ico.append(item.meta.colorCount)
            ico.append(item.meta.reserved)
            appendUInt16LE(&ico, item.meta.planes)
            appendUInt16LE(&ico, item.meta.bitCount)
            appendUInt32LE(&ico, UInt32(item.payload.count))
            appendUInt32LE(&ico, currentOffset)
            currentOffset += UInt32(item.payload.count)
        }

        for item in entries {
            ico.append(item.payload)
        }
        return ico
    }

    // MARK: - PE Helpers

    private func rvaToFileOffset(_ rva: UInt32, sections: [SectionRange], fileSize: Int) -> Int? {
        for section in sections {
            let span = max(section.virtualSize, section.rawSize)
            guard span > 0 else { continue }
            let start = section.virtualAddress
            let end = start &+ span
            if rva >= start && rva < end {
                let delta = rva - start
                guard delta < section.rawSize else { return nil }
                let fileOffset = Int(section.rawOffset) + Int(delta)
                return fileOffset < fileSize ? fileOffset : nil
            }
        }
        return nil
    }

    private func readUInt16LE(_ data: Data, at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let idx = data.startIndex + offset
        return UInt16(data[idx]) | (UInt16(data[idx + 1]) << 8)
    }

    private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let idx = data.startIndex + offset
        return UInt32(data[idx])
            | (UInt32(data[idx + 1]) << 8)
            | (UInt32(data[idx + 2]) << 16)
            | (UInt32(data[idx + 3]) << 24)
    }

    private func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
