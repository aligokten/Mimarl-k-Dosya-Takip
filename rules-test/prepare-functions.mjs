// Functions emülatörü için hazırlık: bağımlılıkları kurar ve fonksiyonların
// tanımladığı sırlar (secrets) için sahte değerler içeren .secret.local
// dosyası oluşturur. Bu dosya git'e eklenmez ve gerçek değer içermez.
import { existsSync, writeFileSync } from "node:fs";
import { execSync } from "node:child_process";

const functionsDir = new URL("../functions/", import.meta.url);
execSync("npm install --no-audit --no-fund", { cwd: functionsDir, stdio: "inherit" });

const secretFile = new URL(".secret.local", functionsDir);
if (!existsSync(secretFile)) {
  writeFileSync(secretFile, "MAIL_BRIDGE_URL=http://127.0.0.1:9/\nMAIL_BRIDGE_SECRET=test\n");
}

// Yalnızca emülatör: App Store imzası olmadan test yükü kabul edilir
// (index.js appStoreTestBypass; üretimde FUNCTIONS_EMULATOR hiç "true" olmaz).
writeFileSync(new URL(".env.local", functionsDir), "APPSTORE_TEST_BYPASS=1\n");
