import { useMemo, useState } from "react";
import {
  deleteOfficeDocument,
  openStorageDocument,
  updateOfficeDocument,
  uploadOfficeDocument,
  useApp,
} from "../data";
import {
  OFFICE_DOC_CATEGORIES,
  type OfficeDocCategory,
  type OfficeDocument,
} from "../types";
import { cardCls, inputCls, labelCls, primaryBtnCls, secondaryBtnCls } from "../ui";
import PageTitle from "../components/PageTitle";
import DeleteButton from "../components/DeleteButton";
import { FileIcon, PaperclipIcon, SearchIcon } from "../components/icons";

// Ofisin kendi evrakı: vergi levhası, ticaret/meslek odası, yetki belgeleri…
// Üyeler görür ve açar; yalnızca yönetici yükler, düzenler ve siler.

const categoryLabel = (c: OfficeDocCategory) =>
  OFFICE_DOC_CATEGORIES.find((x) => x.value === c)?.label ?? "Diğer";

function daysUntil(day?: string): number | null {
  if (!day || !/^\d{4}-\d{2}-\d{2}$/.test(day)) return null;
  const [y, m, d] = day.split("-").map(Number);
  const target = new Date(y, m - 1, d).getTime();
  const now = new Date();
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  return Math.round((target - today) / 86_400_000);
}

function trDate(day?: string) {
  if (!day) return "";
  const [y, m, d] = day.split("-");
  return `${d}.${m}.${y}`;
}

function ExpiryBadge({ day }: { day?: string }) {
  const left = daysUntil(day);
  if (left === null) return null;
  const cls =
    left < 0
      ? "bg-red-100 text-red-700 dark:bg-red-500/15 dark:text-red-300"
      : left <= 30
        ? "bg-amber-100 text-amber-800 dark:bg-amber-500/15 dark:text-amber-300"
        : "bg-slate-100 text-slate-600 dark:bg-zinc-700 dark:text-slate-300";
  const text =
    left < 0
      ? `Süresi doldu (${trDate(day)})`
      : left === 0
        ? "Bugün doluyor"
        : `${trDate(day)} · ${left} gün`;
  return <span className={`rounded-full px-2 py-0.5 text-[10px] font-semibold ${cls}`}>{text}</span>;
}

