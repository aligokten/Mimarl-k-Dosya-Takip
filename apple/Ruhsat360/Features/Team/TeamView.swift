import SwiftUI
import UniformTypeIdentifiers
import QuickLook
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Ekip ve izin (web: Profilim → İzinlerim, Ekip). Herkes kendi izin
/// bakiyesini ve taleplerini görür; yönetici ayrıca onay bekleyen talepleri,
/// ekibi ve davetleri yönetir.
struct TeamView: View {
    @Environment(OfficeStore.self) private var store
    @Environment(SessionStore.self) private var session
    var onShowAccount: () -> Void = {}
    var onShowNotifications: () -> Void = {}
    /// iPhone ana sayfasındaki Araçlar kartından açıldığında true.
    var embedded = false

    @State private var showLeaveForm = false
    @State private var showInvite = false
    @State private var decision: (request: LeaveRequest, approve: Bool)?
    @State private var decisionNote = ""
    @State private var quotaMember: OfficeMember?
    @State private var quotaText = ""
    @State private var memberToRemove: OfficeMember?
    @State private var errorMessage: String?
    @State private var reportPreview: URL?

    private var myUid: String { session.member?.uid ?? "" }
    private var myQuota: Int { session.member?.annualLeaveQuota.flatMap { $0 > 0 ? $0 : nil } ?? LeaveRequest.defaultAnnualDays }
    private var myRequests: [LeaveRequest] { store.leaveRequests.filter { $0.memberUid == myUid } }
    private var pending: [LeaveRequest] { store.leaveRequests.filter { $0.status == .pending && $0.memberUid != myUid } }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
            List {
                myLeaveSection
                if store.isAdmin {
                    approvalsSection
                    membersSection
                    invitesSection
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Brand.red) }.glassRow()
                }
            }
            .brandBackground()
            .navigationTitle(store.isAdmin ? "Ekip ve İzin" : "İzinlerim")
            .toolbar {
                if !embedded {
                    ToolbarItemGroup {
                        NotificationsButton(action: onShowNotifications)
                        Button("Hesap", systemImage: "person.crop.circle", action: onShowAccount)
                    }
                }
            }
            .sheet(isPresented: $showLeaveForm) { LeaveRequestForm() }
            .sheet(isPresented: $showInvite) { InviteForm() }
            .alert(
                decision?.approve == true ? "İzni onayla" : "İzni reddet",
                isPresented: Binding(get: { decision != nil }, set: { if !$0 { decision = nil } })
            ) {
                TextField("Not (isteğe bağlı)", text: $decisionNote)
                Button("Vazgeç", role: .cancel) { decision = nil }
                Button(decision?.approve == true ? "Onayla" : "Reddet", role: decision?.approve == true ? nil : .destructive) {
                    if let decision {
                        let note = decisionNote
                        let name = session.member?.displayName ?? "Yönetici"
                        run { try await store.decideLeaveRequest(decision.request, approve: decision.approve, note: note, deciderName: name) }
                    }
                    decision = nil
                }
            } message: {
                if let request = decision?.request {
                    Text("\(request.memberName) · \(request.kind.label) · \(request.startDate) – \(request.endDate) (\(request.days) gün)")
                }
            }
            .alert("Yıllık izin hakkı", isPresented: Binding(get: { quotaMember != nil }, set: { if !$0 { quotaMember = nil } })) {
                TextField("Gün", text: $quotaText)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                Button("Vazgeç", role: .cancel) { quotaMember = nil }
                Button("Kaydet") {
                    if let member = quotaMember, let quota = Int(quotaText), quota > 0, quota <= 365 {
                        run { try await store.setLeaveQuota(memberId: member.id, quota: quota) }
                    }
                    quotaMember = nil
                }
            } message: {
                if let member = quotaMember { Text("\(member.displayName) için yıllık izin günü") }
            }
            .confirmationDialog(
                "Üyeyi çıkar",
                isPresented: Binding(get: { memberToRemove != nil }, set: { if !$0 { memberToRemove = nil } }),
                titleVisibility: .visible,
                presenting: memberToRemove
            ) { member in
                Button("\(member.displayName) ofisten çıkarılsın", role: .destructive) {
                    run { try await store.removeMember(member.id) }
                }
            } message: { _ in
                Text("Kişi ofise erişimini kaybeder; projelerdeki kayıtları kalır.")
            }
            .quickLookPreview($reportPreview)
    }

    // MARK: - Bölümler

    private var myLeaveSection: some View {
        let balance = store.leaveBalance(memberUid: myUid, quota: myQuota)
        return Section {
            HStack(spacing: 16) {
                BalanceTile(value: balance.remaining, label: "Kalan gün", tint: balance.remaining <= 3 ? Brand.amber : Brand.emerald)
                BalanceTile(value: balance.used, label: "Kullanılan", tint: Brand.orange)
                BalanceTile(value: myQuota, label: "Yıllık hak", tint: Brand.blue)
            }
            .padding(.vertical, 4)
            Button("İzin Talebi Oluştur", systemImage: "calendar.badge.plus") { showLeaveForm = true }
            ForEach(myRequests) { request in
                LeaveRow(request: request, showName: false, onOpenReport: openReport)
                    .swipeActions {
                        if request.status == .pending {
                            Button("Sil", systemImage: "trash", role: .destructive) {
                                run { try await store.deleteLeaveRequest(request) }
                            }
                        }
                    }
            }
        } header: {
            Text("İzinlerim · \(String(Calendar.current.component(.year, from: Date())))")
        }
        .glassRow()
    }

    @ViewBuilder
    private var approvalsSection: some View {
        Section("Onay Bekleyen İzinler") {
            if pending.isEmpty {
                Text("Bekleyen talep yok.").foregroundStyle(Brand.muted)
            }
            ForEach(pending) { request in
                VStack(alignment: .leading, spacing: 8) {
                    LeaveRow(request: request, showName: true, onOpenReport: openReport)
                    HStack {
                        Button("Reddet", systemImage: "xmark") { decisionNote = ""; decision = (request, false) }
                            .tint(Brand.red)
                        Spacer()
                        Button("Onayla", systemImage: "checkmark") { decisionNote = ""; decision = (request, true) }
                            .tint(Brand.emerald)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .glassRow()
    }

    @ViewBuilder
    private var membersSection: some View {
        Section {
            ForEach(store.members) { member in
                let balance = store.leaveBalance(memberUid: member.id, quota: member.annualLeaveQuota)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.displayName).foregroundStyle(Brand.ink)
                        Text([member.title, member.email].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Brand.muted).lineLimit(1)
                        Text("İzin: \(balance.remaining)/\(member.annualLeaveQuota) gün kaldı")
                            .font(.caption2).foregroundStyle(Brand.muted)
                    }
                    Spacer()
                    if member.id == myUid || member.id == session.office?.ownerUid {
                        Pill(text: memberRoleLabel(member.role), color: Brand.blue)
                    } else {
                        Menu {
                            Picker("Rol", selection: Binding(
                                get: { member.role == "EMPLOYEE" ? "STAFF" : member.role },
                                set: { role in run { try await store.setRole(memberId: member.id, role: role) } }
                            )) {
                                Text("Yönetici").tag("ADMIN")
                                Text("Çalışan").tag("STAFF")
                                Text("Stajyer").tag("STAJYER")
                            }
                            Button("İzin Hakkı", systemImage: "calendar") {
                                quotaText = String(member.annualLeaveQuota)
                                quotaMember = member
                            }
                            Divider()
                            Button("Ofisten Çıkar", systemImage: "person.badge.minus", role: .destructive) { memberToRemove = member }
                        } label: {
                            Pill(text: memberRoleLabel(member.role), color: Brand.orange, systemImage: "chevron.down")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
        } header: {
            Text("Ekip (\(store.members.count)/\(session.office?.maxMembers ?? 10))")
        }
        .glassRow()
    }

    @ViewBuilder
    private var invitesSection: some View {
        Section {
            Button("Çalışan Davet Et", systemImage: "person.badge.plus") { showInvite = true }
            ForEach(store.invites) { invite in
                VStack(alignment: .leading, spacing: 2) {
                    Text(invite.displayName ?? invite.email).foregroundStyle(Brand.ink)
                    Text("\(invite.email) · \(memberRoleLabel(invite.role)) · bekliyor")
                        .font(.caption).foregroundStyle(Brand.muted)
                }
                .swipeActions {
                    Button("Sil", systemImage: "trash", role: .destructive) {
                        run { try await store.deleteInvite(invite) }
                    }
                }
                .contextMenu {
                    Button("Daveti Sil", systemImage: "trash", role: .destructive) {
                        run { try await store.deleteInvite(invite) }
                    }
                }
            }
        } header: {
            Text("Davetler")
        } footer: {
            Text("Geçici şifre davet anında bir kez gösterilir; kaybolursa daveti silip yeniden oluşturun.")
        }
        .glassRow()
    }

    // MARK: - Yardımcılar

    private func run(_ operation: @escaping () async throws -> Void) {
        Task {
            do {
                try await operation()
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openReport(_ request: LeaveRequest) {
        if let path = request.reportStoragePath {
            Task {
                do {
                    let remote = try await store.downloadURL(storagePath: path)
                    let (data, _) = try await URLSession.shared.data(from: remote)
                    let file = FileManager.default.temporaryDirectory
                        .appendingPathComponent("rapor-\(request.id).\((path as NSString).pathExtension)")
                    try data.write(to: file)
                    reportPreview = file
                } catch {
                    errorMessage = "Rapor açılamadı: \(error.localizedDescription)"
                }
            }
        } else if let link = request.reportFileUrl, let url = URL(string: link) {
            #if canImport(UIKit)
            UIApplication.shared.open(url)
            #elseif canImport(AppKit)
            NSWorkspace.shared.open(url)
            #endif
        }
    }
}

private struct BalanceTile: View {
    let value: Int
    let label: String
    let tint: Color

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.brand(.title2, weight: .heavy).monospacedDigit()).foregroundStyle(tint)
            Text(label).font(.brand(.caption)).foregroundStyle(Brand.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct LeaveRow: View {
    let request: LeaveRequest
    let showName: Bool
    let onOpenReport: (LeaveRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(showName ? request.memberName : request.kind.label)
                    .font(.brand(.subheadline, weight: .semibold)).foregroundStyle(Brand.ink)
                Spacer()
                Pill(text: request.status.label, color: request.status.color)
            }
            Text("\(showName ? request.kind.label + " · " : "")\(DateText.day(request.startDate) ?? request.startDate) – \(DateText.day(request.endDate) ?? request.endDate) · \(request.days) gün")
                .font(.brand(.caption)).foregroundStyle(Brand.muted)
            if let reason = request.reason { Text(reason).font(.brand(.caption)).foregroundStyle(Brand.ink) }
            if request.kind == .report {
                let details = [request.reportDiagnosis, request.reportHospital, request.reportDoctor].compactMap { $0 }
                if !details.isEmpty {
                    Text(details.joined(separator: " · ")).font(.brand(.caption)).foregroundStyle(Brand.ink)
                }
                if request.reportStoragePath != nil || request.reportFileUrl != nil {
                    Button("Raporu Aç", systemImage: "doc.text.magnifyingglass") { onOpenReport(request) }
                        .font(.brand(.caption, weight: .semibold))
                        .buttonStyle(.borderless)
                }
            }
            if let note = request.decisionNote {
                Text("Not: \(note)").font(.brand(.caption)).foregroundStyle(Brand.muted)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - İzin talebi formu

struct LeaveRequestForm: View {
    @Environment(OfficeStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var draft = OfficeStore.LeaveDraft()
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var showScanner = false
    @State private var showImporter = false
    @State private var reportName: String?

    private var days: Int { LeaveRequest.daysBetween(draft.start, draft.end) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Picker("Tür", selection: $draft.kind) {
                            ForEach(LeaveKind.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        DatePicker("Başlangıç", selection: $draft.start, displayedComponents: .date)
                        DatePicker("Bitiş", selection: $draft.end, in: draft.start..., displayedComponents: .date)
                        LabeledContent("Süre", value: "\(days) gün")
                    }
                    .environment(\.locale, Locale(identifier: "tr_TR"))

                    if draft.kind == .annual {
                        Section("Açıklama") {
                            TextField("İsteğe bağlı not", text: $draft.reason, axis: .vertical).lineLimit(2...4)
                        }
                    } else {
                        Section {
                            TextField("Tanı (isteğe bağlı)", text: $draft.diagnosis)
                            TextField("Hastane", text: $draft.hospital)
                            TextField("Doktor", text: $draft.doctor)
                            #if os(iOS)
                            if DocumentScanner.isSupported {
                                Button("Raporu Tara", systemImage: "doc.viewfinder") { showScanner = true }
                            }
                            #endif
                            Button("Dosya Seç", systemImage: "paperclip") { showImporter = true }
                            if let reportName {
                                Label(reportName, systemImage: "checkmark.circle.fill").foregroundStyle(Brand.emerald)
                            }
                        } header: {
                            Text("Sağlık raporu")
                        } footer: {
                            Text("Rapor bilgileri yalnızca sizin ve ofis yöneticisinin görebileceği şekilde saklanır.")
                        }
                    }

                    if let errorMessage {
                        Section { Text(errorMessage).foregroundStyle(Brand.red) }
                    }
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle("İzin Talebi")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Gönder", action: submit) }
                }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScanner { data in
                    showScanner = false
                    if let data { upload(data, ext: "pdf", type: "application/pdf", name: "Taranan rapor.pdf") }
                }
                .ignoresSafeArea()
            }
            #endif
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf, .image]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { errorMessage = "Dosya okunamadı."; return }
                let type = UTType(filenameExtension: url.pathExtension)
                let mime = type?.conforms(to: .pdf) == true ? "application/pdf" : (type?.preferredMIMEType ?? "image/jpeg")
                upload(data, ext: url.pathExtension.isEmpty ? "pdf" : url.pathExtension, type: mime, name: url.lastPathComponent)
            }
            .interactiveDismissDisabled(saving)
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 520)
        #endif
    }

    private func upload(_ data: Data, ext: String, type: String, name: String) {
        saving = true
        errorMessage = nil
        Task {
            do {
                draft.reportPath = try await store.uploadLeaveReport(data: data, fileExtension: ext, contentType: type)
                reportName = name
            } catch {
                errorMessage = error.localizedDescription
            }
            saving = false
        }
    }

    private func submit() {
        saving = true
        errorMessage = nil
        Task {
            do {
                try await store.createLeaveRequest(draft, memberName: session.member?.displayName ?? "Çalışan")
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            saving = false
        }
    }
}

// MARK: - Çalışan daveti

struct InviteForm: View {
    @Environment(OfficeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var name = ""
    @State private var role = "STAFF"
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var tempPassword: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let tempPassword {
                        Section {
                            LabeledContent("E-posta", value: email.lowercased())
                            LabeledContent("Geçici şifre") {
                                Text(tempPassword).font(.body.monospaced()).textSelection(.enabled)
                            }
                            ShareLink(item: "Ruhsat360 giriş bilgileriniz\nE-posta: \(email.lowercased())\nGeçici şifre: \(tempPassword)\nUygulamayı açıp bu bilgilerle giriş yapın; ilk girişte yeni şifre belirlersiniz.") {
                                Label("Bilgileri Paylaş", systemImage: "square.and.arrow.up")
                            }
                        } header: {
                            Text("Davet oluşturuldu")
                        } footer: {
                            Text("Bu şifre bir daha gösterilmez. Çalışan ilk girişte kendi şifresini belirler.")
                        }
                    } else {
                        Section {
                            TextField("E-posta", text: $email)
                                .textContentType(.emailAddress)
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                #endif
                            TextField("Ad soyad (isteğe bağlı)", text: $name)
                            Picker("Rol", selection: $role) {
                                Text("Çalışan").tag("STAFF")
                                Text("Stajyer").tag("STAJYER")
                                Text("Yönetici").tag("ADMIN")
                            }
                        }
                        if let errorMessage {
                            Section { Text(errorMessage).foregroundStyle(Brand.red) }
                        }
                    }
                }
                .glassRow()
            }
            .formStyle(.grouped)
            .brandBackground()
            .navigationTitle("Çalışan Davet Et")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tempPassword == nil ? "Vazgeç" : "Kapat") { dismiss() }
                }
                if tempPassword == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        if saving { ProgressView() } else {
                            Button("Davet Et", action: invite).disabled(!email.contains("@"))
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }

    private func invite() {
        saving = true
        errorMessage = nil
        Task {
            do {
                tempPassword = try await store.inviteEmployee(email: email.trimmingCharacters(in: .whitespaces), role: role, displayName: name)
            } catch {
                errorMessage = error.localizedDescription
            }
            saving = false
        }
    }
}
