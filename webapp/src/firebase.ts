import { initializeApp, type FirebaseApp } from "firebase/app";
import { initializeAppCheck, ReCaptchaEnterpriseProvider } from "firebase/app-check";
import { LIVE_APP_CHECK_SITE_KEY } from "./firebase-config";
import {
  getAuth,
  connectAuthEmulator,
  GoogleAuthProvider,
  OAuthProvider,
  type Auth,
} from "firebase/auth";
import {
  initializeFirestore,
  connectFirestoreEmulator,
  type Firestore,
} from "firebase/firestore";
import {
  getStorage,
  connectStorageEmulator,
  type FirebaseStorage,
} from "firebase/storage";
import {
  getFunctions,
  connectFunctionsEmulator,
  type Functions,
} from "firebase/functions";
import {
  BUILTIN_FIREBASE_CONFIG,
  type FirebaseConfig,
} from "./firebase-config";

const CONFIG_KEY = "mimarlik-firebase-config";

export function getStoredConfig(): FirebaseConfig | null {
  // SaaS kullanımında Firebase projesi sabittir.
  // Tarayıcıda daha önce kaydedilmiş eski config değerleri
  // yanlış authDomain yönlendirmesi oluşturabileceği için kullanılmaz.
  try {
    localStorage.removeItem(CONFIG_KEY);
  } catch {
    // yoksay
  }

  const b = BUILTIN_FIREBASE_CONFIG;
  if (b.apiKey && b.projectId && b.appId && b.authDomain) {
    return b as FirebaseConfig;
  }
  return null;
}
export function saveConfig(config: FirebaseConfig) {
  localStorage.setItem(CONFIG_KEY, JSON.stringify(config));
}

export function clearConfig() {
  localStorage.removeItem(CONFIG_KEY);
}

export function isConfigured(): boolean {
  return getStoredConfig() !== null || useEmulator();
}

export function useEmulator(): boolean {
  return (
    localStorage.getItem("mimarlik-use-emulator") === "1" ||
    new URLSearchParams(location.search).get("emulator") === "1"
  );
}

let app: FirebaseApp | null = null;
let authInstance: Auth | null = null;
let dbInstance: Firestore | null = null;
let storageInstance: FirebaseStorage | null = null;
let functionsInstance: Functions | null = null;

// Cloud Functions bölgesi (functions/index.js ile aynı olmalı).
const FUNCTIONS_REGION = "europe-west1";

export const googleProvider = new GoogleAuthProvider();

// Apple ile Giriş (App Store 4.8 — native uygulamayla aynı hesaplar).
export const appleProvider = new OAuthProvider("apple.com");
appleProvider.addScope("email");
appleProvider.addScope("name");
appleProvider.setCustomParameters({ locale: "tr_TR" });

// App Check: Firebase'e yalnızca bu panelden gelen istekleri kanıtlar
// (reCAPTCHA Enterprise, görünmez). Anahtar tanımlı değilse atlanır.
// Yerel geliştirmede konsola yazılan hata ayıklama belirteci Firebase
// konsolunda App Check → Hata ayıklama belirteçleri'ne eklenmelidir.
function startAppCheck(firebaseApp: FirebaseApp, projectId: string, emulator: boolean) {
  if (emulator || projectId !== "artful-guru-474421-f9" || !LIVE_APP_CHECK_SITE_KEY) return;
  if (location.hostname === "localhost" || location.hostname === "127.0.0.1") {
    (self as unknown as { FIREBASE_APPCHECK_DEBUG_TOKEN?: boolean }).FIREBASE_APPCHECK_DEBUG_TOKEN = true;
  }
  try {
    initializeAppCheck(firebaseApp, {
      provider: new ReCaptchaEnterpriseProvider(LIVE_APP_CHECK_SITE_KEY),
      isTokenAutoRefreshEnabled: true,
    });
  } catch (err) {
    console.warn("App Check başlatılamadı", err);
  }
}

function ensureApp(): FirebaseApp {
  if (app) return app;
  const emulator = useEmulator();
  const config = emulator
    ? {
        apiKey: "demo-key",
        authDomain: "demo-mimarlik.firebaseapp.com",
        projectId: "demo-mimarlik",
        appId: "demo-app",
      }
    : getStoredConfig();
  if (!config) {
    throw new Error("Firebase yapılandırması bulunamadı.");
  }
  app = initializeApp(config);
  startAppCheck(app, config.projectId, emulator);
  authInstance = getAuth(app);
  // ignoreUndefinedProperties: iç içe (ör. documents[].url) undefined alanlar
  // Firestore yazımını reddetmesin; tanımsız alanlar sessizce atlanır.
  dbInstance = initializeFirestore(app, { ignoreUndefinedProperties: true });
  storageInstance = getStorage(app);
  functionsInstance = getFunctions(app, FUNCTIONS_REGION);
  if (emulator) {
    connectAuthEmulator(authInstance, "http://127.0.0.1:9099", {
      disableWarnings: true,
    });
    connectFirestoreEmulator(dbInstance, "127.0.0.1", 8085);
    connectStorageEmulator(storageInstance, "127.0.0.1", 9199);
    connectFunctionsEmulator(functionsInstance, "127.0.0.1", 5001);
  }
  return app;
}

export function auth(): Auth {
  ensureApp();
  return authInstance!;
}

export function db(): Firestore {
  ensureApp();
  return dbInstance!;
}

export function storage(): FirebaseStorage {
  ensureApp();
  return storageInstance!;
}

export function functions(): Functions {
  ensureApp();
  return functionsInstance!;
}
