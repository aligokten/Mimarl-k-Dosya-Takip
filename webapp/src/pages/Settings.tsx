import paiyServices from "../paiy33470.json";
import { useState } from "react";
import { Link } from "react-router-dom";
import {
  addServiceType,
  addStage,
  deleteServiceType,
  deleteStage,
  secureLegacyDriveFiles,
  sendPlatformMessage,
  updateOfficeConfig,
  updateOfficeOnboarding,
  useApp,
} from "../data";
import { connectDrive, disconnectDrive, useDrive } from "../drive";
import type { ServiceType } from "../types";
import { cardCls, inputCls, primaryBtnCls, secondaryBtnCls, str } from "../ui";
import PageTitle from "../components/PageTitle";
import { GearIcon } from "../components/icons";
import DeleteButton from "../components/DeleteButton";

const MASK = "••••••••••••";

function onboardingStorageKey(office: unknown): string {
  const data = office as { id?: string; officeId?: string; name?: string } | null;
  return `ruhsat360:onboarding:hidden:${data?.officeId || data?.id || data?.name || "default"}`;
}

function clearOnboardingHidden(office: unknown) {
  try {
    localStorage.removeItem(onboardingStorageKey(office));
  } catch {
    // localStorage erişilemezse sessiz geç.
  }
}

export default function Settings() {
  const app = useApp();
  return (
    <div className="max-w-3xl space-y-8">
      <PageTitle
        icon={<GearIcon className="h-5 w-5" />}
        title="Ayarlar"
        subtitle="Hizmet türleri, dosya depolama ve ekip."
      />

      <section className={`${cardCls} p-5`}>
        <h2 className="text-base font-bold text-slate-900 dark:text-white">
          Başlangıç Rehberi
        </h2>
        <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
          Paneldeki müşteri onboarding rehberini tekrar görünür hale getirebilirsiniz.
        </p>
        <button
          type="button"
          onClick={async () => {
            clearOnboardingHidden(app.office);

            try {
              await updateOfficeOnboarding({ onboardingHidden: false });
            } catch {
              // Yerel görünürlük açıldı; Firestore yazımı başarısız olsa da akış kesilmez.
            }

            alert("Başlangıç rehberi tekrar görünür hale getirildi. Panele döndüğünüzde kart görünecek.");
          }}
          className={`${secondaryBtnCls} mt-4`}
        >
          Başlangıç Rehberini Göster
        </button>
      </section>



      {app.me?.role === "ADMIN" && (
        <section className={`${cardCls} flex flex-wrap items-center gap-3 p-6`}>
          <div className="flex-1">
            <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
              Ekip & Çalışanlar
            </h2>
            <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
              Çalışanları e-posta ile ekleyin, rolleri düzenleyin.
            </p>
          </div>
          <Link to="/ekip" className={primaryBtnCls}>
            Ekip Yönetimi
          </Link>
        </section>
      )}

      {app.me?.role === "ADMIN" && <PlatformMessageSection />}

      <DriveSection />
      <ServiceTypesSection />
    </div>
  );
}

// Eski sürümlerde Drive'a herkese açık bağlantıyla yüklenen evrak,
// vekaletname ve sağlık raporlarını ofisin korumalı alanına taşır.
function SecureDriveFiles() {
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState<string | null>(null);
  const [result, setResult] = useState<string | null>(null);

  return (
    <div className="mt-5 rounded-xl border border-amber-200 bg-amber-50 p-4 dark:border-amber-500/30 dark:bg-amber-500/10">
      <p className="text-sm font-semibold text-amber-900 dark:text-amber-200">
        Eski Drive dosyalarını güvene alın
      </p>
      <p className="mt-1 text-xs text-amber-800 dark:text-amber-300">
        Önceki sürümde yüklediğiniz evrak, vekaletname ve sağlık raporları
        &quot;bağlantıya sahip herkes&quot; izniyle paylaşılıyordu. Bu işlem
        sizin yüklediğiniz dosyaları ofisin korumalı alanına taşır ve
        Drive&apos;daki herkese açık bağlantıyı kapatır. Dosyayı yükleyen her
        kullanıcının bu işlemi kendi hesabıyla bir kez yapması gerekir.
      </p>
      <button
        type="button"
        disabled={busy}
        onClick={async () => {
          setBusy(true);
          setResult(null);
          try {
            const r = await secureLegacyDriveFiles((done, total) =>
              setProgress(total ? `${done} / ${total}` : null)
            );
            const parts = [`${r.moved} dosya taşındı`];
            if (r.notMine) parts.push(`${r.notMine} dosya başka kullanıcının Drive'ında`);
            if (r.failed) parts.push(`${r.failed} dosya taşınamadı`);
            setResult(parts.join(", ") + ".");
          } catch (err) {
            setResult(err instanceof Error ? err.message : "İşlem tamamlanamadı.");
          } finally {
            setBusy(false);
            setProgress(null);
          }
        }}
        className={`${primaryBtnCls} mt-3 disabled:opacity-60`}
      >
        {busy ? `Taşınıyor${progress ? ` (${progress})` : "..."}` : "Dosyalarımı güvene al"}
      </button>
      {result && <p className="mt-2 text-xs text-amber-900 dark:text-amber-200">{result}</p>}
    </div>
  );
}

