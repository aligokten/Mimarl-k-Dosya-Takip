const { onRequest, onCall, HttpsError } = require("firebase-functions/v2/https");
const crypto = require("crypto");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onDocumentCreated, onDocumentWritten } = require("firebase-functions/v2/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const { defineSecret } = require("firebase-functions/params");
const admin = require("firebase-admin");
const { FieldValue } = require("firebase-admin/firestore");

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();

const MAIL_BRIDGE_URL = defineSecret("MAIL_BRIDGE_URL");
const MAIL_BRIDGE_SECRET = defineSecret("MAIL_BRIDGE_SECRET");

const ALLOWED_ORIGINS = new Set([
  "https://www.ruhsat360.com",
  "https://ruhsat360.com",
  "https://directed-potion-425913-g4.web.app",
  "https://aligokten.github.io",
  // Yerel geliştirme adresleri yalnızca emülatörde kabul edilir.
  ...(process.env.FUNCTIONS_EMULATOR === "true" ? ["http://localhost:5173", "http://localhost:3000"] : []),
]);

function setCors(req, res) {
  const origin = req.headers.origin;

  if (origin && ALLOWED_ORIGINS.has(origin)) {
    res.set("Access-Control-Allow-Origin", origin);
  }

  res.set("Vary", "Origin");
  res.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  res.set("Access-Control-Allow-Headers", "Content-Type");
  res.set("Access-Control-Max-Age", "3600");
}

function cleanText(value, maxLength = 200) {
  return String(value || "").trim().slice(0, maxLength);
}

function cleanEmail(value) {
  return String(value || "").trim().toLowerCase();
}

function addDaysAsDateString(days) {
  const date = new Date(Date.now() + days * 24 * 60 * 60 * 1000);
  return date.toISOString().slice(0, 10);
}

function escapeHtml(value) {
  return String(value || "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

// Müşteriye giden e-posta formdan gelen serbest metni (firma adı vb.)
// içermez: form, Ruhsat360 adına başkasına istenen metni göndermek için
// kullanılamasın.
function customerEmailHtml({ accessUntil }) {
  const safeUntil = escapeHtml(accessUntil);

  return `
    <div style="font-family:Arial,sans-serif;background:#f8fafc;padding:32px;color:#0f172a">
      <div style="max-width:620px;margin:0 auto;background:#ffffff;border-radius:24px;padding:32px;border:1px solid #e2e8f0">
        <h1 style="margin:0 0 12px;font-size:26px;letter-spacing:-0.04em">Ruhsat360 demo davetiniz oluşturuldu</h1>

        <p style="font-size:15px;line-height:1.7;color:#475569">
          Merhaba, Ruhsat360 demo başvurunuz başarıyla alındı.
        </p>

        <p style="font-size:15px;line-height:1.7;color:#475569">
          Demo erişiminiz <strong>${safeUntil}</strong> tarihine kadar aktif olacak şekilde hazırlanmıştır.
        </p>

        <div style="margin:26px 0">
          <a href="https://panel.ruhsat360.com/"
             style="display:inline-block;background:#f97316;color:#ffffff;text-decoration:none;font-weight:700;padding:14px 22px;border-radius:999px">
            Ruhsat360 Paneline Git
          </a>
        </div>

        <p style="font-size:14px;line-height:1.7;color:#64748b">
          Giriş yaptıktan sonra ofisinizi oluşturabilir, proje ve evrak takip panelinizi kullanmaya başlayabilirsiniz.
        </p>

        <hr style="border:0;border-top:1px solid #e2e8f0;margin:28px 0">

        <p style="font-size:12px;color:#94a3b8">
          Bu e-posta ruhsat360.com demo başvuru formu üzerinden otomatik gönderilmiştir.
        </p>
      </div>
    </div>
  `;
}

function customerEmailText({ accessUntil }) {
  return [
    "Ruhsat360 demo davetiniz oluşturuldu.",
    "",
    "Demo başvurunuz başarıyla alındı.",
    `Demo erişiminiz ${accessUntil} tarihine kadar aktif olacak şekilde hazırlanmıştır.`,
    "",
    "Panel bağlantısı:",
    "https://panel.ruhsat360.com/",
  ].join("\n");
}

function internalLeadEmailHtml({
  companyName,
  contactName,
  email,
  phone,
  source,
  message,
  accessUntil,
  kvkkConsentAt,
}) {
  return `
    <div style="font-family:Arial,sans-serif;background:#f8fafc;padding:28px;color:#0f172a">
      <div style="max-width:620px;margin:0 auto;background:#ffffff;border-radius:20px;padding:28px;border:1px solid #e2e8f0">
        <h2 style="margin:0 0 16px">Yeni Ruhsat360 web başvurusu</h2>
        <p><strong>Firma:</strong> ${escapeHtml(companyName)}</p>
        <p><strong>Yetkili:</strong> ${escapeHtml(contactName || "-")}</p>
        <p><strong>E-posta:</strong> ${escapeHtml(email)}</p>
        <p><strong>Telefon:</strong> ${escapeHtml(phone || "-")}</p>
        <p><strong>Kaynak:</strong> ${escapeHtml(source || "-")}</p>
        <p><strong>Demo bitiş:</strong> ${escapeHtml(accessUntil)}</p>
        <p><strong>KVKK onayı:</strong> Alındı — ${escapeHtml(kvkkConsentAt || "-")}</p>
        <p><strong>Mesaj:</strong><br>${escapeHtml(message || "-")}</p>
      </div>
    </div>
  `;
}

async function sendMailBridgeEmail({ to, subject, html, text }) {
  const url = MAIL_BRIDGE_URL.value();
  const secret = MAIL_BRIDGE_SECRET.value();

  const response = await fetch(url, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      secret,
      to,
      subject,
      html,
      text,
      replyTo: "info@ruhsat360.com",
    }),
  });

  const raw = await response.text();
  let parsed = null;

  try {
    parsed = raw ? JSON.parse(raw) : null;
  } catch {
    parsed = null;
  }

  if (!response.ok || !parsed?.ok) {
    throw new Error(
      parsed?.message ||
      raw ||
      "Mail bridge e-posta gönderimini tamamlayamadı."
    );
  }

  return parsed;
}

// ============================================================================
//  Otomatik Tarih/Süre Hatırlatmaları (günlük zamanlanmış tarama)
// ----------------------------------------------------------------------------
//  Her ofisin projelerini (hizmet hedef tarihleri, evrak geçerlilik tarihleri)
//  ve kişilerini (vekaletname geçerlilik tarihi) tarar; hedefe 7 ve 1 gün kala
//  ilgili kişilere hem uygulama içi bildirim (offices/{id}/notifications) hem de
//  e-posta (mail bridge) gönderir. Deterministik bildirim kimliği ile mükerrer
//  gönderim engellenir (create() ALREADY_EXISTS → atla).
// ============================================================================

const REMINDER_MILESTONES = [7, 1]; // hedefe kaç gün kala hatırlatılacağı

function istanbulTodayStr() {
  // "YYYY-MM-DD" (Europe/Istanbul)
  return new Date().toLocaleDateString("en-CA", {
    timeZone: "Europe/Istanbul",
  });
}

function daysBetween(todayStr, targetStr) {
  const a = Date.parse(`${todayStr}T00:00:00Z`);
  const b = Date.parse(`${String(targetStr).slice(0, 10)}T00:00:00Z`);
  if (Number.isNaN(a) || Number.isNaN(b)) return null;
  return Math.round((b - a) / 86400000);
}

function trDate(s) {
  const p = String(s || "").slice(0, 10).split("-");
  return p.length === 3 ? `${p[2]}.${p[1]}.${p[0]}` : String(s || "");
}

function reminderEmailHtml(officeName, lines) {
  const items = lines
    .map(
      (l) =>
        `<li style="margin:6px 0;font-size:14px;line-height:1.6;color:#334155">${escapeHtml(
          l
        )}</li>`
    )
    .join("");
  return `
    <div style="font-family:Arial,sans-serif;background:#f8fafc;padding:28px;color:#0f172a">
      <div style="max-width:620px;margin:0 auto;background:#ffffff;border-radius:20px;padding:28px;border:1px solid #e2e8f0">
        <h2 style="margin:0 0 6px">Yaklaşan tarih hatırlatmaları</h2>
        <p style="font-size:13px;color:#64748b;margin:0 0 16px">${escapeHtml(
          officeName
        )}</p>
        <ul style="padding-left:18px;margin:0">${items}</ul>
        <hr style="border:0;border-top:1px solid #e2e8f0;margin:24px 0">
        <p style="font-size:12px;color:#94a3b8">
          Bu e-posta Ruhsat360 tarafından otomatik olarak gönderilmiştir.
        </p>
      </div>
    </div>
  `;
}

exports.sendDateReminders = onSchedule(
  {
    schedule: "every day 08:00",
    timeZone: "Europe/Istanbul",
    region: "europe-west1",
    memory: "256MiB",
    timeoutSeconds: 300,
    secrets: [MAIL_BRIDGE_URL, MAIL_BRIDGE_SECRET],
  },
  async () => {
    const todayStr = istanbulTodayStr();
    const officesSnap = await db.collection("offices").get();

    for (const officeDoc of officesSnap.docs) {
      const officeId = officeDoc.id;
      const office = officeDoc.data() || {};
      const officeName = office.name || "Ruhsat360 Ofisi";

      try {
        const [membersSnap, projectsSnap, contactsSnap, serviceTypesSnap, officeDocsSnap] =
          await Promise.all([
            db.collection(`offices/${officeId}/members`).get(),
            db.collection(`offices/${officeId}/projects`).get(),
            db.collection(`offices/${officeId}/contacts`).get(),
            db.collection(`offices/${officeId}/serviceTypes`).get(),
            db.collection(`offices/${officeId}/officeDocuments`).get(),
          ]);

        const members = new Map(); // uid -> { uid, email, displayName, role }
        const adminUids = [];
        membersSnap.forEach((m) => {
          const d = m.data() || {};
          const uid = d.uid || m.id;
          members.set(uid, {
            uid,
            email: d.email || null,
            displayName: d.displayName || d.email || "Üye",
            role: d.role || "STAFF",
          });
          if ((d.role || "").toUpperCase() === "ADMIN") adminUids.push(uid);
        });

        const serviceTypeName = new Map();
        serviceTypesSnap.forEach((s) => {
          const d = s.data() || {};
          serviceTypeName.set(s.id, d.name || "Hizmet");
        });

        // Bir hatırlatma olayı için alıcı kümesi (var olan üyelere sınırlı).
        const resolve = (uids) =>
          [...new Set(uids)].filter((u) => members.has(u));

        // { uid -> [satır] } e-posta özeti
        const emailDigest = new Map();
        const notifCol = db.collection(`offices/${officeId}/notifications`);

        // Bir olay için: her alıcıya deterministik bildirim yaz (yoksa) ve
        // e-posta özetine ekle.
        async function emit(evt) {
          for (const uid of evt.recipients) {
            const member = members.get(uid);
            if (!member) continue;
            const notifId = `rem_${evt.type}_${evt.key}_${evt.milestone}_${uid}`;
            const data = {
              forUid: uid,
              kind: "HATIRLATMA",
              text: evt.text,
              byName: "Ruhsat360 Hatırlatma",
              read: false,
              at: new Date().toISOString(),
            };
            if (evt.projectId) data.projectId = evt.projectId;
            if (evt.projectName) data.projectName = evt.projectName;
            if (evt.contactId) data.contactId = evt.contactId;
            try {
              await notifCol.doc(notifId).create(data);
            } catch (e) {
              // ALREADY_EXISTS → bu kilometre taşı için zaten bildirildi.
              continue;
            }
            if (member.email) {
              if (!emailDigest.has(uid)) emailDigest.set(uid, []);
              emailDigest.get(uid).push(evt.line);
            }
          }
        }

        for (const projDoc of projectsSnap.docs) {
          const project = projDoc.data() || {};
          const projectId = projDoc.id;
          const projectName = project.name || "Proje";
          const projectRecipients = resolve([
            ...(Array.isArray(project.memberIds) ? project.memberIds : []),
            ...adminUids,
          ]);

          // 1) Hizmet hedef tarihleri (devam eden hizmetler)
          for (const s of Array.isArray(project.services) ? project.services : []) {
            if (!s || !s.targetDate || s.status !== "DEVAM_EDIYOR") continue;
            const d = daysBetween(todayStr, s.targetDate);
            if (d === null || !REMINDER_MILESTONES.includes(d)) continue;
            const svcName = serviceTypeName.get(s.serviceTypeId) || "Hizmet";
            await emit({
              type: "svc",
              key: `${projectId}_${s.id}`,
              milestone: d,
              recipients: projectRecipients,
              projectId,
              projectName,
              text: `${projectName} · ${svcName} hedef tarihine ${d} gün kaldı (${trDate(
                s.targetDate
              )}).`,
              line: `${projectName} — ${svcName}: hedef ${trDate(
                s.targetDate
              )} (${d} gün kaldı)`,
            });
          }

          // 2) Evrak geçerlilik tarihleri
          for (const doc of Array.isArray(project.documents) ? project.documents : []) {
            if (!doc || !doc.expiryDate) continue;
            const d = daysBetween(todayStr, doc.expiryDate);
            if (d === null || !REMINDER_MILESTONES.includes(d)) continue;
            await emit({
              type: "doc",
              key: `${projectId}_${doc.id}`,
              milestone: d,
              recipients: projectRecipients,
              projectId,
              projectName,
              text: `${projectName} · "${doc.name || "Evrak"}" evrakının geçerliliğine ${d} gün kaldı (${trDate(
                doc.expiryDate
              )}).`,
              line: `${projectName} — ${doc.name || "Evrak"}: geçerlilik ${trDate(
                doc.expiryDate
              )} (${d} gün kaldı)`,
            });
          }
        }

        // 3) Vekaletname geçerlilik tarihleri (kişiler) — yöneticilere
        for (const cDoc of contactsSnap.docs) {
          const c = cDoc.data() || {};
          if (!c.poaExpiryDate) continue;
          const d = daysBetween(todayStr, c.poaExpiryDate);
          if (d === null || !REMINDER_MILESTONES.includes(d)) continue;
          await emit({
            type: "poa",
            key: cDoc.id,
            milestone: d,
            recipients: resolve(adminUids),
            contactId: cDoc.id,
            text: `${c.name || "Kişi"} vekaletnamesinin geçerliliğine ${d} gün kaldı (${trDate(
              c.poaExpiryDate
            )}).`,
            line: `${c.name || "Kişi"} — vekaletname geçerlilik ${trDate(
              c.poaExpiryDate
            )} (${d} gün kaldı)`,
          });
        }

        // 4) Ofis evrakı (vergi levhası, oda/yetki belgeleri…) — yöneticilere
        for (const oDoc of officeDocsSnap.docs) {
          const o = oDoc.data() || {};
          if (!o.expiryDate) continue;
          const d = daysBetween(todayStr, o.expiryDate);
          if (d === null || !REMINDER_MILESTONES.includes(d)) continue;
          await emit({
            type: "ofis",
            key: oDoc.id,
            milestone: d,
            recipients: resolve(adminUids),
            text: `Ofis evrakı "${o.name || "Evrak"}" geçerliliğine ${d} gün kaldı (${trDate(
              o.expiryDate
            )}).`,
            line: `Ofis evrakı — ${o.name || "Evrak"}: geçerlilik ${trDate(
              o.expiryDate
            )} (${d} gün kaldı)`,
          });
        }

        // E-posta özetlerini gönder (kişi başına tek e-posta)
        for (const [uid, lines] of emailDigest) {
          const member = members.get(uid);
          if (!member || !member.email || lines.length === 0) continue;
          try {
            await sendMailBridgeEmail({
              to: member.email,
              subject: "Ruhsat360 — Yaklaşan tarih hatırlatmaları",
              html: reminderEmailHtml(officeName, lines),
              text: [
                `Yaklaşan tarih hatırlatmaları — ${officeName}`,
                "",
                ...lines.map((l) => `• ${l}`),
              ].join("\n"),
            });
          } catch (e) {
            console.error(
              `Hatırlatma e-postası gönderilemedi (${officeId}/${uid}):`,
              e instanceof Error ? e.message : e
            );
          }
        }
      } catch (e) {
        console.error(
          `Ofis hatırlatmaları işlenemedi (${officeId}):`,
          e instanceof Error ? e.message : e
        );
      }
    }

    return null;
  }
);

