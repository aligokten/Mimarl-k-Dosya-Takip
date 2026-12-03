// Google Drive entegrasyonu (tarayıcıdan, sunucusuz).
// Google Identity Services (GIS) token client ile drive.file kapsamında
// erişim alınır: uygulama yalnızca kendi oluşturduğu dosya ve klasörleri
// görebilir/yönetebilir.
import { useSyncExternalStore } from "react";

const CLIENT_ID_KEY = "mimarlik-drive-client-id";
const CONNECTED_KEY = "mimarlik-drive-connected";
const EMAIL_KEY = "mimarlik-drive-email";
const ROOT_FOLDER_KEY = "mimarlik-drive-root-folder-id";

const ROOT_FOLDER_NAME = "Mimarlık Ofisi Dosya Takip";
const SCOPES =
  "https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/userinfo.email";

// ---- Durum yönetimi (React'e yansıtılır) ----

export interface DriveState {
  configured: boolean;
  connected: boolean;
  email?: string;
  busy: boolean;
  error?: string;
}

// Client ID artık ofis genelinde (yönetici tarafından) tanımlanır ve tüm
// çalışanlara yansır. Geriye dönük uyumluluk için localStorage yedeği tutulur.
let sharedClientId = "";

let state: DriveState = {
  configured: !!localStorage.getItem(CLIENT_ID_KEY),
  connected: localStorage.getItem(CONNECTED_KEY) === "1",
  email: localStorage.getItem(EMAIL_KEY) ?? undefined,
  busy: false,
};

const listeners = new Set<() => void>();

function setState(patch: Partial<DriveState>) {
  state = { ...state, ...patch };
  listeners.forEach((l) => l());
}

export function useDrive(): DriveState {
  return useSyncExternalStore(
    (fn) => {
      listeners.add(fn);
      return () => {
        listeners.delete(fn);
      };
    },
    () => state
  );
}

export function getClientId(): string {
  return sharedClientId || (localStorage.getItem(CLIENT_ID_KEY) ?? "");
}

// data.ts, ofis dokümanı yüklendiğinde çağırır: yöneticinin tanımladığı
// Client ID tüm çalışanlara yansır (dosyalar yine her kullanıcının kendi
// Google Drive'ına gider).
export function applySharedDriveClientId(id?: string) {
  const trimmed = (id ?? "").trim();
  if (trimmed === sharedClientId) return;
  sharedClientId = trimmed;
  if (trimmed) void loadGis().catch(() => {});
  setState({ configured: !!getClientId() });
}

export function setClientId(clientId: string) {
  const trimmed = clientId.trim();
  if (trimmed) {
    localStorage.setItem(CLIENT_ID_KEY, trimmed);
    // Google betiğini şimdiden yükle: "Bağlan"a tıklandığında popup,
    // kullanıcı dokunuşuyla aynı anda açılabilsin (Safari engellemesin).
    void loadGis().catch(() => {});
  } else {
    localStorage.removeItem(CLIENT_ID_KEY);
  }
  setState({ configured: !!trimmed });
}

// ---- Google Identity Services yükleme ve token yönetimi ----

/* eslint-disable @typescript-eslint/no-explicit-any */
declare global {
  interface Window {
    google?: any;
  }
}

let gisPromise: Promise<void> | null = null;

function loadGis(): Promise<void> {
  if (!gisPromise) {
    gisPromise = new Promise((resolve, reject) => {
      if (window.google?.accounts?.oauth2) {
        resolve();
        return;
      }
      const script = document.createElement("script");
      script.src = "https://accounts.google.com/gsi/client";
      script.async = true;
      script.onload = () => resolve();
      script.onerror = () => {
        gisPromise = null;
        reject(new Error("Google servisi yüklenemedi. İnternet bağlantınızı kontrol edin."));
      };
      document.head.appendChild(script);
    });
  }
  return gisPromise;
}

let accessToken: string | null = null;
let tokenExpiry = 0;