export default function OfficeDocuments() {
  const app = useApp();
  const isAdmin = app.me?.role === "ADMIN";
  const [category, setCategory] = useState<OfficeDocCategory | "ALL">("ALL");
  const [query, setQuery] = useState("");
  const [editing, setEditing] = useState<OfficeDocument | null>(null);
  const [error, setError] = useState<string | null>(null);

  const q = query.trim().toLocaleLowerCase("tr");
  const items = useMemo(
    () =>
      [...app.officeDocuments]
        .filter((d) => category === "ALL" || d.category === category)
        .filter(
          (d) =>
            !q ||
            d.name.toLocaleLowerCase("tr").includes(q) ||
            (d.note ?? "").toLocaleLowerCase("tr").includes(q) ||
            categoryLabel(d.category).toLocaleLowerCase("tr").includes(q)
        )
        .sort(
          (a, b) =>
            OFFICE_DOC_CATEGORIES.findIndex((c) => c.value === a.category) -
              OFFICE_DOC_CATEGORIES.findIndex((c) => c.value === b.category) ||
            a.name.localeCompare(b.name, "tr")
        ),
    [app.officeDocuments, category, q]
  );

  const expiring = app.officeDocuments.filter((d) => {
    const left = daysUntil(d.expiryDate);
    return left !== null && left <= 30;
  }).length;

  const usedCategories = OFFICE_DOC_CATEGORIES.filter((c) =>
    app.officeDocuments.some((d) => d.category === c.value)
  );

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <PageTitle
          icon={<PaperclipIcon className="h-5 w-5" />}
          title="Ofis Evrakı"
          subtitle="Vergi levhası, oda kayıtları, yetki belgeleri gibi ofisinize ait evrak tek yerde."
        />
        <label className="relative">
          <SearchIcon className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400 dark:text-slate-500" />
          <input
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Ara..."
            className="w-48 rounded-full bg-white dark:bg-zinc-800 py-2 pl-9 pr-3 text-sm text-slate-700 dark:text-slate-200 shadow-sm ring-1 ring-slate-200 dark:ring-slate-600 placeholder:text-slate-400 focus:outline-none focus:ring-2 focus:ring-slate-300 sm:w-64"
          />
        </label>
      </div>

      {expiring > 0 && (
        <div className="rounded-2xl bg-amber-50 px-4 py-3 text-sm text-amber-800 dark:bg-amber-500/10 dark:text-amber-300">
          {expiring} evrakın süresi 30 gün içinde doluyor ya da dolmuş. Yöneticilere süre
          dolmadan önce hatırlatma gönderilir.
        </div>
      )}

      {usedCategories.length > 1 && (
        <div className="flex flex-wrap gap-1 rounded-full bg-slate-100 p-1 dark:bg-zinc-800 w-fit">
          {[{ value: "ALL" as const, label: "Tümü" }, ...usedCategories].map((c) => (
            <button
              key={c.value}
              type="button"
              onClick={() => setCategory(c.value)}
              className={`rounded-full px-4 py-1.5 text-sm font-semibold transition ${
                category === c.value
                  ? "bg-white text-slate-900 shadow-sm dark:bg-zinc-700 dark:text-white"
                  : "text-slate-500 hover:text-slate-700 dark:text-slate-400 dark:hover:text-slate-200"
              }`}
            >
              {c.label}
            </button>
          ))}
        </div>
      )}

      {isAdmin && <UploadOfficeDocument />}

      {error && <p className="text-sm text-red-600 dark:text-red-400">{error}</p>}

      {items.length === 0 ? (
        <div className={`${cardCls} p-8 text-center text-sm text-slate-500 dark:text-slate-400`}>
          {q || category !== "ALL"
            ? "Eşleşen evrak yok."
            : isAdmin
              ? "Henüz ofis evrakı yüklenmedi. Yukarıdan vergi levhası, oda belgesi gibi evrakı ekleyin."
              : "Henüz ofis evrakı yüklenmedi."}
        </div>
      ) : (
        <div className="grid grid-cols-1 gap-4 md:grid-cols-2 lg:grid-cols-3">
          {items.map((item) => (
            <div key={item.id} className={`${cardCls} flex flex-col p-5`}>
              <button
                type="button"
                onClick={() =>
                  openStorageDocument(item.storagePath).catch(() =>
                    setError(`"${item.name}" açılamadı.`)
                  )
                }
                className="flex flex-1 items-start gap-3 text-left"
              >
                <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-2xl bg-gradient-to-br from-orange-500 to-orange-700 text-white shadow-md">
                  <FileIcon className="h-5 w-5" />
                </span>
                <div className="min-w-0 flex-1 space-y-1">
                  <div className="flex flex-wrap items-center gap-1.5">
                    <span className="rounded-full bg-slate-100 px-2 py-0.5 text-[10px] font-semibold text-slate-600 dark:bg-zinc-700 dark:text-slate-300">
                      {categoryLabel(item.category)}
                    </span>
                    <ExpiryBadge day={item.expiryDate} />
                  </div>
                  <p className="text-sm font-bold text-slate-900 dark:text-white">{item.name}</p>
                  {item.note && (
                    <p className="line-clamp-2 text-xs text-slate-500 dark:text-slate-400">{item.note}</p>
                  )}
                </div>
              </button>
              <div className="mt-4 flex items-center gap-3 pt-1">
                <button
                  type="button"
                  onClick={() =>
                    openStorageDocument(item.storagePath).catch(() =>
                      setError(`"${item.name}" açılamadı.`)
                    )
                  }
                  className="text-xs font-semibold text-blue-600 hover:underline dark:text-blue-400"
                >
                  Aç
                </button>
                {isAdmin && (
                  <>
                    <button
                      type="button"
                      onClick={() => setEditing(item)}
                      className="text-xs font-semibold text-slate-600 hover:underline dark:text-slate-300"
                    >
                      Düzenle
                    </button>
                    <span className="ml-auto">
                      <DeleteButton
                        confirmMessage={`"${item.name}" evrakını silmek istediğinize emin misiniz? Dosya da silinir.`}
                        onDelete={() =>
                          deleteOfficeDocument(item).catch((e) =>
                            setError(e instanceof Error ? e.message : "Evrak silinemedi.")
                          )
                        }
                      />
                    </span>
                  </>
                )}
              </div>
            </div>
          ))}
        </div>
      )}

      {editing && <EditOfficeDocument item={editing} onClose={() => setEditing(null)} />}
    </div>
  );
}

function CategorySelect({ value, onChange }: { value: OfficeDocCategory; onChange: (v: OfficeDocCategory) => void }) {
  return (
    <select value={value} onChange={(e) => onChange(e.target.value as OfficeDocCategory)} className={inputCls}>
      {OFFICE_DOC_CATEGORIES.map((c) => (
        <option key={c.value} value={c.value}>
          {c.label}
        </option>
      ))}
    </select>
  );
}

