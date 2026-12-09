// acceptPasswordInvite Cloud Function — entegrasyon testleri.
// Çalıştırma: cd rules-test && npm run test:functions   (Java gerekir)
// Auth, Firestore ve Functions emülatörlerinde çalışır; canlıya dokunmaz.
import { readFileSync } from "node:fs";
import { test, before, after, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { initializeTestEnvironment } from "@firebase/rules-unit-testing";
import { initializeApp, deleteApp } from "firebase/app";
import { getAuth, connectAuthEmulator, createUserWithEmailAndPassword, signInWithEmailAndPassword } from "firebase/auth";
import { getFunctions, connectFunctionsEmulator, httpsCallable } from "firebase/functions";
import { getStorage, connectStorageEmulator, ref, uploadBytes } from "firebase/storage";
import { doc, getDoc, setDoc, updateDoc, deleteDoc, deleteField, collection, getDocs } from "firebase/firestore";

const PROJECT_ID = "demo-ruhsat360";
let env;
const apps = [];

before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: readFileSync(new URL("./firestore.rules", import.meta.url), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
  });
});

after(async () => {
  await Promise.all(apps.map((a) => deleteApp(a)));
  await env.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
  await fetch(`http://127.0.0.1:9099/emulator/v1/projects/${PROJECT_ID}/accounts`, { method: "DELETE" });
  await seed({});
});

async function seed({ office = {}, extraMembers = 0, inviteRole = "STAFF" }) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "offices/o1"), {
      name: "Test Ofis", ownerUid: "owner", accessStatus: "ACTIVE", maxMembers: 10, ...office,
    });
    await setDoc(doc(db, "offices/o1/members/owner"), { uid: "owner", email: "owner@x.com", role: "ADMIN" });
    for (let i = 0; i < extraMembers; i++) {
      await setDoc(doc(db, `offices/o1/members/m${i}`), { uid: `m${i}`, email: `m${i}@x.com`, role: "STAFF" });
    }
    await setDoc(doc(db, "offices/o1/invites/yeni@x.com"), {
      email: "yeni@x.com", tempPassword: "Gecici123", role: inviteRole, displayName: "Yeni Çalışan", status: "PENDING",
    });
    await setDoc(doc(db, "employeeInvites/yeni@x.com"), {
      email: "yeni@x.com", role: inviteRole, displayName: "Yeni Çalışan", officeId: "o1", status: "PENDING",
    });
    await setDoc(doc(db, "offices/o1/serviceTypes/t1"), {
      name: "Yapı Ruhsatı",
      stages: [{ id: "a1", name: "İmar durumu" }, { id: "a2", name: "Proje onayı" }],
    });
    await setDoc(doc(db, "offices/o1/projects/p1"), {
      name: "Burgaz Konut", status: "DEVAM_EDIYOR", clientId: "c1",
      district: "Milas", ada: "101", parsel: "5",
      services: [{ id: "s1", serviceTypeId: "t1", status: "DEVAM_EDIYOR", completedStageIds: [] }],
      documents: [], noteList: [], memberIds: ["owner"],
      shareEnabled: true, shareToken: "tok1",
      createdAt: "2026-11-01T10:00:00.000Z", updatedAt: "2026-11-01T10:00:00.000Z",
    });
  });
}

async function adminGet(path) {
  let data = null;
  await env.withSecurityRulesDisabled(async (ctx) => {
    const snap = await getDoc(doc(ctx.firestore(), path));
    data = snap.exists() ? snap.data() : null;
  });
  return data;
}

// Her çağrı için ayrı bir istemci uygulaması: e-posta/şifre hesabı açar
// ve acceptPasswordInvite fonksiyonunu çağırır.
async function signUpAndAccept(email, accountPassword, invitePassword = accountPassword) {
  const app = initializeApp({ apiKey: "demo-key", projectId: PROJECT_ID, appId: "demo-app" }, `t-${apps.length}`);
  apps.push(app);
  const auth = getAuth(app);
  connectAuthEmulator(auth, "http://127.0.0.1:9099", { disableWarnings: true });
  const fns = getFunctions(app, "europe-west1");
  connectFunctionsEmulator(fns, "127.0.0.1", 5001);
  const cred = await createUserWithEmailAndPassword(auth, email, accountPassword);
  const call = httpsCallable(fns, "acceptPasswordInvite");
  return { uid: cred.user.uid, call: () => call({ password: invitePassword }) };
}

async function expectCode(promise, code) {
  await assert.rejects(promise, (err) => {
    assert.equal(err.code, `functions/${code}`, `beklenen ${code}, gelen ${err.code}: ${err.message}`);
    return true;
  });
}

test("doğru geçici şifreyle üyelik oluşur, davet silinir", async () => {
  const { uid, call } = await signUpAndAccept("yeni@x.com", "Gecici123");
  const res = await call();
  assert.equal(res.data.officeId, "o1");
  assert.equal(res.data.role, "STAFF");

  const member = await adminGet(`offices/o1/members/${uid}`);
  assert.equal(member.email, "yeni@x.com");
  assert.equal(member.role, "STAFF");
  assert.equal(member.displayName, "Yeni Çalışan");
  assert.equal(member.mustChangePassword, true);

  const index = await adminGet(`userOfficeIndex/${uid}`);
  assert.equal(index.primaryOfficeId, "o1");

  assert.equal(await adminGet("offices/o1/invites/yeni@x.com"), null);
  assert.equal(await adminGet("employeeInvites/yeni@x.com"), null);
});

test("davetteki rol (ADMIN) korunur, istemci rol seçemez", async () => {
  await seed({ inviteRole: "ADMIN" });
  const { uid, call } = await signUpAndAccept("yeni@x.com", "Gecici123");
  await call();
  assert.equal((await adminGet(`offices/o1/members/${uid}`)).role, "ADMIN");
});

test("daha önce başka ofis kaydı olan kullanıcı da katılabilir (dizin güncellenir)", async () => {
  const { uid, call } = await signUpAndAccept("yeni@x.com", "Gecici123");
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), `userOfficeIndex/${uid}`), {
      uid, email: "yeni@x.com", primaryOfficeId: "eski", officeIds: ["eski"],
      offices: { eski: { officeId: "eski", role: "STAFF", status: "ACTIVE" } },
    });
  });
  await call();
  const index = await adminGet(`userOfficeIndex/${uid}`);
  assert.equal(index.primaryOfficeId, "o1");
  assert.deepEqual([...index.officeIds].sort(), ["eski", "o1"]);
  assert.equal(index.offices.o1.role, "STAFF");
  assert.equal(index.offices.eski.officeId, "eski");
});

test("yanlış geçici şifre reddedilir ve deneme sayılır", async () => {
  const { uid, call } = await signUpAndAccept("yeni@x.com", "Tahmin999");
  await expectCode(call(), "permission-denied");
  assert.equal(await adminGet(`offices/o1/members/${uid}`), null);
  assert.equal((await adminGet("employeeInvites/yeni@x.com")).failedAttempts, 1);
});

test("5 hatalı denemeden sonra doğru şifre de kabul edilmez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "employeeInvites/yeni@x.com"), { failedAttempts: 5 }, { merge: true });
  });
  const { uid, call } = await signUpAndAccept("yeni@x.com", "Gecici123");
  await expectCode(call(), "resource-exhausted");
  assert.equal(await adminGet(`offices/o1/members/${uid}`), null);
});

