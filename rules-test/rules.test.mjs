// Ruhsat360 Firestore kuralları — güvenlik testleri.
// Çalıştırma: cd rules-test && npm install && npm test   (Java gerekir)
import { readFileSync } from "node:fs";
import { test, before, after, beforeEach } from "node:test";
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from "@firebase/rules-unit-testing";
import {
  doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs, query, where, deleteField,
} from "firebase/firestore";

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-ruhsat360",
    firestore: {
      rules: readFileSync(new URL("./firestore.rules", import.meta.url), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
  });
});

after(async () => env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "offices/o1"), {
      name: "Test Ofis", ownerUid: "owner", plan: "TRIAL",
      accessStatus: "ACTIVE", subscriptionStatus: "ACTIVE", maxMembers: 10,
    });
    await setDoc(doc(db, "offices/o1/members/owner"), { uid: "owner", email: "owner@x.com", role: "ADMIN" });
    await setDoc(doc(db, "offices/o1/members/emp"), { uid: "emp", email: "emp@x.com", role: "EMPLOYEE", displayName: "Emp" });
    await setDoc(doc(db, "offices/o1/members/emp2"), { uid: "emp2", email: "emp2@x.com", role: "EMPLOYEE" });
    await setDoc(doc(db, "offices/o1/projects/p1"), { name: "Proje 1" });
    await setDoc(doc(db, "offices/o1/projects/p1/activities/a1"), { text: "Evrak yüklendi" });
    await setDoc(doc(db, "offices/o1/notifications/n1"), { forUid: "emp", text: "Sana atandı", read: false });
    await setDoc(doc(db, "offices/o1/notifications/n2"), { forUid: "emp2", text: "Sana atandı", read: false });
    await setDoc(doc(db, "offices/o1/invites/new@x.com"), { email: "new@x.com", role: "EMPLOYEE" });
    await setDoc(doc(db, "employeeInvites/new2@x.com"), { email: "new2@x.com", officeId: "o1", role: "EMPLOYEE" });
    await setDoc(doc(db, "publicShares/tok1"), { officeId: "o1", projectName: "Proje 1", ada: "101", parsel: "5" });
    await setDoc(doc(db, "platformInvites/boss@y.com"), { status: "PENDING", companyName: "Y Mimarlık" });
    await setDoc(doc(db, "platformAdmins/padmin"), { active: true });
  });
});

const as = (uid, email) => env.authenticatedContext(uid, { email, email_verified: true }).firestore();
const asUnverified = (uid, email) => env.authenticatedContext(uid, { email, email_verified: false }).firestore();
const anon = () => env.unauthenticatedContext().firestore();

// ---------- Mevcut akışlar çalışmaya devam etmeli ----------

test("çalışan proje okur ve yazar", async () => {
  const db = as("emp", "emp@x.com");
  await assertSucceeds(getDoc(doc(db, "offices/o1/projects/p1")));
  await assertSucceeds(updateDoc(doc(db, "offices/o1/projects/p1"), { name: "Yeni ad" }));
});

test("çalışan proje aktivitesi ekler ve okur", async () => {
  const db = as("emp", "emp@x.com");
  await assertSucceeds(getDoc(doc(db, "offices/o1/projects/p1/activities/a1")));
  await assertSucceeds(setDoc(doc(db, "offices/o1/projects/p1/activities/a2"), {
    projectId: "p1", type: "NOT_EKLENDI", text: "Not eklendi", byUid: "emp", byName: "Emp", at: "2026-12-03",
  }));
});

test("çalışan kendi bildirimini okur ve okundu işaretler", async () => {
  const db = as("emp", "emp@x.com");
  await assertSucceeds(getDoc(doc(db, "offices/o1/notifications/n1")));
  await assertSucceeds(updateDoc(doc(db, "offices/o1/notifications/n1"), { read: true }));
});

test("çalışan kendi profilini günceller", async () => {
  const db = as("emp", "emp@x.com");
  await assertSucceeds(updateDoc(doc(db, "offices/o1/members/emp"), { displayName: "Ali", phone: "0555" }));
});

test("ofis sahibi bir çalışanı ADMIN yapar", async () => {
  const db = as("owner", "owner@x.com");
  await assertSucceeds(updateDoc(doc(db, "offices/o1/members/emp"), { role: "ADMIN" }));
});

test("AÇIK (D6): davetli kullanıcı üyeliğini istemciden yazamaz (sunucu sınırı denetler)", async () => {
  await assertFails(setDoc(doc(as("new", "new@x.com"), "offices/o1/members/new"), { uid: "new", email: "new@x.com", role: "EMPLOYEE" }));
  await assertFails(setDoc(doc(as("new2", "new2@x.com"), "offices/o1/members/new2"), { uid: "new2", email: "new2@x.com", role: "EMPLOYEE" }));
});

