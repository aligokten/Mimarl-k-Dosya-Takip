export type ProjectStatus = "DEVAM_EDIYOR" | "TAMAMLANDI" | "DURDURULDU";
export type DocumentKind = "DIJITAL" | "FIZIKSEL" | "IKISI_DE";
export type Priority = "DUSUK" | "ORTA" | "YUKSEK";
export type ContactRole = "MUSTERI" | "ARSA_SAHIBI" | "MUTEAHHIT";

export interface StageTemplate {
  id: string;
  name: string;
}

export interface ServiceType {
  id: string;
  name: string;
  stages: StageTemplate[];
}

export interface Contact {
  id: string;
  name: string;
  roles: ContactRole[];
  phone?: string;
  email?: string;
  address?: string;
  tcNo?: string;
  taxNo?: string;
  poaNo?: string;
  poaDate?: string;
  // Vekaletname geçerlilik (bitiş) tarihi (yyyy-MM-dd) — süre dolmadan
  // otomatik hatırlatma için kullanılır.
  poaExpiryDate?: string;
  notaryName?: string;
  poaUrl?: string; // elle girilen bağlantı ya da eski Drive bağlantısı
  poaStoragePath?: string; // ofis Storage'ındaki taranmış vekaletname
  notes?: string;
  createdAt: string;
}

export interface ProjectService {
  id: string;
  serviceTypeId: string;
  status: ProjectStatus;
  targetDate?: string;
  completedStageIds: string[];
}

export interface ProjectDocument {
  id: string;
  name: string;
  kind: DocumentKind;
  url?: string;
  previewUrl?: string; // Drive gömülü önizleme (iframe) — eski kayıtlarda yok
  // Ofis ortak alanındaki (Firebase Storage) evrak: kalıcı bağlantı tutulmaz,
  // açılırken Storage kurallarıyla yetkilendirilmiş bağlantı alınır.
  storagePath?: string;
  contentType?: string;
  size?: number;
  physicalLocation?: string;
  projectServiceId?: string;
  // Geçerlilik tarihi: tanımsız = henüz belirlenmedi, null = süresiz,
  // string (yyyy-MM-dd) = belirli bir tarihe kadar geçerli.
  expiryDate?: string | null;
  createdAt: string;
}

export interface ProjectNote {
  id: string;
  text: string;
  authorUid: string;
  authorName: string;
  createdAt: string;
}

export interface Project {
  id: string;
  name: string;
  clientId: string;
  landOwnerId?: string;
  contractorId?: string;
  province?: string;
  district?: string;
  neighborhood?: string;
  ada?: string;
  parsel?: string;
  pafta?: string;
  address?: string;
  notes?: string;
  status: ProjectStatus;
  priority?: Priority;
  services: ProjectService[];
  documents: ProjectDocument[];
  noteList?: ProjectNote[];
  memberIds?: string[];
  authorIds?: string[]; // müellif olarak eklenen uzman (professional) id'leri
  // Müşteri takip linki: paylaşım açıkken publicShares/{shareToken} altında
  // sanitize edilmiş bir kopya tutulur ve girişsiz görüntülenebilir.
  shareToken?: string;
  shareEnabled?: boolean;
  createdAt: string;
  updatedAt: string;
}

// Müşteriye verilen girişsiz takip sayfasının (publicShares/{token})
// içeriği. Yalnızca güvenli/özet alanlar tutulur — TC/telefon/adres, evrak
// bağlantıları, notlar, finans (Arsapay) ve ekip bilgisi ASLA yer almaz.
export interface PublicShareService {
  serviceName: string;
  status: ProjectStatus;
  targetDate?: string;
  stages: { name: string; done: boolean }[];
}

export interface PublicShare {
  token: string;
  officeId: string;
  projectId: string;
  officeName: string;
  projectName: string;
  status: ProjectStatus;
  province?: string;
  district?: string;
  neighborhood?: string;
  ada?: string;
  parsel?: string;
  percent: number;
  services: PublicShareService[];
  updatedAt: string;
}

export type MemberRole = "ADMIN" | "STAFF" | "STAJYER";

export interface Member {
  uid: string;
  email: string;
  displayName: string;
  photoURL?: string;
  phone?: string;
  title?: string;
  role: MemberRole;
  mustChangePassword?: boolean;
  // Yıllık izin hakkı (gün); tanımsızsa DEFAULT_ANNUAL_LEAVE_DAYS uygulanır.
  annualLeaveQuota?: number;
  createdAt: string;
}

// ---- İzin yönetimi ----

export type LeaveKind = "YILLIK" | "RAPOR";
export type LeaveStatus = "BEKLIYOR" | "ONAYLANDI" | "REDDEDILDI";