test("davet edilmemiş e-posta reddedilir", async () => {
  const { call } = await signUpAndAccept("baska@x.com", "Gecici123");
  await expectCode(call(), "not-found");
});

test("kullanıcı limiti doluysa üyelik oluşmaz", async () => {
  await seed({ office: { maxMembers: 3 }, extraMembers: 2 }); // owner + 2 = 3
  const { uid, call } = await signUpAndAccept("yeni@x.com", "Gecici123");
  await expectCode(call(), "failed-precondition");
  assert.equal(await adminGet(`offices/o1/members/${uid}`), null);
});

test("aboneliği aktif olmayan ofise katılınamaz", async () => {
  await seed({ office: { accessStatus: "EXPIRED", subscriptionStatus: "EXPIRED" } });
  const { call } = await signUpAndAccept("yeni@x.com", "Gecici123");
  await expectCode(call(), "failed-precondition");
});

test("giriş yapmadan çağrılamaz", async () => {
  const app = initializeApp({ apiKey: "demo-key", projectId: PROJECT_ID, appId: "demo-app" }, "anon");
  apps.push(app);
  const fns = getFunctions(app, "europe-west1");
  connectFunctionsEmulator(fns, "127.0.0.1", 5001);
  await expectCode(httpsCallable(fns, "acceptPasswordInvite")({ password: "Gecici123" }), "unauthenticated");
});

test("istemci geçici şifreyi göremez (e-posta doğrulanmamış hesap)", async () => {
  const unverified = env.authenticatedContext("sahte", { email: "yeni@x.com", email_verified: false }).firestore();
  await assert.rejects(getDoc(doc(unverified, "offices/o1/invites/yeni@x.com")));
  await assert.rejects(getDoc(doc(unverified, "employeeInvites/yeni@x.com")));
});

// ---------------------------------------------------------------------------
// setProjectStage / addProjectNote
// ---------------------------------------------------------------------------

async function countDocs(path) {
  let n = 0;
  await env.withSecurityRulesDisabled(async (ctx) => {
    n = (await getDocs(collection(ctx.firestore(), path))).size;
  });
  return n;
}

async function listDocs(path) {
  let list = [];
  await env.withSecurityRulesDisabled(async (ctx) => {
    list = (await getDocs(collection(ctx.firestore(), path))).docs.map((d) => d.data());
  });
  return list;
}

// Ofis üyesi bir çalışan hesabı açar ve fonksiyon çağırıcısını döndürür.
async function staffCaller(email = "personel@x.com", { member = true } = {}) {
  const app = initializeApp({ apiKey: "demo-key", projectId: PROJECT_ID, appId: "demo-app" }, `s-${apps.length}`);
  apps.push(app);
  const auth = getAuth(app);
  connectAuthEmulator(auth, "http://127.0.0.1:9099", { disableWarnings: true });
  const fns = getFunctions(app, "europe-west1");
  connectFunctionsEmulator(fns, "127.0.0.1", 5001);
  const cred = await createUserWithEmailAndPassword(auth, email, "Sifre123");
  if (member) {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), `offices/o1/members/${cred.user.uid}`), {
        uid: cred.user.uid, email, displayName: "Test Personel", role: "STAFF",
      });
    });
  }
  const storage = getStorage(app, "gs://demo-ruhsat360.appspot.com");
  connectStorageEmulator(storage, "127.0.0.1", 9199);
  return {
    uid: cred.user.uid,
    upload: (path, contentType = "application/pdf") =>
      uploadBytes(ref(storage, path), new Uint8Array([0x25, 0x50, 0x44, 0x46]), { contentType }),
    addDocument: (data) =>
      httpsCallable(fns, "addProjectDocument")({
        officeId: "o1", projectId: "p1", contentType: "application/pdf", size: 4, ...data,
      }),
    stage: (data) => httpsCallable(fns, "setProjectStage")({ officeId: "o1", projectId: "p1", serviceId: "s1", ...data }),
    note: (text) => httpsCallable(fns, "addProjectNote")({ officeId: "o1", projectId: "p1", text }),
  };
}

test("aşama işaretlenir; hareket, bildirim ve takip kopyası web ile aynı yazılır", async () => {
  const me = await staffCaller();
  const res = await me.stage({ stageId: "a1", done: true });
  assert.equal(res.data.changed, true);

  const project = await adminGet("offices/o1/projects/p1");
  assert.deepEqual(project.services[0].completedStageIds, ["a1"]);
  assert.notEqual(project.updatedAt, "2026-11-01T10:00:00.000Z");

  const acts = await listDocs("offices/o1/projects/p1/activities");
  assert.equal(acts.length, 1);
  assert.equal(acts[0].type, "ASAMA_TAMAMLANDI");
  assert.equal(acts[0].text, 'Yapı Ruhsatı · "İmar durumu" tamamlandı');
  assert.equal(acts[0].byName, "Test Personel");
  assert.equal(acts[0].projectName, "Burgaz Konut");
  assert.equal(await countDocs("offices/o1/activity"), 1);

  const notes = await listDocs("offices/o1/notifications");
  assert.equal(notes.length, 1);
  assert.equal(notes[0].forUid, "owner");

  const share = await adminGet("publicShares/tok1");
  assert.equal(share.percent, 50);
  assert.equal(share.officeName, "Test Ofis");
  assert.deepEqual(share.services[0].stages, [
    { name: "İmar durumu", done: true },
    { name: "Proje onayı", done: false },
  ]);
});

test("aynı aşamayı tekrar işaretlemek ikinci kayıt üretmez", async () => {
  const me = await staffCaller();
  await me.stage({ stageId: "a1", done: true });
  const second = await me.stage({ stageId: "a1", done: true });
  assert.equal(second.data.changed, false);
  assert.equal(await countDocs("offices/o1/projects/p1/activities"), 1);
});

test("aşama geri alınır", async () => {
  const me = await staffCaller();
  await me.stage({ stageId: "a1", done: true });
  await me.stage({ stageId: "a1", done: false });
  const project = await adminGet("offices/o1/projects/p1");
  assert.deepEqual(project.services[0].completedStageIds, []);
  const types = (await listDocs("offices/o1/projects/p1/activities")).map((a) => a.type).sort();
  assert.deepEqual(types, ["ASAMA_GERI_ALINDI", "ASAMA_TAMAMLANDI"]);
});

test("var olmayan aşama reddedilir", async () => {
  const me = await staffCaller();
  await expectCode(me.stage({ stageId: "yok", done: true }), "not-found");
});

test("ofis üyesi olmayan kullanıcı aşama işaretleyemez", async () => {
  const outsider = await staffCaller("disari@x.com", { member: false });
  await expectCode(outsider.stage({ stageId: "a1", done: true }), "permission-denied");
  assert.deepEqual((await adminGet("offices/o1/projects/p1")).services[0].completedStageIds, []);
});

test("erişimi aktif olmayan ofiste aşama işaretlenemez", async () => {
  await seed({ office: { accessStatus: "EXPIRED", subscriptionStatus: "EXPIRED" } });
  const me = await staffCaller();
  await expectCode(me.stage({ stageId: "a1", done: true }), "failed-precondition");
});