test("çalışan ofisin onboarding alanını günceller", async () => {
  const db = as("emp", "emp@x.com");
  await assertSucceeds(setDoc(doc(db, "offices/o1"), { onboardingHidden: true }, { merge: true }));
});

test("herkes token ile takip kaydını okur", async () => {
  await assertSucceeds(getDoc(doc(anon(), "publicShares/tok1")));
});

test("davetli firma yöneticisi kendi platform davetini okur", async () => {
  await assertSucceeds(getDoc(doc(as("boss", "boss@y.com"), "platformInvites/boss@y.com")));
});

test("platform yöneticisi paket bilgisini değiştirir", async () => {
  const db = as("padmin", "padmin@ruhsat360.com");
  await assertSucceeds(updateDoc(doc(db, "offices/o1"), { plan: "PRO", maxMembers: 20 }));
});

test("davetli (doğrulanmış e-posta) kendi davetini okur ve kabul sonrası siler", async () => {
  const db = as("new2", "new2@x.com");
  await assertSucceeds(getDoc(doc(db, "employeeInvites/new2@x.com")));
  await assertSucceeds(deleteDoc(doc(db, "employeeInvites/new2@x.com")));
  const db2 = as("new", "new@x.com");
  await assertSucceeds(deleteDoc(doc(db2, "offices/o1/invites/new@x.com")));
});

test("ofis yöneticisi çalışan daveti oluşturur", async () => {
  const db = as("owner", "owner@x.com");
  await assertSucceeds(setDoc(doc(db, "offices/o1/invites/yeni@x.com"), { email: "yeni@x.com", role: "STAFF" }));
  // Genel davet dizini yalnızca sunucuda (createEmployeeInvite) yazılır.
  await assertFails(setDoc(doc(db, "employeeInvites/yeni@x.com"), { email: "yeni@x.com", role: "STAFF", officeId: "o1" }));
});

test("çalışan ofisten kendisi ayrılır", async () => {
  await assertSucceeds(deleteDoc(doc(as("emp", "emp@x.com"), "offices/o1/members/emp")));
});

// ---------- Kapatılan açıklar ----------

test("AÇIK: çalışan kendini ADMIN yapamaz", async () => {
  await assertFails(updateDoc(doc(as("emp", "emp@x.com"), "offices/o1/members/emp"), { role: "ADMIN" }));
});

test("AÇIK: çalışan başka bir üyenin rolünü değiştiremez", async () => {
  await assertFails(updateDoc(doc(as("emp", "emp@x.com"), "offices/o1/members/emp2"), { role: "ADMIN" }));
});

test("AÇIK: davetli kullanıcı davette olmayan rolle (ADMIN) üye olamaz", async () => {
  const db = as("new", "new@x.com");
  await assertFails(setDoc(doc(db, "offices/o1/members/new"), { uid: "new", email: "new@x.com", role: "ADMIN" }));
});

test("AÇIK: çalışan paket/abonelik alanlarını değiştiremez", async () => {
  const db = as("emp", "emp@x.com");
  await assertFails(updateDoc(doc(db, "offices/o1"), { accessStatus: "ACTIVE", plan: "PRO" }));
  await assertFails(updateDoc(doc(db, "offices/o1"), { maxMembers: 999 }));
  await assertFails(updateDoc(doc(db, "offices/o1"), { ownerUid: "emp" }));
});

test("AÇIK: ofis sahibi bile paket alanlarını kendisi değiştiremez", async () => {
  await assertFails(updateDoc(doc(as("owner", "owner@x.com"), "offices/o1"), { maxMembers: 999 }));
});

test("AÇIK: üye ofisi silemez", async () => {
  await assertFails(deleteDoc(doc(as("owner", "owner@x.com"), "offices/o1")));
});

test("AÇIK: takip kayıtları listelenemez", async () => {
  await assertFails(getDocs(collection(anon(), "publicShares")));
  await assertFails(getDocs(collection(as("emp", "emp@x.com"), "publicShares")));
});

test("AÇIK: başkasının platform davetini okuyamaz", async () => {
  await assertFails(getDoc(doc(as("rnd", "random@z.com"), "platformInvites/boss@y.com")));
});

test("AÇIK: çalışan başkasının bildirimini okuyamaz", async () => {
  await assertFails(getDoc(doc(as("emp", "emp@x.com"), "offices/o1/notifications/n2")));
});

test("AÇIK: ofis dışı kullanıcı projeye erişemez", async () => {
  await assertFails(getDoc(doc(as("rnd", "random@z.com"), "offices/o1/projects/p1")));
});

test("AÇIK: e-postası doğrulanmamış hesap davetle üye olamaz", async () => {
  const db = asUnverified("sahte", "new@x.com");
  await assertFails(setDoc(doc(db, "offices/o1/members/sahte"), { uid: "sahte", email: "new@x.com", role: "EMPLOYEE" }));
  const db2 = asUnverified("sahte2", "new2@x.com");
  await assertFails(setDoc(doc(db2, "offices/o1/members/sahte2"), { uid: "sahte2", email: "new2@x.com", role: "EMPLOYEE" }));
});

