import SwiftUI

/// Evrak şablonları — web: Şablonlar. Şablon ekleme/düzenleme webde kalır;
/// uygulamada şablon proje, vekil ve uzman bilgileriyle doldurulup PDF alınır.
struct TemplatesView: View {
    @Environment(OfficeStore.self) private var store
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}
    /// Başka bir gezinme yığınının içinde (iPhone ana sayfa) açıldığında true.
    var embedded = false
    @State private var search = ""

    private var filtered: [DocTemplate] {
        let locale = Locale(identifier: "tr_TR")
        let query = search.trimmingCharacters(in: .whitespaces).lowercased(with: locale)
        guard !query.isEmpty else { return store.templates }
        return store.templates.filter {
            [$0.title, $0.description].compactMap { $0 }.joined(separator: " ").lowercased(with: locale).contains(query)
        }
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
            TemplateList(templates: filtered) { template in
                TemplateFillView(template: template)
            }
            .overlay {
                if filtered.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("Şablon yok", systemImage: "doc.text",
                                               description: Text("Dilekçe ve taahhütname şablonları web panelinden (Şablonlar) yüklenir."))
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .navigationTitle("Şablonlar")
            .searchable(text: $search, prompt: "Şablon adı")
            .toolbar {
                if !embedded {
                    ToolbarItemGroup {
                        NotificationsButton(action: onShowNotifications)
                        Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                    }
                }
            }
    }
}

private struct TemplateList<Destination: View>: View {
    let templates: [DocTemplate]
    @ViewBuilder let destination: (DocTemplate) -> Destination

    var body: some View {
        List(templates) { template in
            NavigationLink {
                destination(template)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: template.isTaahhutname ? "signature" : "doc.text")
                        .foregroundStyle(Brand.orange)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.title).foregroundStyle(Brand.ink)
                        Text(template.description ?? (template.isTaahhutname ? "Taahhütname" : "Ofis şablonu"))
                            .font(.caption).foregroundStyle(Brand.muted).lineLimit(2)
                    }
                }
                .padding(.vertical, 2)
            }
            .glassRow()
        }
        .brandBackground()
    }
}

/// Uzman kartından açılır: şablon seç → uzman hazır seçili olarak doldur.
struct TemplatePickerView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let professional: Professional

    /// Taahhütname olarak yüklenenler önce.
    private var templates: [DocTemplate] {
        store.templates.filter(\.isTaahhutname) + store.templates.filter { !$0.isTaahhutname }
    }

    var body: some View {
        NavigationStack {
            TemplateList(templates: templates) { template in
                TemplateFillView(template: template, professional: professional)
            }
            .overlay {
                if templates.isEmpty {
                    ContentUnavailableView("Şablon yok", systemImage: "doc.text",
                                           description: Text("Taahhütname şablonunuzu web panelinden (Şablonlar › Taahhütname Yükle) ekleyin."))
                }
            }
            .navigationTitle("Taahhütname — \(professional.name)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 640)
        #endif
    }
}