test("not eklenir; hareket ve bildirim yazılır", async () => {
  const me = await staffCaller();
  const res = await me.note("  Belediyeye evrak teslim edildi.  ");
  assert.ok(res.data.noteId);

  const project = await adminGet("offices/o1/projects/p1");
  assert.equal(project.noteList.length, 1);
  assert.equal(project.noteList[0].text, "Belediyeye evrak teslim edildi.");
  assert.equal(project.noteList[0].authorName, "Test Personel");
  assert.equal(project.noteList[0].authorUid, me.uid);

  const acts = await listDocs("offices/o1/projects/p1/activities");
  assert.equal(acts.length, 1);
  assert.equal(acts[0].type, "NOT_EKLENDI");
  assert.equal(acts[0].text, "Projeye not eklendi");
  assert.equal((await listDocs("offices/o1/notifications"))[0].forUid, "owner");
});

test("boş not reddedilir", async () => {
  const me = await staffCaller();
  await expectCode(me.note("   "), "invalid-argument");
});

test("evrak: yüklenen dosya projeye kaydedilir; hareket ve bildirim yazılır", async () => {
  const me = await staffCaller();
  const path = "offices/o1/projects/p1/documents/ruhsat-basvuru.pdf";
  await me.upload(path);
  const res = await me.addDocument({ storagePath: path, name: "Ruhsat başvurusu" });
  assert.ok(res.data.documentId);

  const project = await adminGet("offices/o1/projects/p1");
  assert.equal(project.documents.length, 1);
  const saved = project.documents[0];
  assert.equal(saved.name, "Ruhsat başvurusu");
  assert.equal(saved.kind, "DIJITAL");
  assert.equal(saved.storagePath, path);
  assert.equal(saved.contentType, "application/pdf");
  assert.equal(saved.size, 4);
  assert.equal(saved.url, undefined, "kalıcı indirme bağlantısı tutulmamalı");

  const acts = await listDocs("offices/o1/projects/p1/activities");
  assert.equal(acts.length, 1);
  assert.equal(acts[0].type, "EVRAK_YUKLENDI");
  assert.equal(acts[0].text, '"Ruhsat başvurusu" evrakı eklendi');
  assert.equal((await listDocs("offices/o1/notifications"))[0].forUid, "owner");
});

test("evrak: aynı dosya ikinci kez kaydedilmez", async () => {
  const me = await staffCaller();
  const path = "offices/o1/projects/p1/documents/tekrar.pdf";
  await me.upload(path);
  await me.addDocument({ storagePath: path, name: "Evrak" });
  const second = await me.addDocument({ storagePath: path, name: "Evrak" });
  assert.equal(second.data.duplicate, true);
  assert.equal((await adminGet("offices/o1/projects/p1")).documents.length, 1);
});

test("evrak: DWG çizim projeye kaydedilir", async () => {
  const me = await staffCaller();
  const path = "offices/o1/projects/p1/documents/vaziyet-plani.dwg";
  await me.upload(path, "application/acad");
  const res = await me.addDocument({ storagePath: path, name: "Vaziyet planı", contentType: "application/acad" });
  assert.ok(res.data.documentId);
  const saved = (await adminGet("offices/o1/projects/p1")).documents[0];
  assert.equal(saved.contentType, "application/acad");
});

test("evrak: izin verilmeyen tür ve boyut reddedilir", async () => {
  const me = await staffCaller();
  const path = "offices/o1/projects/p1/documents/x.html";
  await expectCode(me.addDocument({ storagePath: path, name: "X", contentType: "text/html" }), "invalid-argument");
  await expectCode(me.addDocument({ storagePath: path, name: "X", size: 30 * 1024 * 1024 }), "invalid-argument");
  await expectCode(me.addDocument({ storagePath: path, name: "X", size: 0 }), "invalid-argument");
});

test("evrak: başka proje veya ofis yolu reddedilir", async () => {
  const me = await staffCaller();
  await expectCode(
    me.addDocument({ storagePath: "offices/o2/projects/p1/documents/x.pdf", name: "X" }),
    "invalid-argument"
  );
  await expectCode(
    me.addDocument({ storagePath: "offices/o1/projects/p1/documents/../../p2/documents/x.pdf", name: "X" }),
    "invalid-argument"
  );
  await expectCode(
    me.addDocument({ storagePath: "offices/o1/projects/p1/documents/alt/x.pdf", name: "X" }),
    "invalid-argument"
  );
});

// ---------------------------------------------------------------------------
// deleteMyAccount
// ---------------------------------------------------------------------------

async function accountCaller(email, { role = "STAFF", owner = false } = {}) {
  const app = initializeApp({ apiKey: "demo-key", projectId: PROJECT_ID, appId: "demo-app" }, `d-${apps.length}`);
  apps.push(app);
  const auth = getAuth(app);
  connectAuthEmulator(auth, "http://127.0.0.1:9099", { disableWarnings: true });
  const fns = getFunctions(app, "europe-west1");
  connectFunctionsEmulator(fns, "127.0.0.1", 5001);
  const cred = await createUserWithEmailAndPassword(auth, email, "Sifre123");
  const uid = cred.user.uid;
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, `offices/o1/members/${uid}`), {
      uid, email, displayName: "Silinecek", role, createdAt: "2026-11-10T10:00:00.000Z",
    });
    await setDoc(doc(db, `userOfficeIndex/${uid}`), {
      uid, email, primaryOfficeId: "o1", officeIds: ["o1"],
      offices: { o1: { officeId: "o1", role, status: "ACTIVE" } },
    });
    await setDoc(doc(db, `userDevices/${uid}/tokens/t1`), { token: "x", platform: "ios", updatedAt: "2026-11-10" });
    await setDoc(doc(db, "offices/o1/notifications/n-me"), { forUid: uid, text: "bana", read: false });
    await setDoc(doc(db, "offices/o1/notifications/n-other"), { forUid: "owner", text: "başkasına", read: false });
    if (owner) {
      await setDoc(doc(db, "offices/o1"), { ownerUid: uid, ownerEmail: email }, { merge: true });
    }
  });
  return { uid, call: (data = {}) => httpsCallable(fns, "deleteMyAccount")(data) };
}

async function authUserExists(uid) {
  const res = await fetch(
    `http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/projects/${PROJECT_ID}/accounts:lookup`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: "Bearer owner" },
      body: JSON.stringify({ localId: [uid] }),
    }
  );
  const body = await res.json();
  return Array.isArray(body.users) && body.users.length > 0;
}

test("hesap silme: personel kendi hesabını siler, ofis verisi kalır", async () => {
  const me = await accountCaller("personel@x.com");
  const res = await me.call();
  assert.equal(res.data.deleted, true);
  assert.deepEqual(res.data.deletedOffices, []);

  assert.equal(await adminGet(`offices/o1/members/${me.uid}`), null);
  assert.equal(await adminGet(`userOfficeIndex/${me.uid}`), null);
  assert.equal(await adminGet(`userDevices/${me.uid}/tokens/t1`), null);
  assert.equal(await adminGet("offices/o1/notifications/n-me"), null);
  assert.notEqual(await adminGet("offices/o1/notifications/n-other"), null);
  assert.notEqual(await adminGet("offices/o1/projects/p1"), null);
  assert.notEqual(await adminGet("offices/o1/members/owner"), null);
  assert.equal(await authUserExists(me.uid), false);
});

test("hesap silme: başka yönetici varsa sahiplik devredilir, ofis silinmez", async () => {
  const me = await accountCaller("sahip@x.com", { role: "ADMIN", owner: true });
  await me.call();
  const office = await adminGet("offices/o1");
  assert.equal(office.ownerUid, "owner");
  assert.equal(office.ownerEmail, "owner@x.com");
  assert.equal(await adminGet(`offices/o1/members/${me.uid}`), null);
  assert.notEqual(await adminGet("offices/o1/projects/p1"), null);
});