export interface LeaveRequest {
  id: string;
  memberUid: string;
  memberName: string;
  kind: LeaveKind;
  startDate: string; // yyyy-MM-dd
  endDate: string; // yyyy-MM-dd
  days: number; // aralık (başlangıç ve bitiş dahil) gün sayısı
  reason?: string; // yıllık izin: talep notu
  // Sağlık raporu alanları (kind === RAPOR)
  reportDiagnosis?: string;
  reportHospital?: string;
  reportDoctor?: string;
  reportFileUrl?: string; // Drive görüntüleme/indirme bağlantısı
  reportPreviewUrl?: string; // Drive gömülü önizleme (iframe)
  reportStoragePath?: string; // uygulamadan taranan rapor (Storage, yalnızca sahibi ve yönetici)
  status: LeaveStatus;
  decidedByUid?: string;
  decidedByName?: string;
  decidedAt?: string;
  decisionNote?: string;
  createdAt: string;
}

export const DEFAULT_ANNUAL_LEAVE_DAYS = 20;

export const LEAVE_KIND_LABELS: Record<LeaveKind, string> = {
  YILLIK: "Yıllık İzin",
  RAPOR: "Sağlık Raporu",
};

export const LEAVE_STATUS_LABELS: Record<LeaveStatus, string> = {
  BEKLIYOR: "Onay Bekliyor",
  ONAYLANDI: "Onaylandı",
  REDDEDILDI: "Reddedildi",
};

export const LEAVE_STATUS_CHIP: Record<LeaveStatus, string> = {
  BEKLIYOR:
    "bg-amber-50 text-amber-700 dark:bg-amber-500/15 dark:text-amber-300",
  ONAYLANDI:
    "bg-emerald-50 text-emerald-700 dark:bg-emerald-500/15 dark:text-emerald-300",
  REDDEDILDI: "bg-red-50 text-red-700 dark:bg-red-500/15 dark:text-red-300",
};

// Yönetici tarafından e-posta ile eklenen, henüz ilk girişini yapmamış
// çalışan. tempPassword ilk hesabı oluşturmak için kullanılır; ilk girişte
// çalışan kendi şifresini belirler.
export interface Invite {
  email: string;
  tempPassword: string;
  role: MemberRole;
  displayName?: string;
  officeId?: string;
  officeName?: string;
  status?: string;
  createdAt: string;
}

export interface Office {
  id?: string;
  officeId?: string;
  name: string;
  ownerUid: string;
  ownerEmail?: string;
  inviteCode?: string;
  status?: string;
  plan?: string;
  subscriptionStatus?: string;
  accessStatus?: string;
  accessUntil?: string;
  maxMembers?: number;
  customerType?: string;
  createdAt: string;
  updatedAt?: string;
  // Ofis genelinde paylaşılan ayarlar (yalnızca yönetici düzenler).
  driveClientId?: string;
}

export type ActivityType =
  | "PROJE_OLUSTURULDU"
  | "PROJE_GUNCELLENDI"
  | "DURUM_DEGISTI"
  | "HIZMET_EKLENDI"
  | "HIZMET_KALDIRILDI"
  | "ASAMA_TAMAMLANDI"
  | "ASAMA_GERI_ALINDI"
  | "EVRAK_YUKLENDI"
  | "EVRAK_INDIRILDI"
  | "EVRAK_SILINDI"
  | "NOT_EKLENDI"
  | "GOREVLI_ATANDI";

export interface Activity {
  id: string;
  projectId: string;
  projectName?: string;
  type: ActivityType;
  text: string;
  byUid: string;
  byName: string;
  at: string;
}

// Dış paydaşlar: birlikte çalışılan mühendis, mimar, şantiye şefi, müteahhit.
export type ProfessionalRole =
  | "INSAAT_MUHENDISI"
  | "MAKINA_MUHENDISI"
  | "ELEKTRIK_MUHENDISI"
  | "JEOLOJI_MUHENDISI"
  | "JEOFIZIK_MUHENDISI"
  | "GEOTEKNIK_MUHENDISI"
  | "HARITA_MUHENDISI"
  | "PEYZAJ_MIMARI"
  | "MUHENDIS" // geriye dönük: eski genel "Mühendis" kayıtları
  | "MIMAR"
  | "SANTIYE_SEFI"
  | "MUTEAHHIT"
  | "DIGER";

export interface Professional {
  id: string;
  name: string;
  role: ProfessionalRole;
  profession?: string; // ör. İnşaat Mühendisi, Elektrik Mühendisi
  company?: string;
  tcNo?: string;
  odaSicilNo?: string; // meslek odası sicil no
  buroTescilNo?: string; // büro tescil no
  phone?: string;
  email?: string;
  address?: string;
  notes?: string;
  createdAt: string;
}