// ---------------------------------------------------------------------------
// İstek sınırı (rateLimits/{anahtar}: sabit pencere sayacı). Koleksiyon
// istemcilere kapalıdır (Firestore kurallarında eşleşen yol yok).
// ---------------------------------------------------------------------------
async function consumeRateLimit(key, limit, windowSeconds) {
  const id = crypto.createHash("sha256").update(key).digest("hex");
  const ref = db.collection("rateLimits").doc(id);
  const nowMs = Date.now();
  return db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const data = snap.exists ? snap.data() : null;
    const windowStart = data ? Number(data.windowStart) || 0 : 0;
    if (!data || nowMs - windowStart >= windowSeconds * 1000) {
      tx.set(ref, {
        windowStart: nowMs,
        count: 1,
        expiresAt: new Date(nowMs + windowSeconds * 1000),
      });
      return true;
    }
    if ((Number(data.count) || 0) >= limit) return false;
    tx.update(ref, { count: FieldValue.increment(1) });
    return true;
  });
}

// Google ön yüzü gerçek istemci adresini X-Forwarded-For'un sonuna ekler;
// istemcinin gönderdiği önceki değerlere güvenilmez.
function clientIp(req) {
  const parts = String(req.headers["x-forwarded-for"] || "")
    .split(",")
    .map((p) => p.trim())
    .filter(Boolean);
  return parts[parts.length - 1] || req.ip || "unknown";
}

// Web formu başvuru sınırları
const INVITE_LIMIT_PER_IP_HOUR = 5;
const INVITE_LIMIT_PER_EMAIL_DAY = 3;
// Tüm form için günlük üst sınır (e-posta köprüsünün kötüye kullanımına karşı).
const INVITE_LIMIT_GLOBAL_DAY = 200;

exports.createWebsitePlatformInvite = onRequest(
  {
    region: "europe-west1",
    maxInstances: 10,
    secrets: [MAIL_BRIDGE_URL, MAIL_BRIDGE_SECRET],
  },
  async (req, res) => {
    setCors(req, res);

    if (req.method === "OPTIONS") {
      res.status(204).send("");
      return;
    }

    if (req.method !== "POST") {
      res.status(405).json({
        ok: false,
        message: "Sadece POST isteği kabul edilir.",
      });
      return;
    }

    // Yalnızca izinli sitelerden gelen form gönderimleri.
    if (!ALLOWED_ORIGINS.has(String(req.headers.origin || ""))) {
      res.status(403).json({ ok: false, message: "İzin verilmeyen kaynak." });
      return;
    }

    try {
      const body =
        typeof req.body === "string" ? JSON.parse(req.body || "{}") : req.body || {};

      const email = cleanEmail(body.email);
      const companyName = cleanText(body.companyName, 160);
      const contactName = cleanText(body.contactName, 120);
      const phone = cleanText(body.phone, 40);
      const message = cleanText(body.message, 1000);
      const source = cleanText(body.source || "ruhsat360.com", 80);
      const kvkkConsent = body.kvkkConsent === true;
      const kvkkConsentAt = cleanText(body.kvkkConsentAt, 80);

      // Bot tuzağı: formda gizli "website" alanı doluysa sessizce kabul et.
      if (cleanText(body.website, 200)) {
        res.status(200).json({ ok: true, message: "Başvurunuz alındı." });
        return;
      }

      if (!companyName) {
        res.status(400).json({
          ok: false,
          message: "Firma adı zorunludur.",
        });
        return;
      }

      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
        res.status(400).json({
          ok: false,
          message: "Geçerli bir e-posta adresi girin.",
        });
        return;
      }

      if (!kvkkConsent) {
        res.status(400).json({
          ok: false,
          message: "KVKK açık rıza onayı zorunludur.",
        });
        return;
      }

      const ipAllowed = await consumeRateLimit(
        `invite-ip:${clientIp(req)}`, INVITE_LIMIT_PER_IP_HOUR, 60 * 60
      );
      const emailAllowed =
        ipAllowed &&
        (await consumeRateLimit(`invite-email:${email}`, INVITE_LIMIT_PER_EMAIL_DAY, 24 * 60 * 60));
      const globalAllowed =
        emailAllowed &&
        (await consumeRateLimit("invite-global", INVITE_LIMIT_GLOBAL_DAY, 24 * 60 * 60));
      if (!globalAllowed) {
        res.status(429).json({
          ok: false,
          message: "Çok fazla başvuru yapıldı. Lütfen daha sonra tekrar deneyin.",
        });
        return;
      }

      const now = new Date().toISOString();
      const consentAt = kvkkConsentAt || now;
      const accessUntil = addDaysAsDateString(TRIAL_DAYS);

      const inviteRef = db.collection("platformInvites").doc(email);
      const leadRef = db.collection("platformLeads").doc();

      const inviteData = {
        email,
        companyName,
        contactName: contactName || null,
        phone: phone || null,
        message: message || null,
        plan: "TRIAL",
        maxMembers: 10,
        accessStatus: "ACTIVE",
        accessUntil,
        status: "ACTIVE",
        source,
        customerType: "DEMO",
        kvkkConsent: true,
        kvkkConsentAt: consentAt,
        kvkkTextVersion: "2026-11-30",
        consentSource: "website-form",
        leadId: leadRef.id,
        createdAt: now,
        updatedAt: now,
        createdBy: "website-form",
      };

      const leadData = {
        id: leadRef.id,
        email,
        companyName,
        contactName: contactName || null,
        phone: phone || null,
        message: message || null,
        source,
        customerType: "DEMO",
        kvkkConsent: true,
        kvkkConsentAt: consentAt,
        kvkkTextVersion: "2026-11-30",
        consentSource: "website-form",
        status: "INVITE_CREATED",
        inviteEmail: email,
        plan: "TRIAL",
        maxMembers: 10,
        accessUntil,
        emailStatus: "PENDING",
        createdAt: now,
        updatedAt: now,
      };

      // Var olan davet (kullanılmış ya da süresi işleyen) formdan yeniden
      // yazılamaz; aksi halde deneme süresi sınırsız uzatılabilirdi.
      const existing = await db.runTransaction(async (tx) => {
        const snap = await tx.get(inviteRef);
        if (snap.exists) {
          tx.set(leadRef, { ...leadData, status: "DUPLICATE_INVITE", emailStatus: "SKIPPED" });
          return true;
        }
        tx.set(inviteRef, inviteData);
        tx.set(leadRef, leadData);
        return false;
      });

      if (existing) {
        res.status(200).json({
          ok: true,
          message: "Başvurunuz alındı. Bu e-posta için daha önce davet oluşturulmuş; giriş için e-postanızı kontrol edin.",
          email,
          companyName,
        });
        return;
      }

      let emailStatus = "NOT_SENT";
      let emailError = null;

      try {
        await Promise.all([
          sendMailBridgeEmail({
            to: email,
            subject: "Ruhsat360 demo davetiniz oluşturuldu",
            html: customerEmailHtml({ accessUntil }),
            text: customerEmailText({ accessUntil }),
          }),
          sendMailBridgeEmail({
            to: "info@ruhsat360.com",
            subject: `Yeni Ruhsat360 demo başvurusu — ${companyName}`,
            html: internalLeadEmailHtml({
              companyName,
              contactName,
              email,
              phone,
              source,
              message,
              accessUntil,
              kvkkConsentAt: consentAt,
            }),
            text: [
              "Yeni Ruhsat360 web başvurusu",
              "",
              `Firma: ${companyName}`,
              `Yetkili: ${contactName || "-"}`,
              `E-posta: ${email}`,
              `Telefon: ${phone || "-"}`,
              `Kaynak: ${source || "-"}`,
              `Demo bitiş: ${accessUntil}`,
              `KVKK onayı: Alındı — ${consentAt}`,
              "",
              `Mesaj: ${message || "-"}`,
            ].join("\n"),
          }),
        ]);

        emailStatus = "SENT";

        await leadRef.set(
          {
            emailStatus,
            emailSentAt: new Date().toISOString(),
            updatedAt: new Date().toISOString(),
          },
          { merge: true }
        );
      } catch (error) {
        emailStatus = "FAILED";
        emailError = error instanceof Error ? error.message : String(error);

        console.error("Lead email failed:", emailError);

        await leadRef.set(
          {
            emailStatus,
            emailError,
            updatedAt: new Date().toISOString(),
          },
          { merge: true }
        );
      }

      res.status(200).json({
        ok: true,
        message: "Başvurunuz alındı. Ruhsat360 davetiniz oluşturuldu.",
        email,
        companyName,
        accessUntil,
        emailStatus,
      });
    } catch (error) {
      console.error("createWebsitePlatformInvite failed:", error);

      res.status(500).json({
        ok: false,
        message: "Başvuru alınamadı. Lütfen daha sonra tekrar deneyin.",
      });
    }
  }
);


// ---------------------------------------------------------------------------
// Çalışan davetini geçici şifreyle kabul etme
// ---------------------------------------------------------------------------
// E-posta/şifre ile ilk kez giriş yapan çalışan, hesabını oluşturduktan sonra
// bu fonksiyonu geçici şifreyle çağırır. Geçici şifre yalnızca sunucuda
// kontrol edilir; istemci davet belgesini okuyamaz (Firestore kuralları
// e-posta doğrulaması ister). Üyelik kaydı, ofis dizini ve davetin silinmesi
// tek bir işlemde yapılır.

const MAX_INVITE_ATTEMPTS = 5;

// Deneme (TRIAL) paketinde accessUntil ("YYYY-MM-DD") günü bitince erişim
// kapanır. Firestore/Storage kurallarındaki trialExpired ile aynı.
function isTrialExpired(office, now = new Date()) {
  if (office.plan !== "TRIAL") return false;
  const until = typeof office.accessUntil === "string" ? office.accessUntil : "";
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(until);
  if (!m) return false;
  const end = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]) + 1);
  return now.getTime() >= end;
}

// App Store aboneliği: bitiş gününden sonra 3 gün ek süre (yenileme
// bildirimi gecikirse erişim hemen kesilmesin). Kurallarla aynı.
const APPSTORE_GRACE_DAYS = 3;
function isAppStoreExpired(office, now = new Date()) {
  if (office.plan !== "APPSTORE") return false;
  const until = typeof office.accessUntil === "string" ? office.accessUntil : "";
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(until);
  if (!m) return true;
  const end = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]) + 1 + APPSTORE_GRACE_DAYS);
  return now.getTime() >= end;
}

function isOfficeActiveData(office) {
  const access = office.accessStatus;
  const sub = office.subscriptionStatus;
  if (isTrialExpired(office) || isAppStoreExpired(office)) return false;
  return (
    access == null ||
    access === "" ||
    access === "ACTIVE" ||
    access === "TRIAL" ||
    sub === "ACTIVE" ||
    sub === "TRIAL"
  );
}

// Geçici şifrenin tuzlu özeti (scrypt). Sunucuda üretilen davetlerde düz
// şifre saklanmaz; yalnızca davet anında yöneticiye bir kez gösterilir.
function hashSecret(secret, salt = crypto.randomBytes(16).toString("hex")) {
  const hash = crypto.scryptSync(String(secret), salt, 32).toString("hex");
  return `scrypt$${salt}$${hash}`;
}

function matchesHashedSecret(stored, candidate) {
  const parts = String(stored || "").split("$");
  if (parts.length !== 3 || parts[0] !== "scrypt") return false;
  const expected = Buffer.from(parts[2], "hex");
  const actual = crypto.scryptSync(String(candidate), parts[1], expected.length);
  return expected.length === actual.length && crypto.timingSafeEqual(expected, actual);
}

function sameSecret(a, b) {
  const ha = crypto.createHash("sha256").update(String(a)).digest();
  const hb = crypto.createHash("sha256").update(String(b)).digest();
  return crypto.timingSafeEqual(ha, hb);
}

exports.acceptPasswordInvite = onCall(
  { region: "europe-west1", maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    }
    const password = String((request.data && request.data.password) || "");
    if (!cleanEmail(request.auth.token.email) || !password) {
      throw new HttpsError("invalid-argument", "E-posta ve şifre gerekli.");
    }
    return joinOfficeFromInvite(request, { password });
  }
);

// Doğrulanmış e-postayla (Google, Apple ya da doğrulanmış e-posta/şifre)
// giren davetli: geçici şifre gerekmez, e-posta sahipliği kanıttır. Üyelik
// kullanıcı sınırı kontrol edilerek sunucuda açılır (kurallar istemcinin
// davetle kendi üyeliğini yazmasına izin vermez).
exports.acceptEmailInvite = onCall(
  { region: "europe-west1", maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    }
    if (!cleanEmail(request.auth.token.email) || request.auth.token.email_verified !== true) {
      throw new HttpsError("failed-precondition", "Doğrulanmış bir e-posta adresiyle giriş yapın.");
    }
    return joinOfficeFromInvite(request, { verifiedEmail: true });
  }
);