function DriveSection() {
  const app = useApp();
  const isAdmin = app.me?.role === "ADMIN";
  const office = app.office;
  const drive = useDrive();
  const [clientIdInput, setClientIdInput] = useState(office?.driveClientId ?? "");
  const [message, setMessage] = useState<{ ok: boolean; message: string } | null>(
    null
  );

  return (
    <section className={`${cardCls} p-6`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
        Google Drive (Dosya Depolama)
      </h2>
      <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
        Şablon Word dosyaları ve mevzuat PDF&apos;leri Drive&apos;a yüklenir; evrak,
        vekaletname ve sağlık raporu ofisin korumalı alanında tutulur. Client
        ID yönetici tarafından tanımlanır; her kullanıcı &quot;Bağlan&quot; ile
        kendi Google hesabını yetkilendirir.
      </p>

      {isAdmin ? (
        <>
          {!drive.configured && (
            <div className="mt-4 rounded-lg border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900 dark:border-amber-500/30 dark:bg-amber-500/10 dark:text-amber-200">
              <p className="font-semibold">Kurulum (bir kez, yönetici):</p>
              <ol className="mt-2 list-decimal space-y-1 pl-5">
                <li>
                  <a
                    href="https://console.cloud.google.com/"
                    target="_blank"
                    rel="noreferrer"
                    className="underline"
                  >
                    console.cloud.google.com
                  </a>{" "}
                  → proje → Google Drive API&apos;yi etkinleştirin.
                </li>
                <li>
                  OAuth consent screen (External) + Test users&apos;a
                  çalışanların e-postalarını ekleyin.
                </li>
                <li>
                  Credentials → OAuth client ID → Web application; Authorized
                  JavaScript origins: <code>https://aligokten.github.io</code>.
                </li>
                <li>Client ID&apos;yi aşağıya yapıştırın.</li>
              </ol>
            </div>
          )}
          <div className="mt-4 flex flex-wrap items-center gap-2">
            <input
              value={clientIdInput}
              onChange={(e) => setClientIdInput(e.target.value)}
              placeholder="Google Client ID (....apps.googleusercontent.com)"
              className={`${inputCls} mt-0 flex-1`}
            />
            <button
              type="button"
              onClick={() => {
                updateOfficeConfig({ driveClientId: clientIdInput.trim() });
                setMessage({
                  ok: true,
                  message: clientIdInput.trim()
                    ? "Client ID kaydedildi (tüm çalışanlar için geçerli)."
                    : "Client ID silindi.",
                });
              }}
              className={secondaryBtnCls}
            >
              Kaydet
            </button>
          </div>
        </>
      ) : (
        <div className="mt-4 rounded-lg bg-slate-50 p-4 text-sm dark:bg-zinc-800/60">
          <p className="text-slate-600 dark:text-slate-300">
            Client ID <strong>yönetici tarafından tanımlıdır</strong> ve
            değiştirilemez.
          </p>
          <p className="mt-2 font-mono text-slate-500 dark:text-slate-400">
            Client ID: {office?.driveClientId ? MASK : "Tanımlı değil"}
          </p>
        </div>
      )}

      <div className="mt-4 flex flex-wrap items-center gap-3">
        {!drive.connected ? (
          <button
            type="button"
            disabled={!drive.configured || drive.busy}
            onClick={() => {
              setMessage(null);
              connectDrive()
                .then(() =>
                  setMessage({ ok: true, message: "Google Drive bağlandı." })
                )
                .catch(() => {});
            }}
            className={`${primaryBtnCls} disabled:opacity-50`}
          >
            {drive.busy ? "Bağlanıyor..." : "Drive'a Bağlan"}
          </button>
        ) : (
          <>
            <span className="rounded-full border border-green-200 bg-green-50 px-3 py-1 text-xs font-medium text-green-700 dark:border-green-500/30 dark:bg-green-500/15 dark:text-green-300">
              Bağlı{drive.email ? `: ${drive.email}` : ""}
            </span>
            <button
              type="button"
              onClick={() => {
                disconnectDrive();
                setMessage({ ok: true, message: "Drive bağlantısı kesildi." });
              }}
              className="rounded-full border border-red-200 px-3.5 py-1.5 text-xs font-medium text-red-600 hover:bg-red-50 dark:border-red-500/40 dark:text-red-400 dark:hover:bg-red-500/10"
            >
              Bağlantıyı Kes
            </button>
          </>
        )}
        {!drive.configured && (
          <span className="text-xs text-slate-400 dark:text-slate-500">
            Bağlanmak için önce yöneticinin Client ID tanımlaması gerekir.
          </span>
        )}
      </div>
      {drive.connected && <SecureDriveFiles />}
      {drive.error && (
        <p className="mt-3 text-sm text-red-600 dark:text-red-400">
          {drive.error}
        </p>
      )}
      {message && (
        <p
          className={
            message.ok
              ? "mt-3 text-sm text-green-700 dark:text-green-300"
              : "mt-3 text-sm text-red-600 dark:text-red-400"
          }
        >
          {message.message}
        </p>
      )}
    </section>
  );
}

function PaiyServices() {
  const db = useApp();
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [added, setAdded] = useState<string[]>([]);
  if (!(db.office?.officeId || db.office?.id) || db.me?.role !== "ADMIN" || db.platformOfficePreview) return null;
  return (
    <details className="mt-4 rounded-xl border border-emerald-600/30 p-4 text-sm">
      <summary className="cursor-pointer font-semibold">PAİY 33470 · Hazır hizmetler</summary>
      <p className="my-2">Yalnız seçtiğiniz yeni hizmet ve aşamaları eklenir. Evrak listeleri için Evrak Şablonları bölümünü kullanın.</p>
      {paiyServices.map((item) => {
        const exists = added.includes(item.id) || db.serviceTypes.some(
          (st) => st.name.trim().toLocaleLowerCase("tr") === item.name.toLocaleLowerCase("tr")
        );
        return (
          <div key={item.id} className="my-3">
            <strong>{item.name}</strong>
            <p className="mb-2 text-xs">{item.stages.map((stage) => stage.name).join(" → ")}</p>
            <button type="button" className={secondaryBtnCls} disabled={busy || exists}
              onClick={async () => {
                if (busy || exists || !window.confirm(item.name + " yeni hizmet olarak eklensin mi?")) return;
                setBusy(true);
                setMessage("");
                try {
                  await addServiceType(item.name, item.stages.map((stage) => stage.name));
                  setAdded((prev) => [...prev, item.id]);
                  setMessage(item.name + " eklendi.");
                } catch {
                  setMessage("Kayıt doğrulanamadı. Yeniden denemeden önce hizmetleri kontrol edin.");
                } finally {
                  setBusy(false);
                }
              }}>
              {exists ? "Listede" : "Yeni hizmet ekle"}
            </button>
          </div>
        );
      })}
      <p role="status">{message}</p>
    </details>
  );
}

function ServiceTypesSection() {
  const db = useApp();

  return (
    <section className={`${cardCls} p-6`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
        Hizmet Türleri
      </h2>
      <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
        Her hizmet türü için proje sürecinde takip edilecek aşamaları
        tanımlayın (ör. Mimari Proje, Akustik Rapor, Yapı Ruhsatı).
      </p>

      <PaiyServices key={db.office?.officeId || db.office?.id} />

      <div className="mt-4 space-y-4">
        {[...db.serviceTypes]
          .sort((a, b) => a.name.localeCompare(b.name, "tr"))
          .map((serviceType) => (
            <ServiceTypeCard key={serviceType.id} serviceType={serviceType} />
          ))}
      </div>

      <form
        onSubmit={(e) => {
          e.preventDefault();
          const name = str(new FormData(e.currentTarget), "name");
          if (!name) return;
          addServiceType(name);
          e.currentTarget.reset();
        }}
        className="mt-5 flex items-center gap-2 border-t border-slate-100 pt-4 dark:border-zinc-700"
      >
        <input
          name="name"
          required
          placeholder="Yeni hizmet türü adı"
          className="flex-1 rounded-lg border border-slate-200 px-3 py-2 text-sm focus:border-slate-500 focus:outline-none focus:ring-1 focus:ring-slate-500 dark:border-slate-600 dark:bg-zinc-900/60 dark:text-slate-100"
        />
        <button type="submit" className={primaryBtnCls}>
          Ekle
        </button>
      </form>
    </section>
  );
}

function ServiceTypeCard({ serviceType }: { serviceType: ServiceType }) {
  const db = useApp();
  const [open, setOpen] = useState(false);
  const usedByProjects = db.projects.filter((p) =>
    p.services.some((s) => s.serviceTypeId === serviceType.id)
  ).length;

  return (
    <div className="rounded-lg border border-slate-200 dark:border-slate-600">
      <div className="flex items-center justify-between px-4 py-3">
        <button
          type="button"
          onClick={() => setOpen((v) => !v)}
          className="text-sm font-medium text-slate-900 dark:text-white"
        >
          {open ? "▾" : "▸"} {serviceType.name}{" "}
          <span className="font-normal text-slate-400 dark:text-slate-500">
            ({serviceType.stages.length} aşama)
          </span>
        </button>
        <DeleteButton
          confirmMessage={
            usedByProjects > 0
              ? `"${serviceType.name}" ${usedByProjects} projede kullanılıyor. Yine de silinsin mi? (Projelerdeki mevcut hizmet kayıtları kalır.)`
              : `"${serviceType.name}" hizmet türünü silmek istediğinize emin misiniz?`
          }
          onDelete={() => deleteServiceType(serviceType.id)}
        />
      </div>
      {open && (
        <div className="border-t border-slate-100 px-4 py-3 dark:border-zinc-700">
          <ol className="space-y-1">
            {serviceType.stages.map((stage, idx) => (
              <li
                key={stage.id}
                className="flex items-center justify-between text-sm text-slate-700 dark:text-slate-200"
              >
                <span>
                  {idx + 1}. {stage.name}
                </span>
                <DeleteButton
                  confirmMessage={`"${stage.name}" aşamasını silmek istediğinize emin misiniz?`}
                  onDelete={() => deleteStage(serviceType.id, stage.id)}
                />
              </li>
            ))}
            {serviceType.stages.length === 0 && (
              <li className="text-sm text-slate-400 dark:text-slate-500">
                Aşama eklenmemiş.
              </li>
            )}
          </ol>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              const name = str(new FormData(e.currentTarget), "name");
              if (!name) return;
              addStage(serviceType.id, name);
              e.currentTarget.reset();
            }}
            className="mt-3 flex items-center gap-2"
          >
            <input
              name="name"
              required
              placeholder="Yeni aşama adı"
              className="flex-1 rounded-lg border border-slate-200 px-3 py-1.5 text-sm focus:border-slate-500 focus:outline-none focus:ring-1 focus:ring-slate-500 dark:border-slate-600 dark:bg-zinc-900/60 dark:text-slate-100"
            />
            <button type="submit" className={secondaryBtnCls}>
              Aşama Ekle
            </button>
          </form>
        </div>
      )}
    </div>
  );
}