test("AÇIK: e-postası doğrulanmamış hesap daveti ve geçici şifreyi okuyamaz", async () => {
  await assertFails(getDoc(doc(asUnverified("sahte", "new2@x.com"), "employeeInvites/new2@x.com")));
  await assertFails(getDoc(doc(asUnverified("sahte", "new@x.com"), "offices/o1/invites/new@x.com")));
});

test("AÇIK: e-postası doğrulanmamış hesap firma davetiyle ofis kuramaz", async () => {
  const db = asUnverified("sahte", "boss@y.com");
  await assertFails(getDoc(doc(db, "platformInvites/boss@y.com")));
  await assertFails(setDoc(doc(db, "offices/o2"), { name: "Sahte", ownerUid: "sahte" }));
});

test("AÇIK: davetli firma yöneticisi bile ofisi istemciden kuramaz (paket alanları sunucuda)", async () => {
  const db = as("boss", "boss@y.com");
  await assertFails(setDoc(doc(db, "offices/o2"), { name: "Y Mimarlık", ownerUid: "boss" }));
  await assertFails(setDoc(doc(db, "offices/o2"), {
    name: "Y Mimarlık", ownerUid: "boss", plan: "PRO", accessStatus: "ACTIVE", maxMembers: 9999,
  }));
});

test("AÇIK: yönetici olmayan çalışan davet oluşturamaz", async () => {
  const db = as("emp", "emp@x.com");
  await assertFails(setDoc(doc(db, "offices/o1/invites/kim@x.com"), { email: "kim@x.com", role: "ADMIN" }));
  await assertFails(setDoc(doc(db, "employeeInvites/kim@x.com"), { email: "kim@x.com", role: "ADMIN", officeId: "o1" }));
});

test("kullanıcı kendi push cihaz kaydını yazar, okur ve siler", async () => {
  const db = as("emp", "emp@x.com");
  const ref = doc(db, "userDevices/emp/tokens/t1");
  await assertSucceeds(setDoc(ref, { token: "fcm-token-1", platform: "ios", updatedAt: "2026-11-29T10:00:00.000Z" }));
  await assertSucceeds(getDoc(ref));
  await assertSucceeds(deleteDoc(ref));
});

test("AÇIK: başkasının push cihaz kaydına erişilemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "userDevices/emp2/tokens/t1"), { token: "x", platform: "ios", updatedAt: "" });
  });
  const db = as("emp", "emp@x.com");
  await assertFails(getDoc(doc(db, "userDevices/emp2/tokens/t1")));
  await assertFails(setDoc(doc(db, "userDevices/emp2/tokens/t2"), { token: "y", platform: "ios", updatedAt: "" }));
  await assertFails(deleteDoc(doc(db, "userDevices/emp2/tokens/t1")));
});

test("AÇIK: push cihaz kaydına fazladan alan yazılamaz", async () => {
  const db = as("emp", "emp@x.com");
  await assertFails(setDoc(doc(db, "userDevices/emp/tokens/t1"), { token: "x", platform: "ios", updatedAt: "", role: "ADMIN" }));
});

test("AÇIK: çalışan başka bir üyeyi ofisten çıkaramaz", async () => {
  await assertFails(deleteDoc(doc(as("emp", "emp@x.com"), "offices/o1/members/emp2")));
});

test("ofis yöneticisi ofis ayarını (Drive istemci kimliği) değiştirir", async () => {
  await assertSucceeds(updateDoc(doc(as("owner", "owner@x.com"), "offices/o1"), { driveClientId: "abc" }));
});

test("AÇIK: çalışan ofis adını/ayarlarını değiştiremez", async () => {
  const db = as("emp", "emp@x.com");
  await assertFails(updateDoc(doc(db, "offices/o1"), { name: "Başka Ad" }));
  await assertFails(updateDoc(doc(db, "offices/o1"), { driveClientId: "x" }));
});

test("AÇIK: ofis belgesine API anahtarı yazılamaz (yönetici dahil)", async () => {
  await assertFails(updateDoc(doc(as("owner", "owner@x.com"), "offices/o1"), { geminiKey: "AIza-gizli" }));
});


// ---------- Bağımsız güvenlik incelemesi bulguları ----------

test("AÇIK (H1): yönetici olmayan üye davetleri ve geçici şifreyi okuyamaz", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/invites/patron@x.com"), {
      email: "patron@x.com", role: "ADMIN", tempPassword: "Gizli123",
    });
  });
  const db = as("emp", "emp@x.com");
  await assertFails(getDoc(doc(db, "offices/o1/invites/patron@x.com")));
  await assertFails(getDocs(collection(db, "offices/o1/invites")));
  await assertSucceeds(getDocs(collection(as("owner", "owner@x.com"), "offices/o1/invites")));
});