async function joinOfficeFromInvite(request, { password = "", verifiedEmail = false }) {
  {
    const uid = request.auth.uid;
    const email = cleanEmail(request.auth.token.email);
    const token = request.auth.token || {};

    const indexRef = db.collection("employeeInvites").doc(email);

    const outcome = await db.runTransaction(async (tx) => {
      const indexSnap = await tx.get(indexRef);

      if (!indexSnap.exists) {
        return { error: "not-found" };
      }

      const index = indexSnap.data() || {};
      const officeId = cleanText(index.officeId, 200);

      if (!officeId) {
        return { error: "no-office" };
      }

      if (!verifiedEmail && (index.failedAttempts || 0) >= MAX_INVITE_ATTEMPTS) {
        return { error: "locked" };
      }

      const officeRef = db.collection("offices").doc(officeId);
      const inviteRef = officeRef.collection("invites").doc(email);
      const memberRef = officeRef.collection("members").doc(uid);
      const userIndexRef = db.collection("userOfficeIndex").doc(uid);

      const officeSnap = await tx.get(officeRef);
      const inviteSnap = await tx.get(inviteRef);
      const memberSnap = await tx.get(memberRef);
      const userIndexSnap = await tx.get(userIndexRef);
      const membersSnap = await tx.get(officeRef.collection("members").select());

      if (!officeSnap.exists) {
        return { error: "no-office" };
      }

      const office = officeSnap.data() || {};
      const invite = inviteSnap.exists ? inviteSnap.data() || {} : {};
      const tempPassword = invite.tempPassword || index.tempPassword || "";
      const passwordOk = verifiedEmail
        ? true
        : invite.tempPasswordHash
          ? matchesHashedSecret(invite.tempPasswordHash, password)
          : Boolean(tempPassword) && sameSecret(tempPassword, password);

      if (!passwordOk) {
        tx.update(indexRef, {
          failedAttempts: FieldValue.increment(1),
          lastFailedAt: new Date().toISOString(),
        });
        return { error: "wrong-password" };
      }

      if (!isOfficeActiveData(office)) {
        return { error: "inactive" };
      }

      const maxMembers = Number(office.maxMembers) || 10;

      if (!memberSnap.exists && membersSnap.size >= maxMembers) {
        return { error: "limit" };
      }

      const role = invite.role || index.role || "EMPLOYEE";
      const displayName =
        cleanText(invite.displayName || index.displayName, 120) ||
        email.split("@")[0];
      const nowIso = new Date().toISOString();

      tx.set(
        memberRef,
        {
          uid,
          email,
          displayName: verifiedEmail ? cleanText(token.name, 120) || displayName : displayName,
          ...(verifiedEmail && token.picture ? { photoURL: cleanText(token.picture, 500) } : {}),
          role,
          // Geçici şifreyle girene ilk girişte şifre değiştirtilir.
          mustChangePassword: !verifiedEmail,
          createdAt: nowIso,
        },
        { merge: true }
      );

      if (userIndexSnap.exists) {
        tx.set(
          userIndexRef,
          {
            primaryOfficeId: officeId,
            officeIds: FieldValue.arrayUnion(officeId),
            offices: { [officeId]: { officeId, role, status: "ACTIVE" } },
            updatedAt: nowIso,
          },
          { merge: true }
        );
      } else {
        tx.set(userIndexRef, {
          uid,
          email,
          primaryOfficeId: officeId,
          officeIds: [officeId],
          offices: { [officeId]: { officeId, role, status: "ACTIVE" } },
          createdAt: nowIso,
          updatedAt: nowIso,
        });
      }

      tx.delete(inviteRef);
      tx.delete(indexRef);

      return { officeId, role };
    });

    switch (outcome.error) {
      case undefined:
        return { officeId: outcome.officeId, role: outcome.role };
      case "not-found":
        throw new HttpsError(
          "not-found",
          "Bu e-posta ofise davet edilmemiş. Yeni ofis açmak için giriş ekranındaki \"E-posta ile hesap açın\" bağlantısını kullanın; bir ofise katılıyorsanız yöneticinizden davet isteyin."
        );
      case "no-office":
        throw new HttpsError("failed-precondition", "Davet ofis bilgisi eksik.");
      case "locked":
        throw new HttpsError(
          "resource-exhausted",
          "Çok fazla hatalı deneme yapıldı. Yöneticinizden daveti iptal edip yeniden oluşturmasını isteyin."
        );
      case "wrong-password":
        throw new HttpsError("permission-denied", "Geçici şifre hatalı.");
      case "inactive":
        throw new HttpsError(
          "failed-precondition",
          "Ofisin aboneliği aktif değil. Lütfen yöneticinizle görüşün."
        );
      case "limit":
        throw new HttpsError(
          "failed-precondition",
          "Ofisin kullanıcı limiti dolu. Lütfen yöneticinizle görüşün."
        );
      default:
        throw new HttpsError("internal", "Üyelik oluşturulamadı.");
    }
  }
}

// ---------------------------------------------------------------------------
// Proje yazma işlemleri (native uygulama)
// ---------------------------------------------------------------------------
// Aşama işaretleme ve not ekleme, web panelindeki patchProject ile aynı yan
// etkileri sunucuda tek yerden üretir: proje güncellemesi, proje ve ofis
// hareket kaydı, atanmış üyelere bildirim ve (açıksa) müşteri takip kopyası.

const PROJECT_REGION = { region: "europe-west1", maxInstances: 20 };

// Firestore kurallarındaki hasOfficeAccess ile aynı kontrol.
async function requireOfficeMember(request, officeId, { allowInactive = false } = {}) {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
  }
  if (!officeId || typeof officeId !== "string") {
    throw new HttpsError("invalid-argument", "Ofis bilgisi eksik.");
  }
  const uid = request.auth.uid;
  const officeRef = db.collection("offices").doc(officeId);
  const [officeSnap, memberSnap, indexSnap] = await Promise.all([
    officeRef.get(),
    officeRef.collection("members").doc(uid).get(),
    db.collection("userOfficeIndex").doc(uid).get(),
  ]);
  if (!officeSnap.exists || !memberSnap.exists) {
    throw new HttpsError("permission-denied", "Bu ofise erişiminiz yok.");
  }
  if (indexSnap.exists && (indexSnap.data() || {}).primaryOfficeId !== officeId) {
    throw new HttpsError("permission-denied", "Bu ofise erişiminiz yok.");
  }
  const office = officeSnap.data() || {};
  if (!allowInactive && !isOfficeActiveData(office)) {
    throw new HttpsError("failed-precondition", "Ofisin erişimi aktif değil.");
  }
  const member = memberSnap.data() || {};
  const name =
    cleanText(member.displayName, 120) ||
    cleanText(request.auth.token.name, 120) ||
    cleanEmail(request.auth.token.email) ||
    "Bilinmeyen";
  const isAdmin = member.role === "ADMIN" || office.ownerUid === uid;
  return { uid, name, office, officeRef, isAdmin };
}

// Abonelik satın alma ve doğrulama, erişimi bitmiş ofiste de yapılabilmeli.
function requireOfficeMemberEvenIfInactive(request, officeId) {
  return requireOfficeMember(request, officeId, { allowInactive: true });
}

// Web: buildPublicShare ile aynı içerik (yalnızca güvenli/özet alanlar).
function buildPublicShareData(project, serviceTypes, officeId, officeName, token) {
  let total = 0;
  let done = 0;
  const services = (project.services || []).map((s) => {
    const st = serviceTypes[s.serviceTypeId];
    const stages = (st && st.stages) || [];
    const completed = new Set(s.completedStageIds || []);
    if (stages.length > 0) {
      total += stages.length;
      done += stages.filter((x) => completed.has(x.id)).length;
    } else {
      total += 1;
      if (s.status === "TAMAMLANDI") done += 1;
    }
    return {
      serviceName: (st && st.name) || "Hizmet",
      status: s.status,
      ...(s.targetDate ? { targetDate: s.targetDate } : {}),
      stages: stages.map((x) => ({ name: x.name, done: completed.has(x.id) })),
    };
  });
  const percent =
    total > 0
      ? Math.round((done / total) * 100)
      : project.status === "TAMAMLANDI"
        ? 100
        : 0;
  const share = {
    token,
    officeId,
    projectId: project.id,
    officeName: officeName || "Ruhsat360 Ofisi",
    projectName: project.name,
    status: project.status,
    province: project.province,
    district: project.district,
    neighborhood: project.neighborhood,
    ada: project.ada,
    parsel: project.parsel,
    percent,
    services,
    updatedAt: new Date().toISOString(),
  };
  Object.keys(share).forEach((k) => share[k] === undefined && delete share[k]);
  return share;
}

// Müşteri takip sayfasının (publicShares) güncel kopyası.
async function syncPublicShare({ officeRef, officeId, office, project }) {
  if (!project.shareEnabled || !project.shareToken) return;
  {
    try {
      const typesSnap = await officeRef.collection("serviceTypes").get();
      const serviceTypes = {};
      typesSnap.forEach((d) => {
        serviceTypes[d.id] = d.data();
      });
      const shareRef = db.collection("publicShares").doc(project.shareToken);
      const existing = await shareRef.get();
      // Belirteç başka bir ofise aitse üzerine yazılmaz (belirteç proje
      // kaydında üyelerce yazılabilen bir alandır).
      if (existing.exists && existing.get("officeId") !== officeId) {
        console.warn("Takip belirteci başka ofise ait, atlandı:", officeId, project.id);
        return;
      }
      await shareRef.set(
        buildPublicShareData(project, serviceTypes, officeId, office.name, project.shareToken)
      );
    } catch (err) {
      console.error("Takip kopyası güncellenemedi:", officeId, project.id, err);
    }
  }
}

// Güncellemeden sonraki ortak işler: hareket kaydı, bildirim, takip kopyası.
async function afterProjectChange({ officeRef, officeId, office, who, project, type, text, notify = true }) {
  const at = new Date().toISOString();
  const payload = {
    projectId: project.id,
    type,
    text,
    byUid: who.uid,
    byName: who.name,
    at,
  };
  if (project.name) payload.projectName = project.name;

  const batch = db.batch();
  batch.set(officeRef.collection("projects").doc(project.id).collection("activities").doc(), {
    ...payload,
    ts: FieldValue.serverTimestamp(),
  });
  batch.set(officeRef.collection("activity").doc(), {
    ...payload,
    ts: FieldValue.serverTimestamp(),
  });

  const targets = new Set(notify ? project.memberIds || [] : []);
  targets.delete(who.uid);
  for (const forUid of targets) {
    batch.set(officeRef.collection("notifications").doc(), {
      forUid,
      projectId: project.id,
      projectName: project.name,
      text,
      byName: who.name,
      byUid: who.uid,
      read: false,
      at,
    });
  }
  await batch.commit();

  await syncPublicShare({ officeRef, officeId, office, project });
}

// Müşteri takip kopyası (publicShares) yalnızca sunucuda yazılır. Proje
// hangi yoldan değişirse değişsin (web, uygulama, fonksiyon) kopya burada
// güncellenir; takip kapatılır ya da proje silinirse kopya silinir.
const SHARE_TOKEN_RE = /^[a-f0-9]{32}$/;

exports.syncShareOnProjectWrite = onDocumentWritten(
  { document: "offices/{officeId}/projects/{projectId}", region: "europe-west1" },
  async (event) => {
    const { officeId, projectId } = event.params;
    const before = event.data && event.data.before.exists ? event.data.before.data() : null;
    const after = event.data && event.data.after.exists ? event.data.after.data() : null;

    const removeShare = async (token) => {
      if (typeof token !== "string" || !token) return;
      const ref = db.collection("publicShares").doc(token);
      const snap = await ref.get();
      if (snap.exists && snap.get("officeId") === officeId && snap.get("projectId") === projectId) {
        await ref.delete();
      }
    };

    if (!after || !after.shareEnabled) {
      if (before && before.shareToken) await removeShare(before.shareToken);
      return;
    }
    // Belirteç projectAction setShare ile 128 bit rastgele üretilir; tahmin
    // edilebilir kısa bir değer yazılmışsa kopya oluşturulmaz.
    if (!SHARE_TOKEN_RE.test(String(after.shareToken || ""))) return;
    if (before && before.shareToken && before.shareToken !== after.shareToken) {
      await removeShare(before.shareToken);
    }
    const officeRef = db.collection("offices").doc(officeId);
    const office = (await officeRef.get()).data() || {};
    await syncPublicShare({ officeRef, officeId, office, project: { ...after, id: projectId } });
  }
);

exports.setProjectStage = onCall(PROJECT_REGION, async (request) => {
  const data = request.data || {};
  const officeId = cleanText(data.officeId, 200);
  const projectId = cleanText(data.projectId, 200);
  const serviceId = cleanText(data.serviceId, 200);
  const stageId = cleanText(data.stageId, 200);
  const done = data.done === true;

  if (!projectId || !serviceId || !stageId) {
    throw new HttpsError("invalid-argument", "Proje, hizmet ve aşama bilgisi gerekli.");
  }

  const { uid, name, office, officeRef } = await requireOfficeMember(request, officeId);
  const who = { uid, name };
  const projectRef = officeRef.collection("projects").doc(projectId);

  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(projectRef);
    if (!snap.exists) {
      throw new HttpsError("not-found", "Proje bulunamadı.");
    }
    const project = { id: snap.id, ...snap.data() };
    const services = Array.isArray(project.services) ? project.services : [];
    const index = services.findIndex((s) => s && s.id === serviceId);
    if (index < 0) {
      throw new HttpsError("not-found", "Hizmet bulunamadı.");
    }
    const service = services[index];
    const typeSnap = await tx.get(officeRef.collection("serviceTypes").doc(service.serviceTypeId || "-"));
    const serviceType = typeSnap.exists ? typeSnap.data() : null;
    const stage = ((serviceType && serviceType.stages) || []).find((s) => s.id === stageId);
    if (!stage) {
      throw new HttpsError("not-found", "Aşama bulunamadı.");
    }

    const current = Array.isArray(service.completedStageIds) ? service.completedStageIds : [];
    const already = current.includes(stageId);
    if (already === done) {
      return { changed: false, project };
    }
    const completedStageIds = done ? [...current, stageId] : current.filter((id) => id !== stageId);
    const nextServices = services.slice();
    nextServices[index] = { ...service, completedStageIds };
    const updatedAt = new Date().toISOString();
    tx.update(projectRef, { services: nextServices, updatedAt });

    return {
      changed: true,
      project: { ...project, services: nextServices, updatedAt },
      text: `${(serviceType && serviceType.name) || "Hizmet"} · "${stage.name}" ${done ? "tamamlandı" : "geri alındı"}`,
    };
  });

  if (result.changed) {
    await afterProjectChange({
      officeRef,
      officeId,
      office,
      who,
      project: result.project,
      type: done ? "ASAMA_TAMAMLANDI" : "ASAMA_GERI_ALINDI",
      text: result.text,
    });
  }
  return {
    changed: result.changed,
    shareToken: result.project.shareEnabled ? result.project.shareToken || null : null,
  };
});

exports.addProjectNote = onCall(PROJECT_REGION, async (request) => {
  const data = request.data || {};
  const officeId = cleanText(data.officeId, 200);
  const projectId = cleanText(data.projectId, 200);
  const text = String(data.text || "").trim().slice(0, 5000);

  if (!projectId || !text) {
    throw new HttpsError("invalid-argument", "Proje ve not metni gerekli.");
  }

  const { uid, name, office, officeRef } = await requireOfficeMember(request, officeId);
  const who = { uid, name };
  const projectRef = officeRef.collection("projects").doc(projectId);

  const note = {
    id: crypto.randomUUID(),
    text,
    authorUid: uid,
    authorName: name,
    createdAt: new Date().toISOString(),
  };

  const project = await db.runTransaction(async (tx) => {
    const snap = await tx.get(projectRef);
    if (!snap.exists) {
      throw new HttpsError("not-found", "Proje bulunamadı.");
    }
    const current = snap.data() || {};
    const noteList = [...(Array.isArray(current.noteList) ? current.noteList : []), note];
    const updatedAt = note.createdAt;
    tx.update(projectRef, { noteList, updatedAt });
    return { id: snap.id, ...current, noteList, updatedAt };
  });

  await afterProjectChange({
    officeRef,
    officeId,
    office,
    who,
    project,
    type: "NOT_EKLENDI",
    text: "Projeye not eklendi",
  });
  return { noteId: note.id };
});

