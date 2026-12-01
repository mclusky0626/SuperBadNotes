//
//  ZipReader.swift
//  BadNotes
//
//  공유받은 .badnotes zip을 푸는 작은 zip 리더 (저장 방식: 그대로 / deflate).
//  iOS에는 zip 풀기 공개 API가 없어서 직접 읽음. 폴더 밖으로 나가는 경로는 거부.
//

import Compression
import Foundation

nonisolated enum ZipReader {
    enum ZipError: LocalizedError {
        case notZip
        case corrupt(String)
        case unsupported(String)
        case unsafePath(String)

        var errorDescription: String? {
            switch self {
            case .notZip: "zip 파일이 아님"
            case .corrupt(let why): "zip 파일이 손상됨 (\(why))"
            case .unsupported(let what): "지원하지 않는 zip (\(what))"
            case .unsafePath(let path): "안전하지 않은 경로: \(path)"
            }
        }
    }

    /// data(zip)를 directory 아래에 풂
    static func extract(_ data: Data, to directory: URL) throws {
        let n = data.count
        guard n >= 22 else { throw ZipError.notZip }
        func u16(_ o: Int) -> Int { Int(data[data.startIndex + o]) | Int(data[data.startIndex + o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func slice(_ o: Int, _ length: Int) -> Data { data.subdata(in: data.startIndex + o ..< data.startIndex + o + length) }

        // 끝에서 '중앙 디렉터리 끝' 표시를 찾음 (뒤에 주석이 최대 64KB)
        var end = -1
        var i = n - 22
        while i >= max(0, n - 22 - 65_535) {
            if u32(i) == 0x0605_4b50 { end = i; break }
            i -= 1
        }
        guard end >= 0 else { throw ZipError.notZip }
        let count = u16(end + 10)
        var offset = u32(end + 16)
        guard count != 0xFFFF, offset != 0xFFFF_FFFF else { throw ZipError.unsupported("zip64") }

        let fm = FileManager.default
        let base = directory.standardizedFileURL
        for _ in 0..<count {
            guard offset + 46 <= n, u32(offset) == 0x0201_4b50 else { throw ZipError.corrupt("목록") }
            let flags = u16(offset + 8)
            let method = u16(offset + 10)
            let compressed = u32(offset + 20)
            let size = u32(offset + 24)
            let nameLength = u16(offset + 28), extraLength = u16(offset + 30), commentLength = u16(offset + 32)
            let local = u32(offset + 42)
            guard offset + 46 + nameLength <= n else { throw ZipError.corrupt("이름") }
            let name = String(decoding: slice(offset + 46, nameLength), as: UTF8.self)
            offset += 46 + nameLength + extraLength + commentLength

            let parts = name.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
            if parts.isEmpty || parts.first == "__MACOSX" { continue }
            guard !name.hasPrefix("/"), !parts.contains("..") else { throw ZipError.unsafePath(name) }
            let target = parts.reduce(base) { $0.appendingPathComponent($1) }.standardizedFileURL
            guard target.path.hasPrefix(base.path + "/") else { throw ZipError.unsafePath(name) }
            if name.hasSuffix("/") {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard flags & 1 == 0 else { throw ZipError.unsupported("암호") }
            guard local + 30 <= n, u32(local) == 0x0403_4b50 else { throw ZipError.corrupt("항목") }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + compressed <= n else { throw ZipError.corrupt("길이") }
            let raw = slice(start, compressed)
            let content: Data
            switch method {
            case 0: content = raw
            case 8: content = try inflate(raw, size: size)
            default: throw ZipError.unsupported("압축 방식 \(method)")
            }
            guard content.count == size else { throw ZipError.corrupt(name) }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: target)
        }
    }

    private static func inflate(_ raw: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        guard !raw.isEmpty else { throw ZipError.corrupt("빈 항목") }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { destination in
            raw.withUnsafeBytes { source in
                // COMPRESSION_ZLIB = 헤더 없는 deflate (zip이 쓰는 그대로)
                compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, size,
                                          source.bindMemory(to: UInt8.self).baseAddress!, raw.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ZipError.corrupt("압축 풀기") }
        return output
    }
}