test("AÇIK (H3): deneme süresi biten ofise erişilemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1"), { accessUntil: "2020-01-01" }, { merge: true });
  });
  await assertFails(getDoc(doc(as("emp", "emp@x.com"), "offices/o1/projects/p1")));
});

test("deneme süresi henüz bitmemiş ve ücretli ofis erişilebilir", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1"), { accessUntil: "2099-12-31" }, { merge: true });
    await setDoc(doc(ctx.firestore(), "offices/o2"), { name: "Ücretli", ownerUid: "u2", plan: "PRO", accessUntil: "2020-01-01" });
    await setDoc(doc(ctx.firestore(), "offices/o2/members/u2"), { uid: "u2", role: "ADMIN" });
    await setDoc(doc(ctx.firestore(), "offices/o2/projects/p9"), { name: "P" });
  });
  await assertSucceeds(getDoc(doc(as("emp", "emp@x.com"), "offices/o1/projects/p1")));
  await assertSucceeds(getDoc(doc(as("u2", "u2@x.com"), "offices/o2/projects/p9")));
});

test("AÇIK (M1): eski tek-ofis yapısı ele geçirilemez", async () => {
  const db = as("rnd", "random@z.com");
  await assertFails(setDoc(doc(db, "office/main"), { ownerUid: "rnd" }));
  await assertFails(getDoc(doc(db, "office/main")));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "members/eski"), { uid: "eski", role: "EMPLOYEE" });
  });
  await assertFails(updateDoc(doc(as("eski", "eski@x.com"), "members/eski"), { role: "ADMIN" }));
  await assertSucceeds(updateDoc(doc(as("eski", "eski@x.com"), "members/eski"), { displayName: "Eski" }));
});

test("AÇIK (M2): başka ofisin çalışan daveti kendi ofisine taşınamaz", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o2"), { name: "Saldırgan", ownerUid: "att", accessStatus: "ACTIVE" });
    await setDoc(doc(ctx.firestore(), "offices/o2/members/att"), { uid: "att", role: "ADMIN" });
  });
  const db = as("att", "att@x.com");
  await assertFails(setDoc(doc(db, "employeeInvites/new2@x.com"), { email: "new2@x.com", officeId: "o2", role: "STAFF" }));
  await assertFails(updateDoc(doc(db, "employeeInvites/new2@x.com"), { officeId: "o2" }));
  await assertFails(deleteDoc(doc(db, "employeeInvites/new2@x.com")));
  await assertFails(updateDoc(doc(as("owner", "owner@x.com"), "employeeInvites/new2@x.com"), { role: "ADMIN" }));
  await assertFails(updateDoc(doc(as("owner", "owner@x.com"), "employeeInvites/new2@x.com"), { officeId: "o2" }));
  await assertSucceeds(deleteDoc(doc(as("owner", "owner@x.com"), "employeeInvites/new2@x.com")));
});

test("AÇIK (M3): başka ofisin takip kaydı değiştirilemez veya silinemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o2"), { name: "Saldırgan", ownerUid: "att", accessStatus: "ACTIVE" });
    await setDoc(doc(ctx.firestore(), "offices/o2/members/att"), { uid: "att", role: "ADMIN" });
  });
  const db = as("att", "att@x.com");
  await assertFails(setDoc(doc(db, "publicShares/tok1"), { officeId: "o2", projectName: "Sahte" }));
  await assertFails(deleteDoc(doc(db, "publicShares/tok1")));
  // D4: takip kopyasını üye de doğrudan yazamaz (yalnızca sunucu).
  await assertFails(updateDoc(doc(as("emp", "emp@x.com"), "publicShares/tok1"), { projectName: "Proje 1 (güncel)" }));
});

test("AÇIK (M4): üye başka üyenin kaydını, kendi kotasını ve kayıt tarihini değiştiremez", async () => {
  const db = as("emp", "emp@x.com");
  await assertFails(updateDoc(doc(db, "offices/o1/members/emp2"), { displayName: "Sahte" }));
  await assertFails(updateDoc(doc(db, "offices/o1/members/emp"), { annualLeaveQuota: 99 }));
  await assertFails(updateDoc(doc(db, "offices/o1/members/emp"), { createdAt: "2000-01-01" }));
  await assertSucceeds(updateDoc(doc(as("owner", "owner@x.com"), "offices/o1/members/emp"), { annualLeaveQuota: 25 }));
});

