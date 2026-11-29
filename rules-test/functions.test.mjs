// acceptPasswordInvite Cloud Function — entegrasyon testleri.
// Çalıştırma: cd rules-test && npm run test:functions   (Java gerekir)
// Auth, Firestore ve Functions emülatörlerinde çalışır; canlıya dokunmaz.
import { readFileSync } from "node:fs";
import { test, before, after, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { initializeTestEnvironment } from "@firebase/rules-unit-testing";
import { initializeApp, deleteApp } from "firebase/app";
import { getAuth, connectAuthEmulator, createUserWithEmailAndPassword } from "firebase/auth";
import { getFunctions, connectFunctionsEmulator, httpsCallable } from "firebase/functions";
import { doc, getDoc, setDoc } from "firebase/firestore";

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