test("hesap silme: tek yönetici sahip onaysız/yanlış adla ofisi silemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/members/owner"), { uid: "owner", email: "owner@x.com", role: "STAFF" });
  });
  const me = await accountCaller("sahip@x.com", { role: "ADMIN", owner: true });
  await assert.rejects(me.call(), (err) => {
    assert.equal(err.code, "functions/failed-precondition");
    assert.equal(err.details.reason, "OFFICE_DELETE_REQUIRED");
    assert.equal(err.details.officeName, "Test Ofis");
    assert.equal(err.details.memberCount, 2);
    return true;
  });
  await expectCode(me.call({ deleteOffice: true, confirmOfficeName: "Başka Ofis" }), "failed-precondition");
  assert.notEqual(await adminGet("offices/o1"), null);
  assert.notEqual(await adminGet(`offices/o1/members/${me.uid}`), null);
  assert.equal(await authUserExists(me.uid), true);
});

test("hesap silme: tek yönetici sahip ofis adını onaylayınca ofis tüm verisiyle silinir", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "offices/o1/members/owner"), { uid: "owner", email: "owner@x.com", role: "STAFF" });
    await setDoc(doc(db, "userOfficeIndex/owner"), {
      uid: "owner", primaryOfficeId: "o1", officeIds: ["o1", "o2"],
      offices: { o1: { officeId: "o1" }, o2: { officeId: "o2" } },
    });
    await setDoc(doc(db, "publicShares/tok1"), { officeId: "o1", token: "tok1" });
    await setDoc(doc(db, "publicShares/tokx"), { officeId: "o2", token: "tokx" });
    await setDoc(doc(db, "offices/o1/projects/p1/activities/a1"), { text: "eski" });
  });
  const me = await accountCaller("sahip@x.com", { role: "ADMIN", owner: true });
  const res = await me.call({ deleteOffice: true, confirmOfficeName: "test ofis" });
  assert.deepEqual(res.data.deletedOffices, ["o1"]);

  assert.equal(await adminGet("offices/o1"), null);
  assert.equal(await adminGet("offices/o1/projects/p1"), null);
  assert.equal(await adminGet("offices/o1/projects/p1/activities/a1"), null);
  assert.equal(await adminGet("offices/o1/members/owner"), null);
  assert.equal(await adminGet("employeeInvites/yeni@x.com"), null);
  assert.equal(await adminGet("publicShares/tok1"), null);
  assert.notEqual(await adminGet("publicShares/tokx"), null);

  const otherIndex = await adminGet("userOfficeIndex/owner");
  assert.deepEqual(otherIndex.officeIds, ["o2"]);
  assert.equal(otherIndex.primaryOfficeId, "o2");
  assert.equal(otherIndex.offices.o1, undefined);
  assert.equal(await authUserExists(me.uid), false);
});

test("hesap silme: platform yöneticisi reddedilir", async () => {
  const me = await accountCaller("platform@x.com");
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), `platformAdmins/${me.uid}`), { email: "platform@x.com" });
  });
  await expectCode(me.call(), "failed-precondition");
  assert.equal(await authUserExists(me.uid), true);
});

// ---------------------------------------------------------------------------
// createWebsitePlatformInvite (web sitesi demo formu)
// ---------------------------------------------------------------------------

const INVITE_URL = `http://127.0.0.1:5001/${PROJECT_ID}/europe-west1/createWebsitePlatformInvite`;

function postInvite(body, { origin = "http://localhost:5173", ip = "203.0.113.10" } = {}) {
  return fetch(INVITE_URL, {
    method: "POST",
    headers: { "Content-Type": "application/json", Origin: origin, "X-Forwarded-For": ip },
    body: JSON.stringify({ companyName: "Deneme Mimarlık", kvkkConsent: true, ...body }),
  });
}

test("demo formu: geçerli başvuru davet ve kayıt oluşturur, e-posta hatası istemciye sızmaz", async () => {
  const res = await postInvite({ email: "demo1@x.com" }, { ip: "203.0.113.1" });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.emailError, undefined);
  const invite = await adminGet("platformInvites/demo1@x.com");
  assert.equal(invite.plan, "TRIAL");
  assert.equal(invite.companyName, "Deneme Mimarlık");
});

test("demo formu: izinsiz kaynak reddedilir", async () => {
  const res = await postInvite({ email: "demo2@x.com" }, { origin: "https://kotu.example", ip: "203.0.113.2" });
  assert.equal(res.status, 403);
  assert.equal(await adminGet("platformInvites/demo2@x.com"), null);
});

test("demo formu: bot tuzağı dolu ise davet oluşmaz", async () => {
  const res = await postInvite({ email: "bot@x.com", website: "http://spam" }, { ip: "203.0.113.3" });
  assert.equal(res.status, 200);
  assert.equal(await adminGet("platformInvites/bot@x.com"), null);
});

test("demo formu: var olan davetin süresi ve paketi formdan değiştirilemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "platformInvites/musteri@x.com"), {
      email: "musteri@x.com", plan: "PRO", accessUntil: "2027-12-31", status: "USED",
    });
  });
  const res = await postInvite({ email: "musteri@x.com" }, { ip: "203.0.113.4" });
  assert.equal(res.status, 200);
  const invite = await adminGet("platformInvites/musteri@x.com");
  assert.equal(invite.plan, "PRO");
  assert.equal(invite.accessUntil, "2027-12-31");
  assert.equal(invite.status, "USED");
});

test("demo formu: aynı IP'den saatte 5'ten fazla başvuru reddedilir", async () => {
  for (let i = 0; i < 5; i++) {
    const res = await postInvite({ email: `seri${i}@x.com` }, { ip: "203.0.113.50" });
    assert.equal(res.status, 200, `başvuru ${i + 1}`);
  }
  const blocked = await postInvite({ email: "seri9@x.com" }, { ip: "203.0.113.50" });
  assert.equal(blocked.status, 429);
  assert.equal(await adminGet("platformInvites/seri9@x.com"), null);
});

test("demo formu: aynı e-postaya günde 3'ten fazla başvuru reddedilir", async () => {
  for (let i = 0; i < 3; i++) {
    const res = await postInvite({ email: "tekrar@x.com" }, { ip: `198.51.100.${i}` });
    assert.equal(res.status, 200, `başvuru ${i + 1}`);
  }
  const blocked = await postInvite({ email: "tekrar@x.com" }, { ip: "198.51.100.99" });
  assert.equal(blocked.status, 429);
});

// ---------------------------------------------------------------------------
// Bağımsız inceleme: ofis kurulumu, deneme süresi, takip kaydı
// ---------------------------------------------------------------------------

async function verifiedCaller(email) {
  const app = initializeApp({ apiKey: "demo-key", projectId: PROJECT_ID, appId: "demo-app" }, `v-${apps.length}`);
  apps.push(app);
  const auth = getAuth(app);
  connectAuthEmulator(auth, "http://127.0.0.1:9099", { disableWarnings: true });
  const fns = getFunctions(app, "europe-west1");
  connectFunctionsEmulator(fns, "127.0.0.1", 5001);
  const cred = await createUserWithEmailAndPassword(auth, email, "Sifre123");
  await fetch(`http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/projects/${PROJECT_ID}/accounts:update`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: "Bearer owner" },
    body: JSON.stringify({ localId: cred.user.uid, emailVerified: true }),
  });
  await cred.user.getIdToken(true);
  return {
    uid: cred.user.uid,
    createOffice: () => httpsCallable(fns, "createOfficeFromInvite")({}),
    call: (name, data = {}) => httpsCallable(fns, name)(data),
  };
}