export const PROFESSIONAL_ROLE_LABELS: Record<ProfessionalRole, string> = {
  INSAAT_MUHENDISI: "İnşaat Mühendisi",
  MAKINA_MUHENDISI: "Makina Mühendisi",
  ELEKTRIK_MUHENDISI: "Elektrik Mühendisi",
  JEOLOJI_MUHENDISI: "Jeoloji Mühendisi",
  JEOFIZIK_MUHENDISI: "Jeofizik Mühendisi",
  GEOTEKNIK_MUHENDISI: "Geoteknik Mühendisi",
  HARITA_MUHENDISI: "Harita Mühendisi",
  PEYZAJ_MIMARI: "Peyzaj Mimarı",
  MUHENDIS: "Mühendis",
  MIMAR: "Mimar",
  SANTIYE_SEFI: "Şantiye Şefi",
  MUTEAHHIT: "Müteahhit",
  DIGER: "Diğer",
};

const CHIP_BLUE =
  "bg-blue-50 text-blue-700 dark:bg-blue-500/15 dark:text-blue-300";

export const PROFESSIONAL_ROLE_CHIP: Record<ProfessionalRole, string> = {
  INSAAT_MUHENDISI: CHIP_BLUE,
  MAKINA_MUHENDISI: CHIP_BLUE,
  ELEKTRIK_MUHENDISI: CHIP_BLUE,
  JEOLOJI_MUHENDISI: CHIP_BLUE,
  JEOFIZIK_MUHENDISI: CHIP_BLUE,
  GEOTEKNIK_MUHENDISI: CHIP_BLUE,
  HARITA_MUHENDISI: CHIP_BLUE,
  PEYZAJ_MIMARI:
    "bg-teal-50 text-teal-700 dark:bg-teal-500/15 dark:text-teal-300",
  MUHENDIS: CHIP_BLUE,
  MIMAR:
    "bg-violet-50 text-violet-700 dark:bg-violet-500/15 dark:text-violet-300",
  SANTIYE_SEFI:
    "bg-amber-50 text-amber-700 dark:bg-amber-500/15 dark:text-amber-300",
  MUTEAHHIT:
    "bg-emerald-50 text-emerald-700 dark:bg-emerald-500/15 dark:text-emerald-300",
  DIGER: "bg-slate-100 text-slate-600 dark:bg-zinc-700 dark:text-slate-300",
};

// Mevzuat / İmar Plan Notu: yöneticinin yüklediği PDF belgeleri.
// Dosyalar Google Drive'da tutulur (anyone-with-link ile görüntülenir).
export type MevzuatKind = "MEVZUAT" | "PLAN_NOTU";

export interface MevzuatDoc {
  id: string;
  kind?: MevzuatKind; // tanımsız = MEVZUAT (geriye dönük)
  title: string;
  category?: string;
  fileId?: string; // Drive dosya kimliği
  previewUrl?: string; // Drive gömülü önizleme (iframe)
  webViewLink?: string; // Drive görüntüleme/indirme bağlantısı
  // Eski Firebase Storage alanları (geriye dönük uyumluluk):
  fileUrl?: string;
  storagePath?: string;
  createdAt: string;
  byName?: string;
}

// Sohbet mesajı (kalıcı değil; ofis üyeleri arası anlık yazışma).
export interface ChatMessage {
  id: string;
  fromUid: string;
  fromName: string;
  text?: string;
  fileUrl?: string;
  fileName?: string;
  fileKind?: "image" | "pdf" | "file";
  storagePath?: string;
  at: string;
}

// Panel anasayfasındaki kişisel "Yapılacak İşler" not defteri — yalnızca
// notu oluşturan kullanıcının kendi ekranında görünür (uid ile filtrelenir).
export interface TodoNote {
  id: string;
  uid: string;
  text: string;
  done: boolean;
  createdAt: string;
}

export interface AppNotification {
  id: string;
  forUid: string;
  // tanımsız = "PROJE" (geriye dönük): proje bildirimlerinde projectId/projectName dolu olur.
  // "HATIRLATMA" = otomatik tarih/süre hatırlatması (Cloud Function üretir).
  kind?: "PROJE" | "IZIN" | "HATIRLATMA" | "SOHBET";
  projectId?: string;
  projectName?: string;
  contactId?: string; // vekaletname hatırlatmalarında ilgili kişi
  leaveRequestId?: string;
  text: string;
  byName: string;
  read: boolean;
  at: string;
}

// Ofis yöneticilerinin doğrudan platforma (Ruhsat360) gönderdiği mesajlar.
// Yalnızca platform yöneticileri tarafından "Platform > Gelen Kutusu"nda
// görülür; herhangi bir ofise özel değildir.
export interface PlatformMessage {
  id: string;
  officeId?: string;
  officeName?: string;
  fromUid: string;
  fromName: string;
  fromEmail?: string;
  text: string;
  read: boolean;
  createdAt: string;
}