test("AÇIK (M4/M5): izin talebi — çalışan yalnızca kendini görür, onaylayamaz", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/leaveRequests/l2"), {
      memberUid: "emp2", status: "BEKLIYOR", kind: "RAPOR", reportDiagnosis: "gizli", createdAt: "2026-11-01",
    });
  });
  const db = as("emp", "emp@x.com");
  await assertSucceeds(setDoc(doc(db, "offices/o1/leaveRequests/l1"), {
    memberUid: "emp", status: "BEKLIYOR", kind: "YILLIK", startDate: "2026-12-01", endDate: "2026-12-02", days: 2, createdAt: "2026-11-30",
  }));
  await assertFails(setDoc(doc(db, "offices/o1/leaveRequests/l3"), { memberUid: "emp", status: "ONAYLANDI" }));
  await assertFails(updateDoc(doc(db, "offices/o1/leaveRequests/l1"), { status: "ONAYLANDI" }));
  await assertSucceeds(updateDoc(doc(db, "offices/o1/leaveRequests/l1"), { endDate: "2026-12-03", days: 3 }));
  await assertFails(getDoc(doc(db, "offices/o1/leaveRequests/l2")));
  await assertFails(getDocs(collection(db, "offices/o1/leaveRequests")));
  await assertSucceeds(getDocs(query(collection(db, "offices/o1/leaveRequests"), where("memberUid", "==", "emp"))));
  const admin = as("owner", "owner@x.com");
  await assertSucceeds(getDoc(doc(admin, "offices/o1/leaveRequests/l2")));
  await assertSucceeds(updateDoc(doc(admin, "offices/o1/leaveRequests/l1"), { status: "ONAYLANDI" }));
});

test("AÇIK (M6): başkası adına ya da dış alıcıya bildirim yazılamaz", async () => {
  const db = as("emp", "emp@x.com");
  const ok = { forUid: "emp2", text: "Projeye not eklendi", byName: "Emp", byUid: "emp", read: false, at: "2026-11-30" };
  await assertSucceeds(setDoc(doc(db, "offices/o1/notifications/ok1"), ok));
  await assertFails(setDoc(doc(db, "offices/o1/notifications/x1"), { ...ok, byUid: "owner", byName: "Patron" }));
  await assertFails(setDoc(doc(db, "offices/o1/notifications/x2"), { ...ok, kind: "HATIRLATMA" }));
  await assertFails(setDoc(doc(db, "offices/o1/notifications/x3"), { ...ok, forUid: "yabanci" }));
  await assertFails(setDoc(doc(db, "offices/o1/notifications/x4"), { ...ok, text: "x".repeat(600) }));
  await assertFails(setDoc(doc(db, "offices/o1/notifications/x5"), { ...ok, link: "https://kotu.example" }));
});

test("proje ve kişi silme yalnızca yöneticide; çalışan ekler ve düzenler", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/contacts/c1"), { name: "Ayşe" });
  });
  const emp = as("emp", "emp@x.com");
  await assertSucceeds(setDoc(doc(emp, "offices/o1/projects/p2"), { name: "Yeni" }));
  await assertSucceeds(updateDoc(doc(emp, "offices/o1/contacts/c1"), { phone: "1" }));
  await assertFails(deleteDoc(doc(emp, "offices/o1/projects/p1")));
  await assertFails(deleteDoc(doc(emp, "offices/o1/contacts/c1")));
  await assertSucceeds(setDoc(doc(emp, "offices/o1/projects/p1/activities/a9"), { text: "x", byUid: "emp" }));
  const owner = as("owner", "owner@x.com");
  await assertSucceeds(deleteDoc(doc(owner, "offices/o1/projects/p1")));
  await assertSucceeds(deleteDoc(doc(owner, "offices/o1/contacts/c1")));
});

test("yapılacaklar kişisel: başkasınınki okunamaz ve değiştirilemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/todos/t-owner"), { uid: "owner", text: "Gizli iş", done: false });
  });
  const emp = as("emp", "emp@x.com");
  await assertSucceeds(setDoc(doc(emp, "offices/o1/todos/t-emp"), { uid: "emp", text: "Benim işim", done: false, createdAt: "2026-11-30" }));
  await assertSucceeds(updateDoc(doc(emp, "offices/o1/todos/t-emp"), { done: true }));
  await assertSucceeds(getDocs(query(collection(emp, "offices/o1/todos"), where("uid", "==", "emp"))));
  await assertFails(getDoc(doc(emp, "offices/o1/todos/t-owner")));
  await assertFails(getDocs(collection(emp, "offices/o1/todos")));
  await assertFails(updateDoc(doc(emp, "offices/o1/todos/t-owner"), { done: true }));
  await assertFails(setDoc(doc(emp, "offices/o1/todos/t-x"), { uid: "owner", text: "sahte", done: false }));
  await assertFails(updateDoc(doc(emp, "offices/o1/todos/t-emp"), { uid: "owner" }));
});

// ---------- Ofis sohbeti ----------