test("ofis kurulumu: paket bilgisi davetten gelir, davet tek kullanımlık olur", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "platformInvites/patron@y.com"), {
      email: "patron@y.com", companyName: "Y Mimarlık", plan: "TRIAL", maxMembers: 5,
      accessStatus: "ACTIVE", accessUntil: "2099-01-31", status: "ACTIVE",
    });
  });
  const me = await verifiedCaller("patron@y.com");
  const res = await me.createOffice();
  const officeId = res.data.officeId;
  assert.equal(officeId, `office-${me.uid}`);
  const office = await adminGet(`offices/${officeId}`);
  assert.equal(office.plan, "TRIAL");
  assert.equal(office.maxMembers, 5);
  assert.equal(office.accessUntil, "2099-01-31");
  assert.equal(office.ownerUid, me.uid);
  assert.equal((await adminGet(`offices/${officeId}/members/${me.uid}`)).role, "ADMIN");
  assert.equal((await adminGet(`userOfficeIndex/${me.uid}`)).primaryOfficeId, officeId);
  assert.equal((await listDocs(`offices/${officeId}/serviceTypes`)).length, 5);
  assert.equal((await adminGet("platformInvites/patron@y.com")).status, "USED");

  await expectCode(me.createOffice(), "failed-precondition");
});

test("ofis kurulumu: davetsiz e-postayla reddedilir", async () => {
  const me = await verifiedCaller("davetsiz@y.com");
  await expectCode(me.createOffice(), "permission-denied");
});

test("deneme süresi biten ofiste aşama işaretlenemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1"), { plan: "TRIAL", accessUntil: "2020-01-01" }, { merge: true });
  });
  const me = await staffCaller();
  await expectCode(me.stage({ stageId: "a1", done: true }), "failed-precondition");
});

test("takip kaydı: başka ofise ait belirtecin üzerine yazılmaz", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "publicShares/tok1"), { officeId: "baska-ofis", projectName: "Başka" });
  });
  const me = await staffCaller();
  await me.stage({ stageId: "a1", done: true });
  const share = await adminGet("publicShares/tok1");
  assert.equal(share.officeId, "baska-ofis");
  assert.equal(share.projectName, "Başka");
});

// ---------------------------------------------------------------------------
// prepareAppReviewDemo
// ---------------------------------------------------------------------------

test("App Review demo: yalnızca platform yöneticisi hazırlar; hesap ve ofis çalışır", async () => {
  const caller = await staffCaller("platform@x.com", { member: false });
  const app = apps[apps.length - 1];
  const call = httpsCallable(getFunctions(app, "europe-west1"), "prepareAppReviewDemo");
  await expectCode(call({}), "permission-denied");

  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), `platformAdmins/${caller.uid}`), { active: true });
  });
  const res = await call({});
  assert.equal(res.data.email, "appreview@ruhsat360.com");
  assert.match(res.data.password, /^R360-/);

  const office = await adminGet("offices/office-appstore-demo");
  assert.equal(office.plan, "PRO");
  assert.equal((await listDocs("offices/office-appstore-demo/projects")).length, 3);
  assert.equal((await listDocs("offices/office-appstore-demo/contacts")).length, 4);

  const reviewer = initializeApp({ apiKey: "demo-key", projectId: PROJECT_ID, appId: "demo-app" }, `r-${apps.length}`);
  apps.push(reviewer);
  const auth = getAuth(reviewer);
  connectAuthEmulator(auth, "http://127.0.0.1:9099", { disableWarnings: true });
  const cred = await signInWithEmailAndPassword(auth, res.data.email, res.data.password);
  const member = await adminGet(`offices/office-appstore-demo/members/${cred.user.uid}`);
  assert.equal(member.role, "STAFF");
  assert.equal((await adminGet(`userOfficeIndex/${cred.user.uid}`)).primaryOfficeId, "office-appstore-demo");

  // İkinci çalıştırma şifreyi yeniler ve veriyi baştan kurar.
  const again = await call({});
  assert.notEqual(again.data.password, res.data.password);
  assert.equal((await listDocs("offices/office-appstore-demo/projects")).length, 3);
});

// ---------------------------------------------------------------------------
// projectAction (Faz 1)
// ---------------------------------------------------------------------------

async function projectCaller(email = "proje@x.com", role = "STAFF") {
  const me = await staffCaller(email);
  if (role !== "STAFF") {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), `offices/o1/members/${me.uid}`), { role }, { merge: true });
    });
  }
  const app = apps[apps.length - 1];
  const fn = httpsCallable(getFunctions(app, "europe-west1"), "projectAction");
  return { uid: me.uid, act: (action, data = {}) => fn({ officeId: "o1", projectId: "p1", action, ...data }) };
}

test("projectAction: proje oluşturma hizmetlerle ve hareket kaydıyla", async () => {
  const me = await projectCaller();
  const res = await me.act("create", {
    project: { name: "Yeni Konut", clientId: "c1", district: "Milas", priority: "YUKSEK", evil: "x" },
    serviceTypeIds: ["t1", "yok"],
  });
  const project = await adminGet(`offices/o1/projects/${res.data.projectId}`);
  assert.equal(project.name, "Yeni Konut");
  assert.equal(project.priority, "YUKSEK");
  assert.equal(project.evil, undefined);
  assert.equal(project.services.length, 1);
  assert.deepEqual(project.memberIds, [me.uid]);
  const acts = await listDocs(`offices/o1/projects/${res.data.projectId}/activities`);
  assert.equal(acts[0].type, "PROJE_OLUSTURULDU");
  await expectCode(me.act("create", { project: { name: "Müşterisiz" } }), "invalid-argument");
});

test("projectAction: bilgi güncelleme, durum ve hizmet işlemleri", async () => {
  const me = await projectCaller();
  await me.act("updateInfo", { project: { name: "Burgaz Konut 2", parsel: "", ownerUid: "kotu" } });
  let project = await adminGet("offices/o1/projects/p1");
  assert.equal(project.name, "Burgaz Konut 2");
  assert.equal(project.parsel, undefined);
  assert.equal(project.ownerUid, undefined);

  await me.act("setStatus", { status: "DURDURULDU" });
  await me.act("addService", { serviceTypeId: "t1", targetDate: "2027-01-15" });
  project = await adminGet("offices/o1/projects/p1");
  assert.equal(project.status, "DURDURULDU");
  assert.equal(project.services.length, 2);
  const added = project.services[1];
  assert.equal(added.targetDate, "2027-01-15");
  await me.act("updateService", { serviceId: added.id, status: "TAMAMLANDI", targetDate: "" });
  project = await adminGet("offices/o1/projects/p1");
  assert.equal(project.services[1].status, "TAMAMLANDI");
  assert.equal(project.services[1].targetDate, undefined);
  await me.act("removeService", { serviceId: added.id });
  assert.equal((await adminGet("offices/o1/projects/p1")).services.length, 1);
  await expectCode(me.act("setStatus", { status: "SILINDI" }), "invalid-argument");
});

test("projectAction: ekip atamada yalnızca ofis üyeleri kalır, eklenen bildirim alır", async () => {
  const me = await projectCaller();
  await me.act("setMembers", { memberIds: ["owner", "yabanci", me.uid] });
  const project = await adminGet("offices/o1/projects/p1");
  assert.deepEqual([...project.memberIds].sort(), [me.uid, "owner"].sort());
  const notes = await listDocs("offices/o1/notifications");
  assert.ok(notes.some((n) => n.forUid === "owner" && /görevli/.test(n.text)));
});