// Platform sitesinden (web başvuru formu) gelen demo/lead kayıtları —
// bildirim çanı için yalnızca gerekli alanlar; tam CRM alanları
// PlatformAdmin.tsx içindeki LeadRow'da tutulur.
export interface PlatformLeadNotice {
  id: string;
  companyName?: string;
  contactName?: string;
  email?: string;
  phone?: string;
  source?: string;
  createdAt?: string;
  notifSeen?: boolean;
}

export interface CustomTemplate {
  id: string;
  title: string;
  description?: string;
  body: string;
  // Orijinal Word (.docx) dosyası Drive'da saklanıyorsa: sayfa düzenini
  // birebir koruyarak (XML seviyesinde) doldurma özelliği için kullanılır
  // (ör. Taahhütname Oluştur). Yalnızca .docx yüklenip Drive bağlıyken dolar.
  sourceDriveFileId?: string;
  sourceFileName?: string;
  createdAt: string;
}

export interface DB {
  version: 2;
  contacts: Contact[];
  serviceTypes: ServiceType[];
  projects: Project[];
  docTemplates: CustomTemplate[];
}

export const PROJECT_STATUS_LABELS: Record<ProjectStatus, string> = {
  DEVAM_EDIYOR: "Devam Ediyor",
  TAMAMLANDI: "Tamamlandı",
  DURDURULDU: "Durduruldu",
};

export const PROJECT_STATUS_COLORS: Record<ProjectStatus, string> = {
  DEVAM_EDIYOR: "bg-orange-50 text-orange-600 border-orange-200",
  TAMAMLANDI: "bg-blue-50 text-blue-700 border-blue-200",
  DURDURULDU: "bg-slate-100 text-slate-600 border-slate-200",
};

export const DOCUMENT_KIND_LABELS: Record<DocumentKind, string> = {
  DIJITAL: "Dijital",
  FIZIKSEL: "Fiziksel",
  IKISI_DE: "Dijital + Fiziksel",
};

export const PRIORITY_LABELS: Record<Priority, string> = {
  DUSUK: "Düşük",
  ORTA: "Orta",
  YUKSEK: "Yüksek",
};

export const PRIORITY_COLORS: Record<Priority, string> = {
  DUSUK: "text-emerald-600 dark:text-emerald-400",
  ORTA: "text-amber-600 dark:text-amber-400",
  YUKSEK: "text-red-600 dark:text-red-400",
};

export const CONTACT_ROLE_LABELS: Record<ContactRole, string> = {
  MUSTERI: "Müşteri / İş Sahibi",
  ARSA_SAHIBI: "Arsa Sahibi",
  MUTEAHHIT: "Müteahhit",
};

export const CONTACT_ROLE_CHIP: Record<ContactRole, string> = {
  MUSTERI:
    "bg-blue-50 text-blue-700 dark:bg-blue-500/15 dark:text-blue-300",
  ARSA_SAHIBI:
    "bg-amber-50 text-amber-700 dark:bg-amber-500/15 dark:text-amber-300",
  MUTEAHHIT:
    "bg-violet-50 text-violet-700 dark:bg-violet-500/15 dark:text-violet-300",
};

export const MEMBER_ROLE_LABELS: Record<MemberRole, string> = {
  ADMIN: "Yönetici",
  STAFF: "Çalışan",
  STAJYER: "Stajyer",
};

export const MAX_MEMBERS = 10;

// Ofis evrakı: vergi levhası, ticaret/meslek odası, yetki belgeleri vb.
// offices/{officeId}/officeDocuments/{id}; dosya Storage'da aynı klasörde.
export type OfficeDocCategory =
  | "VERGI"
  | "TICARET_ODASI"
  | "MESLEK_ODASI"
  | "YETKI"
  | "IMZA"
  | "SGK"
  | "SIGORTA"
  | "SOZLESME"
  | "DIGER";

export const OFFICE_DOC_CATEGORIES: { value: OfficeDocCategory; label: string }[] = [
  { value: "VERGI", label: "Vergi levhası" },
  { value: "TICARET_ODASI", label: "Ticaret odası / sicil" },
  { value: "MESLEK_ODASI", label: "Meslek odası" },
  { value: "YETKI", label: "Yetki belgeleri" },
  { value: "IMZA", label: "İmza sirküleri" },
  { value: "SGK", label: "SGK" },
  { value: "SIGORTA", label: "Sigorta" },
  { value: "SOZLESME", label: "Sözleşmeler" },
  { value: "DIGER", label: "Diğer" },
];

export interface OfficeDocument {
  id: string;
  name: string;
  category: OfficeDocCategory;
  storagePath: string;
  contentType?: string;
  size?: number;
  expiryDate?: string; // yyyy-MM-dd; süresi dolmadan yöneticilere hatırlatılır
  note?: string;
  createdAt: string;
  updatedAt?: string;
  byUid: string;
  byName?: string;
}