async function requestToken(): Promise<string> {
  const clientId = getClientId();
  if (!clientId) {
    throw new Error(
      "Google Client ID tanımlı değil. Ayarlar > Google Drive bölümünden girin."
    );
  }
  await loadGis();
  return new Promise<string>((resolve, reject) => {
    const tokenClient = window.google.accounts.oauth2.initTokenClient({
      client_id: clientId,
      scope: SCOPES,
      callback: (resp: any) => {
        if (resp.error) {
          reject(new Error(`Yetkilendirme hatası: ${resp.error}`));
          return;
        }
        accessToken = resp.access_token as string;
        const expiresIn = Number(resp.expires_in ?? 3600);
        tokenExpiry = Date.now() + expiresIn * 1000 - 60_000;
        resolve(accessToken);
      },
      error_callback: (err: any) => {
        let message: string;
        if (err?.type === "popup_closed") {
          // Google, origin_mismatch gibi hataları kendi penceresinde
          // gösterip pencereyi kapattırıyor; bize yalnızca "popup_closed"
          // ulaşıyor. Sadece "pencere kapatıldı" demek yanlış yönlendirdiği
          // için kayıtlı olması gereken adresi de yazıyoruz.
          message =
            "Yetkilendirme penceresi kapatıldı. Pencerede " +
            '"Hata 400: origin_mismatch" yazdıysa bu adres Google Cloud ' +
            "Console'da kayıtlı değildir: " +
            window.location.origin +
            " — Console > API'ler ve Hizmetler > Kimlik Bilgileri > OAuth " +
            "istemciniz > \"Yetkili JavaScript kaynakları\" bölümüne bu " +
            "adresi ekleyin.";
        } else if (
          err?.type === "popup_failed_to_open" ||
          /popup/i.test(err?.message ?? "")
        ) {
          message =
            "Tarayıcı, Google giriş penceresini engelledi. iPhone/iPad'de: Ayarlar > Safari > 'Açılır Pencereleri Engelle' seçeneğini kapatın (veya adres çubuğundaki 'aA' > Web Sitesi Ayarları > Açılır Pencereler > İzin Ver). Sonra tekrar deneyin.";
        } else {
          message = `Yetkilendirme başarısız: ${err?.message ?? err?.type ?? "bilinmeyen hata"}`;
        }
        reject(new Error(message));
      },
    });
    tokenClient.requestAccessToken({ prompt: "" });
  });
}

async function getToken(): Promise<string> {
  if (accessToken && Date.now() < tokenExpiry) return accessToken;
  return requestToken();
}

// ---- Drive REST yardımcıları ----

async function driveFetch(
  input: string,
  init: RequestInit = {}
): Promise<Response> {
  const token = await getToken();
  const resp = await fetch(input, {
    ...init,
    headers: {
      Authorization: `Bearer ${token}`,
      ...(init.headers ?? {}),
    },
  });
  if (!resp.ok) {
    let detail = `${resp.status}`;
    try {
      const body = await resp.json();
      detail = body?.error?.message ?? detail;
    } catch {
      // gövde okunamadı
    }
    throw new Error(`Google Drive hatası: ${detail}`);
  }
  return resp;
}

async function findFiles(query: string): Promise<
  { id: string; name: string; webViewLink?: string }[]
> {
  const params = new URLSearchParams({
    q: query,
    fields: "files(id,name,webViewLink)",
    pageSize: "10",
  });
  const resp = await driveFetch(
    `https://www.googleapis.com/drive/v3/files?${params.toString()}`
  );
  const data = await resp.json();
  return data.files ?? [];
}

async function createFolder(
  name: string,
  parentId?: string
): Promise<{ id: string; webViewLink?: string }> {
  const resp = await driveFetch(
    "https://www.googleapis.com/drive/v3/files?fields=id,webViewLink",
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        name,
        mimeType: "application/vnd.google-apps.folder",
        parents: parentId ? [parentId] : undefined,
      }),
    }
  );
  return resp.json();
}

function escapeQuery(value: string): string {
  return value.replace(/\\/g, "\\\\").replace(/'/g, "\\'");
}

async function ensureRootFolder(): Promise<string> {
  const cached = localStorage.getItem(ROOT_FOLDER_KEY);
  if (cached) return cached;
  const existing = await findFiles(
    `name = '${escapeQuery(ROOT_FOLDER_NAME)}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false`
  );
  const folder = existing[0] ?? (await createFolder(ROOT_FOLDER_NAME));
  localStorage.setItem(ROOT_FOLDER_KEY, folder.id);
  return folder.id;
}

async function ensureSubfolder(name: string): Promise<string> {
  const rootId = await ensureRootFolder();
  const existing = await findFiles(
    `name = '${escapeQuery(name)}' and '${rootId}' in parents and mimeType = 'application/vnd.google-apps.folder' and trashed = false`
  );
  if (existing[0]) return existing[0].id;
  const folder = await createFolder(name, rootId);
  return folder.id;
}

// ---- Genel API: bağlanma / kopma ----

async function fetchEmail(): Promise<string | undefined> {
  try {
    const resp = await driveFetch(
      "https://www.googleapis.com/oauth2/v3/userinfo"
    );
    const data = await resp.json();
    return data.email as string | undefined;
  } catch {
    return undefined;
  }
}

export async function connectDrive(): Promise<void> {
  setState({ busy: true, error: undefined });
  try {
    await requestToken();
    const email = await fetchEmail();
    localStorage.setItem(CONNECTED_KEY, "1");
    if (email) localStorage.setItem(EMAIL_KEY, email);
    setState({ connected: true, email, busy: false });
    await ensureRootFolder();
  } catch (e) {
    setState({ busy: false, error: e instanceof Error ? e.message : String(e) });
    throw e;
  }
}

export function disconnectDrive() {
  accessToken = null;
  tokenExpiry = 0;
  localStorage.removeItem(CONNECTED_KEY);
  localStorage.removeItem(EMAIL_KEY);
  localStorage.removeItem(ROOT_FOLDER_KEY);
  setState({ connected: false, email: undefined, error: undefined });
}

// ---- Dosya yükleme (resumable — büyük dosyalar dahil) ----

export async function uploadToDrive(
  file: File,
  folderName: string
): Promise<{ id: string; url?: string }> {
  const folderId = await ensureSubfolder(folderName);

  const initResp = await driveFetch(
    "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=id,webViewLink",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json; charset=UTF-8",
        "X-Upload-Content-Type": file.type || "application/octet-stream",
      },
      body: JSON.stringify({ name: file.name, parents: [folderId] }),
    }
  );
  const sessionUrl = initResp.headers.get("Location");
  if (!sessionUrl) {
    throw new Error("Google Drive yükleme oturumu açılamadı.");
  }

  const uploadResp = await fetch(sessionUrl, {
    method: "PUT",
    headers: { "Content-Type": file.type || "application/octet-stream" },
    body: file,
  });
  if (!uploadResp.ok) {
    throw new Error(`Dosya yüklenemedi (HTTP ${uploadResp.status}).`);
  }
  const data = await uploadResp.json();
  return { id: data.id as string, url: data.webViewLink as string | undefined };
}

// Mevzuat/plan notu gibi ofis geneli PDF'ler: Drive'a yükler, "bağlantıya
// sahip herkes görüntüleyebilir" izni verir ve gömülü önizleme (iframe)
// bağlantısını döndürür. Böylece tüm çalışanlar uygulama içinde görebilir.
export async function uploadSharedPdf(
  file: File,
  folderName: string
): Promise<{ fileId: string; previewUrl: string; webViewLink: string }> {
  const uploaded = await uploadToDrive(file, folderName);
  // Herkese (bağlantıyla) okuma izni
  await driveFetch(
    `https://www.googleapis.com/drive/v3/files/${uploaded.id}/permissions`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ role: "reader", type: "anyone" }),
    }
  );
  return {
    fileId: uploaded.id,
    previewUrl: `https://drive.google.com/file/d/${uploaded.id}/preview`,
    webViewLink:
      uploaded.url ?? `https://drive.google.com/file/d/${uploaded.id}/view`,
  };
}

// Uygulamanın bu kullanıcı adına oluşturduğu dosyayı indirir (drive.file).
export async function downloadDriveFile(
  fileId: string
): Promise<{ name: string; mimeType: string; blob: Blob }> {
  const meta = await (
    await driveFetch(
      `https://www.googleapis.com/drive/v3/files/${fileId}?fields=name,mimeType`
    )
  ).json();
  const resp = await driveFetch(
    `https://www.googleapis.com/drive/v3/files/${fileId}?alt=media`
  );
  return {
    name: String(meta.name ?? "dosya"),
    mimeType: String(meta.mimeType ?? ""),
    blob: await resp.blob(),
  };
}

// "Bağlantıya sahip herkes" iznini kaldırır (izin yoksa sessizce geçer).
export async function revokeDrivePublicLink(fileId: string): Promise<void> {
  try {
    await driveFetch(
      `https://www.googleapis.com/drive/v3/files/${fileId}/permissions/anyoneWithLink`,
      { method: "DELETE" }
    );
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    if (!/404|not ?found/i.test(msg)) throw err;
  }
}

export async function deleteDriveFile(fileId: string): Promise<void> {
  await driveFetch(`https://www.googleapis.com/drive/v3/files/${fileId}`, {
    method: "DELETE",
  });
}

async function multipartUploadRaw(
  metadata: Record<string, unknown>,
  content: Blob,
  contentType: string
): Promise<{ id: string }> {
  const boundary = `drv-${Math.random().toString(36).slice(2)}`;
  const body = new Blob([
    `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(
      metadata
    )}\r\n`,
    `--${boundary}\r\nContent-Type: ${contentType}\r\n\r\n`,
    content,
    `\r\n--${boundary}--`,
  ]);
  const resp = await driveFetch(
    "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id",
    {
      method: "POST",
      headers: { "Content-Type": `multipart/related; boundary=${boundary}` },
      body,
    }
  );
  return resp.json();
}

// Eski Word (.doc, OLE ikili biçim) dosyalarını tarayıcıda ayrıştıran bir
// kütüphane yok; bunun yerine dosya Drive'a "Google Dokümanlar'a dönüştür"
// seçeneğiyle geçici olarak yüklenir, ardından .docx (OOXML) olarak dışa
// aktarılır. Sonuç, sayfa düzeni Google'ın dönüştürücüsünce yeniden
// yorumlanmış normal bir .docx dosyasıdır — orijinal .doc ile birebir
// piksel/konum eşleşmesi garanti edilmez (yalnızca gerçek .docx yüklemede
// bu garanti vardır); yine de Uzmanlar > Taahhütname Oluştur ve şablon
// düzenleyicide normal .docx gibi kullanılabilir.
export async function convertDocToDocx(
  file: File,
  folderName: string
): Promise<{ docxBytes: ArrayBuffer; docxFileId: string; docxFileName: string }> {
  const folderId = await ensureSubfolder(folderName);
  const temp = await multipartUploadRaw(
    {
      name: file.name,
      mimeType: "application/vnd.google-apps.document",
      parents: [folderId],
    },
    file,
    "application/msword"
  );
  try {
    const exportResp = await driveFetch(
      `https://www.googleapis.com/drive/v3/files/${temp.id}/export?mimeType=application/vnd.openxmlformats-officedocument.wordprocessingml.document`
    );
    const docxBytes = await exportResp.arrayBuffer();
    const docxFileName = file.name.replace(/\.doc$/i, ".docx");
    const docxMime =
      "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
    const saved = await multipartUploadRaw(
      { name: docxFileName, parents: [folderId] },
      new Blob([docxBytes], { type: docxMime }),
      docxMime
    );
    return { docxBytes, docxFileId: saved.id, docxFileName };
  } finally {
    await deleteDriveFile(temp.id).catch(() => {});
  }
}

// Ham dosya baytlarını indirir (ör. bir .docx şablonunu XML seviyesinde
// doldurmak için orijinal dosyayı geri almak amacıyla).
export async function downloadDriveFileBytes(
  fileId: string
): Promise<ArrayBuffer> {
  const resp = await driveFetch(
    `https://www.googleapis.com/drive/v3/files/${fileId}?alt=media`
  );
  return resp.arrayBuffer();
}

// Bir Drive webViewLink'inden ("...file/d/{id}/view..." veya "?id=...")
// dosya kimliğini çıkarır; uygulama içi gömülü önizleme (iframe) için kullanılır.
export function driveFileIdFromUrl(url?: string): string | undefined {
  if (!url) return undefined;
  const match = url.match(/\/file\/d\/([a-zA-Z0-9_-]+)/) ?? url.match(/[?&]id=([a-zA-Z0-9_-]+)/);
  return match?.[1];
}

export function drivePreviewUrl(url?: string): string | undefined {
  const id = driveFileIdFromUrl(url);
  return id ? `https://drive.google.com/file/d/${id}/preview` : undefined;
}


// Client ID tanımlıysa Google betiğini uygulama açılışında yükle:
// böylece "Drive'a Bağlan" tıklamasında popup gecikmeden (ve Safari
// tarafından engellenmeden) açılır.
if (state.configured) {
  void loadGis().catch(() => {});
}