// Proje evrakı: dosya istemciden Storage'a (offices/{o}/projects/{p}/documents/)
// yüklenir (Storage kuralları ofis üyeliğini, türü ve boyutu denetler); bu
// fonksiyon evrak kaydını web panelindeki gibi projeye ekler (hareket +
// bildirim). Kayıtta kalıcı indirme bağlantısı tutulmaz: dosya her açılışta
// Storage kurallarıyla yeniden yetkilendirilir (storagePath üzerinden).
const MAX_DOCUMENT_BYTES = 25 * 1024 * 1024;
// Proje evrakı türleri: PDF, görsel ve CAD çizimleri (DWG/DXF).
// storage.rules içindeki isAllowedDocument ile aynı tutulmalı.
const CAD_DOCUMENT_TYPES = [
  "application/acad", "image/vnd.dwg", "application/dxf", "image/vnd.dxf",
  // Word, Excel, ZIP (web panelinden yüklenen evrak)
  "application/msword",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "application/vnd.ms-excel",
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  "application/zip",
];
function isAllowedDocumentType(contentType) {
  return contentType === "application/pdf" || contentType.startsWith("image/") || CAD_DOCUMENT_TYPES.includes(contentType);
}

exports.addProjectDocument = onCall(PROJECT_REGION, async (request) => {
  const data = request.data || {};
  const officeId = cleanText(data.officeId, 200);
  const projectId = cleanText(data.projectId, 200);
  const storagePath = cleanText(data.storagePath, 500);
  const name = cleanText(data.name, 200);
  const contentType = cleanText(data.contentType, 100).toLowerCase();
  const size = Number(data.size) || 0;
  const projectServiceId = cleanText(data.projectServiceId, 200);

  if (!projectId || !storagePath || !name) {
    throw new HttpsError("invalid-argument", "Proje, dosya ve evrak adı gerekli.");
  }
  const prefix = `offices/${officeId}/projects/${projectId}/documents/`;
  const fileName = storagePath.slice(prefix.length);
  if (!storagePath.startsWith(prefix) || !fileName || fileName.includes("/") || storagePath.includes("..")) {
    throw new HttpsError("invalid-argument", "Geçersiz dosya yolu.");
  }
  if (!isAllowedDocumentType(contentType)) {
    throw new HttpsError("invalid-argument", "Yalnızca PDF, görsel, DWG/DXF, Word, Excel ve ZIP evrak eklenebilir.");
  }
  if (size <= 0 || size >= MAX_DOCUMENT_BYTES) {
    throw new HttpsError("invalid-argument", "Evrak boyutu 25 MB'tan küçük olmalı.");
  }

  const { uid, name: whoName, office, officeRef } = await requireOfficeMember(request, officeId);
  const who = { uid, name: whoName };

  const document = {
    id: crypto.randomUUID(),
    name,
    kind: "DIJITAL",
    storagePath,
    contentType,
    size,
    createdAt: new Date().toISOString(),
  };
  if (projectServiceId) document.projectServiceId = projectServiceId;

  const projectRef = officeRef.collection("projects").doc(projectId);
  const project = await db.runTransaction(async (tx) => {
    const snap = await tx.get(projectRef);
    if (!snap.exists) {
      throw new HttpsError("not-found", "Proje bulunamadı.");
    }
    const current = snap.data() || {};
    const documents = Array.isArray(current.documents) ? current.documents : [];
    if (documents.some((d) => d && d.storagePath === storagePath)) {
      return null; // aynı dosya zaten kayıtlı
    }
    const nextDocuments = [...documents, document];
    tx.update(projectRef, { documents: nextDocuments, updatedAt: document.createdAt });
    return { id: snap.id, ...current, documents: nextDocuments, updatedAt: document.createdAt };
  });

  if (!project) {
    return { documentId: null, duplicate: true };
  }

  await afterProjectChange({
    officeRef,
    officeId,
    office,
    who,
    project,
    type: "EVRAK_YUKLENDI",
    text: `"${name}" evrakı eklendi`,
  });
  return { documentId: document.id, duplicate: false };
});

// ---------------------------------------------------------------------------
// Push bildirim
// ---------------------------------------------------------------------------
// Ofiste bir bildirim oluştuğunda (web, uygulama ya da hatırlatma fonksiyonu
// fark etmeksizin) alıcının kayıtlı cihazlarına FCM üzerinden gönderir.
// Cihaz kayıtları: userDevices/{uid}/tokens/{tokenId}. Geçersiz kayıtlar silinir.

const STALE_TOKEN_ERRORS = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
  "messaging/invalid-argument",
]);

function pushTitle(notification) {
  if (notification.kind === "IZIN") return "İzin";
  if (notification.kind === "HATIRLATMA") return "Hatırlatma";
  if (notification.kind === "SOHBET") return "Sohbet şikayeti";
  return cleanText(notification.projectName, 120) || "Ruhsat360";
}

exports.pushOnNotification = onDocumentCreated(
  { document: "offices/{officeId}/notifications/{notificationId}", region: "europe-west1" },
  async (event) => {
    const notification = (event.data && event.data.data()) || {};
    const { officeId, notificationId } = event.params;
    const forUid = cleanText(notification.forUid, 200);
    if (!forUid) return;

    // Alıcı hâlâ bu ofisin üyesi mi?
    const memberSnap = await db.doc(`offices/${officeId}/members/${forUid}`).get();
    if (!memberSnap.exists) return;

    const tokensSnap = await db.collection("userDevices").doc(forUid).collection("tokens").get();
    const entries = tokensSnap.docs
      .map((d) => ({ ref: d.ref, token: (d.data() || {}).token }))
      .filter((e) => typeof e.token === "string" && e.token.length > 0);
    if (entries.length === 0) return;

    const unreadSnap = await db
      .collection("offices").doc(officeId).collection("notifications")
      .where("forUid", "==", forUid)
      .where("read", "==", false)
      .count()
      .get();
    const badge = unreadSnap.data().count;

    const body = cleanText(notification.text, 500);
    const byName = cleanText(notification.byName, 120);
    // Widget alanları: iOS bildirim servis uzantısı (Ruhsat360Bildirim) bunları
    // uygulama kapalıyken widget özetine işler. FCM data değerleri metindir.
    const data = {
      officeId,
      notificationId,
      unread: String(badge),
      wTitle: cleanText(notification.projectName, 120) || pushTitle(notification),
      wText: body,
    };
    if (notification.projectId) data.projectId = String(notification.projectId);

    const response = await getMessaging().sendEachForMulticast({
      tokens: entries.map((e) => e.token),
      notification: {
        title: pushTitle(notification),
        body: byName ? `${body} — ${byName}` : body,
      },
      data,
      // mutable-content: bildirim gösterilmeden önce servis uzantısı çalışır.
      apns: { payload: { aps: { sound: "default", badge, "mutable-content": 1 } } },
    });

    const stale = [];
    response.responses.forEach((r, i) => {
      if (!r.success && r.error && STALE_TOKEN_ERRORS.has(r.error.code)) {
        stale.push(entries[i].ref);
      }
    });
    await Promise.all(stale.map((ref) => ref.delete().catch(() => {})));
  }
);

// ---------------------------------------------------------------------------
// Hesap silme (App Store 5.1.1(v), KVKK silme talebi)
// ---------------------------------------------------------------------------
// Kullanıcı kendi hesabını siler:
//  - Üye olduğu her ofisten üyelik kaydı ve kendisine ait bildirimler silinir.
//  - Ofis sahibiyse ve ofiste başka yönetici varsa sahiplik en eski yöneticiye
//    devredilir; başka yönetici yoksa ofis tüm verisiyle silinir. Bu durumda
//    istemci, ofis adını yazarak ayrıca onay vermek zorundadır.
//  - Cihaz kayıtları, ofis dizini ve Firebase Auth hesabı silinir.
// Proje hareketlerindeki geçmiş ad kayıtları ofisin iş kaydı olarak kalır.
// Çalınmış bir oturumla silmeyi önlemek için yakın zamanda yeniden giriş
// yapılmış olması istenir.

const RECENT_AUTH_SECONDS = 10 * 60;

async function deleteQueryInBatches(query) {
  for (;;) {
    const snap = await query.limit(400).get();
    if (snap.empty) return;
    const batch = db.batch();
    snap.docs.forEach((d) => batch.delete(d.ref));
    await batch.commit();
  }
}

// Kullanıcının ofis dizininden bir ofisi çıkarır; ofis kalmazsa dizini siler.
async function removeOfficeFromIndex(uid, officeId) {
  const ref = db.collection("userOfficeIndex").doc(uid);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return;
    const data = snap.data() || {};
    const remaining = (data.officeIds || []).filter((id) => id !== officeId);
    if (remaining.length === 0) {
      tx.delete(ref);
      return;
    }
    const update = {
      officeIds: remaining,
      [`offices.${officeId}`]: FieldValue.delete(),
      updatedAt: new Date().toISOString(),
    };
    if (data.primaryOfficeId === officeId) update.primaryOfficeId = remaining[0];
    tx.update(ref, update);
  });
}

async function deleteOfficeCompletely(officeId) {
  const officeRef = db.collection("offices").doc(officeId);
  const members = await officeRef.collection("members").select().get();
  for (const m of members.docs) {
    await removeOfficeFromIndex(m.id, officeId);
  }
  await deleteQueryInBatches(db.collection("publicShares").where("officeId", "==", officeId));
  await deleteQueryInBatches(db.collection("employeeInvites").where("officeId", "==", officeId));
  try {
    await admin.storage().bucket().deleteFiles({ prefix: `offices/${officeId}/` });
  } catch (err) {
    console.error("Ofis dosyaları silinemedi", officeId, err && err.message);
  }
  await db.recursiveDelete(officeRef);
}

exports.deleteMyAccount = onCall(
  { region: "europe-west1", maxInstances: 5, timeoutSeconds: 300 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    }
    const uid = request.auth.uid;
    const email = cleanEmail(request.auth.token.email);
    const data = request.data || {};

    const authTime = Number(request.auth.token.auth_time) || 0;
    if (Date.now() / 1000 - authTime > RECENT_AUTH_SECONDS) {
      throw new HttpsError(
        "failed-precondition",
        "Güvenlik için hesabı silmeden önce yeniden giriş yapın.",
        { reason: "REAUTH_REQUIRED" }
      );
    }

    if ((await db.collection("platformAdmins").doc(uid).get()).exists) {
      throw new HttpsError(
        "failed-precondition",
        "Platform yöneticisi hesabı uygulamadan silinemez.",
        { reason: "PLATFORM_ADMIN" }
      );
    }

    const indexSnap = await db.collection("userOfficeIndex").doc(uid).get();
    const officeIds = new Set((indexSnap.exists && indexSnap.data().officeIds) || []);
    // Dizinde eksik kalmış üyelikleri de yakala (dizin esas kaynaktır; bu
    // sorgu için koleksiyon grubu dizini yoksa yalnızca dizine güvenilir).
    try {
      const memberships = await db.collectionGroup("members").where("uid", "==", uid).get();
      memberships.docs.forEach((d) => {
        const officeRef = d.ref.parent.parent;
        if (officeRef && officeRef.parent.id === "offices") officeIds.add(officeRef.id);
      });
    } catch (err) {
      console.warn("Üyelik taraması yapılamadı", err && err.message);
    }

    // Önce hangi ofislerin silineceğini belirle; onay eksikse hiçbir şeye dokunma.
    const plan = [];
    for (const officeId of officeIds) {
      const officeRef = db.collection("offices").doc(officeId);
      const officeSnap = await officeRef.get();
      if (!officeSnap.exists) {
        plan.push({ officeId, action: "missing" });
        continue;
      }
      const office = officeSnap.data() || {};
      if (office.ownerUid !== uid) {
        plan.push({ officeId, action: "leave" });
        continue;
      }
      const admins = (await officeRef.collection("members").where("role", "==", "ADMIN").get()).docs
        .filter((d) => d.id !== uid)
        .sort((a, b) => String(a.get("createdAt") || "").localeCompare(String(b.get("createdAt") || "")));
      if (admins.length > 0) {
        plan.push({ officeId, action: "transfer", to: admins[0] });
        continue;
      }
      const confirmed =
        data.deleteOffice === true &&
        cleanText(data.confirmOfficeName, 200).toLocaleLowerCase("tr-TR") ===
          cleanText(office.name, 200).toLocaleLowerCase("tr-TR");
      if (!confirmed) {
        const memberCount = (await officeRef.collection("members").select().get()).size;
        throw new HttpsError(
          "failed-precondition",
          `"${office.name}" ofisinin başka yöneticisi yok. Hesabınızla birlikte ofis ve tüm verileri silinecek.`,
          { reason: "OFFICE_DELETE_REQUIRED", officeId, officeName: office.name || "", memberCount }
        );
      }
      plan.push({ officeId, action: "delete" });
    }

    const deletedOffices = [];
    for (const step of plan) {
      const officeRef = db.collection("offices").doc(step.officeId);
      if (step.action === "delete") {
        await deleteOfficeCompletely(step.officeId);
        deletedOffices.push(step.officeId);
        continue;
      }
      if (step.action === "transfer") {
        await officeRef.update({
          ownerUid: step.to.id,
          ownerEmail: step.to.get("email") || null,
          updatedAt: new Date().toISOString(),
        });
      }
      if (step.action !== "missing") {
        await officeRef.collection("members").doc(uid).delete();
        await deleteQueryInBatches(officeRef.collection("notifications").where("forUid", "==", uid));
        await officeRef.collection("chatPrefs").doc(uid).delete();
      }
    }

    await db.collection("userOfficeIndex").doc(uid).delete();
    await db.collection("members").doc(uid).delete();
    await db.recursiveDelete(db.collection("userDevices").doc(uid));
    if (email) await db.collection("employeeInvites").doc(email).delete();

    try {
      await admin.auth().deleteUser(uid);
    } catch (err) {
      if (!err || err.code !== "auth/user-not-found") throw err;
    }

    console.log("Hesap silindi", uid, { offices: [...officeIds], deletedOffices });
    return { deleted: true, deletedOffices };
  }
);

// ---------------------------------------------------------------------------
// Ofis kurulumu (platform davetiyle)
// ---------------------------------------------------------------------------
// Paket, kullanıcı sınırı ve erişim süresi istemciden değil, platform
// davetinden alınır. Davet tek kullanımlıktır (USED). Ofis, yönetici üyelik,
// ofis dizini ve varsayılan hizmet türleri tek işlemde yazılır.

