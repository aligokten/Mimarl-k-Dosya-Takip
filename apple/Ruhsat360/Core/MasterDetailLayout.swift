import SwiftUI

/// Liste + ayrıntı düzeni.
///
/// iPhone ve iPad'de `NavigationSplitView` (iPhone'da gezinme yığınına dönüşür).
/// Mac'te kenar çubuklu `TabView` içinde ikinci bir `NavigationSplitView`
/// sütun genişliklerini bozuyordu: liste sütunu pencereyi kaplıyor, ayrıntı sağda
/// dar bir şeride sıkışıyordu. Mac'te bu yüzden sınırlı genişlikte liste +
/// kalan alanı dolduran ayrıntıdan oluşan bir `HSplitView` kullanılır.
struct MasterDetailLayout<Master: View, Detail: View>: View {
    var masterMin: CGFloat = 300
    var masterIdeal: CGFloat = 360
    var masterMax: CGFloat = 440
    @ViewBuilder var master: () -> Master
    @ViewBuilder var detail: () -> Detail

    var body: some View {
        #if os(macOS)
        HSplitView {
            NavigationStack {
                master()
            }
            .frame(minWidth: masterMin, idealWidth: masterIdeal, maxWidth: masterMax, maxHeight: .infinity)

            detail()
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
        }
        #else
        NavigationSplitView {
            master()
                .navigationSplitViewColumnWidth(min: masterMin, ideal: masterIdeal, max: masterMax)
        } detail: {
            detail()
        }
        #endif
    }
}

/// Mac'te liste seçimini sistem vurgusu olmadan yönetmek için yardımcılar.
/// Mac'te `List(selection:)` seçili satırın arkasına tam genişlikte turuncu bir
/// zemin çiziyor; kartlar kendi seçili çerçevesini gösterdiği için bu istenmiyor.
enum ListSelection {
    /// iOS'ta verilen bağlamayı, Mac'te hiç seçilmeyen boş bir bağlamayı döndürür.
    static func binding<Value: Hashable>(_ binding: Binding<Value?>) -> Binding<Value?> {
        #if os(macOS)
        return Binding(get: { nil }, set: { _ in })
        #else
        return binding
        #endif
    }
}

extension View {
    /// Mac'te satıra tıklanınca seçimi değiştirir (iOS'ta `List(selection:)` yapar).
    func selectsOnMac(_ action: @escaping () -> Void) -> some View {
        #if os(macOS)
        return self
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
        #else
        return self
        #endif
    }
}