test("sohbet: üye kendi adına mesaj yazar, okur ve kendi mesajını siler", async () => {
  const emp = as("emp", "emp@x.com");
  const msg = { fromUid: "emp", fromName: "Emp", text: "Merhaba", at: "2026-11-30T10:00:00.000Z" };
  await assertSucceeds(setDoc(doc(emp, "offices/o1/chat/m1"), msg));
  await assertSucceeds(getDocs(collection(emp, "offices/o1/chat")));
  await assertSucceeds(deleteDoc(doc(emp, "offices/o1/chat/m1")));
});

test("AÇIK: sohbette başkası adına yazılamaz, mesaj düzenlenemez, başkasının mesajı silinemez", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/chat/m2"), { fromUid: "emp2", fromName: "E2", text: "x", at: "2026-11-30" });
  });
  const emp = as("emp", "emp@x.com");
  await assertFails(setDoc(doc(emp, "offices/o1/chat/m3"), { fromUid: "emp2", fromName: "Sahte", text: "x", at: "2026-11-30" }));
  await assertFails(setDoc(doc(emp, "offices/o1/chat/m4"), { fromUid: "emp", fromName: "Emp", text: "x", at: "2026-11-30", role: "ADMIN" }));
  await assertFails(setDoc(doc(emp, "offices/o1/chat/m5"), { fromUid: "emp", fromName: "Emp", fileName: "a.pdf", fileKind: "file", storagePath: "offices/o2/chat/a.pdf", at: "2026-11-30" }));
  await assertFails(updateDoc(doc(emp, "offices/o1/chat/m2"), { text: "değişti" }));
  await assertFails(deleteDoc(doc(emp, "offices/o1/chat/m2")));
  await assertSucceeds(deleteDoc(doc(as("owner", "owner@x.com"), "offices/o1/chat/m2")));
});

test("AÇIK: sohbete ofis dışından erişilemez", async () => {
  const out = as("rnd", "random@z.com");
  await assertFails(getDocs(collection(out, "offices/o1/chat")));
  await assertFails(setDoc(doc(out, "offices/o1/chat/m6"), { fromUid: "rnd", fromName: "R", text: "x", at: "2026-11-30" }));
});

test("sohbet şikayetleri: yalnız ofis yöneticisi ve platform yöneticisi okur, kimse yazamaz", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/chatReports/r1"), { reporterUid: "emp", status: "OPEN" });
  });
  await assertSucceeds(getDoc(doc(as("owner", "owner@x.com"), "offices/o1/chatReports/r1")));
  await assertSucceeds(getDoc(doc(as("padmin", "padmin@x.com"), "offices/o1/chatReports/r1")));
  await assertFails(getDoc(doc(as("emp", "emp@x.com"), "offices/o1/chatReports/r1")));
  await assertFails(setDoc(doc(as("emp", "emp@x.com"), "offices/o1/chatReports/r2"), { reporterUid: "emp" }));
  await assertFails(updateDoc(doc(as("owner", "owner@x.com"), "offices/o1/chatReports/r1"), { status: "RESOLVED" }));
});

test("sohbet engelleme listesi yalnızca sahibine açık", async () => {
  const emp = as("emp", "emp@x.com");
  await assertSucceeds(setDoc(doc(emp, "offices/o1/chatPrefs/emp"), { blockedUids: ["emp2"], updatedAt: "2026-11-30" }));
  await assertSucceeds(getDoc(doc(emp, "offices/o1/chatPrefs/emp")));
  await assertFails(getDoc(doc(as("emp2", "emp2@x.com"), "offices/o1/chatPrefs/emp")));
  await assertFails(getDoc(doc(as("owner", "owner@x.com"), "offices/o1/chatPrefs/emp")));
  await assertFails(setDoc(doc(emp, "offices/o1/chatPrefs/emp2"), { blockedUids: [] }));
  await assertFails(setDoc(doc(emp, "offices/o1/chatPrefs/emp"), { blockedUids: ["emp2"], role: "ADMIN" }));
});

// ---------- App Store aboneliği ----------

test("App Store aboneliği: bitişten 3 gün sonrasına kadar erişim sürer, sonra kapanır", async () => {
  const today = new Date();
  const day = (offset) => new Date(today.getTime() + offset * 86400000).toISOString().slice(0, 10);
  const set = (accessUntil) => env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1"), { plan: "APPSTORE", accessStatus: "ACTIVE", subscriptionStatus: "ACTIVE", accessUntil }, { merge: true });
  });
  const emp = as("emp", "emp@x.com");
  await set(day(20));
  await assertSucceeds(getDoc(doc(emp, "offices/o1/projects/p1")));
  await set(day(-2)); // ek süre içinde
  await assertSucceeds(getDoc(doc(emp, "offices/o1/projects/p1")));
  await set(day(-6)); // ek süre bitti
  await assertFails(getDoc(doc(emp, "offices/o1/projects/p1")));
});

