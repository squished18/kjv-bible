import Foundation

/// Reads the audio zips, which tools/package_audio.py writes with every entry stored uncompressed
/// (MP3s don't compress). iOS has no public zip API, and this format needs only the local headers.
enum StoredZip {
    struct Error: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Calls `write(name, bytes)` for each file in the zip at `url`, in order.
    static func extract(_ url: URL, _ write: (String, Data) throws -> Void) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        var offset = 0
        func u16(_ at: Int) -> Int { Int(data[data.startIndex + at]) | Int(data[data.startIndex + at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }

        while offset + 30 <= data.count {
            let signature = u32(offset)
            if signature == 0x0201_4B50 || signature == 0x0605_4B50 { return }  // central directory: done
            guard signature == 0x0403_4B50 else { throw Error(message: "the audio file is not a valid zip") }
            let flags = u16(offset + 6), method = u16(offset + 8)
            let size = u32(offset + 18), nameLength = u16(offset + 26), extraLength = u16(offset + 28)
            guard method == 0, flags & 0x08 == 0 else {
                throw Error(message: "the audio zip uses compression this app can't read")
            }
            let nameStart = offset + 30, dataStart = nameStart + nameLength + extraLength
            guard dataStart + size <= data.count,
                  let name = String(data: data.subdata(in: nameStart..<(nameStart + nameLength)), encoding: .utf8)
            else { throw Error(message: "the audio zip is truncated") }
            try write(name, data.subdata(in: dataStart..<(dataStart + size)))
            offset = dataStart + size
        }
    }
}