const DEFAULT_SERVICES = [
  {
    name: "Mimari Proje",
    stages: ["Röleve / Ölçüm", "Ön Proje", "Kesin Proje", "Uygulama Projesi", "Müellif Onayı", "Belediye Onayı", "Teslim"],
  },
  { name: "Akustik Rapor", stages: ["Saha Ölçümü", "Rapor Hazırlığı", "Kontrol / Onay", "Teslim"] },
  {
    name: "Yapı Ruhsatı",
    stages: ["Evrak Toplama", "Vekaletname Kontrolü", "Belediyeye Başvuru", "İnceleme", "Eksik Evrak Tamamlama", "Ruhsat Onayı", "Ruhsat Teslimi"],
  },
  {
    name: "Yapı Kullanma İzni (İskan)",
    stages: ["Evrak Toplama", "Kurum Vizeleri", "Belediyeye Başvuru", "İnceleme", "İskan Onayı", "İskan Teslimi"],
  },
  { name: "Zemin Etüdü", stages: ["Saha Çalışması", "Laboratuvar", "Teslim"] },
];

function officeSlug(name, fallback) {
  const slug = name
    .toLocaleLowerCase("tr-TR")
    .replace(/ğ/g, "g")
    .replace(/ü/g, "u")
    .replace(/ş/g, "s")
    .replace(/ı/g, "i")
    .replace(/ö/g, "o")
    .replace(/ç/g, "c")
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 48);
  return slug || fallback;
}

// Yeni ofis: ofis belgesi, kurucu yönetici üyeliği, kullanıcı dizini ve
// varsayılan hizmet türleri (davetle ya da uygulamadan deneme ile açılış).
function writeNewOffice(tx, { uid, email, token, officeId, name, plan, accessStatus, maxMembers, accessUntil, customerType, nowIso, ownerDisplayName, ownerPhone, extra = {} }) {
  const officeRef = db.collection("offices").doc(officeId);
  const office = {
    officeId,
    name,
    slug: officeSlug(name, officeId),
    ownerUid: uid,
    ownerEmail: email,
    status: "ACTIVE",
    plan,
    subscriptionStatus: accessStatus,
    accessStatus,
    maxMembers,
    createdAt: nowIso,
    updatedAt: nowIso,
    ...extra,
  };
  if (accessUntil) office.accessUntil = accessUntil;
  if (customerType) office.customerType = customerType;
  tx.set(officeRef, office);
  tx.set(officeRef.collection("members").doc(uid), {
    uid,
    email,
    displayName: cleanText(ownerDisplayName, 120) || cleanText(token.name, 120) || email.split("@")[0],
    ...(token.picture ? { photoURL: cleanText(token.picture, 500) } : {}),
    ...(ownerPhone ? { phone: cleanText(ownerPhone, 40) } : {}),
    role: "ADMIN",
    createdAt: nowIso,
  });
  tx.set(db.collection("userOfficeIndex").doc(uid), {
    uid,
    email,
    primaryOfficeId: officeId,
    officeIds: [officeId],
    offices: { [officeId]: { officeId, role: "ADMIN", status: "ACTIVE" } },
    createdAt: nowIso,
    updatedAt: nowIso,
  });
  DEFAULT_SERVICES.forEach((service, order) => {
    tx.set(officeRef.collection("serviceTypes").doc(), {
      name: service.name,
      order,
      stages: service.stages.map((stageName) => ({
        id: crypto.randomUUID().replace(/-/g, "").slice(0, 12),
        name: stageName,
      })),
    });
  });
}

exports.createOfficeFromInvite = onCall(
  { region: "europe-west1", maxInstances: 5 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    }
    const uid = request.auth.uid;
    const token = request.auth.token || {};
    const email = cleanEmail(token.email);
    if (!email || token.email_verified !== true) {
      throw new HttpsError("failed-precondition", "Doğrulanmış bir e-posta adresiyle giriş yapın.");
    }

    const inviteRef = db.collection("platformInvites").doc(email);
    const indexRef = db.collection("userOfficeIndex").doc(uid);
    const officeId = `office-${uid}`;
    const officeRef = db.collection("offices").doc(officeId);

    const outcome = await db.runTransaction(async (tx) => {
      const [inviteSnap, indexSnap, officeSnap] = await Promise.all([
        tx.get(inviteRef),
        tx.get(indexRef),
        tx.get(officeRef),
      ]);
      if (!inviteSnap.exists) return { error: "no-invite" };
      const invite = inviteSnap.data() || {};
      if (!["PENDING", "ACTIVE"].includes(invite.status || "ACTIVE")) return { error: "used" };
      const existingOffices = indexSnap.exists ? indexSnap.get("officeIds") || [] : [];
      if (existingOffices.length > 0 || officeSnap.exists) return { error: "has-office" };

      const nowIso = new Date().toISOString();
      writeNewOffice(tx, {
        uid,
        email,
        token,
        officeId,
        name: cleanText(invite.companyName, 160) || "Mimarlık Ofisi",
        plan: cleanText(invite.plan, 40) || "TRIAL",
        accessStatus: cleanText(invite.accessStatus, 40) || "ACTIVE",
        maxMembers: Number(invite.maxMembers) > 0 ? Number(invite.maxMembers) : 10,
        accessUntil: invite.accessUntil ? cleanText(invite.accessUntil, 40) : null,
        customerType: invite.customerType ? cleanText(invite.customerType, 40) : null,
        nowIso,
      });
      tx.update(inviteRef, { status: "USED", usedAt: nowIso, usedByUid: uid, officeId, updatedAt: nowIso });
      return { officeId };
    });

    switch (outcome.error) {
      case undefined:
        return { officeId: outcome.officeId };
      case "no-invite":
        throw new HttpsError("permission-denied", "Bu e-posta için Ruhsat360 ofis oluşturma yetkisi bulunmuyor.");
      case "used":
        throw new HttpsError("failed-precondition", "Bu davet daha önce kullanılmış.");
      case "has-office":
        throw new HttpsError("already-exists", "Bu hesaba bağlı bir ofis zaten var.");
      default:
        throw new HttpsError("internal", "Ofis oluşturulamadı.");
    }
  }
);

// ---------------------------------------------------------------------------
// App Store incelemesi için demo ofis (yalnızca platform yöneticisi)
// ---------------------------------------------------------------------------
// Gerçek müşteri verisi içermeyen, kurgusal kayıtlarla dolu bir ofis ve
// inceleme ekibinin gireceği e-posta/şifre hesabı hazırlar. Her çağrıda ofis
// verisi baştan kurulur ve şifre yenilenir (şifre yalnızca yanıtta döner).

const DEMO_OFFICE_ID = "office-appstore-demo";
const DEMO_EMAIL = "appreview@ruhsat360.com";

function demoPassword() {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
  const bytes = crypto.randomBytes(14);
  return "R360-" + Array.from(bytes, (b) => alphabet[b % alphabet.length]).join("");
}

exports.prepareAppReviewDemo = onCall(
  { region: "europe-west1", maxInstances: 1, timeoutSeconds: 120 },
  async (request) => {
    if (!request.auth) throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    const adminSnap = await db.collection("platformAdmins").doc(request.auth.uid).get();
    if (!adminSnap.exists || adminSnap.get("active") !== true) {
      throw new HttpsError("permission-denied", "Yalnızca platform yöneticisi.");
    }

    const password = demoPassword();
    let user;
    try {
      user = await admin.auth().getUserByEmail(DEMO_EMAIL);
      await admin.auth().updateUser(user.uid, { password, disabled: false, displayName: "App Review" });
    } catch (err) {
      if (!err || err.code !== "auth/user-not-found") throw err;
      user = await admin.auth().createUser({
        email: DEMO_EMAIL,
        password,
        displayName: "App Review",
        emailVerified: true,
      });
    }
    const uid = user.uid;

    const officeRef = db.collection("offices").doc(DEMO_OFFICE_ID);
    await db.recursiveDelete(officeRef);
    await deleteQueryInBatches(db.collection("publicShares").where("officeId", "==", DEMO_OFFICE_ID));
    try {
      await admin.storage().bucket().deleteFiles({ prefix: `offices/${DEMO_OFFICE_ID}/` });
    } catch (err) {
      console.warn("Demo dosyaları silinemedi", err && err.message);
    }

    const now = new Date();
    const iso = now.toISOString();
    const day = (offset) => new Date(now.getTime() + offset * 86400000).toISOString().slice(0, 10);
    const id = () => crypto.randomUUID().replace(/-/g, "").slice(0, 16);

    const batch = db.batch();
    batch.set(officeRef, {
      officeId: DEMO_OFFICE_ID,
      name: "Örnek Mimarlık (Demo)",
      slug: "ornek-mimarlik-demo",
      ownerUid: "appstore-demo-owner",
      ownerEmail: "demo-owner@ruhsat360.com",
      status: "ACTIVE",
      plan: "PRO",
      accessStatus: "ACTIVE",
      subscriptionStatus: "ACTIVE",
      maxMembers: 10,
      customerType: "DEMO",
      onboardingHidden: true,
      createdAt: iso,
      updatedAt: iso,
    });
    batch.set(officeRef.collection("members").doc("appstore-demo-owner"), {
      uid: "appstore-demo-owner",
      email: "demo-owner@ruhsat360.com",
      displayName: "Deniz Yılmaz",
      role: "ADMIN",
      createdAt: iso,
    });
    batch.set(officeRef.collection("members").doc(uid), {
      uid,
      email: DEMO_EMAIL,
      displayName: "App Review",
      role: "STAFF",
      title: "Mimar",
      createdAt: iso,
    });
    batch.set(db.collection("userOfficeIndex").doc(uid), {
      uid,
      email: DEMO_EMAIL,
      primaryOfficeId: DEMO_OFFICE_ID,
      officeIds: [DEMO_OFFICE_ID],
      offices: { [DEMO_OFFICE_ID]: { officeId: DEMO_OFFICE_ID, role: "STAFF", status: "ACTIVE" } },
      createdAt: iso,
      updatedAt: iso,
    });

    // Hizmet türleri
    const types = DEFAULT_SERVICES.map((service, order) => ({
      id: id(),
      name: service.name,
      order,
      stages: service.stages.map((name) => ({ id: id(), name })),
    }));
    types.forEach((t) => batch.set(officeRef.collection("serviceTypes").doc(t.id), {
      name: t.name, order: t.order, stages: t.stages,
    }));
    const [mimari, akustik, ruhsat, iskan] = types;

    // Kurgusal kişiler (gerçek kişilerle ilgisi yoktur)
    const contacts = [
      { key: "c1", name: "Ayşe Demir", roles: ["MUSTERI"], phone: "+90 555 000 00 01", email: "ayse.demir@example.com" },
      { key: "c2", name: "Mehmet Kaya", roles: ["ARSA_SAHIBI"], phone: "+90 555 000 00 02" },
      { key: "c3", name: "Ege Yapı Ltd. Şti.", roles: ["MUTEAHHIT"], phone: "+90 252 000 00 03", email: "info@example.com" },
      { key: "c4", name: "Zeynep Arslan", roles: ["MUSTERI", "ARSA_SAHIBI"], phone: "+90 555 000 00 04" },
    ];
    const contactIds = {};
    contacts.forEach((c) => {
      contactIds[c.key] = id();
      const { key, ...data } = c;
      batch.set(officeRef.collection("contacts").doc(contactIds[key]), { ...data, createdAt: iso });
    });

    const completed = (type, n) => type.stages.slice(0, n).map((s) => s.id);
    const projects = [
      {
        name: "Bodrum Villa Projesi",
        clientId: contactIds.c1, landOwnerId: contactIds.c2, contractorId: contactIds.c3,
        province: "Muğla", district: "Bodrum", neighborhood: "Yalıkavak", ada: "101", parsel: "5",
        status: "DEVAM_EDIYOR", priority: "YUKSEK",
        services: [
          { id: id(), serviceTypeId: mimari.id, status: "DEVAM_EDIYOR", targetDate: day(21), completedStageIds: completed(mimari, 4) },
          { id: id(), serviceTypeId: ruhsat.id, status: "DEVAM_EDIYOR", targetDate: day(45), completedStageIds: completed(ruhsat, 1) },
        ],
        noteList: [{ id: id(), text: "Belediye ile ön görüşme yapıldı.", authorUid: "appstore-demo-owner", authorName: "Deniz Yılmaz", createdAt: iso }],
      },
      {
        name: "Milas Konut Tadilatı",
        clientId: contactIds.c4, landOwnerId: contactIds.c4,
        province: "Muğla", district: "Milas", neighborhood: "Hayıtlı", ada: "214", parsel: "12",
        status: "DEVAM_EDIYOR", priority: "ORTA",
        services: [
          { id: id(), serviceTypeId: akustik.id, status: "DEVAM_EDIYOR", targetDate: day(7), completedStageIds: completed(akustik, 2) },
        ],
        noteList: [],
      },
      {
        name: "Datça Butik Otel İskanı",
        clientId: contactIds.c1, contractorId: contactIds.c3,
        province: "Muğla", district: "Datça", ada: "58", parsel: "3",
        status: "TAMAMLANDI", priority: "DUSUK",
        services: [
          { id: id(), serviceTypeId: iskan.id, status: "TAMAMLANDI", completedStageIds: completed(iskan, iskan.stages.length) },
        ],
        noteList: [],
      },
    ];
    projects.forEach((p) => {
      batch.set(officeRef.collection("projects").doc(id()), {
        ...p,
        documents: [],
        memberIds: [uid],
        shareEnabled: false,
        createdAt: iso,
        updatedAt: iso,
      });
    });

    batch.set(officeRef.collection("notifications").doc(), {
      forUid: uid,
      text: "Bodrum Villa Projesi · \"Kesin Proje\" tamamlandı",
      projectName: "Bodrum Villa Projesi",
      byName: "Deniz Yılmaz",
      byUid: "appstore-demo-owner",
      read: false,
      at: iso,
    });

    await batch.commit();
    return { email: DEMO_EMAIL, password, officeId: DEMO_OFFICE_ID };
  }
);

// ---------------------------------------------------------------------------
// Proje işlemleri (native uygulama) — web panelindeki patchProject ile aynı
// alanlar, hareket metinleri ve bildirimler. Tek fonksiyon, `action` ile.
// ---------------------------------------------------------------------------

const PROJECT_STATUSES = ["DEVAM_EDIYOR", "TAMAMLANDI", "DURDURULDU"];
const PROJECT_PRIORITIES = ["DUSUK", "ORTA", "YUKSEK"];
const DOCUMENT_KINDS = ["DIJITAL", "FIZIKSEL", "IKISI_DE"];
const STATUS_LABELS = { DEVAM_EDIYOR: "Devam Ediyor", TAMAMLANDI: "Tamamlandı", DURDURULDU: "Durduruldu" };
const PROJECT_INFO_FIELDS = {
  name: 200, clientId: 200, landOwnerId: 200, contractorId: 200,
  province: 80, district: 80, neighborhood: 120, ada: 40, parsel: 40, pafta: 40,
  address: 500, notes: 5000,
};

function isDateString(value) {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}$/.test(value);
}