test("projectAction: notu yalnızca yazan ya da yönetici değiştirir", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/projects/p1"), {
      noteList: [{ id: "n1", text: "Başkasının notu", authorUid: "owner", authorName: "Patron", createdAt: "2026-11-01" }],
    }, { merge: true });
  });
  const me = await projectCaller();
  await expectCode(me.act("updateNote", { noteId: "n1", text: "değişti" }), "permission-denied");
  await expectCode(me.act("deleteNote", { noteId: "n1" }), "permission-denied");
  const adminCaller = await projectCaller("yonetici@x.com", "ADMIN");
  await adminCaller.act("updateNote", { noteId: "n1", text: "Düzeltildi" });
  assert.equal((await adminGet("offices/o1/projects/p1")).noteList[0].text, "Düzeltildi");
  await adminCaller.act("deleteNote", { noteId: "n1" });
  assert.equal((await adminGet("offices/o1/projects/p1")).noteList.length, 0);
});

test("projectAction: evrak ayrıntıları ve silme", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/projects/p1"), {
      documents: [{ id: "d1", name: "Tapu", kind: "DIJITAL", storagePath: "offices/o1/projects/p1/documents/x.pdf" }],
    }, { merge: true });
  });
  const me = await projectCaller();
  await me.act("updateDocument", { documentId: "d1", kind: "IKISI_DE", physicalLocation: "Arşiv 3", expiryDate: "2027-05-01" });
  let d = (await adminGet("offices/o1/projects/p1")).documents[0];
  assert.equal(d.kind, "IKISI_DE");
  assert.equal(d.physicalLocation, "Arşiv 3");
  assert.equal(d.expiryDate, "2027-05-01");
  await expectCode(me.act("updateDocument", { documentId: "d1", kind: "KAGIT" }), "invalid-argument");

  // Evrakın hizmeti: projede olan hizmet seçilir, boş değer genel yapar.
  await me.act("updateDocument", { documentId: "d1", projectServiceId: "s1" });
  assert.equal((await adminGet("offices/o1/projects/p1")).documents[0].projectServiceId, "s1");
  await expectCode(me.act("updateDocument", { documentId: "d1", projectServiceId: "yok" }), "invalid-argument");
  await me.act("updateDocument", { documentId: "d1", projectServiceId: "" });
  assert.equal((await adminGet("offices/o1/projects/p1")).documents[0].projectServiceId, undefined);

  await me.act("deleteDocument", { documentId: "d1" });
  assert.equal((await adminGet("offices/o1/projects/p1")).documents.length, 0);
});

test("projectAction: projeyi yalnızca yönetici siler", async () => {
  const me = await projectCaller();
  await expectCode(me.act("delete"), "permission-denied");
  assert.notEqual(await adminGet("offices/o1/projects/p1"), null);
  const adminCaller = await projectCaller("yonetici@x.com", "ADMIN");
  await adminCaller.act("delete");
  assert.equal(await adminGet("offices/o1/projects/p1"), null);
  assert.equal(await adminGet("publicShares/tok1"), null);
});

test("projectAction: takip bağlantısı açılır, kopya yazılır, kapatılınca silinir", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/projects/p1"), { shareEnabled: false, shareToken: null }, { merge: true });
  });
  const me = await projectCaller();
  const res = await me.act("setShare", { enabled: true });
  const token = res.data.shareToken;
  assert.match(token, /^[a-f0-9]{32}$/);
  const project = await adminGet("offices/o1/projects/p1");
  assert.equal(project.shareEnabled, true);
  assert.equal(project.shareToken, token);
  const share = await adminGet(`publicShares/${token}`);
  assert.equal(share.officeId, "o1");

  const again = await me.act("setShare", { enabled: true });
  assert.equal(again.data.shareToken, token);

  await me.act("setShare", { enabled: false });
  assert.equal((await adminGet("offices/o1/projects/p1")).shareEnabled, false);
  assert.equal(await adminGet(`publicShares/${token}`), null);
});

test("takip kopyası: projedeki değişiklik sunucuda kopyaya yansır (D4)", async () => {
  const token = "0123456789abcdef0123456789abcdef";
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/projects/p1"), { shareEnabled: true, shareToken: token, name: "Yeni Ad" }, { merge: true });
  });
  let share = null;
  for (let i = 0; i < 40 && !(share && share.projectName === "Yeni Ad"); i++) {
    await new Promise((r) => setTimeout(r, 250));
    share = await adminGet(`publicShares/${token}`);
  }
  assert.equal(share && share.projectName, "Yeni Ad");
  assert.equal(share.officeId, "o1");

  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/projects/p1"), { shareEnabled: false }, { merge: true });
  });
  for (let i = 0; i < 40 && share; i++) {
    await new Promise((r) => setTimeout(r, 250));
    share = await adminGet(`publicShares/${token}`);
  }
  assert.equal(share, null);
});

// ---------------------------------------------------------------------------
// createEmployeeInvite (Faz 4)
// ---------------------------------------------------------------------------

test("çalışan daveti: yalnızca yönetici; şifre özetlenir ve davetle giriş çalışır", async () => {
  const staff = await projectCaller("calisan2@x.com");
  const staffApp = apps[apps.length - 1];
  const staffInvite = httpsCallable(getFunctions(staffApp, "europe-west1"), "createEmployeeInvite");
  await expectCode(staffInvite({ officeId: "o1", email: "yeni2@x.com", role: "STAFF" }), "permission-denied");
  void staff;

  await projectCaller("yonetici2@x.com", "ADMIN");
  const adminApp = apps[apps.length - 1];
  const invite = httpsCallable(getFunctions(adminApp, "europe-west1"), "createEmployeeInvite");
  const res = await invite({ officeId: "o1", email: "Yeni2@X.com ", role: "STAJYER", displayName: "Yeni Kişi" });
  assert.equal(res.data.email, "yeni2@x.com");
  assert.equal(res.data.tempPassword.length, 10);

  const stored = await adminGet("offices/o1/invites/yeni2@x.com");
  assert.equal(stored.tempPassword, undefined);
  assert.match(stored.tempPasswordHash, /^scrypt\$/);
  assert.equal(stored.role, "STAJYER");
  assert.equal((await adminGet("employeeInvites/yeni2@x.com")).officeId, "o1");

  await expectCode(invite({ officeId: "o1", email: "yeni2@x.com" }), "already-exists");

  const joiner = await signUpAndAccept("yeni2@x.com", "Hesap123", "yanlis-sifre");
  await expectCode(joiner.call(), "permission-denied");
  const joinerApp = apps[apps.length - 1];
  const accept = httpsCallable(getFunctions(joinerApp, "europe-west1"), "acceptPasswordInvite");
  await accept({ password: res.data.tempPassword });
  const member = await adminGet(`offices/o1/members/${joiner.uid}`);
  assert.equal(member.role, "STAJYER");
  assert.equal(await adminGet("offices/o1/invites/yeni2@x.com"), null);
});

