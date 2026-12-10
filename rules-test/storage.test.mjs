// Firebase Storage kuralları — proje evrakları.
// Çalıştırma: cd rules-test && npm run test:functions   (Java gerekir)
import { readFileSync } from "node:fs";
import { test, before, after, beforeEach } from "node:test";
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from "@firebase/rules-unit-testing";
import { doc, setDoc } from "firebase/firestore";

const PROJECT_ID = "demo-ruhsat360";
let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: readFileSync(new URL("./firestore.rules", import.meta.url), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
    storage: {
      rules: readFileSync(new URL("../webapp/storage.rules", import.meta.url), "utf8"),
      host: "127.0.0.1",
      port: 9199,
    },
  });
});

after(async () => env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.clearStorage();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "offices/o1"), { name: "Ofis 1", ownerUid: "owner", accessStatus: "ACTIVE" });
    await setDoc(doc(db, "offices/o1/members/emp"), { uid: "emp", role: "STAFF" });
    await setDoc(doc(db, "offices/o2"), { name: "Ofis 2", ownerUid: "other", accessStatus: "ACTIVE" });
    await setDoc(doc(db, "offices/o2/members/other"), { uid: "other", role: "ADMIN" });
    await setDoc(doc(db, "offices/o3"), { name: "Pasif", ownerUid: "x", accessStatus: "EXPIRED", subscriptionStatus: "EXPIRED" });
    await setDoc(doc(db, "offices/o3/members/emp3"), { uid: "emp3", role: "STAFF" });
  });
});

const PDF = new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d]); // "%PDF-"
const docPath = (office, name = "a.pdf") => `offices/${office}/projects/p1/documents/${name}`;
const storageAs = (uid) => env.authenticatedContext(uid).storage();

async function seedFile(path, contentType = "application/pdf") {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.storage().ref(path).put(PDF, { contentType });
  });
}

test("ofis üyesi kendi ofisine PDF yükler ve okur", async () => {
  const storage = storageAs("emp");
  await assertSucceeds(storage.ref(docPath("o1")).put(PDF, { contentType: "application/pdf" }));
  await assertSucceeds(storage.ref(docPath("o1")).getMetadata());
});

test("ofis üyesi görsel yükleyebilir", async () => {
  await assertSucceeds(storageAs("emp").ref(docPath("o1", "tarama.jpg")).put(PDF, { contentType: "image/jpeg" }));
});

test("ofis üyesi DWG ve DXF çizim yükleyebilir", async () => {
  const storage = storageAs("emp");
  await assertSucceeds(storage.ref(docPath("o1", "vaziyet.dwg")).put(PDF, { contentType: "application/acad" }));
  await assertSucceeds(storage.ref(docPath("o1", "aplikasyon.dxf")).put(PDF, { contentType: "application/dxf" }));
});

test("ofis üyesi Word, Excel ve ZIP evrak yükleyebilir", async () => {
  const storage = storageAs("emp");
  await assertSucceeds(storage.ref(docPath("o1", "sozlesme.docx")).put(PDF, {
    contentType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  }));
  await assertSucceeds(storage.ref(docPath("o1", "metraj.xlsx")).put(PDF, {
    contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  }));
  await assertSucceeds(storage.ref(docPath("o1", "paket.zip")).put(PDF, { contentType: "application/zip" }));
});

test("vekaletname: ofis üyesi yükler ve okur, başka ofis erişemez", async () => {
  const path = "offices/o1/contacts/c1/vekaletname.pdf";
  await assertSucceeds(storageAs("emp").ref(path).put(PDF, { contentType: "application/pdf" }));
  await assertSucceeds(storageAs("emp").ref(path).getMetadata());
  await assertFails(storageAs("other").ref(path).getMetadata());
  await assertFails(storageAs("other").ref("offices/o1/contacts/c1/b.pdf").put(PDF, { contentType: "application/pdf" }));
  await assertFails(storageAs("emp").ref("offices/o1/contacts/c1/x.html").put(PDF, { contentType: "text/html" }));
});

