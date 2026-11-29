import { useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import clsx from "clsx";
import { format, formatDistanceToNow } from "date-fns";
import { tr } from "date-fns/locale";
import {
  addActivity,
  deleteProject,
  disableProjectShare,
  enableProjectShare,
  loadActivities,
  openStorageDocument,
  patchProject,
  uid,
  useApp,
} from "../data";
import { uploadSharedPdf, useDrive } from "../drive";
import {
  DOCUMENT_KIND_LABELS,
  PROFESSIONAL_ROLE_LABELS,
  PROJECT_STATUS_LABELS,
  type Activity,
  type DocumentKind,
  type Project,
  type ProjectDocument,
  type ProjectService,
  type ProjectStatus,
} from "../types";
import {
  cardCls,
  inputCls,
  primaryBtnCls,
  secondaryBtnCls,
  smallLabelCls,
  str,
  thCls,
} from "../ui";
import ProjectForm from "./ProjectForm";
import DeleteButton from "../components/DeleteButton";
import DocScanner from "../components/DocScanner";
import { ChevronLeftIcon, WhatsAppIcon } from "../components/icons";
import { waLink } from "../whatsapp";
import { Avatar } from "../App";

const TABS = [
  { key: "genel", label: "Proje Bilgileri" },
  { key: "hizmetler", label: "Hizmetler ve Aşamalar" },
  { key: "evraklar", label: "Evraklar" },
  { key: "notlar", label: "Notlar" },
  { key: "aktivite", label: "Geçmiş Aktiviteler" },
] as const;

type TabKey = (typeof TABS)[number]["key"];

export default function ProjectDetail() {
  const { id } = useParams<{ id: string }>();
  const db = useApp();
  const navigate = useNavigate();
  const [tab, setTab] = useState<TabKey>("genel");

  const project = db.projects.find((p) => p.id === id);
  if (!project) {
    return (
      <p className="text-sm text-slate-500 dark:text-slate-400">
        Proje bulunamadı.
      </p>
    );
  }

  const client = db.contacts.find((c) => c.id === project.clientId);
  const landOwner = db.contacts.find((o) => o.id === project.landOwnerId);

  return (
    <div className="space-y-6">
      <Link
        to="/projeler"
        className="inline-flex items-center gap-1 text-sm font-medium text-slate-500 transition hover:text-slate-800 dark:text-slate-400 dark:hover:text-slate-200"
      >
        <ChevronLeftIcon className="h-4 w-4" />
        Projeler
      </Link>
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold tracking-tight text-slate-900 dark:text-white">
            {project.name}
          </h1>
          <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
            {client?.name ?? "-"}
            {landOwner ? ` · Arsa Sahibi: ${landOwner.name}` : ""}
          </p>
        </div>
        <div className="flex items-center gap-3">
          <select
            value={project.status}
            onChange={(e) => {
              const status = e.target.value as ProjectStatus;
              patchProject(
                project.id,
                { status },
                {
                  type: "DURUM_DEGISTI",
                  text: `Proje durumu "${PROJECT_STATUS_LABELS[status]}" olarak güncellendi`,
                  notify: true,
                }
              );
            }}
            className="rounded-full border border-slate-200 bg-white px-3.5 py-1.5 text-sm font-medium text-slate-700 focus:border-slate-400 focus:outline-none focus:ring-2 focus:ring-slate-200 dark:border-slate-600 dark:bg-zinc-800 dark:text-slate-200"
          >
            {Object.entries(PROJECT_STATUS_LABELS).map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </select>
          {db.me?.role === "ADMIN" && (
            <DeleteButton
              confirmMessage="Bu projeyi silmek istediğinize emin misiniz? Tüm hizmet ve evrak kayıtları silinecek."
              onDelete={async () => {
                await deleteProject(project.id);
                navigate("/projeler");
              }}
            />
          )}
        </div>
      </div>

      <ProgressWidget
        project={project}
        onDetails={() => setTab("hizmetler")}
      />

      <div className="inline-flex max-w-full overflow-x-auto rounded-full border border-slate-200 bg-white p-1 dark:border-slate-600 dark:bg-zinc-800">
        {TABS.map((t) => (
          <button
            key={t.key}
            type="button"
            onClick={() => setTab(t.key)}
            className={clsx(
              "whitespace-nowrap rounded-full px-4 py-1.5 text-sm font-semibold",
              tab === t.key
                ? "bg-slate-900 text-white dark:bg-white dark:text-slate-900"
                : "text-slate-500 hover:text-slate-800 dark:text-slate-400"
            )}
          >
            {t.label}
          </button>
        ))}
      </div>

      {tab === "genel" && <GeneralTab project={project} />}
      {tab === "hizmetler" && <ServicesTab project={project} />}
      {tab === "evraklar" && <DocumentsTab project={project} />}
      {tab === "notlar" && <NotesTab project={project} />}
      {tab === "aktivite" && <ActivityTab project={project} />}
    </div>
  );
}

// Proje ilerleme widget'ı — Ruhsat360 marka kimliği (lacivert zemin,
// turuncu degrade). İlerleme, hizmetlerin tamamlanan aşamalarından hesaplanır.
function ProgressWidget({
  project,
  onDetails,
}: {
  project: Project;
  onDetails: () => void;
}) {
  const db = useApp();

  let total = 0;
  let done = 0;
  for (const s of project.services) {
    const st = db.serviceTypes.find((t) => t.id === s.serviceTypeId);
    const stages = st?.stages ?? [];
    if (stages.length > 0) {
      total += stages.length;
      const completed = new Set(s.completedStageIds);
      done += stages.filter((x) => completed.has(x.id)).length;
    } else {
      total += 1;
      if (s.status === "TAMAMLANDI") done += 1;
    }
  }
  const pct =
    total > 0
      ? Math.round((done / total) * 100)
      : project.status === "TAMAMLANDI"
        ? 100
        : 0;

  // Hedef tarih: devam eden hizmetlerin en yakın hedefi (yoksa herhangi biri)
  const dates = project.services
    .filter((s) => s.status === "DEVAM_EDIYOR" && s.targetDate)
    .map((s) => s.targetDate!)
    .sort();
  const anyDates = project.services
    .filter((s) => s.targetDate)
    .map((s) => s.targetDate!)
    .sort();
  const due = dates[0] ?? anyDates[0];

  const firstService = db.serviceTypes.find(
    (t) => t.id === project.services[0]?.serviceTypeId
  );
  const chip = firstService?.name ?? PROJECT_STATUS_LABELS[project.status];

  const team = (project.memberIds ?? [])
    .map((uid) => db.members.find((m) => m.uid === uid))
    .filter((m): m is NonNullable<typeof m> => !!m);
  const shown = team.slice(0, 4);

  return (
    <section className="rounded-[1.75rem] bg-[#0c1a2e] p-6 shadow-[0_18px_50px_rgba(8,15,30,0.35)] ring-1 ring-white/10 sm:p-7">
      <img
        src={`${import.meta.env.BASE_URL}brand/app-icon-512.png`}
        alt=""
        className="h-6 w-6 rounded-md opacity-90"
      />
      <div className="mt-3 flex flex-wrap items-center gap-3">
        <h2 className="text-xl font-bold tracking-tight text-white sm:text-2xl">
          Proje İlerlemesi
        </h2>
        <span className="rounded-full bg-white/10 px-3.5 py-1.5 text-xs font-medium text-slate-300 ring-1 ring-white/10">
          {chip}
        </span>
      </div>
      <p className="mt-1 text-4xl font-extrabold tracking-tight text-white sm:text-5xl">
        {pct}
        <span className="font-semibold text-slate-500">%</span>
      </p>

      <div className="relative mt-4 h-11 overflow-hidden rounded-full bg-white/10">
        {pct > 0 && (
          <div
            className="h-full rounded-full bg-gradient-to-r from-amber-400 via-orange-500 to-orange-600 shadow-[0_0_24px_rgba(249,115,22,0.55)]"
            style={{ width: `${Math.max(pct, 5)}%` }}
          />
        )}
        {due && (
          <span className="absolute right-2 top-1/2 -translate-y-1/2 rounded-full bg-[#0c1a2e]/70 px-3.5 py-1.5 text-sm font-semibold text-slate-200 backdrop-blur">
            Hedef: {format(new Date(due), "d MMMM", { locale: tr })}
          </span>
        )}
      </div>

      <div className="mt-5 flex flex-wrap items-end justify-between gap-4">
        <div>
          <p className="text-sm font-semibold text-slate-300">
            Görevliler{" "}
            <span className="font-medium text-slate-500">{team.length}</span>
          </p>
          <div className="mt-2 flex items-center gap-2">
            {shown.map((m) =>
              m.photoURL ? (
                <img
                  key={m.uid}
                  src={m.photoURL}
                  alt={m.displayName}
                  title={m.displayName}
                  className="h-10 w-10 rounded-xl object-cover ring-1 ring-white/15"
                />
              ) : (
                <span
                  key={m.uid}
                  title={m.displayName}
                  className="flex h-10 w-10 items-center justify-center rounded-xl bg-gradient-to-br from-slate-600 to-slate-800 text-sm font-bold text-white ring-1 ring-white/15"
                >
                  {m.displayName.trim()[0]?.toUpperCase() ?? "?"}
                </span>
              )
            )}
            {team.length > 4 && (
              <span className="flex h-10 w-10 items-center justify-center rounded-xl bg-white/10 text-xs font-semibold text-slate-300 ring-1 ring-white/15">
                +{team.length - 4}
              </span>
            )}
            {team.length === 0 && (
              <p className="text-xs text-slate-500">
                Henüz görevli atanmadı.
              </p>
            )}
          </div>
        </div>
        <button
          type="button"
          onClick={onDetails}
          className="rounded-full bg-white/10 px-5 py-2.5 text-sm font-semibold text-white ring-1 ring-white/15 transition hover:bg-white/20"
        >
          Detaylar →
        </button>
      </div>
    </section>
  );
}

function GeneralTab({ project }: { project: Project }) {
  return (
    <div className="space-y-6">
      <ShareCard project={project} />
      <AssigneesCard project={project} />
      <AuthorsCard project={project} />
      <div className={`${cardCls} p-6`}>
        <ProjectForm
          initialValues={project}
          submitLabel="Değişiklikleri Kaydet"
          onSubmit={async (values) => {
            await patchProject(project.id, values, {
              type: "PROJE_GUNCELLENDI",
              text: "Proje bilgileri güncellendi",
            });
            window.alert("Proje bilgileri kaydedildi.");
          }}
        />
      </div>
    </div>
  );
}

// Müşteri Takip Linki: girişsiz, salt-okunur bir takip sayfası oluşturur.
// Müşteri projesinin hangi aşamada olduğunu görebilir; TC/telefon/adres,
// evrak, not gibi hassas bilgiler paylaşılmaz.
function ShareCard({ project }: { project: Project }) {
  const db = useApp();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  const shareUrl =
    project.shareEnabled && project.shareToken
      ? `${window.location.origin}${window.location.pathname}#/takip/${project.shareToken}`
      : "";

  const client = db.contacts.find((c) => c.id === project.clientId);
  const officeName = db.office?.name || "Ruhsat360 Ofisi";
  const clientName = client?.name || "Müşterimiz";

  // Resmi & kısa şablonlar.
  const linkMessage =
    `Sayın ${clientName},\n` +
    `${project.name} projenizin güncel durumunu aşağıdaki bağlantıdan takip edebilirsiniz:\n` +
    `${shareUrl}\n\n` +
    `${officeName}`;

  const statusMessage =
    `Sayın ${clientName},\n` +
    `${project.name} projenizin durumu güncellenmiştir: ${PROJECT_STATUS_LABELS[project.status]}.` +
    (shareUrl ? `\nGüncel takip: ${shareUrl}` : "") +
    `\n\n${officeName}`;

  const linkWaHref = shareUrl ? waLink(client?.phone, linkMessage) : null;
  const statusWaHref = waLink(client?.phone, statusMessage);
  const hasClientPhone = !!client?.phone;

  async function enable() {
    setBusy(true);
    setError(null);
    try {
      await enableProjectShare(project.id);
    } catch (err) {
      const code = (err as { code?: string } | null)?.code;
      setError(
        code === "permission-denied"
          ? "Takip linki için gerekli izin bulunamadı. Bu özellik ilk kez kullanılıyorsa Firestore kurallarının güncellenmesi gerekir; lütfen sistem yöneticisiyle iletişime geçin."
          : err instanceof Error
            ? err.message
            : "Takip linki oluşturulamadı."
      );
    } finally {
      setBusy(false);
    }
  }

  async function disable() {
    if (!window.confirm("Takip linkini kapatmak istediğinize emin misiniz? Mevcut bağlantı artık çalışmayacak.")) {
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await disableProjectShare(project.id);
    } catch (err) {
      setError(err instanceof Error ? err.message : "İşlem başarısız.");
    } finally {
      setBusy(false);
    }
  }

  async function copy() {
    try {
      await navigator.clipboard.writeText(shareUrl);
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch {
      window.prompt("Bağlantıyı kopyalayın:", shareUrl);
    }
  }

  return (
    <div className={`${cardCls} p-6`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
        Müşteri Takip Linki
      </h2>
      <p className="mt-1 text-xs text-slate-500 dark:text-slate-400">
        Müşterinize girişsiz, salt-okunur bir takip bağlantısı verin; projenin
        hangi aşamada olduğunu kendisi görebilsin. TC, telefon, adres, evrak ve
        notlar paylaşılmaz — yalnızca hizmet aşamaları ve ilerleme görünür.
      </p>

      {error && (
        <p className="mt-3 text-sm text-red-600 dark:text-red-400">{error}</p>
      )}

      {project.shareEnabled && project.shareToken ? (
        <div className="mt-3 space-y-2">
          <div className="flex flex-wrap items-center gap-2">
            <input
              readOnly
              value={shareUrl}
              onFocus={(e) => e.currentTarget.select()}
              className={`${inputCls} mt-0 flex-1`}
            />
            <button
              type="button"
              onClick={copy}
              className={secondaryBtnCls}
            >
              {copied ? "Kopyalandı ✓" : "Kopyala"}
            </button>
            <a
              href={shareUrl}
              target="_blank"
              rel="noreferrer"
              className={secondaryBtnCls}
            >
              Önizle
            </a>
            {linkWaHref && (
              <a
                href={linkWaHref}
                target="_blank"
                rel="noreferrer"
                className="inline-flex items-center gap-1.5 rounded-full bg-[#25D366] px-3.5 py-1.5 text-xs font-semibold text-white hover:brightness-95"
              >
                <WhatsAppIcon className="h-4 w-4" />
                WhatsApp ile Gönder
              </a>
            )}
          </div>
          <button
            type="button"
            onClick={disable}
            disabled={busy}
            className="text-xs font-medium text-red-600 hover:underline disabled:opacity-60 dark:text-red-400"
          >
            Takip linkini kapat
          </button>
        </div>
      ) : (
        <button
          type="button"
          onClick={enable}
          disabled={busy}
          className={`${primaryBtnCls} mt-3 disabled:opacity-60`}
        >
          {busy ? "Oluşturuluyor..." : "Takip linki oluştur"}
        </button>
      )}

      {/* Müşteriyi proje durumu hakkında WhatsApp ile bilgilendirme */}
      <div className="mt-4 border-t border-slate-100 pt-4 dark:border-zinc-700">
        <p className="text-xs text-slate-500 dark:text-slate-400">
          Müşteriyi projenin güncel durumu hakkında WhatsApp ile
          bilgilendirin. Hazır mesaj açılır; siz &quot;gönder&quot;e basarsınız.
        </p>
        {hasClientPhone && statusWaHref ? (
          <a
            href={statusWaHref}
            target="_blank"
            rel="noreferrer"
            className="mt-2 inline-flex items-center gap-1.5 rounded-full bg-[#25D366] px-4 py-2 text-xs font-semibold text-white hover:brightness-95"
          >
            <WhatsAppIcon className="h-4 w-4" />
            Müşteriyi WhatsApp ile bilgilendir
          </a>
        ) : (
          <p className="mt-2 text-xs text-amber-600 dark:text-amber-400">
            Bu özelliği kullanmak için müşteri kişisinde telefon numarası
            kayıtlı olmalı.
          </p>
        )}
      </div>
    </div>
  );
}

function AssigneesCard({ project }: { project: Project }) {
  const db = useApp();
  const canManage = db.me?.role === "ADMIN";
  const assigned = new Set(project.memberIds ?? []);
  const members = [...db.members].sort((a, b) =>
    a.displayName.localeCompare(b.displayName, "tr")
  );

  return (
    <div className={`${cardCls} p-6`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
        Görevli Ekip
      </h2>
      <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
        {canManage
          ? "Bu projede görevli çalışanları seçin. Projedeki değişikliklerde onlara bildirim gider."
          : "Bu projede görevli çalışanlar."}
      </p>
      <div className="mt-3 flex flex-wrap gap-2">
        {members.map((m) => {
          const isOn = assigned.has(m.uid);
          const toggle = async () => {
            if (!canManage) return;
            const next = new Set(assigned);
            if (isOn) next.delete(m.uid);
            else next.add(m.uid);
            await patchProject(
              project.id,
              { memberIds: [...next] },
              isOn
                ? undefined
                : {
                    type: "GOREVLI_ATANDI",
                    text: `${m.displayName} projeye görevli olarak eklendi`,
                    notify: true,
                  }
            );
          };
          return (
            <button
              key={m.uid}
              type="button"
              disabled={!canManage}
              onClick={toggle}
              className={clsx(
                "flex items-center gap-2 rounded-full border px-3 py-1.5 text-xs font-medium transition",
                isOn
                  ? "border-slate-900 bg-slate-900 text-white dark:border-white dark:bg-white dark:text-slate-900"
                  : "border-slate-200 bg-white text-slate-600 dark:border-slate-600 dark:bg-zinc-800 dark:text-slate-300",
                !canManage && "cursor-default opacity-80"
              )}
            >
              <Avatar member={m} />
              {m.displayName}
              {isOn && " ✓"}
            </button>
          );
        })}
        {members.length === 0 && (
          <p className="text-xs text-slate-400 dark:text-slate-500">
            Ekipte kimse yok.
          </p>
        )}
      </div>
    </div>
  );
}

function AuthorsCard({ project }: { project: Project }) {
  const db = useApp();
  const selected = new Set(project.authorIds ?? []);
  const pros = [...db.professionals].sort((a, b) =>
    a.name.localeCompare(b.name, "tr")
  );

  return (
    <div className={`${cardCls} p-6`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
        Müellifler
      </h2>
      <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
        Bu projeye müellif olarak eklenecek uzmanları seçin. (Uzmanlar
        sekmesinden mühendis/mimar ekleyebilirsiniz.)
      </p>
      <div className="mt-3 flex flex-wrap gap-2">
        {pros.map((p) => {
          const isOn = selected.has(p.id);
          const toggle = async () => {
            const next = new Set(selected);
            if (isOn) next.delete(p.id);
            else next.add(p.id);
            await patchProject(
              project.id,
              { authorIds: [...next] },
              isOn
                ? undefined
                : {
                    type: "PROJE_GUNCELLENDI",
                    text: `${p.name} projeye müellif olarak eklendi`,
                  }
            );
          };
          return (
            <button
              key={p.id}
              type="button"
              onClick={toggle}
              className={clsx(
                "rounded-full border px-3 py-1.5 text-xs font-medium transition",
                isOn
                  ? "border-slate-900 bg-slate-900 text-white dark:border-white dark:bg-white dark:text-slate-900"
                  : "border-slate-200 bg-white text-slate-600 dark:border-slate-600 dark:bg-zinc-800 dark:text-slate-300"
              )}
            >
              {p.name}
              <span className="ml-1 opacity-60">
                · {PROFESSIONAL_ROLE_LABELS[p.role]}
              </span>
              {isOn && " ✓"}
            </button>
          );
        })}
        {pros.length === 0 && (
          <p className="text-xs text-slate-400 dark:text-slate-500">
            Henüz uzman eklenmemiş. &quot;Uzmanlar&quot; sekmesinden ekleyin.
          </p>
        )}
      </div>
    </div>
  );
}

function ServicesTab({ project }: { project: Project }) {
  const db = useApp();
  const usedTypeIds = new Set(project.services.map((s) => s.serviceTypeId));
  const availableTypes = db.serviceTypes.filter((st) => !usedTypeIds.has(st.id));

  return (
    <div className="space-y-4">
      {project.services.length === 0 && (
        <div
          className={`${cardCls} p-6 text-center text-sm text-slate-500 dark:text-slate-400`}
        >
          Bu projeye henüz hizmet eklenmemiş.
        </div>
      )}

      {project.services.map((service) => {
        const serviceType = db.serviceTypes.find(
          (st) => st.id === service.serviceTypeId
        );
        const stages = serviceType?.stages ?? [];
        const completed = new Set(service.completedStageIds);
        const doneCount = stages.filter((s) => completed.has(s.id)).length;
        const stName = serviceType?.name ?? "Hizmet";

        const replaceService = (next: Partial<ProjectService>) =>
          project.services.map((s) =>
            s.id === service.id ? { ...s, ...next } : s
          );

        return (
          <div key={service.id} className={`${cardCls} p-5`}>
            <div className="flex flex-wrap items-start justify-between gap-4">
              <div>
                <p className="text-sm font-semibold text-slate-900 dark:text-white">
                  {serviceType?.name ?? "Silinmiş hizmet türü"}
                </p>
                <p className="text-xs text-slate-500 dark:text-slate-400">
                  {doneCount}/{stages.length} aşama tamamlandı
                </p>
              </div>
              <div className="flex items-center gap-2">
                <select
                  value={service.status}
                  onChange={(e) => {
                    const status = e.target.value as ProjectStatus;
                    patchProject(
                      project.id,
                      { services: replaceService({ status }) },
                      {
                        type: "DURUM_DEGISTI",
                        text: `${stName} durumu "${PROJECT_STATUS_LABELS[status]}" oldu`,
                        notify: true,
                      }
                    );
                  }}
                  className="rounded-lg border border-slate-200 px-2 py-1.5 text-xs focus:border-slate-500 focus:outline-none focus:ring-1 focus:ring-slate-500 dark:border-slate-600 dark:bg-zinc-800 dark:text-slate-200"
                >
                  {Object.entries(PROJECT_STATUS_LABELS).map(([value, label]) => (
                    <option key={value} value={value}>
                      {label}
                    </option>
                  ))}
                </select>
                <input
                  type="date"
                  value={service.targetDate ?? ""}
                  onChange={(e) => {
                    const targetDate = e.target.value || "";
                    patchProject(project.id, {
                      services: replaceService({ targetDate }),
                    });
                  }}
                  className="rounded-lg border border-slate-200 px-2 py-1.5 text-xs focus:border-slate-500 focus:outline-none focus:ring-1 focus:ring-slate-500 dark:border-slate-600 dark:bg-zinc-800 dark:text-slate-200"
                />
                <DeleteButton
                  label="Kaldır"
                  confirmMessage={`"${stName}" hizmetini projeden kaldırmak istediğinize emin misiniz?`}
                  onDelete={() =>
                    patchProject(
                      project.id,
                      {
                        services: project.services.filter(
                          (s) => s.id !== service.id
                        ),
                      },
                      {
                        type: "HIZMET_KALDIRILDI",
                        text: `${stName} hizmeti kaldırıldı`,
                        notify: true,
                      }
                    )
                  }
                />
              </div>
            </div>

            {stages.length > 0 && (
              <ol className="mt-4 space-y-1.5 border-t border-slate-100 pt-4 dark:border-slate-700">
                {stages.map((stage) => {
                  const isDone = completed.has(stage.id);
                  return (
                    <li key={stage.id} className="flex items-center gap-2">
                      <input
                        type="checkbox"
                        checked={isDone}
                        onChange={(e) => {
                          const checked = e.target.checked;
                          const completedStageIds = checked
                            ? [...service.completedStageIds, stage.id]
                            : service.completedStageIds.filter(
                                (sid) => sid !== stage.id
                              );
                          patchProject(
                            project.id,
                            { services: replaceService({ completedStageIds }) },
                            {
                              type: checked
                                ? "ASAMA_TAMAMLANDI"
                                : "ASAMA_GERI_ALINDI",
                              text: `${stName} · "${stage.name}" ${
                                checked ? "tamamlandı" : "geri alındı"
                              }`,
                              notify: true,
                            }
                          );
                        }}
                        className="h-4 w-4 rounded border-slate-300"
                      />
                      <span
                        className={
                          isDone
                            ? "text-sm text-slate-400 line-through dark:text-slate-500"
                            : "text-sm text-slate-700 dark:text-slate-200"
                        }
                      >
                        {stage.name}
                      </span>
                    </li>
                  );
                })}
              </ol>
            )}
          </div>
        );
      })}

      {availableTypes.length > 0 && (
        <form
          onSubmit={(e) => {
            e.preventDefault();
            const serviceTypeId = str(
              new FormData(e.currentTarget),
              "serviceTypeId"
            );
            if (!serviceTypeId) return;
            const stName =
              db.serviceTypes.find((s) => s.id === serviceTypeId)?.name ??
              "Hizmet";
            patchProject(
              project.id,
              {
                services: [
                  ...project.services,
                  {
                    id: uid(),
                    serviceTypeId,
                    status: "DEVAM_EDIYOR" as ProjectStatus,
                    completedStageIds: [],
                  },
                ],
              },
              {
                type: "HIZMET_EKLENDI",
                text: `${stName} hizmeti eklendi`,
                notify: true,
              }
            );
            e.currentTarget.reset();
          }}
          className={`${cardCls} flex items-center gap-2 border-dashed p-4`}
        >
          <select
            name="serviceTypeId"
            required
            defaultValue=""
            className="flex-1 rounded-lg border border-slate-200 px-3 py-2 text-sm focus:border-slate-500 focus:outline-none focus:ring-1 focus:ring-slate-500 dark:border-slate-600 dark:bg-zinc-800 dark:text-slate-200"
          >
            <option value="" disabled>
              Eklenecek hizmet türünü seçin
            </option>
            {availableTypes.map((st) => (
              <option key={st.id} value={st.id}>
                {st.name}
              </option>
            ))}
          </select>
          <button type="submit" className={primaryBtnCls}>
            Hizmet Ekle
          </button>
        </form>
      )}
    </div>
  );
}

function DocumentsTab({ project }: { project: Project }) {
  const db = useApp();
  const drive = useDrive();
  const [kind, setKind] = useState<DocumentKind>("DIJITAL");
  const [uploading, setUploading] = useState(false);
  const [scanOpen, setScanOpen] = useState(false);
  const [scannedFile, setScannedFile] = useState<File | null>(null);
  const [previewing, setPreviewing] = useState<ProjectDocument | null>(null);

  const documents = [...project.documents].sort((a, b) =>
    b.createdAt.localeCompare(a.createdAt)
  );

  async function onDownload(docItem: ProjectDocument) {
    await addActivity(
      project.id,
      "EVRAK_INDIRILDI",
      `"${docItem.name}" evrakı açıldı/indirildi`
    );
  }

  return (
    <div className="space-y-6">
      <form
        onSubmit={async (e) => {
          e.preventDefault();
          const form = e.currentTarget;
          const formData = new FormData(form);
          const picked = formData.get("file");
          // Taranan PDF (Belge Tara) varsa onu, yoksa seçilen dosyayı kullan
          const file =
            scannedFile ??
            (picked instanceof File && picked.size > 0 ? picked : null);
          let name = str(formData, "name");
          if (!name && file) name = file.name;
          if (!name) return;
          let url = kind === "FIZIKSEL" ? undefined : str(formData, "url");
          let previewUrl: string | undefined;
          const physicalLocation =
            kind === "DIJITAL" ? undefined : str(formData, "physicalLocation");
          const projectServiceId = str(formData, "projectServiceId");

          if (kind !== "FIZIKSEL" && file) {
            setUploading(true);
            try {
              // "Bağlantıya sahip herkes görüntüleyebilir" izniyle yüklenir;
              // böylece ekip üyeleri dosyayı kimin yüklediğine bakılmaksızın
              // uygulama içi önizlemede (Mevzuat'taki gibi) açabilir.
              const uploaded = await uploadSharedPdf(file, project.name);
              url = uploaded.webViewLink ?? url;
              previewUrl = uploaded.previewUrl;
            } catch (err) {
              window.alert(
                err instanceof Error ? err.message : "Dosya yüklenemedi."
              );
              setUploading(false);
              return;
            }
            setUploading(false);
          }

          const newDoc: ProjectDocument = {
            id: uid(),
            name: name!,
            kind,
            url,
            previewUrl,
            physicalLocation,
            projectServiceId,
            createdAt: new Date().toISOString(),
          };
          try {
            await patchProject(
              project.id,
              { documents: [...project.documents, newDoc] },
              {
                type: "EVRAK_YUKLENDI",
                text: `"${name}" evrakı eklendi`,
                notify: true,
              }
            );
          } catch (err) {
            window.alert(
              "Evrak kaydedilemedi: " +
                (err instanceof Error ? err.message : String(err))
            );
            return;
          }
          form.reset();
          setKind("DIJITAL");
          setScannedFile(null);
        }}
        className={`${cardCls} space-y-3 p-5`}
      >
        <p className="text-sm font-semibold text-slate-900 dark:text-white">
          Yeni Evrak Ekle
        </p>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <div>
            <label className={smallLabelCls}>Evrak Adı</label>
            <input name="name" className={inputCls} />
          </div>
          <div>
            <label className={smallLabelCls}>İlişkili Hizmet</label>
            <select name="projectServiceId" defaultValue="" className={inputCls}>
              <option value="">Genel (hizmete bağlı değil)</option>
              {project.services.map((service) => {
                const serviceType = db.serviceTypes.find(
                  (st) => st.id === service.serviceTypeId
                );
                return (
                  <option key={service.id} value={service.id}>
                    {serviceType?.name ?? "-"}
                  </option>
                );
              })}
            </select>
          </div>
        </div>

        <div>
          <label className={smallLabelCls}>Evrak Türü</label>
          <select
            value={kind}
            onChange={(e) => setKind(e.target.value as DocumentKind)}
            className={`${inputCls} sm:w-64`}
          >
            <option value="DIJITAL">Dijital (Drive linki)</option>
            <option value="FIZIKSEL">Fiziksel (basılı arşiv)</option>
            <option value="IKISI_DE">Dijital + Fiziksel</option>
          </select>
        </div>

        {kind !== "FIZIKSEL" && (
          <div className="space-y-3">
            {drive.connected ? (
              <div>
                <label className={smallLabelCls}>
                  Dosya (Drive&apos;a otomatik yüklenir)
                </label>
                <input
                  type="file"
                  name="file"
                  className="mt-1 text-sm text-slate-600 file:mr-3 file:rounded-md file:border-0 file:bg-slate-100 file:px-3 file:py-1.5 file:text-sm file:font-medium hover:file:bg-slate-200 dark:text-slate-300 dark:file:bg-slate-700 dark:file:text-slate-200"
                />
                <p className="mt-1 text-xs text-slate-400 dark:text-slate-500">
                  Dosya, Drive&apos;daki &quot;{project.name}&quot; klasörüne
                  yüklenir. Evrak adı boşsa dosya adı kullanılır.
                </p>
                <div className="mt-3 flex flex-wrap items-center gap-2">
                  <button
                    type="button"
                    onClick={() => setScanOpen(true)}
                    className={secondaryBtnCls}
                  >
                    📷 Belge Tara (kamera ile A4 PDF)
                  </button>
                  {scannedFile && (
                    <span className="inline-flex items-center gap-2 rounded-full bg-emerald-50 px-3 py-1.5 text-xs font-semibold text-emerald-700 dark:bg-emerald-500/15 dark:text-emerald-300">
                      {scannedFile.name}
                      <button
                        type="button"
                        onClick={() => setScannedFile(null)}
                        title="Taramayı kaldır"
                        className="text-emerald-600 hover:text-emerald-900 dark:text-emerald-300"
                      >
                        ✕
                      </button>
                    </span>
                  )}
                </div>
              </div>
            ) : (
              <p className="text-xs text-slate-400 dark:text-slate-500">
                Dosyayı uygulama içinden yüklemek için Ayarlar &gt; Google
                Drive&apos;dan bağlanın; ya da aşağıya hazır bir link
                yapıştırın.
              </p>
            )}
            <div>
              <label className={smallLabelCls}>
                Dosya Bağlantısı (isteğe bağlı — hazır Drive linki)
              </label>
              <input
                name="url"
                type="url"
                placeholder="https://drive.google.com/..."
                className={inputCls}
              />
            </div>
          </div>
        )}

        {kind !== "DIJITAL" && (
          <div>
            <label className={smallLabelCls}>
              Fiziksel Konum (Dolap / Raf / Klasör No)
            </label>
            <input
              name="physicalLocation"
              placeholder="Örn: Dolap 2, Klasör B, Proje Kutusu 14"
              className={inputCls}
            />
          </div>
        )}

        <button
          type="submit"
          disabled={uploading}
          className={`${primaryBtnCls} disabled:opacity-60`}
        >
          {uploading ? "Drive'a yükleniyor..." : "Evrakı Kaydet"}
        </button>
      </form>

      {scanOpen && (
        <DocScanner
          onDone={(file) => {
            setScannedFile(file);
            setScanOpen(false);
          }}
          onClose={() => setScanOpen(false)}
        />
      )}

      <div className={`${cardCls} overflow-x-auto`}>
        <table className="min-w-full divide-y divide-slate-200 dark:divide-slate-600">
          <thead className="bg-slate-50 dark:bg-zinc-800/60">
            <tr>
              <th className={thCls}>Evrak</th>
              <th className={thCls}>Tür</th>
              <th className={thCls}>Hizmet</th>
              <th className={thCls}>Konum / Bağlantı</th>
              <th className={thCls}>Tarih</th>
              <th className={thCls}>Geçerlilik</th>
              <th className="px-4 py-3" />
            </tr>
          </thead>
          <tbody className="divide-y divide-slate-100 dark:divide-slate-700">
            {documents.length === 0 && (
              <tr>
                <td
                  colSpan={7}
                  className="px-4 py-6 text-center text-sm text-slate-500 dark:text-slate-400"
                >
                  Henüz evrak eklenmemiş.
                </td>
              </tr>
            )}
            {documents.map((docItem) => {
              const service = project.services.find(
                (s) => s.id === docItem.projectServiceId
              );
              const serviceType = service
                ? db.serviceTypes.find((st) => st.id === service.serviceTypeId)
                : undefined;
              return (
                <tr
                  key={docItem.id}
                  className="hover:bg-slate-50 dark:hover:bg-zinc-700/50"
                >
                  <td className="px-4 py-3 text-sm font-medium text-slate-900 dark:text-white">
                    {docItem.name}
                  </td>
                  <td className="px-4 py-3 text-sm text-slate-600 dark:text-slate-300">
                    {DOCUMENT_KIND_LABELS[docItem.kind]}
                  </td>
                  <td className="px-4 py-3 text-sm text-slate-600 dark:text-slate-300">
                    {serviceType?.name ?? "Genel"}
                  </td>
                  <td className="px-4 py-3 text-sm text-slate-600 dark:text-slate-300">
                    {docItem.previewUrl && (
                      <button
                        type="button"
                        onClick={() => {
                          setPreviewing(docItem);
                          void onDownload(docItem);
                        }}
                        className="font-medium text-blue-600 hover:underline dark:text-blue-400"
                      >
                        Önizle
                      </button>
                    )}
                    {docItem.url && (
                      <a
                        href={docItem.url}
                        target="_blank"
                        rel="noreferrer"
                        onClick={() => onDownload(docItem)}
                        className={
                          docItem.previewUrl
                            ? "ml-2 text-blue-600 hover:underline dark:text-blue-400"
                            : "text-blue-600 hover:underline dark:text-blue-400"
                        }
                      >
                        Bağlantıyı Aç
                      </a>
                    )}
                    {!docItem.url && docItem.storagePath && (
                      <button
                        type="button"
                        onClick={() => {
                          void onDownload(docItem);
                          openStorageDocument(docItem.storagePath!).catch(() =>
                            alert("Evrak açılamadı. Bağlantınızı kontrol edip tekrar deneyin.")
                          );
                        }}
                        className="text-blue-600 hover:underline dark:text-blue-400"
                      >
                        Aç
                      </button>
                    )}
                    {docItem.physicalLocation && (
                      <span className={docItem.url || docItem.storagePath ? "ml-2" : ""}>
                        {docItem.physicalLocation}
                      </span>
                    )}
                    {!docItem.url && !docItem.storagePath && !docItem.physicalLocation && "-"}
                  </td>
                  <td className="px-4 py-3 text-sm text-slate-600 dark:text-slate-300">
                    {format(new Date(docItem.createdAt), "d MMM yyyy", {
                      locale: tr,
                    })}
                  </td>
                  <td className="px-4 py-3 text-sm">
                    <ExpiryCell project={project} docItem={docItem} />
                  </td>
                  <td className="px-4 py-3 text-right">
                    <DeleteButton
                      confirmMessage={`"${docItem.name}" evrakını silmek istediğinize emin misiniz?`}
                      onDelete={() =>
                        patchProject(
                          project.id,
                          {
                            documents: project.documents.filter(
                              (d) => d.id !== docItem.id
                            ),
                          },
                          {
                            type: "EVRAK_SILINDI",
                            text: `"${docItem.name}" evrakı silindi`,
                          }
                        )
                      }
                    />
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>

      {previewing && (
        <DocPreviewModal
          docItem={previewing}
          onClose={() => setPreviewing(null)}
        />
      )}
    </div>
  );
}

// Evrağın geçerlilik tarihi: "Süresiz" ya da belirli bir tarih. Tıklanınca
// (henüz belirlenmemişse "+ Geçerlilik Ekle", belirlenmişse mevcut değer)
// iki seçenekli küçük bir düzenleyici açılır.
function ExpiryCell({
  project,
  docItem,
}: {
  project: Project;
  docItem: ProjectDocument;
}) {
  const [editing, setEditing] = useState(false);
  const [mode, setMode] = useState<"SURESIZ" | "TARIH">(
    docItem.expiryDate ? "TARIH" : "SURESIZ"
  );
  const [date, setDate] = useState(docItem.expiryDate ?? "");
  const [saving, setSaving] = useState(false);

  async function save(nextExpiry: string | null) {
    setSaving(true);
    try {
      await patchProject(project.id, {
        documents: project.documents.map((d) =>
          d.id === docItem.id ? { ...d, expiryDate: nextExpiry } : d
        ),
      });
      setEditing(false);
    } catch (err) {
      window.alert(
        "Geçerlilik tarihi kaydedilemedi: " +
          (err instanceof Error ? err.message : String(err))
      );
    } finally {
      setSaving(false);
    }
  }

  function startEditing() {
    setMode(docItem.expiryDate ? "TARIH" : "SURESIZ");
    setDate(docItem.expiryDate ?? "");
    setEditing(true);
  }

  if (!editing) {
    if (docItem.expiryDate === null) {
      return (
        <button
          type="button"
          onClick={startEditing}
          className="rounded-full bg-emerald-50 px-2.5 py-1 text-xs font-medium text-emerald-700 hover:brightness-95 dark:bg-emerald-500/15 dark:text-emerald-300"
        >
          Süresiz
        </button>
      );
    }
    if (docItem.expiryDate) {
      const expired =
        new Date(docItem.expiryDate) < new Date(new Date().toDateString());
      return (
        <button
          type="button"
          onClick={startEditing}
          title="Geçerlilik tarihini düzenle"
          className={
            expired
              ? "rounded-full bg-red-50 px-2.5 py-1 text-xs font-medium text-red-700 hover:brightness-95 dark:bg-red-500/15 dark:text-red-300"
              : "rounded-full bg-amber-50 px-2.5 py-1 text-xs font-medium text-amber-700 hover:brightness-95 dark:bg-amber-500/15 dark:text-amber-300"
          }
        >
          {format(new Date(docItem.expiryDate), "d MMM yyyy", { locale: tr })}
          {expired && " · süresi doldu"}
        </button>
      );
    }
    return (
      <button
        type="button"
        onClick={startEditing}
        className="text-xs font-medium text-blue-600 hover:underline dark:text-blue-400"
      >
        + Geçerlilik Ekle
      </button>
    );
  }

  return (
    <div className="flex flex-col gap-1.5">
      <div className="inline-flex rounded-full border border-slate-200 bg-white p-0.5 dark:border-slate-600 dark:bg-zinc-800">
        <button
          type="button"
          disabled={saving}
          onClick={() => {
            setMode("SURESIZ");
            void save(null);
          }}
          className={clsx(
            "rounded-full px-2.5 py-1 text-xs font-semibold",
            mode === "SURESIZ"
              ? "bg-slate-900 text-white dark:bg-white dark:text-slate-900"
              : "text-slate-500 dark:text-slate-400"
          )}
        >
          Süresiz
        </button>
        <button
          type="button"
          disabled={saving}
          onClick={() => setMode("TARIH")}
          className={clsx(
            "rounded-full px-2.5 py-1 text-xs font-semibold",
            mode === "TARIH"
              ? "bg-slate-900 text-white dark:bg-white dark:text-slate-900"
              : "text-slate-500 dark:text-slate-400"
          )}
        >
          Tarih Seç
        </button>
      </div>
      {mode === "TARIH" && (
        <div className="flex items-center gap-1.5">
          <input
            type="date"
            value={date}
            onChange={(e) => setDate(e.target.value)}
            className="rounded-lg border border-slate-200 bg-white px-2 py-1 text-xs text-slate-700 focus:border-slate-400 focus:outline-none focus:ring-2 focus:ring-slate-200 dark:border-slate-600 dark:bg-zinc-800 dark:text-slate-100"
          />
          <button
            type="button"
            disabled={!date || saving}
            onClick={() => void save(date)}
            className="rounded-full bg-slate-900 px-2.5 py-1 text-xs font-semibold text-white disabled:opacity-50 dark:bg-white dark:text-slate-900"
          >
            Kaydet
          </button>
          <button
            type="button"
            onClick={() => setEditing(false)}
            className="text-xs font-medium text-slate-400 hover:text-slate-600 dark:hover:text-slate-200"
          >
            Vazgeç
          </button>
        </div>
      )}
    </div>
  );
}

// Mevzuat sayfasındaki gibi Drive gömülü önizleme (iframe). Dosya yine
// Drive'da (bağlantıya sahip herkes görüntüleyebilir izniyle) durur;
// burada yalnızca uygulama içinde görüntüleme sağlanır.
function DocPreviewModal({
  docItem,
  onClose,
}: {
  docItem: ProjectDocument;
  onClose: () => void;
}) {
  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-2 sm:p-6"
      onClick={onClose}
    >
      <div
        className="flex h-full w-full max-w-5xl flex-col overflow-hidden rounded-2xl bg-white shadow-2xl dark:bg-zinc-900"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="flex items-center justify-between gap-3 border-b border-slate-200 px-5 py-3 dark:border-zinc-700">
          <h3 className="truncate text-sm font-bold text-slate-900 dark:text-white">
            {docItem.name}
          </h3>
          <div className="flex items-center gap-2">
            {docItem.url && (
              <a
                href={docItem.url}
                target="_blank"
                rel="noreferrer"
                className={secondaryBtnCls}
              >
                Yeni sekmede aç
              </a>
            )}
            <button
              type="button"
              onClick={onClose}
              className="flex h-8 w-8 items-center justify-center rounded-full text-slate-500 hover:bg-slate-100 dark:text-slate-400 dark:hover:bg-zinc-800"
              title="Kapat"
            >
              ✕
            </button>
          </div>
        </div>
        <iframe
          src={docItem.previewUrl}
          title={docItem.name}
          className="min-h-0 flex-1 bg-slate-100 dark:bg-zinc-800"
        />
      </div>
    </div>
  );
}

function NotesTab({ project }: { project: Project }) {
  const db = useApp();
  const me = db.me!;
  const notes = [...(project.noteList ?? [])].sort((a, b) =>
    b.createdAt.localeCompare(a.createdAt)
  );

  return (
    <div className="space-y-4">
      <form
        onSubmit={async (e) => {
          e.preventDefault();
          const form = e.currentTarget;
          const text = str(new FormData(form), "note");
          if (!text) return;
          const newNote = {
            id: uid(),
            text,
            authorUid: me.uid,
            authorName: me.displayName,
            createdAt: new Date().toISOString(),
          };
          await patchProject(
            project.id,
            { noteList: [...(project.noteList ?? []), newNote] },
            {
              type: "NOT_EKLENDI",
              text: "Projeye not eklendi",
              notify: true,
            }
          );
          form.reset();
        }}
        className={`${cardCls} p-5`}
      >
        <label className={smallLabelCls}>Yeni Not</label>
        <textarea
          name="note"
          rows={3}
          placeholder="Projeyle ilgili bir not yazın..."
          className={inputCls}
        />
        <button type="submit" className={`${primaryBtnCls} mt-3`}>
          Not Ekle
        </button>
      </form>

      <div className={`${cardCls} p-5`}>
        {notes.length === 0 ? (
          <p className="text-sm text-slate-500 dark:text-slate-400">
            Henüz not eklenmemiş.
          </p>
        ) : (
          <ul className="space-y-3">
            {notes.map((note) => (
              <li
                key={note.id}
                className="rounded-xl border border-slate-100 p-3 dark:border-slate-700"
              >
                <p className="whitespace-pre-wrap text-sm text-slate-700 dark:text-slate-200">
                  {note.text}
                </p>
                <div className="mt-2 flex items-center justify-between">
                  <span className="text-[11px] text-slate-400 dark:text-slate-500">
                    {note.authorName} ·{" "}
                    {formatDistanceToNow(new Date(note.createdAt), {
                      addSuffix: true,
                      locale: tr,
                    })}
                  </span>
                  {note.authorUid === me.uid && (
                    <button
                      onClick={() =>
                        patchProject(project.id, {
                          noteList: (project.noteList ?? []).filter(
                            (n) => n.id !== note.id
                          ),
                        })
                      }
                      className="text-[11px] font-medium text-red-500 hover:underline"
                    >
                      Sil
                    </button>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

const ACTIVITY_ICON: Record<string, string> = {
  PROJE_OLUSTURULDU: "🎉",
  PROJE_GUNCELLENDI: "✏️",
  DURUM_DEGISTI: "🔄",
  HIZMET_EKLENDI: "➕",
  HIZMET_KALDIRILDI: "➖",
  ASAMA_TAMAMLANDI: "✅",
  ASAMA_GERI_ALINDI: "↩️",
  EVRAK_YUKLENDI: "📎",
  EVRAK_INDIRILDI: "📥",
  EVRAK_SILINDI: "🗑️",
  NOT_EKLENDI: "📝",
  GOREVLI_ATANDI: "👤",
};

function ActivityTab({ project }: { project: Project }) {
  const [activities, setActivities] = useState<Activity[] | null>(null);
  const db = useApp();

  useEffect(() => {
    let alive = true;
    loadActivities(project.id).then((list) => {
      if (alive) setActivities(list);
    });
    return () => {
      alive = false;
    };
    // proje güncellendikçe yeniden yükle
  }, [project.id, project.updatedAt, db.projects]);

  return (
    <div className={`${cardCls} p-5`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">
        Geçmiş Aktiviteler
      </h2>
      <p className="mt-1 text-xs text-slate-400 dark:text-slate-500">
        Bu projede kim ne yaptı — dosya yükleme/indirme dahil.
      </p>
      {activities === null ? (
        <p className="mt-4 text-sm text-slate-400 dark:text-slate-500">
          Yükleniyor...
        </p>
      ) : activities.length === 0 ? (
        <p className="mt-4 text-sm text-slate-500 dark:text-slate-400">
          Henüz aktivite yok.
        </p>
      ) : (
        <ul className="mt-4 space-y-3">
          {activities.map((a) => (
            <li key={a.id} className="flex gap-3">
              <span className="mt-0.5 text-base">
                {ACTIVITY_ICON[a.type] ?? "•"}
              </span>
              <div>
                <p className="text-sm text-slate-700 dark:text-slate-200">
                  {a.text}
                </p>
                <p className="text-[11px] text-slate-400 dark:text-slate-500">
                  {a.byName} ·{" "}
                  {format(new Date(a.at), "d MMM yyyy HH:mm", { locale: tr })}
                </p>
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