function PlatformMessageSection() {
  const [text, setText] = useState("");
  const [sending, setSending] = useState(false);
  const [sent, setSent] = useState(false);
  const [error, setError] = useState<string | null>(null);

  return (
    <section className={`${cardCls} p-6`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
        Ruhsat360&apos;a Mesaj Gönder
      </h2>
      <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
        Sorularınızı veya taleplerinizi doğrudan Ruhsat360 ekibine iletin;
        mesajınız platform yönetim ekranındaki gelen kutusuna düşer.
      </p>

      <form
        onSubmit={async (e) => {
          e.preventDefault();
          if (!text.trim()) return;
          setSending(true);
          setError(null);
          try {
            await sendPlatformMessage(text.trim());
            setText("");
            setSent(true);
            setTimeout(() => setSent(false), 2500);
          } catch (err) {
            setError(err instanceof Error ? err.message : "Mesaj gönderilemedi.");
          } finally {
            setSending(false);
          }
        }}
        className="mt-4 space-y-3"
      >
        <textarea
          value={text}
          onChange={(e) => setText(e.target.value)}
          rows={3}
          placeholder="Mesajınızı yazın..."
          className={inputCls}
          required
        />
        {error && (
          <p className="text-sm text-red-600 dark:text-red-400">{error}</p>
        )}
        <div className="flex items-center gap-3">
          <button
            type="submit"
            disabled={sending}
            className={`${primaryBtnCls} disabled:opacity-60`}
          >
            {sending ? "Gönderiliyor..." : "Gönder"}
          </button>
          {sent && (
            <span className="text-sm text-green-700 dark:text-green-300">
              Mesajınız gönderildi ✓
            </span>
          )}
        </div>
      </form>
    </section>
  );
}