test("AÇIK: ofis yöneticisi abonelik alanlarını kendisi değiştiremez", async () => {
  const owner = as("owner", "owner@x.com");
  await assertFails(updateDoc(doc(owner, "offices/o1"), { appStore: { expiresMs: 9e15 } }));
  await assertFails(updateDoc(doc(owner, "offices/o1"), { appAccountToken: "x" }));
  await assertFails(updateDoc(doc(owner, "offices/o1"), { plan: "APPSTORE" }));
  await assertFails(getDoc(doc(owner, "appStoreSubscriptions/123")));
  await assertFails(getDoc(doc(owner, "trialRegistry/abc")));
});

// ---------- Güvenlik denetimi (Aralık 2026) ----------

const activity = (byUid = "emp") => ({
  projectId: "p1", projectName: "Proje 1", type: "PROJE_GUNCELLENDI", text: "Güncellendi", byUid, byName: "Emp", at: "2026-12-03",
});

test("AÇIK (D2): hareket kaydı başkası adına yazılamaz, değiştirilemez, silinemez", async () => {
  const emp = as("emp", "emp@x.com");
  await assertSucceeds(setDoc(doc(emp, "offices/o1/projects/p1/activities/a5"), activity()));
  await assertFails(setDoc(doc(emp, "offices/o1/projects/p1/activities/a6"), activity("owner")));
  await assertFails(updateDoc(doc(emp, "offices/o1/projects/p1/activities/a1"), { text: "Değişti" }));
  await assertFails(deleteDoc(doc(emp, "offices/o1/projects/p1/activities/a1")));
  await assertFails(deleteDoc(doc(as("owner", "owner@x.com"), "offices/o1/projects/p1/activities/a1")));

  await assertSucceeds(setDoc(doc(emp, "offices/o1/activity/f1"), activity()));
  await assertFails(setDoc(doc(emp, "offices/o1/activity/f2"), activity("owner")));
  await assertFails(updateDoc(doc(emp, "offices/o1/activity/f1"), { text: "Değişti" }));
  await assertFails(deleteDoc(doc(emp, "offices/o1/activity/f1")));
  await assertSucceeds(getDocs(collection(emp, "offices/o1/activity")));
});

test("AÇIK (D2): çalışan proje notlarını doğrudan değiştiremez; yönetici değiştirir", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await updateDoc(doc(ctx.firestore(), "offices/o1/projects/p1"), {
      noteList: [{ id: "n1", text: "Patronun notu", authorUid: "owner" }],
    });
  });
  const emp = as("emp", "emp@x.com");
  await assertFails(updateDoc(doc(emp, "offices/o1/projects/p1"), { noteList: [] }));
  await assertFails(updateDoc(doc(emp, "offices/o1/projects/p1"), {
    noteList: [{ id: "n1", text: "Değiştirildi", authorUid: "owner" }],
  }));
  await assertFails(setDoc(doc(emp, "offices/o1/projects/p3"), {
    name: "Yeni", noteList: [{ id: "x", text: "sahte", authorUid: "owner" }],
  }));
  await assertSucceeds(setDoc(doc(emp, "offices/o1/projects/p4"), { name: "Yeni", noteList: [] }));
  await assertSucceeds(updateDoc(doc(emp, "offices/o1/projects/p1"), { name: "Ad değişti" }));
  await assertSucceeds(updateDoc(doc(as("owner", "owner@x.com"), "offices/o1/projects/p1"), { noteList: [] }));
});

test("AÇIK (D1): sağlık raporu yalnızca talep edenin Storage alanına bağlanır", async () => {
  const emp = as("emp", "emp@x.com");
  const base = { memberUid: "emp", status: "BEKLIYOR", kind: "RAPOR", startDate: "2026-12-01", endDate: "2026-12-02", days: 2 };
  await assertSucceeds(setDoc(doc(emp, "offices/o1/leaveRequests/r1"), {
    ...base, reportStoragePath: "offices/o1/leave/emp/rapor.pdf",
  }));
  await assertFails(setDoc(doc(emp, "offices/o1/leaveRequests/r2"), {
    ...base, reportStoragePath: "offices/o1/leave/emp2/rapor.pdf",
  }));

  // Eski Drive bağlantılı rapor: talep eden onaydan sonra da Storage'a taşır.
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), "offices/o1/leaveRequests/r3"), {
      ...base, status: "ONAYLANDI", reportFileUrl: "https://drive.google.com/file/d/abc/view", reportPreviewUrl: "https://drive.google.com/file/d/abc/preview",
    });
  });
  await assertFails(updateDoc(doc(emp, "offices/o1/leaveRequests/r3"), { reportStoragePath: "offices/o1/leave/emp/r.pdf" }));
  await assertFails(updateDoc(doc(as("emp2", "emp2@x.com"), "offices/o1/leaveRequests/r3"), {
    reportStoragePath: "offices/o1/leave/emp2/r.pdf", reportFileUrl: deleteField(), reportPreviewUrl: deleteField(),
  }));
  await assertFails(updateDoc(doc(emp, "offices/o1/leaveRequests/r3"), {
    reportStoragePath: "offices/o1/leave/emp/r.pdf", reportFileUrl: deleteField(), reportPreviewUrl: deleteField(), status: "BEKLIYOR",
  }));
  await assertSucceeds(updateDoc(doc(emp, "offices/o1/leaveRequests/r3"), {
    reportStoragePath: "offices/o1/leave/emp/r.pdf", reportFileUrl: deleteField(), reportPreviewUrl: deleteField(),
  }));
});

