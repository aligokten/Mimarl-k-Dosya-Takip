import SwiftUI

/// Ruhsat360 marka renkleri.
enum Brand {
    /// Ruhsat Turuncusu #FF6A00
    static let orange = Color(red: 1.0, green: 106 / 255, blue: 0)
    /// Derin Antrasit #121217
    static let anthracite = Color(red: 18 / 255, green: 18 / 255, blue: 23 / 255)
    /// Kırık Beyaz #F5F5F2
    static let offWhite = Color(red: 245 / 255, green: 245 / 255, blue: 242 / 255)
}

/// "Ruhsat360" yazısı; "360" turuncu.
struct BrandHeader: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("Ruhsat\(Text("360").foregroundStyle(Brand.orange))")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text("mimarlık ofisi dosya takip")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
