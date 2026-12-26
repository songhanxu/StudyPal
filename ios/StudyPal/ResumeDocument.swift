import Foundation
import PDFKit
import UniformTypeIdentifiers
import zlib

enum ResumeDocument {
    static let wordType = UTType(filenameExtension: "docx") ?? UTType(importedAs: "org.openxmlformats.wordprocessingml.document")
    static let allowedTypes: [UTType] = [.pdf, wordType, .plainText]
    private static let maxFileBytes = 15 * 1024 * 1024

    enum ImportError: LocalizedError {
        case tooLarge, unsupported, unreadable, lockedPDF, emptyPDF, emptyText

        var errorDescription: String? {
            switch self {
            case .tooLarge: return L("请选择 15 MB 以内的文件。", "Please choose a file under 15 MB.")
            case .unsupported: return L("请选择 PDF、DOCX 或 TXT 文件。", "Please choose a PDF, DOCX, or TXT file.")
            case .unreadable: return L("无法读取此文档。请重新保存文件后再试。", "Could not read this file. Please re-save and try again.")
            case .lockedPDF: return L("PDF 需要密码。请先解锁文件，再重新导入。", "This PDF is password-protected. Please unlock it first.")
            case .emptyPDF: return L("PDF 中没有可提取的文字。扫描件可先转成可复制文字的 PDF，或粘贴正文。", "No extractable text found in this PDF. Try a searchable PDF or paste the text.")
            case .emptyText: return L("文档里没有可导入的文字。", "No text found in this document.")
            }
        }
    }

    static func read(_ url: URL) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        if let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > maxFileBytes {
            throw ImportError.tooLarge
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= maxFileBytes else { throw ImportError.tooLarge }

        let text: String
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let document = PDFDocument(data: data) else { throw ImportError.unreadable }
            guard !document.isLocked else { throw ImportError.lockedPDF }
            text = document.string ?? ""
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.emptyPDF }
        case "docx":
            let xml = try WordArchive(data: data).documentXML()
            let parser = XMLParser(data: xml)
            let reader = WordTextReader()
            parser.delegate = reader
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            guard parser.parse() else { throw ImportError.unreadable }
            text = reader.text
        case "txt":
            let encoding: String.Encoding = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
                ? .utf16 : .utf8
            guard let decoded = String(data: data, encoding: encoding) else { throw ImportError.unreadable }
            text = decoded
        default:
            throw ImportError.unsupported
        }

        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw ImportError.emptyText }
        return clean
    }
}

private final class WordTextReader: NSObject, XMLParserDelegate {
    private(set) var text = ""
    private var readingText = false
    private let namespaces: Set<String> = [
        "http://schemas.openxmlformats.org/wordprocessingml/2006/main",
        "http://purl.oclc.org/ooxml/wordprocessingml/main"
    ]

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard let namespaceURI, namespaces.contains(namespaceURI) else { return }
        switch name {
        case "t": readingText = true
        case "tab": text.append("\t")
        case "br", "cr": text.append("\n")
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if readingText { text.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let namespaceURI, namespaces.contains(namespaceURI) else { return }
        if name == "t" { readingText = false }
        if name == "p" { text.append("\n") }
    }
}

/// Reads only the Word document body from the ZIP container.
private struct WordArchive {
    let data: Data

    func documentXML() throws -> Data {
        let failure = ResumeDocument.ImportError.unreadable
        guard data.count >= 22, let directoryEnd = stride(from: data.count - 22,
                through: max(0, data.count - 22 - 65_535), by: -1).first(where: {
            uint(at: $0, bytes: 4) == 0x06054b50 && $0 + 22 + uint(at: $0 + 20, bytes: 2) == data.count
        }) else { throw failure }

        var offset = uint(at: directoryEnd + 16, bytes: 4)
        let entries = uint(at: directoryEnd + 10, bytes: 2)
        for _ in 0..<entries {
            guard offset <= directoryEnd - 46, uint(at: offset, bytes: 4) == 0x02014b50 else { throw failure }
            let nameLength = uint(at: offset + 28, bytes: 2)
            let nameStart = offset + 46
            let nameEnd = nameStart + nameLength
            guard nameEnd <= directoryEnd else { throw failure }
            if data[nameStart..<nameEnd].elementsEqual("word/document.xml".utf8) {
                return try extract(entry: offset)
            }
            offset = nameEnd + uint(at: offset + 30, bytes: 2) + uint(at: offset + 32, bytes: 2)
        }
        throw failure
    }

    private func extract(entry: Int) throws -> Data {
        let failure = ResumeDocument.ImportError.unreadable
        let flags = uint(at: entry + 8, bytes: 2)
        let method = uint(at: entry + 10, bytes: 2)
        let compressedSize = uint(at: entry + 20, bytes: 4)
        let size = uint(at: entry + 24, bytes: 4)
        let header = uint(at: entry + 42, bytes: 4)
        guard flags & 1 == 0, (1...(4 * 1024 * 1024)).contains(size),
              header <= data.count - 30, uint(at: header, bytes: 4) == 0x04034b50 else { throw failure }

        let start = header + 30 + uint(at: header + 26, bytes: 2) + uint(at: header + 28, bytes: 2)
        guard start <= data.count, compressedSize > 0, compressedSize <= data.count - start else { throw failure }
        let payload = data.subdata(in: start..<(start + compressedSize))

        if method == 0, payload.count == size { return payload }
        guard method == 8 else { throw failure }
        var output = Data(count: size)
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw failure
        }
        defer { inflateEnd(&stream) }
        let status = payload.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(compressedSize)
                stream.next_out = destination.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(size)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == size else { throw failure }
        return output
    }

    private func uint(at offset: Int, bytes: Int) -> Int {
        (0..<bytes).reduce(0) { $0 | Int(data[offset + $1]) << ($1 * 8) }
    }
}