test("AÇIK (D3): davete istemciden geçici şifre yazılamaz", async () => {
  const db = as("owner", "owner@x.com");
  await assertFails(setDoc(doc(db, "offices/o1/invites/a@x.com"), { email: "a@x.com", role: "STAFF", tempPassword: "abc123" }));
  await assertFails(setDoc(doc(db, "offices/o1/invites/b@x.com"), { email: "b@x.com", role: "STAFF", tempPasswordHash: "scrypt$x$y" }));
  await assertFails(setDoc(doc(db, "employeeInvites/c@x.com"), { email: "c@x.com", officeId: "o1", tempPassword: "abc123" }));
  await assertFails(updateDoc(doc(db, "offices/o1/invites/new@x.com"), { tempPassword: "abc123" }));
});

test("AÇIK (D4): takip sayfası ve bağlantısı istemciden oluşturulamaz", async () => {
  const emp = as("emp", "emp@x.com");
  const owner = as("owner", "owner@x.com");
  await assertFails(setDoc(doc(emp, "publicShares/yeni"), { officeId: "o1", projectName: "IBAN: TR00..." }));
  await assertFails(setDoc(doc(owner, "publicShares/yeni2"), { officeId: "o1", projectName: "Sahte" }));
  await assertFails(deleteDoc(doc(owner, "publicShares/tok1")));
  await assertFails(updateDoc(doc(emp, "offices/o1/projects/p1"), { shareToken: "abc", shareEnabled: true }));
  await assertFails(updateDoc(doc(owner, "offices/o1/projects/p1"), { shareEnabled: true }));
  await assertFails(setDoc(doc(emp, "offices/o1/projects/p5"), { name: "Yeni", shareEnabled: true, shareToken: "abc" }));
  await assertSucceeds(setDoc(doc(emp, "offices/o1/projects/p6"), { name: "Yeni", shareEnabled: false }));
});

test("ofis evrakı: üye görür, yalnızca yönetici ekler/düzenler/siler", async () => {
  const owner = as("owner", "owner@x.com");
  const emp = as("emp", "emp@x.com");
  const rec = (extra = {}) => ({
    name: "Vergi Levhası 2026", category: "VERGI", storagePath: "offices/o1/officeDocuments/v.pdf",
    contentType: "application/pdf", size: 1000, createdAt: "2026-12-10T10:00:00Z", byUid: "owner", byName: "Ali", ...extra,
  });
  await assertFails(setDoc(doc(emp, "offices/o1/officeDocuments/d0"), rec({ byUid: "emp" })));
  await assertSucceeds(setDoc(doc(owner, "offices/o1/officeDocuments/d1"), rec({ expiryDate: "2027-01-31" })));
  await assertSucceeds(getDocs(collection(emp, "offices/o1/officeDocuments")));
  await assertFails(getDocs(collection(as("other", "other@x.com"), "offices/o1/officeDocuments")));

  // Yol başka ofise / klasöre işaret edemez, tür listede olmalı, alanlar sınırlı.
  await assertFails(setDoc(doc(owner, "offices/o1/officeDocuments/d2"), rec({ storagePath: "offices/o2/officeDocuments/v.pdf" })));
  await assertFails(setDoc(doc(owner, "offices/o1/officeDocuments/d3"), rec({ category: "GIZLI" })));
  await assertFails(setDoc(doc(owner, "offices/o1/officeDocuments/d4"), rec({ byUid: "emp" })));
  await assertFails(setDoc(doc(owner, "offices/o1/officeDocuments/d5"), rec({ url: "https://x" })));

  await assertFails(updateDoc(doc(emp, "offices/o1/officeDocuments/d1"), { name: "Değişti" }));
  await assertSucceeds(updateDoc(doc(owner, "offices/o1/officeDocuments/d1"), { name: "Vergi Levhası", expiryDate: deleteField() }));
  await assertFails(updateDoc(doc(owner, "offices/o1/officeDocuments/d1"), { storagePath: "offices/o1/officeDocuments/baska.pdf" }));
  await assertFails(deleteDoc(doc(emp, "offices/o1/officeDocuments/d1")));
  await assertSucceeds(deleteDoc(doc(owner, "offices/o1/officeDocuments/d1")));
});