test("AÇIK (D5): HTML/SVG gibi etkin içerik hiçbir yola yüklenemez", async () => {
  const storage = storageAs("emp");
  await assertFails(storage.ref("offices/o1/chat/a.html").put(PDF, { contentType: "text/html" }));
  await assertFails(storage.ref("offices/o1/chat/a.svg").put(PDF, { contentType: "image/svg+xml" }));
  await assertFails(storage.ref("offices/o1/chat/a.js").put(PDF, { contentType: "application/javascript" }));
  await assertFails(storage.ref(docPath("o1", "a.svg")).put(PDF, { contentType: "image/svg+xml" }));
  await assertFails(storage.ref("offices/o1/contacts/c1/a.svg").put(PDF, { contentType: "image/svg+xml" }));
  await assertSucceeds(storage.ref("offices/o1/chat/plan.dwg").put(PDF, { contentType: "application/octet-stream" }));
  await assertSucceeds(storage.ref("offices/o1/chat/rapor.docx").put(PDF, {
    contentType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  }));
});

test("AÇIK: izin verilmeyen evrak türü yüklenemez", async () => {
  await assertFails(storageAs("emp").ref(docPath("o1", "x.html")).put(PDF, { contentType: "text/html" }));
});

test("ofis üyesi evrakı silebilir", async () => {
  await seedFile(docPath("o1"));
  await assertSucceeds(storageAs("emp").ref(docPath("o1")).delete());
});

test("AÇIK: başka ofisin üyesi okuyamaz, yükleyemez, silemez", async () => {
  await seedFile(docPath("o1"));
  const storage = storageAs("other");
  await assertFails(storage.ref(docPath("o1")).getMetadata());
  await assertFails(storage.ref(docPath("o1", "b.pdf")).put(PDF, { contentType: "application/pdf" }));
  await assertFails(storage.ref(docPath("o1")).delete());
});

test("AÇIK: giriş yapmamış kullanıcı erişemez", async () => {
  await seedFile(docPath("o1"));
  const storage = env.unauthenticatedContext().storage();
  await assertFails(storage.ref(docPath("o1")).getMetadata());
});

test("AÇIK: izin verilmeyen dosya türü yüklenemez", async () => {
  const storage = storageAs("emp");
  await assertFails(storage.ref(docPath("o1", "x.html")).put(PDF, { contentType: "text/html" }));
  await assertFails(storage.ref(docPath("o1", "x.exe")).put(PDF, { contentType: "application/x-msdownload" }));
  await assertFails(storage.ref(docPath("o1", "x.svg")).put(PDF, { contentType: "text/xml" }));
});

test("AÇIK: yüklenmiş evrakın üzerine yazılamaz", async () => {
  await seedFile(docPath("o1"));
  await assertFails(storageAs("emp").ref(docPath("o1")).put(PDF, { contentType: "application/pdf" }));
});

test("AÇIK: erişimi aktif olmayan ofise yüklenemez", async () => {
  await assertFails(storageAs("emp3").ref(docPath("o3")).put(PDF, { contentType: "application/pdf" }));
});

// ---------------------------------------------------------------------------
// Ofis sohbeti dosyaları ve eski yollar
// ---------------------------------------------------------------------------
const chatPath = (office, name = "x-dosya.pdf") => `offices/${office}/chat/${name}`;

test("sohbet: ofis üyesi dosya yükler ve okur", async () => {
  const storage = storageAs("emp");
  await assertSucceeds(storage.ref(chatPath("o1")).put(PDF, { contentType: "application/pdf" }));
  await assertSucceeds(storage.ref(chatPath("o1")).getMetadata());
});

test("AÇIK: sohbet dosyasını başka ofisin üyesi okuyamaz/yükleyemez", async () => {
  await seedFile(chatPath("o1"));
  const storage = storageAs("other");
  await assertFails(storage.ref(chatPath("o1")).getMetadata());
  await assertFails(storage.ref(chatPath("o1", "y.pdf")).put(PDF, { contentType: "application/pdf" }));
});

test("sohbet: dosyayı yalnızca ofis yöneticisi silebilir", async () => {
  await seedFile(chatPath("o1"));
  await assertFails(storageAs("emp").ref(chatPath("o1")).delete());
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/members/adm"), { uid: "adm", role: "ADMIN" });
  });
  await assertSucceeds(storageAs("adm").ref(chatPath("o1")).delete());
});

test("sohbet: kişi kendi yüklediği dosyayı siler, başkasınınkini silemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.storage().ref(chatPath("o1", "kendi.pdf")).put(PDF, { contentType: "application/pdf", customMetadata: { uid: "emp" } });
    await ctx.storage().ref(chatPath("o1", "baskasi.pdf")).put(PDF, { contentType: "application/pdf", customMetadata: { uid: "adm" } });
  });
  await assertSucceeds(storageAs("emp").ref(chatPath("o1", "kendi.pdf")).delete());
  await assertFails(storageAs("emp").ref(chatPath("o1", "baskasi.pdf")).delete());
});