// Bilgi alanlarını temizler: boş değer alanı siler (FieldValue.delete).
function cleanProjectInfo(input, { forCreate }) {
  const out = {};
  for (const [key, max] of Object.entries(PROJECT_INFO_FIELDS)) {
    if (!(key in input)) continue;
    const raw = input[key];
    const value = key === "notes" ? String(raw || "").trim().slice(0, max) : cleanText(raw, max);
    if (value) out[key] = value;
    else if (!forCreate) out[key] = FieldValue.delete();
  }
  if ("priority" in input) {
    if (input.priority && !PROJECT_PRIORITIES.includes(input.priority)) {
      throw new HttpsError("invalid-argument", "Geçersiz öncelik.");
    }
    if (input.priority) out.priority = input.priority;
    else if (!forCreate) out.priority = FieldValue.delete();
  }
  return out;
}

exports.projectAction = onCall(PROJECT_REGION, async (request) => {
  const data = request.data || {};
  const officeId = cleanText(data.officeId, 200);
  const action = cleanText(data.action, 40);
  const { uid, name, office, officeRef, isAdmin } = await requireOfficeMember(request, officeId);
  const who = { uid, name };
  const nowIso = new Date().toISOString();

  // --- Yeni proje ---
  if (action === "create") {
    const info = cleanProjectInfo(data.project || {}, { forCreate: true });
    if (!info.name) throw new HttpsError("invalid-argument", "Proje adı gerekli.");
    if (!info.clientId) throw new HttpsError("invalid-argument", "Müşteri seçilmeli.");
    const typeIds = Array.isArray(data.serviceTypeIds) ? data.serviceTypeIds.slice(0, 20).map((v) => cleanText(v, 200)) : [];
    const typesSnap = await officeRef.collection("serviceTypes").get();
    const known = new Set(typesSnap.docs.map((d) => d.id));
    const services = typeIds.filter((id) => known.has(id)).map((serviceTypeId) => ({
      id: crypto.randomUUID(),
      serviceTypeId,
      status: "DEVAM_EDIYOR",
      completedStageIds: [],
    }));
    const projectRef = officeRef.collection("projects").doc();
    const project = {
      ...info,
      id: projectRef.id,
      status: "DEVAM_EDIYOR",
      services,
      documents: [],
      noteList: [],
      memberIds: [uid],
      createdAt: nowIso,
      updatedAt: nowIso,
    };
    await projectRef.set(project);
    await afterProjectChange({
      officeRef, officeId, office, who, project,
      type: "PROJE_OLUSTURULDU", text: `${name} projeyi oluşturdu`, notify: false,
    });
    return { projectId: projectRef.id };
  }

  const projectId = cleanText(data.projectId, 200);
  if (!projectId) throw new HttpsError("invalid-argument", "Proje bilgisi eksik.");
  const projectRef = officeRef.collection("projects").doc(projectId);

  // --- Silme (yalnızca yönetici) ---
  if (action === "delete") {
    if (!isAdmin) throw new HttpsError("permission-denied", "Projeyi yalnızca yönetici silebilir.");
    const snap = await projectRef.get();
    if (!snap.exists) return { deleted: false };
    const token = snap.get("shareToken");
    await db.recursiveDelete(projectRef);
    if (token) {
      const share = await db.collection("publicShares").doc(token).get();
      if (share.exists && share.get("officeId") === officeId) await share.ref.delete();
    }
    try {
      await admin.storage().bucket().deleteFiles({ prefix: `offices/${officeId}/projects/${projectId}/` });
    } catch (err) {
      console.warn("Proje dosyaları silinemedi", projectId, err && err.message);
    }
    return { deleted: true };
  }

  // Diğer işlemler: projeyi işlem içinde oku, değiştir, yaz.
  const memberIdsToCheck = action === "setMembers" && Array.isArray(data.memberIds)
    ? data.memberIds.slice(0, 50).map((v) => cleanText(v, 200)).filter(Boolean)
    : [];
  const authorIdsToCheck = action === "setAuthors" && Array.isArray(data.authorIds)
    ? data.authorIds.slice(0, 50).map((v) => cleanText(v, 200)).filter(Boolean)
    : [];
  const [memberDocs, authorDocs, typesSnap] = await Promise.all([
    Promise.all(memberIdsToCheck.map((id) => officeRef.collection("members").doc(id).get())),
    Promise.all(authorIdsToCheck.map((id) => officeRef.collection("professionals").doc(id).get())),
    officeRef.collection("serviceTypes").get(),
  ]);
  const serviceTypes = {};
  typesSnap.forEach((d) => { serviceTypes[d.id] = d.data(); });
  const typeName = (service) => (serviceTypes[service.serviceTypeId] || {}).name || "Hizmet";

  let storagePathToDelete = null;
  let shareTokenToRemove = null;
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(projectRef);
    if (!snap.exists) throw new HttpsError("not-found", "Proje bulunamadı.");
    const current = { id: snap.id, ...snap.data() };
    const services = Array.isArray(current.services) ? current.services : [];
    const documents = Array.isArray(current.documents) ? current.documents : [];
    const noteList = Array.isArray(current.noteList) ? current.noteList : [];
    let patch = {};
    let activity = null;

    switch (action) {
      case "updateInfo": {
        patch = cleanProjectInfo(data.project || {}, { forCreate: false });
        if ("name" in patch && !(typeof patch.name === "string")) {
          throw new HttpsError("invalid-argument", "Proje adı boş olamaz.");
        }
        if ("clientId" in patch && !(typeof patch.clientId === "string")) {
          throw new HttpsError("invalid-argument", "Müşteri seçilmeli.");
        }
        activity = { type: "PROJE_GUNCELLENDI", text: "Proje bilgileri güncellendi", notify: false };
        break;
      }
      case "setStatus": {
        if (!PROJECT_STATUSES.includes(data.status)) throw new HttpsError("invalid-argument", "Geçersiz durum.");
        if (current.status === data.status) return { project: current, changed: false };
        patch = { status: data.status };
        activity = {
          type: "DURUM_DEGISTI",
          text: `Proje durumu "${STATUS_LABELS[data.status]}" olarak güncellendi`,
          notify: true,
        };
        break;
      }
      case "setPriority": {
        if (data.priority && !PROJECT_PRIORITIES.includes(data.priority)) {
          throw new HttpsError("invalid-argument", "Geçersiz öncelik.");
        }
        patch = { priority: data.priority || FieldValue.delete() };
        break;
      }
      case "setMembers": {
        const valid = memberDocs.filter((d) => d.exists).map((d) => d.id);
        const before = new Set(current.memberIds || []);
        const added = memberDocs.filter((d) => d.exists && !before.has(d.id));
        patch = { memberIds: valid };
        if (added.length > 0) {
          const names = added.map((d) => cleanText(d.get("displayName"), 120) || cleanEmail(d.get("email")) || "Üye");
          activity = { type: "GOREVLI_ATANDI", text: `${names.join(", ")} projeye görevli olarak eklendi`, notify: true };
        }
        break;
      }
      case "setAuthors": {
        const valid = authorDocs.filter((d) => d.exists);
        const before = new Set(current.authorIds || []);
        const added = valid.filter((d) => !before.has(d.id));
        patch = { authorIds: valid.map((d) => d.id) };
        if (added.length > 0) {
          const names = added.map((d) => cleanText(d.get("name"), 120) || "Uzman");
          activity = { type: "PROJE_GUNCELLENDI", text: `${names.join(", ")} projeye müellif olarak eklendi`, notify: false };
        }
        break;
      }
      case "addService": {
        const serviceTypeId = cleanText(data.serviceTypeId, 200);
        if (!serviceTypes[serviceTypeId]) throw new HttpsError("invalid-argument", "Hizmet türü bulunamadı.");
        const service = { id: crypto.randomUUID(), serviceTypeId, status: "DEVAM_EDIYOR", completedStageIds: [] };
        if (isDateString(data.targetDate)) service.targetDate = data.targetDate;
        patch = { services: [...services, service] };
        activity = { type: "HIZMET_EKLENDI", text: `${typeName(service)} hizmeti eklendi`, notify: true };
        break;
      }
      case "updateService": {
        const serviceId = cleanText(data.serviceId, 200);
        const index = services.findIndex((s) => s.id === serviceId);
        if (index < 0) throw new HttpsError("not-found", "Hizmet bulunamadı.");
        const next = { ...services[index] };
        if ("status" in data) {
          if (!PROJECT_STATUSES.includes(data.status)) throw new HttpsError("invalid-argument", "Geçersiz durum.");
          if (next.status !== data.status) {
            next.status = data.status;
            activity = { type: "DURUM_DEGISTI", text: `${typeName(next)} durumu "${STATUS_LABELS[data.status]}" oldu`, notify: true };
          }
        }
        if ("targetDate" in data) {
          if (isDateString(data.targetDate)) next.targetDate = data.targetDate;
          else delete next.targetDate;
        }
        const list = [...services];
        list[index] = next;
        patch = { services: list };
        break;
      }
      case "removeService": {
        const serviceId = cleanText(data.serviceId, 200);
        const service = services.find((s) => s.id === serviceId);
        if (!service) return { project: current, changed: false };
        patch = { services: services.filter((s) => s.id !== serviceId) };
        activity = { type: "HIZMET_KALDIRILDI", text: `${typeName(service)} hizmeti kaldırıldı`, notify: true };
        break;
      }
      case "updateDocument": {
        const documentId = cleanText(data.documentId, 200);
        const index = documents.findIndex((d) => d.id === documentId);
        if (index < 0) throw new HttpsError("not-found", "Evrak bulunamadı.");
        const next = { ...documents[index] };
        if ("name" in data) {
          const docName = cleanText(data.name, 200);
          if (!docName) throw new HttpsError("invalid-argument", "Evrak adı boş olamaz.");
          next.name = docName;
        }
        if ("kind" in data) {
          if (!DOCUMENT_KINDS.includes(data.kind)) throw new HttpsError("invalid-argument", "Geçersiz evrak türü.");
          next.kind = data.kind;
        }
        if ("physicalLocation" in data) {
          const place = cleanText(data.physicalLocation, 200);
          if (place) next.physicalLocation = place;
          else delete next.physicalLocation;
        }
        if ("expiryDate" in data) {
          if (isDateString(data.expiryDate)) next.expiryDate = data.expiryDate;
          else delete next.expiryDate;
        }
        // Evrakın ait olduğu hizmet; boş değer "genel" (hizmete bağlı değil).
        if ("projectServiceId" in data) {
          const serviceId = cleanText(data.projectServiceId, 200);
          if (serviceId) {
            if (!(current.services || []).some((s) => s && s.id === serviceId)) {
              throw new HttpsError("invalid-argument", "Hizmet bulunamadı.");
            }
            next.projectServiceId = serviceId;
          } else {
            delete next.projectServiceId;
          }
        }
        const list = [...documents];
        list[index] = next;
        patch = { documents: list };
        break;
      }
      case "deleteDocument": {
        const documentId = cleanText(data.documentId, 200);
        const target = documents.find((d) => d.id === documentId);
        if (!target) return { project: current, changed: false };
        patch = { documents: documents.filter((d) => d.id !== documentId) };
        const prefix = `offices/${officeId}/projects/${projectId}/documents/`;
        if (typeof target.storagePath === "string" && target.storagePath.startsWith(prefix)) {
          storagePathToDelete = target.storagePath;
        }
        activity = { type: "EVRAK_SILINDI", text: `"${target.name || "Evrak"}" evrakı silindi`, notify: false };
        break;
      }
      case "setShare": {
        const enabled = data.enabled === true;
        if (enabled) {
          const token = typeof current.shareToken === "string" && /^[a-f0-9]{32}$/.test(current.shareToken)
            ? current.shareToken
            : crypto.randomBytes(16).toString("hex");
          patch = { shareEnabled: true, shareToken: token };
        } else {
          if (!current.shareEnabled) return { project: current, changed: false };
          patch = { shareEnabled: false };
          shareTokenToRemove = current.shareToken || null;
        }
        break;
      }
      case "updateNote":
      case "deleteNote": {
        const noteId = cleanText(data.noteId, 200);
        const index = noteList.findIndex((n) => n.id === noteId);
        if (index < 0) throw new HttpsError("not-found", "Not bulunamadı.");
        if (noteList[index].authorUid !== uid && !isAdmin) {
          throw new HttpsError("permission-denied", "Notu yalnızca yazan kişi veya yönetici değiştirebilir.");
        }
        if (action === "deleteNote") {
          patch = { noteList: noteList.filter((n) => n.id !== noteId) };
        } else {
          const text = String(data.text || "").trim().slice(0, 5000);
          if (!text) throw new HttpsError("invalid-argument", "Not boş olamaz.");
          const list = [...noteList];
          list[index] = { ...list[index], text, editedAt: nowIso };
          patch = { noteList: list };
        }
        break;
      }
      default:
        throw new HttpsError("invalid-argument", "Bilinmeyen işlem.");
    }

    patch.updatedAt = nowIso;
    tx.update(projectRef, patch);
    const merged = { ...current };
    for (const [key, value] of Object.entries(patch)) {
      if (value instanceof FieldValue) delete merged[key];
      else merged[key] = value;
    }
    return { project: merged, changed: true, activity };
  });

  if (shareTokenToRemove) {
    const share = await db.collection("publicShares").doc(shareTokenToRemove).get();
    if (share.exists && share.get("officeId") === officeId) await share.ref.delete();
  }

  if (storagePathToDelete) {
    try {
      await admin.storage().bucket().file(storagePathToDelete).delete({ ignoreNotFound: true });
    } catch (err) {
      console.warn("Evrak dosyası silinemedi", storagePathToDelete, err && err.message);
    }
  }

  if (result.changed) {
    if (result.activity) {
      await afterProjectChange({
        officeRef, officeId, office, who, project: result.project,
        type: result.activity.type, text: result.activity.text, notify: result.activity.notify,
      });
    } else {
      // Hareket kaydı olmayan değişiklikte de takip kopyası güncel tutulur.
      await syncPublicShare({ officeRef, officeId, office, project: result.project });
    }
  }
  if (action === "setShare") {
    const p = result.project || {};
    return { changed: result.changed, shareToken: p.shareEnabled ? p.shareToken || null : null };
  }
  return { changed: result.changed };
});


// ---------------------------------------------------------------------------
// Çalışan daveti (yönetici) — geçici şifre sunucuda üretilir, özeti saklanır
// ---------------------------------------------------------------------------

const MEMBER_ROLES = ["ADMIN", "STAFF", "STAJYER"];
// Başka ofisin bekleyen daveti bu süreden sonra e-postayı kilitlemez.
const INVITE_TTL_DAYS = 14;

function tempPasswordValue() {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
  return Array.from(crypto.randomBytes(10), (b) => alphabet[b % alphabet.length]).join("");
}