test("davet (D6): doğrulanmış e-postayla şifresiz katılım; kullanıcı sınırı uygulanır", async () => {
  const joiner = await verifiedCaller("yeni@x.com");
  const res = await joiner.call("acceptEmailInvite");
  assert.equal(res.data.officeId, "o1");
  const member = await adminGet(`offices/o1/members/${joiner.uid}`);
  assert.equal(member.role, "STAFF");
  assert.equal(member.mustChangePassword, false);
  assert.equal(await adminGet("employeeInvites/yeni@x.com"), null);

  // Sınır doluyken davetli katılamaz.
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "offices/o1"), { maxMembers: 2 }, { merge: true });
    await setDoc(doc(db, "offices/o1/invites/fazla@x.com"), { email: "fazla@x.com", role: "STAFF" });
    await setDoc(doc(db, "employeeInvites/fazla@x.com"), { email: "fazla@x.com", role: "STAFF", officeId: "o1" });
  });
  const extra = await verifiedCaller("fazla@x.com");
  await expectCode(extra.call("acceptEmailInvite"), "failed-precondition");
  assert.equal(await adminGet(`offices/o1/members/${extra.uid}`), null);
});

test("davet (D6): doğrulanmamış e-postayla şifresiz katılım reddedilir", async () => {
  const { call } = await signUpAndAccept("yeni@x.com", "Hesap123");
  void call;
  const app = apps[apps.length - 1];
  await expectCode(httpsCallable(getFunctions(app, "europe-west1"), "acceptEmailInvite")({}), "failed-precondition");
});

test("davet (D7): başka ofisin bayat daveti e-postayı kilitlemez", async () => {
  await projectCaller("yonetici3@x.com", "ADMIN");
  const adminApp = apps[apps.length - 1];
  const invite = httpsCallable(getFunctions(adminApp, "europe-west1"), "createEmployeeInvite");
  // Güncel ve o ofiste duran davet engeller.
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "offices/o9"), { name: "Başka", ownerUid: "x", accessStatus: "ACTIVE" });
    await setDoc(doc(db, "offices/o9/invites/hedef@x.com"), { email: "hedef@x.com", role: "STAFF" });
    await setDoc(doc(db, "employeeInvites/hedef@x.com"), {
      email: "hedef@x.com", officeId: "o9", role: "STAFF", createdAt: new Date().toISOString(),
    });
    await setDoc(doc(db, "employeeInvites/eski@x.com"), {
      email: "eski@x.com", officeId: "o9", role: "STAFF", createdAt: "2026-01-01T00:00:00.000Z",
    });
    await setDoc(doc(db, "offices/o9/invites/eski@x.com"), { email: "eski@x.com", role: "STAFF" });
    await setDoc(doc(db, "employeeInvites/yetim@x.com"), {
      email: "yetim@x.com", officeId: "o9", role: "STAFF", createdAt: new Date().toISOString(),
    });
  });
  await expectCode(invite({ officeId: "o1", email: "hedef@x.com" }), "already-exists");
  await invite({ officeId: "o1", email: "eski@x.com" });
  assert.equal((await adminGet("employeeInvites/eski@x.com")).officeId, "o1");
  await invite({ officeId: "o1", email: "yetim@x.com" });
  assert.equal((await adminGet("employeeInvites/yetim@x.com")).officeId, "o1");
});

// ---------------------------------------------------------------------------
// Ofis sohbeti: şikayet ve sonuçlandırma (Faz 8)
// ---------------------------------------------------------------------------

function callerFn(name) {
  const app = apps[apps.length - 1];
  return httpsCallable(getFunctions(app, "europe-west1"), name);
}

test("sohbet şikayeti: kayıt ve yönetici bildirimi oluşur, tekrar şikayet çoğalmaz, kendi mesajı şikayet edilemez", async () => {
  const reporter = await projectCaller("sikayet@x.com");
  const report = callerFn("reportChatMessage");
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/chat/m1"), { fromUid: "owner", fromName: "Yönetici", text: "Kaba mesaj", at: "2026-11-30T10:00:00.000Z" });
    await setDoc(doc(ctx.firestore(), "offices/o1/chat/m2"), { fromUid: reporter.uid, fromName: "Ben", text: "kendi", at: "2026-11-30T10:00:00.000Z" });
  });

  const res = await report({ officeId: "o1", messageId: "m1", reason: "TACIZ", note: "Lütfen bakın" });
  const stored = await adminGet(`offices/o1/chatReports/${res.data.reportId}`);
  assert.equal(stored.status, "OPEN");
  assert.equal(stored.reason, "TACIZ");
  assert.equal(stored.reportedUid, "owner");
  assert.equal(stored.messageText, "Kaba mesaj");
  assert.equal(stored.reporterUid, reporter.uid);

  const notes = await listDocs("offices/o1/notifications");
  assert.ok(notes.some((n) => n.forUid === "owner" && n.kind === "SOHBET"));

  const again = await report({ officeId: "o1", messageId: "m1", reason: "SPAM" });
  assert.equal(again.data.duplicate, true);
  await expectCode(report({ officeId: "o1", messageId: "m2" }), "failed-precondition");
  await expectCode(report({ officeId: "o1", messageId: "yok" }), "not-found");
});

test("sohbet şikayeti: çalışan sonuçlandıramaz; yönetici mesajı siler", async () => {
  const reporter = await projectCaller("sikayet2@x.com");
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/chat/m3"), { fromUid: "owner", fromName: "Y", text: "x", at: "2026-11-30" });
  });
  const res = await callerFn("reportChatMessage")({ officeId: "o1", messageId: "m3", reason: "UYGUNSUZ" });
  await expectCode(callerFn("resolveChatReport")({ officeId: "o1", reportId: res.data.reportId, action: "deleteMessage" }), "permission-denied");
  void reporter;

  await projectCaller("yonetici3@x.com", "ADMIN");
  await callerFn("resolveChatReport")({ officeId: "o1", reportId: res.data.reportId, action: "deleteMessage" });
  assert.equal(await adminGet("offices/o1/chat/m3"), null);
  const stored = await adminGet(`offices/o1/chatReports/${res.data.reportId}`);
  assert.equal(stored.status, "RESOLVED");
  assert.equal(stored.action, "deleteMessage");
});

// ---------------------------------------------------------------------------
// Saklama süresi dolan ofisin silinmesi (Gizlilik Politikası m.10)
// ---------------------------------------------------------------------------

test("deleteExpiredOffice: yalnız platform yöneticisi, ad onayı ve dolmuş süreyle siler", async () => {
  // Çalışan çağıramaz.
  await staffCaller("silen-personel@x.com");
  await expectCode(callerFn("deleteExpiredOffice")({ officeId: "o1", confirmName: "Test Ofis" }), "permission-denied");

  const padmin = await staffCaller("platform@x.com", { member: false });
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), `platformAdmins/${padmin.uid}`), { active: true });
  });
  const del = callerFn("deleteExpiredOffice");

  // Etkin ofis silinemez.
  await expectCode(del({ officeId: "o1", confirmName: "Test Ofis" }), "failed-precondition");

  // Erişimi biteli 90 günü geçmemiş ofis silinemez.
  const recent = new Date(Date.now() - 30 * 86400000).toISOString().slice(0, 10);
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1"), { accessStatus: "CANCELLED", subscriptionStatus: "CANCELLED", accessUntil: recent }, { merge: true });
  });
  await expectCode(del({ officeId: "o1", confirmName: "Test Ofis" }), "failed-precondition");

  // Süresi dolmuş: yanlış adla silinmez, doğru adla silinir.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1"), { accessUntil: "2025-01-01" }, { merge: true });
  });
  await expectCode(del({ officeId: "o1", confirmName: "Yanlış" }), "failed-precondition");
  await del({ officeId: "o1", confirmName: "Test Ofis" });
  assert.equal(await adminGet("offices/o1"), null);
  assert.equal(await adminGet("offices/o1/projects/p1"), null);
});


