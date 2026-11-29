#if os(iOS)
import SwiftUI
import VisionKit
import PDFKit
import UIKit

/// VisionKit belge tarayıcısı: taranan sayfaları tek bir PDF olarak döndürür.
struct DocumentScanner: UIViewControllerRepresentable {
    /// Tarama bitince PDF verisi; iptal veya hatada nil.
    var onFinish: (Data?) -> Void

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: (Data?) -> Void

        init(onFinish: @escaping (Data?) -> Void) {
            self.onFinish = onFinish
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            let pdf = PDFDocument()
            for index in 0..<scan.pageCount {
                let image = Self.compressed(scan.imageOfPage(at: index))
                if let page = PDFPage(image: image) {
                    pdf.insert(page, at: pdf.pageCount)
                }
            }
            onFinish(pdf.pageCount > 0 ? pdf.dataRepresentation() : nil)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onFinish(nil)
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            onFinish(nil)
        }

        /// Sayfayı en fazla 2200 px'e küçültüp JPEG olarak sıkıştırır; çok
        /// sayfalı taramalar 25 MB sınırının çok altında kalır.
        private static func compressed(_ image: UIImage) -> UIImage {
            let maxSide: CGFloat = 2200
            let longest = max(image.size.width, image.size.height)
            let scale = longest > maxSide ? maxSide / longest : 1
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            guard let jpeg = resized.jpegData(compressionQuality: 0.6),
                  let result = UIImage(data: jpeg) else { return resized }
            return result
        }
    }
}
#endif