function UploadOfficeDocument() {
  const [name, setName] = useState("");
  const [category, setCategory] = useState<OfficeDocCategory>("VERGI");
  const [expiryDate, setExpiryDate] = useState("");
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  return (
    <section className={`${cardCls} p-6`}>
      <h2 className="text-sm font-semibold text-slate-900 dark:text-white">Ofis Evrakı Ekle</h2>
      <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
        Dosya ofisin korumalı alanında saklanır; tüm ofis üyeleri görür, yalnızca yöneticiler
        ekler ve siler. PDF, görsel, Word, Excel, DWG/DXF ya da ZIP — en fazla 25 MB.
      </p>
      <form
        onSubmit={async (e) => {
          e.preventDefault();
          const form = e.currentTarget;
          const file = new FormData(form).get("file");
          if (!(file instanceof File) || file.size === 0) {
            setMsg({ ok: false, text: "Bir dosya seçin." });
            return;
          }
          setBusy(true);
          setMsg(null);
          try {
            await uploadOfficeDocument(file, {
              name: name.trim() || file.name.replace(/\.[^.]+$/, ""),
              category,
              expiryDate: expiryDate || undefined,
              note,
            });
            form.reset();
            setName("");
            setExpiryDate("");
            setNote("");
            setMsg({ ok: true, text: "Evrak yüklendi." });
          } catch (err) {
            setMsg({ ok: false, text: err instanceof Error ? err.message : "Evrak yüklenemedi." });
          } finally {
            setBusy(false);
          }
        }}
        className="mt-4 grid grid-cols-1 gap-4 md:grid-cols-2"
      >
        <div className="md:col-span-2">
          <label className={labelCls}>Dosya</label>
          <input
            type="file"
            name="file"
            required
            className="block w-full text-sm text-slate-600 file:mr-3 file:rounded-full file:border-0 file:bg-slate-900 file:px-4 file:py-2 file:text-xs file:font-semibold file:text-white hover:file:bg-slate-700 dark:text-slate-300 dark:file:bg-white dark:file:text-slate-900"
          />
        </div>
        <div>
          <label className={labelCls}>Evrak adı</label>
          <input
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="ör. Vergi Levhası 2026"
            className={inputCls}
          />
        </div>
        <div>
          <label className={labelCls}>Tür</label>
          <CategorySelect value={category} onChange={setCategory} />
        </div>
        <div>
          <label className={labelCls}>Geçerlilik tarihi (isteğe bağlı)</label>
          <input type="date" value={expiryDate} onChange={(e) => setExpiryDate(e.target.value)} className={inputCls} />
        </div>
        <div>
          <label className={labelCls}>Not (isteğe bağlı)</label>
          <input
            value={note}
            onChange={(e) => setNote(e.target.value)}
            maxLength={1000}
            placeholder="ör. Belge no, veren kurum"
            className={inputCls}
          />
        </div>
        <div className="flex items-center gap-3 md:col-span-2">
          <button type="submit" disabled={busy} className={`${primaryBtnCls} disabled:opacity-60`}>
            {busy ? "Yükleniyor..." : "Yükle"}
          </button>
          {msg && (
            <p className={`text-sm ${msg.ok ? "text-emerald-600 dark:text-emerald-400" : "text-red-600 dark:text-red-400"}`}>
              {msg.text}
            </p>
          )}
        </div>
      </form>
    </section>
  );
}

function EditOfficeDocument({ item, onClose }: { item: OfficeDocument; onClose: () => void }) {
  const [name, setName] = useState(item.name);
  const [category, setCategory] = useState<OfficeDocCategory>(item.category);
  const [expiryDate, setExpiryDate] = useState(item.expiryDate ?? "");
  const [note, setNote] = useState(item.note ?? "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4" onClick={onClose}>
      <form
        onClick={(e) => e.stopPropagation()}
        onSubmit={async (e) => {
          e.preventDefault();
          setBusy(true);
          setError(null);
          try {
            await updateOfficeDocument(item.id, { name, category, expiryDate: expiryDate || undefined, note });
            onClose();
          } catch (err) {
            setError(err instanceof Error ? err.message : "Evrak kaydedilemedi.");
          } finally {
            setBusy(false);
          }
        }}
        className={`${cardCls} w-full max-w-md space-y-4 p-6`}
      >
        <h2 className="text-sm font-semibold text-slate-900 dark:text-white">Evrakı Düzenle</h2>
        <div>
          <label className={labelCls}>Evrak adı</label>
          <input value={name} onChange={(e) => setName(e.target.value)} required className={inputCls} />
        </div>
        <div>
          <label className={labelCls}>Tür</label>
          <CategorySelect value={category} onChange={setCategory} />
        </div>
        <div>
          <label className={labelCls}>Geçerlilik tarihi</label>
          <input type="date" value={expiryDate} onChange={(e) => setExpiryDate(e.target.value)} className={inputCls} />
        </div>
        <div>
          <label className={labelCls}>Not</label>
          <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={1000} className={inputCls} />
        </div>
        {error && <p className="text-sm text-red-600 dark:text-red-400">{error}</p>}
        <div className="flex justify-end gap-2">
          <button type="button" onClick={onClose} className={secondaryBtnCls}>
            Vazgeç
          </button>
          <button type="submit" disabled={busy} className={`${primaryBtnCls} disabled:opacity-60`}>
            {busy ? "Kaydediliyor..." : "Kaydet"}
          </button>
        </div>
      </form>
    </div>
  );
}