test("AÇIK: sohbet dosyası başkası adına (uid meta verisi) yüklenemez", async () => {
  await assertFails(storageAs("emp").ref(chatPath("o1", "sahte.pdf")).put(PDF, { contentType: "application/pdf", customMetadata: { uid: "adm" } }));
  await assertSucceeds(storageAs("emp").ref(chatPath("o1", "dogru.pdf")).put(PDF, { contentType: "application/pdf", customMetadata: { uid: "emp" } }));
});

test("AÇIK: eski chat/ ve mevzuat/ yollarına yeni dosya yüklenemez", async () => {
  const storage = storageAs("emp");
  await assertFails(storage.ref("chat/yeni.pdf").put(PDF, { contentType: "application/pdf" }));
  await assertFails(storage.ref("mevzuat/yeni.pdf").put(PDF, { contentType: "application/pdf" }));
});

test("AÇIK (H4): eski chat/ ve mevzuat/ dosyaları okunamaz, listelenemez, silinemez", async () => {
  await seedFile("chat/eski.pdf");
  await seedFile("mevzuat/eski.pdf");
  const storage = storageAs("emp");
  await assertFails(storage.ref("chat/eski.pdf").getMetadata());
  await assertFails(storage.ref("chat").listAll());
  await assertFails(storage.ref("mevzuat/eski.pdf").delete());
});

test("AÇIK (H3): deneme süresi biten ofise dosya yüklenemez ve okunamaz", async () => {
  await seedFile(docPath("o1"));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1"), { plan: "TRIAL", accessUntil: "2020-01-01" }, { merge: true });
  });
  const storage = storageAs("emp");
  await assertFails(storage.ref(docPath("o1")).getMetadata());
  await assertFails(storage.ref(docPath("o1", "yeni.pdf")).put(PDF, { contentType: "application/pdf" }));
});

// ---------------------------------------------------------------------------
// İzin talebi rapor taraması: offices/{o}/leave/{uid}/...
// ---------------------------------------------------------------------------

test("izin raporu: çalışan kendi klasörüne yükler, kendisi ve yönetici okur", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/members/adm"), { uid: "adm", role: "ADMIN" });
  });
  const path = "offices/o1/leave/emp/rapor.pdf";
  await assertSucceeds(storageAs("emp").ref(path).put(PDF, { contentType: "application/pdf" }));
  await assertSucceeds(storageAs("emp").ref(path).getMetadata());
  await assertSucceeds(storageAs("adm").ref(path).getMetadata());
});

test("AÇIK: izin raporunu başka çalışan okuyamaz, başkası adına yüklenemez", async () => {
  await seedFile("offices/o1/leave/emp/rapor.pdf");
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/members/emp2"), { uid: "emp2", role: "STAFF" });
  });
  await assertFails(storageAs("emp2").ref("offices/o1/leave/emp/rapor.pdf").getMetadata());
  await assertFails(storageAs("emp2").ref("offices/o1/leave/emp/sahte.pdf").put(PDF, { contentType: "application/pdf" }));
  await assertFails(storageAs("emp").ref("offices/o1/leave/emp/x.html").put(PDF, { contentType: "text/html" }));
});

test("ofis evrakı: yönetici yükler, üye okur, başka ofis erişemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/members/owner"), { uid: "owner", role: "ADMIN" });
  });
  const path = "offices/o1/officeDocuments/vergi-levhasi.pdf";
  await assertFails(storageAs("emp").ref("offices/o1/officeDocuments/x.pdf").put(PDF, { contentType: "application/pdf" }));
  await assertSucceeds(storageAs("owner").ref(path).put(PDF, { contentType: "application/pdf" }));
  await assertSucceeds(storageAs("emp").ref(path).getMetadata());
  await assertFails(storageAs("other").ref(path).getMetadata());
  await assertFails(storageAs("owner").ref("offices/o1/officeDocuments/a.html").put(PDF, { contentType: "text/html" }));
  await assertFails(storageAs("emp").ref(path).delete());
  await assertSucceeds(storageAs("owner").ref(path).delete());
});