exports.createEmployeeInvite = onCall(
  { region: "europe-west1", maxInstances: 5 },
  async (request) => {
    const data = request.data || {};
    const officeId = cleanText(data.officeId, 200);
    const { uid, office, officeRef, isAdmin } = await requireOfficeMember(request, officeId);
    if (!isAdmin) throw new HttpsError("permission-denied", "Çalışanı yalnızca yönetici davet edebilir.");

    const email = cleanEmail(data.email);
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      throw new HttpsError("invalid-argument", "Geçerli bir e-posta girin.");
    }
    const role = MEMBER_ROLES.includes(data.role) ? data.role : "STAFF";
    const displayName = cleanText(data.displayName, 120) || null;

    const [membersSnap, invitesSnap, existingIndex] = await Promise.all([
      officeRef.collection("members").get(),
      officeRef.collection("invites").get(),
      db.collection("employeeInvites").doc(email).get(),
    ]);
    if (membersSnap.docs.some((d) => cleanEmail(d.get("email")) === email)) {
      throw new HttpsError("already-exists", "Bu e-posta zaten üye.");
    }
    if (invitesSnap.docs.some((d) => d.id === email)) {
      throw new HttpsError("already-exists", "Bu e-posta için zaten bekleyen davet var.");
    }
    // Başka ofisin bekleyen daveti: o ofiste davet hâlâ duruyor ve süresi
    // dolmadıysa engeller. Bayat (silinmiş ya da süresi geçmiş) davet bir
    // e-postayı kalıcı olarak kilitleyemez.
    if (existingIndex.exists && existingIndex.get("officeId") !== officeId) {
      const otherOfficeId = cleanText(existingIndex.get("officeId"), 200);
      const createdMs = Date.parse(String(existingIndex.get("createdAt") || "")) || 0;
      const fresh = Date.now() - createdMs < INVITE_TTL_DAYS * 24 * 60 * 60 * 1000;
      const otherInvite = otherOfficeId
        ? await db.collection("offices").doc(otherOfficeId).collection("invites").doc(email).get()
        : null;
      if (fresh && otherInvite && otherInvite.exists) {
        throw new HttpsError("already-exists", "Bu e-posta başka bir ofise davet edilmiş.");
      }
    }
    const maxMembers = Number(office.maxMembers) || 10;
    if (membersSnap.size + invitesSnap.size >= maxMembers) {
      throw new HttpsError(
        "failed-precondition",
        `Bu plan en fazla ${maxMembers} kullanıcıya izin verir. Önce bir üye ya da davet çıkarın.`
      );
    }

    const tempPassword = tempPasswordValue();
    const nowIso = new Date().toISOString();
    const base = {
      email,
      role,
      ...(displayName ? { displayName } : {}),
      officeId,
      officeName: cleanText(office.name, 200) || null,
      status: "PENDING",
      createdAt: nowIso,
    };
    const batch = db.batch();
    batch.set(officeRef.collection("invites").doc(email), { ...base, tempPasswordHash: hashSecret(tempPassword) });
    batch.set(db.collection("employeeInvites").doc(email), {
      ...base,
      createdByUid: uid,
      createdByEmail: cleanEmail(request.auth.token.email) || null,
    });
    await batch.commit();
    return { email, tempPassword };
  }
);

// ---------------------------------------------------------------------------
// Ofis sohbeti: anlık bildirim, şikayet ve şikayet sonuçlandırma
// ---------------------------------------------------------------------------
// App Store kuralı 1.2 (kullanıcılar arası içerik): uygunsuz mesaj şikayet
// edilebilir, kullanıcı engellenebilir, geliştirici şikayetleri görüp
// müdahale edebilir. Şikayet ofis yöneticisine bildirim olarak düşer ve
// platform yöneticisinin listesinde de görünür.

const CHAT_REPORT_REASONS = ["UYGUNSUZ", "TACIZ", "SPAM", "DIGER"];

async function deviceTokensFor(uids) {
  const snaps = await Promise.all(
    uids.map((u) => db.collection("userDevices").doc(u).collection("tokens").get())
  );
  const entries = [];
  snaps.forEach((snap) => {
    snap.docs.forEach((d) => {
      const token = (d.data() || {}).token;
      if (typeof token === "string" && token.length > 0) entries.push({ ref: d.ref, token });
    });
  });
  return entries;
}

async function sendPush(entries, notification, data) {
  for (let i = 0; i < entries.length; i += 500) {
    const chunk = entries.slice(i, i + 500);
    const response = await getMessaging().sendEachForMulticast({
      tokens: chunk.map((e) => e.token),
      notification,
      data,
      apns: { payload: { aps: { sound: "default" } } },
    });
    const stale = [];
    response.responses.forEach((r, j) => {
      if (!r.success && r.error && STALE_TOKEN_ERRORS.has(r.error.code)) stale.push(chunk[j].ref);
    });
    await Promise.all(stale.map((ref) => ref.delete().catch(() => {})));
  }
}

exports.pushOnChatMessage = onDocumentCreated(
  { document: "offices/{officeId}/chat/{messageId}", region: "europe-west1" },
  async (event) => {
    const message = (event.data && event.data.data()) || {};
    const { officeId, messageId } = event.params;
    const fromUid = cleanText(message.fromUid, 200);
    if (!fromUid) return;
    const officeRef = db.collection("offices").doc(officeId);
    const [membersSnap, prefsSnap] = await Promise.all([
      officeRef.collection("members").select().get(),
      officeRef.collection("chatPrefs").get(),
    ]);
    if (!membersSnap.docs.some((d) => d.id === fromUid)) return;
    const blockedBy = new Set(
      prefsSnap.docs
        .filter((d) => Array.isArray(d.get("blockedUids")) && d.get("blockedUids").includes(fromUid))
        .map((d) => d.id)
    );
    const recipients = membersSnap.docs
      .map((d) => d.id)
      .filter((u) => u !== fromUid && !blockedBy.has(u));
    if (recipients.length === 0) return;
    const entries = await deviceTokensFor(recipients);
    if (entries.length === 0) return;
    const text = cleanText(message.text, 300);
    const body = text || (message.fileKind === "image" ? "Fotoğraf gönderdi" : `Dosya: ${cleanText(message.fileName, 120) || "dosya"}`);
    await sendPush(
      entries,
      { title: cleanText(message.fromName, 120) || "Ofis sohbeti", body },
      { officeId, chatMessageId: messageId, kind: "SOHBET" }
    );
  }
);

exports.reportChatMessage = onCall(
  { region: "europe-west1", maxInstances: 5 },
  async (request) => {
    const data = request.data || {};
    const officeId = cleanText(data.officeId, 200);
    const { uid, name, office, officeRef } = await requireOfficeMember(request, officeId);
    const messageId = cleanText(data.messageId, 200);
    if (!messageId) throw new HttpsError("invalid-argument", "Mesaj bilgisi eksik.");
    const reason = CHAT_REPORT_REASONS.includes(data.reason) ? data.reason : "DIGER";
    const note = cleanText(data.note, 1000) || null;

    if (!(await consumeRateLimit(`chat-report:${uid}`, 20, 24 * 60 * 60))) {
      throw new HttpsError("resource-exhausted", "Bugün çok fazla şikayet gönderdiniz. Yarın yeniden deneyin.");
    }
    const messageSnap = await officeRef.collection("chat").doc(messageId).get();
    if (!messageSnap.exists) throw new HttpsError("not-found", "Mesaj bulunamadı ya da silinmiş.");
    const message = messageSnap.data() || {};
    if (message.fromUid === uid) {
      throw new HttpsError("failed-precondition", "Kendi mesajınızı şikayet edemezsiniz.");
    }

    // Aynı kişi aynı mesajı bir kez şikayet eder (belge kimliği sabit).
    const reportId = crypto.createHash("sha256").update(`${messageId}:${uid}`).digest("hex").slice(0, 32);
    const reportRef = officeRef.collection("chatReports").doc(reportId);
    const at = new Date().toISOString();
    const created = await db.runTransaction(async (tx) => {
      const existing = await tx.get(reportRef);
      if (existing.exists) return false;
      tx.set(reportRef, {
        officeId,
        officeName: cleanText(office.name, 200) || null,
        messageId,
        reason,
        note,
        reporterUid: uid,
        reporterName: name,
        reportedUid: cleanText(message.fromUid, 200) || null,
        reportedName: cleanText(message.fromName, 120) || null,
        // Mesaj silinse de incelenebilsin diye içerik kopyalanır.
        messageText: cleanText(message.text, 4000) || null,
        messageFileName: cleanText(message.fileName, 300) || null,
        messageFileUrl: cleanText(message.fileUrl, 2000) || null,
        messageAt: cleanText(message.at, 40) || null,
        status: "OPEN",
        createdAt: at,
      });
      return true;
    });
    if (!created) return { ok: true, duplicate: true };

    const adminsSnap = await officeRef.collection("members").where("role", "==", "ADMIN").get();
    const ownerUid = office.ownerUid;
    const adminUids = new Set(adminsSnap.docs.map((d) => d.id));
    if (ownerUid) adminUids.add(ownerUid);
    adminUids.delete(uid);
    const batch = db.batch();
    adminUids.forEach((adminUid) => {
      batch.set(officeRef.collection("notifications").doc(), {
        forUid: adminUid,
        kind: "SOHBET",
        chatReportId: reportId,
        text: `${name} bir sohbet mesajını şikayet etti (${message.fromName || "üye"}).`,
        byName: name,
        byUid: uid,
        read: false,
        at,
      });
    });
    await batch.commit();
    return { ok: true, reportId };
  }
);

// Ofis yöneticisi ya da platform yöneticisi şikayeti sonuçlandırır:
// "dismiss" = işlem gerekmedi, "deleteMessage" = mesaj (ve dosyası) silinir.
// Gizlilik Politikası m.10: sohbet şikayet kayıtları 90 gün sonra silinir.
const CHAT_REPORT_RETENTION_DAYS = 90;

async function purgeOldChatReports(nowMs = Date.now()) {
  const cutoff = new Date(nowMs - CHAT_REPORT_RETENTION_DAYS * 24 * 60 * 60 * 1000).toISOString();
  const offices = await db.collection("offices").select().get();
  let deleted = 0;
  for (const office of offices.docs) {
    const query = office.ref.collection("chatReports").where("createdAt", "<", cutoff);
    for (;;) {
      const snap = await query.limit(400).get();
      if (snap.empty) break;
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
      deleted += snap.size;
    }
  }
  return deleted;
}

// Gizlilik Politikası m.10: demo başvuruları 12 ay sonra silinir. Müşteriye
// dönüşen başvurular (CUSTOMER) sözleşme kaydı olarak kalır. Kullanılmış
// davetlerde (USED) ofis kaydı sürdüğü için yalnızca iletişim alanları silinir.
const LEAD_RETENTION_DAYS = 365;

async function purgeOldLeads(nowMs = Date.now()) {
  const cutoff = new Date(nowMs - LEAD_RETENTION_DAYS * 24 * 60 * 60 * 1000).toISOString();
  let deleted = 0;
  let stripped = 0;
  const leads = await db.collection("platformLeads").where("createdAt", "<", cutoff).get();
  for (const lead of leads.docs) {
    if (lead.get("status") === "CUSTOMER") continue;
    await lead.ref.delete();
    deleted++;
  }
  const invites = await db.collection("platformInvites").where("createdAt", "<", cutoff).get();
  for (const invite of invites.docs) {
    if (invite.get("status") === "USED") {
      if (invite.get("contactName") || invite.get("phone") || invite.get("message")) {
        await invite.ref.update({
          contactName: FieldValue.delete(),
          phone: FieldValue.delete(),
          message: FieldValue.delete(),
          retentionStrippedAt: new Date(nowMs).toISOString(),
        });
        stripped++;
      }
      continue;
    }
    await invite.ref.delete();
    deleted++;
  }
  return { deleted, stripped };
}

exports.purgeChatReports = onSchedule(
  { schedule: "every day 03:30", timeZone: "Europe/Istanbul", region: "europe-west1", timeoutSeconds: 300 },
  async () => {
    const deleted = await purgeOldChatReports();
    if (deleted > 0) console.log("Süresi dolan sohbet şikayeti silindi:", deleted);
    const leads = await purgeOldLeads();
    if (leads.deleted || leads.stripped) console.log("Süresi dolan demo başvurusu:", leads);
  }
);

// Gizlilik Politikası m.10: ofis içeriği abonelik bitiminden 90 gün sonra
// silinir. Silme otomatik değildir: süresi dolan ofisler Platform
// Yönetimi'nde listelenir, platform yöneticisi ofis adını yazarak siler.
const OFFICE_RETENTION_DAYS = 90;

function officeRetentionEnd(office) {
  const until = cleanText(office.accessUntil, 40);
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(until);
  if (!m) return null;
  const end = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]), 23, 59, 59);
  return end + OFFICE_RETENTION_DAYS * 24 * 60 * 60 * 1000;
}

exports.deleteExpiredOffice = onCall(
  { region: "europe-west1", maxInstances: 2, timeoutSeconds: 540 },
  async (request) => {
    if (!request.auth) throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    const adminSnap = await db.collection("platformAdmins").doc(request.auth.uid).get();
    if (!adminSnap.exists || adminSnap.get("active") !== true) {
      throw new HttpsError("permission-denied", "Yalnızca platform yöneticisi.");
    }
    const data = request.data || {};
    const officeId = cleanText(data.officeId, 200);
    if (!officeId) throw new HttpsError("invalid-argument", "Ofis bilgisi eksik.");
    const officeSnap = await db.collection("offices").doc(officeId).get();
    if (!officeSnap.exists) throw new HttpsError("not-found", "Ofis bulunamadı.");
    const office = officeSnap.data() || {};
    if (cleanText(data.confirmName, 200) !== cleanText(office.name, 200)) {
      throw new HttpsError("failed-precondition", "Ofis adı eşleşmiyor.");
    }
    const end = officeRetentionEnd(office);
    if (isOfficeActiveData(office) || end === null || Date.now() < end) {
      throw new HttpsError("failed-precondition", "Bu ofisin saklama süresi dolmadı.");
    }
    await deleteOfficeCompletely(officeId);
    console.log("Saklama süresi dolan ofis silindi", officeId, "by", request.auth.uid);
    return { ok: true };
  }
);

exports.resolveChatReport = onCall(
  { region: "europe-west1", maxInstances: 5 },
  async (request) => {
    if (!request.auth) throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    const data = request.data || {};
    const officeId = cleanText(data.officeId, 200);
    const reportId = cleanText(data.reportId, 200);
    const action = data.action === "deleteMessage" ? "deleteMessage" : "dismiss";
    if (!officeId || !reportId) throw new HttpsError("invalid-argument", "Şikayet bilgisi eksik.");

    const uid = request.auth.uid;
    const platformSnap = await db.collection("platformAdmins").doc(uid).get();
    const isPlatformAdmin = platformSnap.exists && platformSnap.get("active") === true;
    let byName;
    let officeRef;
    if (isPlatformAdmin) {
      officeRef = db.collection("offices").doc(officeId);
      byName = "Ruhsat360";
    } else {
      const member = await requireOfficeMember(request, officeId);
      if (!member.isAdmin) throw new HttpsError("permission-denied", "Şikayetleri yalnızca yönetici sonuçlandırır.");
      officeRef = member.officeRef;
      byName = member.name;
    }

    const reportRef = officeRef.collection("chatReports").doc(reportId);
    const reportSnap = await reportRef.get();
    if (!reportSnap.exists) throw new HttpsError("not-found", "Şikayet bulunamadı.");
    const report = reportSnap.data() || {};

    if (action === "deleteMessage" && report.messageId) {
      const messageRef = officeRef.collection("chat").doc(String(report.messageId));
      const messageSnap = await messageRef.get();
      if (messageSnap.exists) {
        const storagePath = cleanText(messageSnap.get("storagePath"), 500);
        if (storagePath && storagePath.startsWith(`offices/${officeId}/chat/`)) {
          await admin.storage().bucket().file(storagePath).delete().catch(() => {});
        }
        await messageRef.delete();
      }
    }
    await reportRef.update({
      status: "RESOLVED",
      action,
      resolvedByUid: uid,
      resolvedByName: byName,
      resolvedAt: new Date().toISOString(),
    });
    return { ok: true };
  }
);

