import Foundation
import UniformTypeIdentifiers

/// Projeye eklenebilen evrak türleri: PDF, görsel ve CAD çizimleri (DWG/DXF).
/// Sunucu tarafı karşılığı: functions/index.js `isAllowedDocumentType`
/// ve webapp/storage.rules `isAllowedDocument`.
enum DocumentFileTypes {
    struct Kind {
        let fileExtension: String
        let contentType: String
    }

    /// CAD uzantıları ve sunucunun kabul ettiği içerik türleri.
    private static let cadContentTypes = [
        "dwg": "application/acad",
        "dxf": "application/dxf",
    ]

    /// DWG/DXF için sistemde kayıtlı tür (AutoCAD vb. yüklüyse onunki,
    /// değilse Info.plist'teki içe aktarılmış tanım).
    private static func cadType(_ ext: String, imported identifier: String) -> UTType {
        UTType(filenameExtension: ext, conformingTo: .data) ?? UTType(importedAs: identifier, conformingTo: .data)
    }

    static var dwg: UTType { cadType("dwg", imported: "com.autodesk.dwg") }
    static var dxf: UTType { cadType("dxf", imported: "com.autodesk.dxf") }

    /// Dosya seçicide seçilebilen türler.
    static var allowed: [UTType] { [.pdf, .image, dwg, dxf] + officeTypes }

    /// Word, Excel ve ZIP (sunucu ve Storage kuralları da kabul eder).
    private static let officeContentTypes = [
        "doc": "application/msword",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls": "application/vnd.ms-excel",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "zip": "application/zip",
    ]

    private static var officeTypes: [UTType] {
        officeContentTypes.keys.compactMap { UTType(filenameExtension: $0) }
    }

    static func isCAD(extension ext: String) -> Bool {
        cadContentTypes[ext.lowercased()] != nil
    }

    /// Seçilen dosyanın yükleme türü; izin verilmeyen türde nil.
    static func kind(of url: URL) -> Kind? {
        let ext = url.pathExtension.lowercased()
        if let cad = cadContentTypes[ext] {
            return Kind(fileExtension: ext, contentType: cad)
        }
        if let office = officeContentTypes[ext] {
            return Kind(fileExtension: ext, contentType: office)
        }
        let type = UTType(filenameExtension: ext) ?? .data
        if type.conforms(to: .pdf) {
            return Kind(fileExtension: "pdf", contentType: "application/pdf")
        }
        if type.conforms(to: .image) {
            return Kind(fileExtension: ext.isEmpty ? "jpg" : ext, contentType: type.preferredMIMEType ?? "image/jpeg")
        }
        return nil
    }
}