// ---------------------------------------------------------------------------
// Uygulamadan deneme ofisi ve App Store aboneliği
// ---------------------------------------------------------------------------

// Emülatörde imza doğrulaması kapalıdır (functions/.env.local); yük JWS
// biçiminde ama imzasız gönderilir.
function fakeJws(payload) {
  const enc = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  return `${enc({ alg: "ES256" })}.${enc(payload)}.imza`;
}

test("createTrialOffice: 7 günlük deneme ofisi açılır, ikinci deneme açılamaz", async () => {
  const me = await verifiedCaller("deneme@z.com");
  const res = await me.call("createTrialOffice", { officeName: "Deneme Mimarlık", displayName: "Ayşe", phone: "0555" });
  const officeId = res.data.officeId;
  const office = await adminGet(`offices/${officeId}`);
  assert.equal(office.plan, "TRIAL");
  assert.equal(office.name, "Deneme Mimarlık");
  assert.equal(office.ownerUid, me.uid);
  assert.equal(typeof office.appAccountToken, "string");
  const days = (Date.parse(office.accessUntil) - Date.now()) / 86400000;
  assert.ok(days > 5 && days < 8, `deneme süresi ${days}`);
  const member = await adminGet(`offices/${officeId}/members/${me.uid}`);
  assert.equal(member.role, "ADMIN");
  assert.equal(member.displayName, "Ayşe");
  await expectCode(me.call("createTrialOffice", { officeName: "İkinci" }), "already-exists");

  // Hesap silinip aynı e-posta ile yeniden kayıt olunsa da deneme tekrar açılmaz.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await deleteDoc(doc(ctx.firestore(), `userOfficeIndex/${me.uid}`));
    await deleteDoc(doc(ctx.firestore(), `offices/${officeId}`));
  });
  await expectCode(me.call("createTrialOffice", { officeName: "Üçüncü" }), "failed-precondition");
});

test("verifyAppStorePurchase: yönetici satın alır, ofis App Store paketiyle açılır", async () => {
  const me = await verifiedCaller("abone@z.com");
  const { data } = await me.call("createTrialOffice", { officeName: "Abone Ofis" });
  const officeId = data.officeId;
  const office = await adminGet(`offices/${officeId}`);
  const expires = Date.now() + 30 * 86400000;
  const tx = {
    productId: "com.ruhsat360.ofis.aylik",
    originalTransactionId: "1000",
    transactionId: "1001",
    expiresDate: expires,
    appAccountToken: office.appAccountToken,
    environment: "Sandbox",
  };
  const res = await me.call("verifyAppStorePurchase", { officeId, signedTransaction: fakeJws(tx) });
  assert.equal(res.data.active, true);
  const after = await adminGet(`offices/${officeId}`);
  assert.equal(after.plan, "APPSTORE");
  assert.equal(after.accessStatus, "ACTIVE");
  assert.equal(after.accessUntil, new Date(expires).toISOString().slice(0, 10));
  assert.equal(after.appStore.originalTransactionId, "1000");
  assert.equal((await adminGet("appStoreSubscriptions/1000")).officeId, officeId);

  // Bilinmeyen ürün, başka ofisin belirteci reddedilir.
  await expectCode(me.call("verifyAppStorePurchase", { officeId, signedTransaction: fakeJws({ ...tx, productId: "x" }) }), "invalid-argument");
  await expectCode(me.call("verifyAppStorePurchase", { officeId, signedTransaction: fakeJws({ ...tx, appAccountToken: "00000000-0000-0000-0000-000000000000" }) }), "permission-denied");

  // Aynı Apple aboneliği ikinci bir ofisi açamaz.
  const other = await verifiedCaller("baska@z.com");
  const second = await other.call("createTrialOffice", { officeName: "Başka Ofis" });
  const otherOffice = await adminGet(`offices/${second.data.officeId}`);
  await expectCode(
    other.call("verifyAppStorePurchase", { officeId: second.data.officeId, signedTransaction: fakeJws({ ...tx, appAccountToken: otherOffice.appAccountToken }) }),
    "already-exists"
  );
});

test("verifyAppStorePurchase: sandbox satın alması deneme olmayan ofisin paketini değiştirmez", async () => {
  const me = await verifiedCaller("legacy@z.com");
  const { data } = await me.call("createTrialOffice", { officeName: "Eski Ofis" });
  const officeId = data.officeId;
  await env.withSecurityRulesDisabled(async (ctx) => {
    await updateDoc(doc(ctx.firestore(), `offices/${officeId}`), { plan: "LEGACY", accessStatus: "ACTIVE", accessUntil: deleteField() });
  });
  const office = await adminGet(`offices/${officeId}`);
  const tx = {
    productId: "com.ruhsat360.ofis.aylik",
    originalTransactionId: "3000",
    transactionId: "3001",
    expiresDate: Date.now() + 30 * 86400000,
    appAccountToken: office.appAccountToken,
    environment: "Sandbox",
  };
  const res = await me.call("verifyAppStorePurchase", { officeId, signedTransaction: fakeJws(tx) });
  assert.equal(res.data.skipped, true);
  const after = await adminGet(`offices/${officeId}`);
  assert.equal(after.plan, "LEGACY");
  assert.equal(after.appStore, undefined);
  assert.equal(await adminGet("appStoreSubscriptions/3000"), null);

  // Gerçek (Production) satın alma uygulanır.
  await me.call("verifyAppStorePurchase", { officeId, signedTransaction: fakeJws({ ...tx, environment: "Production" }) });
  assert.equal((await adminGet(`offices/${officeId}`)).plan, "APPSTORE");
});

test("verifyAppStorePurchase: çalışan satın alma bildiremez", async () => {
  const staff = await staffCaller("abone-personel@x.com");
  const fn = httpsCallable(getFunctions(apps[apps.length - 1], "europe-west1"), "verifyAppStorePurchase");
  await expectCode(fn({ officeId: "o1", signedTransaction: fakeJws({ productId: "com.ruhsat360.ofis.aylik" }) }), "permission-denied");
  void staff;
});

test("appStoreNotifications: iade bildirimi ofisin erişimini kapatır", async () => {
  const me = await verifiedCaller("iade@z.com");
  const { data } = await me.call("createTrialOffice", { officeName: "İade Ofis" });
  const officeId = data.officeId;
  const office = await adminGet(`offices/${officeId}`);
  const tx = {
    productId: "com.ruhsat360.ofis.yillik",
    originalTransactionId: "2000",
    transactionId: "2001",
    expiresDate: Date.now() + 365 * 86400000,
    appAccountToken: office.appAccountToken,
  };
  await me.call("verifyAppStorePurchase", { officeId, signedTransaction: fakeJws(tx) });
  const notification = {
    notificationType: "REFUND",
    data: { signedTransactionInfo: fakeJws({ ...tx, revocationDate: Date.now() }) },
  };
  const res = await fetch(`http://127.0.0.1:5001/${PROJECT_ID}/europe-west1/appStoreNotifications`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ signedPayload: fakeJws(notification) }),
  });
  assert.equal(res.status, 200);
  const after = await adminGet(`offices/${officeId}`);
  assert.equal(after.accessStatus, "REVOKED");
  assert.equal(after.appStore.revoked, true);
});