// ---------------------------------------------------------------------------
// Uygulamadan kayıt: 7 günlük deneme ofisi
// ---------------------------------------------------------------------------
// Doğrulanmış e-postalı (Apple, Google ya da doğrulanmış e-posta/şifre)
// kullanıcı, henüz bir ofisi yoksa kendi ofisini açar. Aynı e-posta ile
// ikinci deneme açılamaz (trialRegistry, e-postanın özeti ile tutulur).

const TRIAL_DAYS = 7;
const APPSTORE_MAX_MEMBERS = 10;

function trialEndDate(nowMs = Date.now()) {
  return new Date(nowMs + TRIAL_DAYS * 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
}

exports.createTrialOffice = onCall(
  { region: "europe-west1", maxInstances: 5 },
  async (request) => {
    if (!request.auth) throw new HttpsError("unauthenticated", "Önce giriş yapılmalı.");
    const uid = request.auth.uid;
    const token = request.auth.token || {};
    const email = cleanEmail(token.email);
    if (!email || token.email_verified !== true) {
      throw new HttpsError("failed-precondition", "Önce e-posta adresinizi doğrulayın.");
    }
    const data = request.data || {};
    const name = cleanText(data.officeName, 160);
    if (!name || name.length < 2) throw new HttpsError("invalid-argument", "Ofis adını yazın.");
    const displayName = cleanText(data.displayName, 120);
    const phone = cleanText(data.phone, 40);

    if (!(await consumeRateLimit(`trial-office:${uid}`, 5, 24 * 60 * 60))) {
      throw new HttpsError("resource-exhausted", "Çok fazla deneme. Yarın yeniden deneyin.");
    }

    const emailKey = crypto.createHash("sha256").update(email).digest("hex");
    const registryRef = db.collection("trialRegistry").doc(emailKey);
    const indexRef = db.collection("userOfficeIndex").doc(uid);
    const officeId = `office-${uid}`;
    const officeRef = db.collection("offices").doc(officeId);

    const outcome = await db.runTransaction(async (tx) => {
      const [registrySnap, indexSnap, officeSnap] = await Promise.all([
        tx.get(registryRef),
        tx.get(indexRef),
        tx.get(officeRef),
      ]);
      const existingOffices = indexSnap.exists ? indexSnap.get("officeIds") || [] : [];
      if (existingOffices.length > 0 || officeSnap.exists) return { error: "has-office" };
      if (registrySnap.exists) return { error: "trial-used" };
      const nowIso = new Date().toISOString();
      writeNewOffice(tx, {
        uid,
        email,
        token,
        officeId,
        name,
        plan: "TRIAL",
        accessStatus: "ACTIVE",
        maxMembers: APPSTORE_MAX_MEMBERS,
        accessUntil: trialEndDate(),
        customerType: "APP",
        nowIso,
        ownerDisplayName: displayName,
        ownerPhone: phone,
        extra: { appAccountToken: crypto.randomUUID(), signupSource: "APP" },
      });
      tx.set(registryRef, { createdAt: nowIso, officeId });
      return { officeId };
    });

    if (outcome.error === "has-office") throw new HttpsError("already-exists", "Bu hesaba bağlı bir ofis zaten var.");
    if (outcome.error === "trial-used") {
      throw new HttpsError("failed-precondition", "Bu e-posta ile daha önce deneme açılmış. Devam etmek için abonelik gerekir; info@ruhsat360.com");
    }
    return { officeId: outcome.officeId, accessUntil: trialEndDate() };
  }
);

// ---------------------------------------------------------------------------
// App Store aboneliği (StoreKit 2)
// ---------------------------------------------------------------------------
// Ofis yöneticisi uygulamada aboneliği satın alır; satın alma Apple'ın
// imzasıyla (JWS) doğrulanır ve ofisin erişimi açılır. Yenileme, iptal ve
// iadeler App Store Server Notifications V2 ile gelir (appStoreNotifications).
// Bir Apple aboneliği (originalTransactionId) yalnızca bir ofise bağlanır.

const APPSTORE_BUNDLE_ID = "com.ruhsat360.app";
const APPSTORE_APP_ID = 6840727449;
const APPSTORE_PRODUCTS = new Set(["com.ruhsat360.ofis.aylik", "com.ruhsat360.ofis.yillik"]);

let appStoreVerifiers = null;
function getAppStoreVerifiers() {
  if (appStoreVerifiers) return appStoreVerifiers;
  const { SignedDataVerifier, Environment } = require("@apple/app-store-server-library");
  const fs = require("node:fs");
  const path = require("node:path");
  const certDir = path.join(__dirname, "certs");
  const roots = fs.existsSync(certDir)
    ? fs.readdirSync(certDir).filter((f) => f.endsWith(".cer")).map((f) => fs.readFileSync(path.join(certDir, f)))
    : [];
  if (roots.length === 0) {
    throw new HttpsError("failed-precondition", "App Store kök sertifikası sunucuda yok (functions/certs).");
  }
  appStoreVerifiers = [
    new SignedDataVerifier(roots, true, Environment.PRODUCTION, APPSTORE_BUNDLE_ID, APPSTORE_APP_ID),
    new SignedDataVerifier(roots, true, Environment.SANDBOX, APPSTORE_BUNDLE_ID),
  ];
  return appStoreVerifiers;
}

// Yalnızca emülatör testlerinde (functions/.env.local) imzasız yük kabul edilir.
function appStoreTestBypass() {
  return process.env.FUNCTIONS_EMULATOR === "true" && process.env.APPSTORE_TEST_BYPASS === "1";
}

function decodeTestJws(jws) {
  const part = String(jws || "").split(".")[1] || "";
  return JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
}

async function verifyAppStore(kind, signed) {
  if (appStoreTestBypass()) return decodeTestJws(signed);
  let lastError;
  for (const verifier of getAppStoreVerifiers()) {
    try {
      if (kind === "transaction") return await verifier.verifyAndDecodeTransaction(signed);
      if (kind === "notification") return await verifier.verifyAndDecodeNotification(signed);
      if (kind === "renewal") return await verifier.verifyAndDecodeRenewalInfo(signed);
    } catch (err) {
      lastError = err;
    }
  }
  console.warn("App Store imzası doğrulanamadı", kind, lastError && (lastError.status || lastError.message));
  throw new HttpsError("permission-denied", "Satın alma doğrulanamadı.");
}

function isoDate(ms) {
  return new Date(Number(ms)).toISOString();
}

// Doğrulanmış işlemi ofise uygular. Erişim bitişi abonelik bitiş günüdür;
// yenileme gecikmeleri için 3 günlük ek süre isAppStoreExpired'da tanınır.
async function applyAppStoreTransaction(officeRef, transaction, { source, renewalInfo } = {}) {
  const productId = String(transaction.productId || "");
  if (!APPSTORE_PRODUCTS.has(productId)) {
    throw new HttpsError("invalid-argument", "Bilinmeyen ürün.");
  }
  const originalTransactionId = String(transaction.originalTransactionId || "");
  if (!originalTransactionId) throw new HttpsError("invalid-argument", "İşlem bilgisi eksik.");
  const expiresMs = Number(transaction.expiresDate || 0);
  const revoked = !!transaction.revocationDate;
  const active = !revoked && expiresMs > Date.now();
  const linkRef = db.collection("appStoreSubscriptions").doc(originalTransactionId);
  const nowIso = new Date().toISOString();
  // TestFlight / Xcode (Sandbox) satın almaları gerçek ücret almaz. Yalnızca deneme
  // ofislerine ya da zaten sandbox aboneliğiyle açılmış ofislere uygulanır; böylece
  // test amaçlı bir satın alma mevcut (ör. LEGACY) bir ofisin paketini değiştirmez.
  const sandbox = String(transaction.environment || "") !== "Production";
  let skipped = false;

  await db.runTransaction(async (tx) => {
    const [linkSnap, officeSnap] = await Promise.all([tx.get(linkRef), tx.get(officeRef)]);
    if (!officeSnap.exists) throw new HttpsError("not-found", "Ofis bulunamadı.");
    if (linkSnap.exists && linkSnap.get("officeId") !== officeRef.id) {
      throw new HttpsError("already-exists", "Bu App Store aboneliği başka bir ofise bağlı.");
    }
    const office = officeSnap.data() || {};
    const current = office.appStore || {};
    if (sandbox) {
      const plan = String(office.plan || "");
      const sandboxOk =
        plan === "TRIAL" ||
        office.customerType === "DEMO" ||
        (plan === "APPSTORE" && String(current.environment || "") !== "Production");
      if (!sandboxOk) {
        skipped = true;
        return;
      }
    }
    // Eski bir işlem, daha yeni bitiş tarihli kaydın üzerine yazılmaz.
    if (
      current.originalTransactionId === originalTransactionId &&
      Number(current.expiresMs || 0) > expiresMs &&
      !revoked
    ) {
      return;
    }
    const status = active ? "ACTIVE" : revoked ? "REVOKED" : "EXPIRED";
    tx.set(linkRef, { officeId: officeRef.id, updatedAt: nowIso, ...(linkSnap.exists ? {} : { createdAt: nowIso }) }, { merge: true });
    tx.update(officeRef, {
      plan: "APPSTORE",
      accessStatus: status,
      subscriptionStatus: status,
      accessUntil: expiresMs ? isoDate(expiresMs).slice(0, 10) : FieldValue.delete(),
      maxMembers: Math.max(Number(office.maxMembers) || 0, APPSTORE_MAX_MEMBERS),
      appStore: {
        productId,
        originalTransactionId,
        transactionId: String(transaction.transactionId || ""),
        environment: String(transaction.environment || ""),
        expiresMs,
        expiresAt: expiresMs ? isoDate(expiresMs) : null,
        revoked,
        autoRenew: renewalInfo ? renewalInfo.autoRenewStatus === 1 : current.autoRenew ?? null,
        updatedAt: nowIso,
        source: source || "app",
      },
      updatedAt: nowIso,
    });
  });
  if (skipped) {
    console.warn("Sandbox satın alması uygulanmadı (ofis deneme değil)", officeRef.id, originalTransactionId);
    return { active: false, skipped: true, expiresAt: null };
  }
  return { active, expiresAt: expiresMs ? isoDate(expiresMs) : null };
}

// Yönetici: satın alma için ofise özgü hesap belirteci (StoreKit appAccountToken).
exports.appStoreAccountToken = onCall(
  { region: "europe-west1", maxInstances: 5 },
  async (request) => {
    const data = request.data || {};
    const officeId = cleanText(data.officeId, 200);
    // Erişimi bitmiş ofis de abonelik alabilmeli: üyelik ayrı kontrol edilir.
    const member = await requireOfficeMemberEvenIfInactive(request, officeId);
    if (!member.isAdmin) throw new HttpsError("permission-denied", "Aboneliği ofis yöneticisi alır.");
    const officeRef = member.officeRef;
    const token = await db.runTransaction(async (tx) => {
      const snap = await tx.get(officeRef);
      const existing = snap.get("appAccountToken");
      if (typeof existing === "string" && existing.length === 36) return existing;
      const created = crypto.randomUUID();
      tx.update(officeRef, { appAccountToken: created });
      return created;
    });
    return { appAccountToken: token };
  }
);

exports.verifyAppStorePurchase = onCall(
  { region: "europe-west1", maxInstances: 10 },
  async (request) => {
    const data = request.data || {};
    const officeId = cleanText(data.officeId, 200);
    const member = await requireOfficeMemberEvenIfInactive(request, officeId);
    if (!member.isAdmin) throw new HttpsError("permission-denied", "Aboneliği ofis yöneticisi alır.");
    const signed = typeof data.signedTransaction === "string" ? data.signedTransaction : "";
    if (!signed || signed.length > 20000) throw new HttpsError("invalid-argument", "İşlem bilgisi eksik.");

    const transaction = await verifyAppStore("transaction", signed);
    if (!appStoreTestBypass() && transaction.bundleId !== APPSTORE_BUNDLE_ID) {
      throw new HttpsError("permission-denied", "Satın alma bu uygulamaya ait değil.");
    }
    const officeSnap = await member.officeRef.get();
    const officeToken = officeSnap.get("appAccountToken");
    const txToken = transaction.appAccountToken ? String(transaction.appAccountToken).toLowerCase() : "";
    if (txToken && officeToken && txToken !== String(officeToken).toLowerCase()) {
      throw new HttpsError("permission-denied", "Bu satın alma başka bir ofise ait.");
    }
    const result = await applyAppStoreTransaction(member.officeRef, transaction, { source: "app" });
    return { ok: true, ...result };
  }
);

// App Store Server Notifications V2 (App Store Connect'te bu adres girilir).
exports.appStoreNotifications = onRequest(
  { region: "europe-west1", maxInstances: 5 },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).send("POST");
      return;
    }
    const signedPayload = req.body && typeof req.body.signedPayload === "string" ? req.body.signedPayload : "";
    if (!signedPayload) {
      res.status(400).send("signedPayload");
      return;
    }
    let notification;
    try {
      notification = await verifyAppStore("notification", signedPayload);
    } catch (err) {
      res.status(401).send("verify");
      return;
    }
    const type = String(notification.notificationType || "");
    const payload = notification.data || {};
    if (!payload.signedTransactionInfo) {
      // TEST bildirimi ya da işlemsiz tür: alındı say.
      console.log("App Store bildirimi (işlemsiz)", type);
      res.status(200).send("ok");
      return;
    }
    try {
      const transaction = await verifyAppStore("transaction", payload.signedTransactionInfo);
      const renewalInfo = payload.signedRenewalInfo ? await verifyAppStore("renewal", payload.signedRenewalInfo) : null;
      const originalId = String(transaction.originalTransactionId || "");
      let officeId = null;
      const linkSnap = originalId ? await db.collection("appStoreSubscriptions").doc(originalId).get() : null;
      if (linkSnap && linkSnap.exists) officeId = linkSnap.get("officeId");
      if (!officeId && transaction.appAccountToken) {
        const found = await db.collection("offices")
          .where("appAccountToken", "==", String(transaction.appAccountToken).toLowerCase())
          .limit(1).get();
        if (!found.empty) officeId = found.docs[0].id;
      }
      if (!officeId) {
        console.warn("App Store bildirimi: ofis bulunamadı", type, originalId);
        res.status(200).send("ok");
        return;
      }
      await applyAppStoreTransaction(db.collection("offices").doc(officeId), transaction, { source: `notification:${type}`, renewalInfo });
      console.log("App Store bildirimi işlendi", type, notification.subtype || "", officeId);
      res.status(200).send("ok");
    } catch (err) {
      console.error("App Store bildirimi işlenemedi", type, err);
      // 5xx: Apple yeniden dener.
      res.status(500).send("error");
    }
  }
);
