import SwiftUI
#if os(iOS)
import SafariServices
#endif

/// Mevzuat ve imar planı notları — web'de yöneticinin Drive'a yüklediği PDF'ler.
/// Yükleme ve silme webde kalır; burada liste ve görüntüleme var.
struct MevzuatView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.openURL) private var openURL
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}
    var embedded = false

    @State private var kind: MevzuatDoc.Kind = .mevzuat
    @State private var search = ""
    @State private var opened: OpenedDoc?

    struct OpenedDoc: Identifiable { let id = UUID(); let url: URL }

    private var filtered: [MevzuatDoc] {
        let locale = Locale(identifier: "tr_TR")
        let query = search.trimmingCharacters(in: .whitespaces).lowercased(with: locale)
        return store.mevzuat.filter { doc in
            guard doc.kind == kind else { return false }
            guard !query.isEmpty else { return true }
            return [doc.title, doc.category].compactMap { $0 }.joined(separator: " ").lowercased(with: locale).contains(query)
        }
    }

    /// Kategoriye göre gruplanmış (kategorisizler en sonda).
    private var groups: [(String, [MevzuatDoc])] {
        let grouped = Dictionary(grouping: filtered) { $0.category ?? "" }
        return grouped.keys.sorted { a, b in
            if a.isEmpty { return false }
            if b.isEmpty { return true }
            return a.localizedCompare(b) == .orderedAscending
        }.map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
            List {
                Picker("Tür", selection: $kind) {
                    Text("Mevzuat").tag(MevzuatDoc.Kind.mevzuat)
                    Text("İmar Plan Notları").tag(MevzuatDoc.Kind.planNotu)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                ForEach(groups, id: \.0) { category, docs in
                    Section(category.isEmpty ? "Diğer" : category) {
                        ForEach(docs) { doc in
                            Button { open(doc) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "doc.richtext").foregroundStyle(Brand.orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(doc.title).foregroundStyle(Brand.ink)
                                        if let byName = doc.byName {
                                            Text(byName).font(.caption).foregroundStyle(Brand.muted)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right.square").foregroundStyle(Brand.muted)
                                }
                            }
                            .disabled(doc.openURL == nil)
                            .glassRow()
                        }
                    }
                }
            }
            .brandBackground()
            .overlay {
                if filtered.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView(
                            kind == .mevzuat ? "Mevzuat yok" : "Plan notu yok",
                            systemImage: "books.vertical",
                            description: Text("Belgeler web panelinden (Mevzuat sayfası) yüklenir.")
                        )
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .navigationTitle("Mevzuat")
            .searchable(text: $search, prompt: "Başlık veya kategori")
            .toolbar {
                if !embedded {
                    ToolbarItemGroup {
                        NotificationsButton(action: onShowNotifications)
                        Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                    }
                }
            }
            #if os(iOS)
            .sheet(item: $opened) { item in
                SafariView(url: item.url).ignoresSafeArea()
            }
            #endif
    }

    private func open(_ doc: MevzuatDoc) {
        guard let url = doc.openURL else { return }
        #if os(iOS)
        opened = OpenedDoc(url: url)
        #else
        openURL(url)
        #endif
    }
}

#if os(iOS)
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(Brand.orange)
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif
