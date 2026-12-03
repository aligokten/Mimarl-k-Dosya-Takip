const { app, BrowserWindow, shell, session, dialog, net } = require("electron");
const path = require("path");

const PANEL_HOST = "panel.ruhsat360.com";
const PANEL_URL = `https://${PANEL_HOST}/?source=desktop`;
// macOS'ta pencere simgesi uygulama paketinden (.icns) gelir; BrowserWindow'a
// ikon verilmez. Windows ve Linux'ta .ico kullanılır.
const ICON_PATH =
  process.platform === "darwin" ? undefined : path.join(__dirname, "icon.ico");

// Electron'un varsayılan user agent'ı "Electron" içerdiği için Google
// oturum açma sayfası "bu tarayıcı güvenli olmayabilir" diyip engelliyor.
// Bu yüzden masaüstü sarmalayıcı kendini sıradan bir Chrome gibi tanıtıyor —
// ancak çalıştığı işletim sistemini doğru bildirmesi gerekiyor; macOS'ta
// Windows user agent'ı bildirmek Google tarafında tutarsız görünür.
// Chrome sürümü gömülü Chromium'dan alınır; böylece Electron güncellendikçe
// user agent da güncel kalır.
const CHROME_VERSION = `${String(process.versions.chrome || "140").split(".")[0]}.0.0.0`;
const USER_AGENT =
  process.platform === "darwin"
    ? `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${CHROME_VERSION} Safari/537.36`
    : `Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${CHROME_VERSION} Safari/537.36`;

// Panel yalnızca https üzerinden açılmalı. Sayfa http'ten açılırsa sayfanın
// origin'i "http://panel.ruhsat360.com" olur; Google OAuth localhost dışında
// http origin kabul etmediği için Drive bağlantısı "Hata 400:
// origin_mismatch" ile reddedilir. Aşağıdaki üç nokta (gezinme, yeni pencere
// ve ağ katmanı) panelin http'e düşmesini engeller.
// Uygulama içinde (açılır pencere ya da sayfa olarak) açılmasına izin verilen
// adresler: panel, Firebase'in oturum açma ara sayfası, Apple ve Google girişi,
// Google Drive. Bunların dışındaki bağlantılar varsayılan tarayıcıda açılır.
// Not: Önceki sürüm "google.com" içeren her adrese izin veriyordu; Google ile
// giriş yalnızca ara sayfanın adresinde "providerId=google.com" geçtiği için
// çalışıyor, Apple ile giriş ise tarayıcıya gidip "pencere engellendi" diyordu.
const ICERIDE_ACILAN_HOSTLAR = new Set([
  PANEL_HOST,
  "artful-guru-474421-f9.firebaseapp.com",
  "appleid.apple.com",
  "accounts.google.com",
  "oauth2.googleapis.com",
  "www.googleapis.com",
  "drive.google.com",
  "docs.google.com",
]);

function iceridenAcilir(url) {
  try {
    const u = new URL(url);
    if (u.protocol !== "https:") return false;
    // Yalnızca listedeki adresler: sites.google.com gibi kullanıcı içeriği
    // barındıran Google alan adları uygulama penceresinde açılmaz.
    return ICERIDE_ACILAN_HOSTLAR.has(u.hostname);
  } catch (e) {
    return false;
  }
}

function httpsZorla(url) {
  try {
    const u = new URL(url);
    if (u.hostname === PANEL_HOST && u.protocol === "http:") {
      u.protocol = "https:";
      return u.toString();
    }
  } catch (e) {
    // URL çözümlenemezse olduğu gibi bırak.
  }
  return url;
}

let mainWindow = null;

// ---------------------------------------------------------------------------
// Güncelleme kontrolü: GitHub'daki en yeni masaüstü sürümü (windows-v* /
// macos-v*) bu sürümden yeniyse kullanıcıya bildirilir ve indirme sayfası
// varsayılan tarayıcıda açılır. Kurulum kullanıcı onayıyla yapılır.
// ---------------------------------------------------------------------------
const RELEASES_API = "https://api.github.com/repos/aligokten/Mimarl-k-Dosya-Takip/releases?per_page=30";
const RELEASE_TAG_PREFIX = process.platform === "darwin" ? "macos-v" : "windows-v";
const UPDATE_INTERVAL_MS = 6 * 60 * 60 * 1000;
let bildirilenSurum = null;

function surumParcala(v) {
  const m = /^(\d+)\.(\d+)\.(\d+)$/.exec(String(v || "").trim());
  return m ? m.slice(1).map(Number) : null;
}

function dahaYeni(a, b) {
  const x = surumParcala(a);
  const y = surumParcala(b);
  if (!x || !y) return false;
  for (let i = 0; i < 3; i++) {
    if (x[i] !== y[i]) return x[i] > y[i];
  }
  return false;
}

async function guncellemeKontrol() {
  try {
    const resp = await net.fetch(RELEASES_API, {
      headers: { Accept: "application/vnd.github+json", "User-Agent": "Ruhsat360-Desktop" },
    });
    if (!resp.ok) return;
    const releases = await resp.json();
    const adaylar = (Array.isArray(releases) ? releases : [])
      .filter((r) => !r.draft && !r.prerelease && String(r.tag_name || "").startsWith(RELEASE_TAG_PREFIX))
      .map((r) => ({ surum: String(r.tag_name).slice(RELEASE_TAG_PREFIX.length), sayfa: r.html_url }))
      .filter((r) => surumParcala(r.surum));
    let enYeni = null;
    for (const r of adaylar) {
      if (!enYeni || dahaYeni(r.surum, enYeni.surum)) enYeni = r;
    }
    if (!enYeni || !dahaYeni(enYeni.surum, app.getVersion()) || bildirilenSurum === enYeni.surum) return;
    // Yalnızca bu deponun sürüm sayfası açılır.
    if (!String(enYeni.sayfa || "").startsWith("https://github.com/aligokten/Mimarl-k-Dosya-Takip/releases/")) return;
    bildirilenSurum = enYeni.surum;
    const { response } = await dialog.showMessageBox(mainWindow ?? undefined, {
      type: "info",
      buttons: ["İndir", "Daha sonra"],
      defaultId: 0,
      cancelId: 1,
      title: "Ruhsat360 güncellemesi",
      message: `Ruhsat360 ${enYeni.surum} yayınlandı.`,
      detail: `Kullandığınız sürüm ${app.getVersion()}. Güvenlik düzeltmeleri için yeni sürümü indirip kurmanız önerilir.`,
    });
    if (response === 0) shell.openExternal(enYeni.sayfa);
  } catch (e) {
    // Ağ yoksa ya da GitHub yanıt vermezse sessizce geç.
  }
}

function createMainWindow() {
  mainWindow = new BrowserWindow({
    width: 1320,
    height: 860,
    minWidth: 1100,
    minHeight: 720,
    title: "Ruhsat360",
    icon: ICON_PATH,
    autoHideMenuBar: true,
    // Panelin koyu zemini (webapp/src/index.css); pencere açılırken bir kare
    // boyunca farklı bir renk görünmesin.
    backgroundColor: "#161316",
    webPreferences: {
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: true,
      webSecurity: true
    }
  });

  mainWindow.webContents.setUserAgent(USER_AGENT);

  mainWindow.loadURL(PANEL_URL);

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    // Panelin önceden açtığı boş sekme (about:blank) dışarıya gönderilmez;
    // aksi halde Windows "about bağlantısını açacak uygulama" uyarısı gösterir.
    if (!url || url.startsWith("about:")) {
      return { action: "deny" };
    }
    const hedef = httpsZorla(url);
    if (iceridenAcilir(hedef)) {
      return { action: "allow" };
    }

    if (/^(https?:|mailto:|tel:)/i.test(hedef)) shell.openExternal(hedef);
    return { action: "deny" };
  });

  mainWindow.webContents.on("will-navigate", (event, url) => {
    // Panele http ile gidilmeye çalışılırsa engelleyip https'e taşı.
    const hedef = httpsZorla(url);
    if (hedef !== url) {
      event.preventDefault();
      mainWindow.loadURL(hedef);
      return;
    }

    if (iceridenAcilir(url)) {
      return;
    }

    event.preventDefault();
    if (/^(https?:|mailto:|tel:)/i.test(url)) shell.openExternal(url);
  });

  mainWindow.on("closed", () => {
    mainWindow = null;
  });
}

app.whenReady().then(() => {
  session.defaultSession.setPermissionRequestHandler((webContents, permission, callback) => {
    const allowedPermissions = ["notifications"];
    callback(allowedPermissions.includes(permission));
  });

  // Son güvenlik ağı: panele giden her http isteği, kaynağı ne olursa olsun
  // (yönlendirme, eski önbellek, elle girilen adres) ağ katmanında https'e
  // çevrilir.
  session.defaultSession.webRequest.onBeforeRequest(
    { urls: [`http://${PANEL_HOST}/*`] },
    (details, callback) => {
      const hedef = httpsZorla(details.url);
      if (hedef !== details.url) {
        callback({ redirectURL: hedef });
        return;
      }
      callback({});
    }
  );

  createMainWindow();

  if (app.isPackaged) {
    setTimeout(guncellemeKontrol, 10 * 1000);
    setInterval(guncellemeKontrol, UPDATE_INTERVAL_MS);
  }

  app.on("activate", () => {
    if (BrowserWindow.getAllWindows().length === 0) {
      createMainWindow();
    }
  });
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") {
    app.quit();
  }
});
