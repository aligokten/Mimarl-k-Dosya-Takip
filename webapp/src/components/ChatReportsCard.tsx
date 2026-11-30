import { useCallback, useEffect, useState } from "react";
import { collection, collectionGroup, getDocs } from "firebase/firestore";
import { httpsCallable } from "firebase/functions";
import { db, functions } from "../firebase";
import { cardCls } from "../ui";

// Ofis sohbeti şikayetleri (App Store kuralı 1.2). Uygulamadan gelen
// şikayetleri ofis yöneticisi kendi ofisi için, platform yöneticisi tüm
// ofisler için görür ve sonuçlandırır (resolveChatReport).

type ChatReport = {
  id: string;
  officeId: string;
  officeName?: string;
  reason?: string;
  note?: string;
  reporterName?: string;
  reportedName?: string;
  messageText?: string;
  messageFileName?: string;
  messageAt?: string;
  status?: "OPEN" | "RESOLVED";
  action?: string;
  resolvedByName?: string;
  createdAt?: string;
};

const REASON_LABELS: Record<string, string> = {
  UYGUNSUZ: "Uygunsuz içerik",
  TACIZ: "Taciz / zorbalık",
  SPAM: "Spam",
  DIGER: "Diğer",
};

export default function ChatReportsCard({ officeId }: { officeId?: string }) {
  const [reports, setReports] = useState<ChatReport[]>([]);
  const [showResolved, setShowResolved] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    try {
      const snap = officeId
        ? await getDocs(collection(db(), "offices", officeId, "chatReports"))
        : await getDocs(collectionGroup(db(), "chatReports"));
      const list = snap.docs.map((d) => {
        const data = d.data() as Omit<ChatReport, "id">;
        return { ...data, id: d.id, officeId: data.officeId || d.ref.parent.parent?.id || "" };
      });
      list.sort((a, b) => (b.createdAt || "").localeCompare(a.createdAt || ""));
      setReports(list);
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  }, [officeId]);

  useEffect(() => {
    void load();
  }, [load]);

  async function resolve(report: ChatReport, action: "dismiss" | "deleteMessage") {
    if (action === "deleteMessage" && !window.confirm("Mesaj sohbetten silinsin mi?")) return;
    setBusyId(report.id);
    try {
      const call = httpsCallable(functions(), "resolveChatReport");
      await call({ officeId: report.officeId, reportId: report.id, action });
      await load();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusyId(null);
    }
  }

  const open = reports.filter((r) => r.status !== "RESOLVED");
  const visible = showResolved ? reports : open;
  if (officeId && reports.length === 0 && !error) return null;

  return (
    <div className={`${cardCls} p-6`}>
      <div className="flex items-center justify-between gap-3">
        <div>
          <h2 className="text-sm font-bold text-slate-900 dark:text-white">
            Sohbet şikayetleri {open.length > 0 && <span className="text-red-600">({open.length} açık)</span>}
          </h2>
          <p className="mt-1 text-xs text-slate-500 dark:text-slate-400">
            Uygulamadan şikayet edilen sohbet mesajları. 24 saat içinde inceleyin.
          </p>
        </div>
        <div className="flex gap-2 text-xs">
          <label className="flex items-center gap-1 text-slate-500">
            <input type="checkbox" checked={showResolved} onChange={(e) => setShowResolved(e.target.checked)} />
            Sonuçlananlar
          </label>
          <button type="button" onClick={() => void load()} className="rounded-full px-3 py-1 font-semibold text-slate-600 hover:bg-slate-100 dark:text-slate-300 dark:hover:bg-white/10">
            Yenile
          </button>
        </div>
      </div>
      {error && <p className="mt-3 text-sm text-red-600 dark:text-red-400">{error}</p>}
      {visible.length === 0 ? (
        <p className="mt-3 text-sm text-slate-500">Açık şikayet yok.</p>
      ) : (
        <ul className="mt-3 space-y-3">
          {visible.map((r) => (
            <li key={`${r.officeId}/${r.id}`} className="rounded-2xl bg-white/60 p-3 text-sm dark:bg-white/[0.06]">
              <div className="flex flex-wrap items-center gap-x-2 text-xs text-slate-500">
                {!officeId && <span className="font-semibold text-slate-700 dark:text-slate-200">{r.officeName || r.officeId}</span>}
                <span>{REASON_LABELS[r.reason || ""] || r.reason}</span>
                <span>· {r.reporterName} → {r.reportedName}</span>
                <span>· {(r.createdAt || "").slice(0, 16).replace("T", " ")}</span>
              </div>
              <p className="mt-1 whitespace-pre-wrap text-slate-900 dark:text-white">
                {r.messageText || (r.messageFileName ? `Dosya: ${r.messageFileName}` : "(boş mesaj)")}
              </p>
              {r.note && <p className="mt-1 text-xs text-slate-500">Not: {r.note}</p>}
              {r.status === "RESOLVED" ? (
                <p className="mt-2 text-xs text-emerald-600">
                  Sonuçlandı — {r.action === "deleteMessage" ? "mesaj silindi" : "işlem gerekmedi"} ({r.resolvedByName})
                </p>
              ) : (
                <div className="mt-2 flex gap-2">
                  <button type="button" disabled={busyId === r.id} onClick={() => void resolve(r, "deleteMessage")} className="rounded-full bg-red-600 px-3 py-1 text-xs font-semibold text-white disabled:opacity-60">
                    Mesajı sil
                  </button>
                  <button type="button" disabled={busyId === r.id} onClick={() => void resolve(r, "dismiss")} className="rounded-full px-3 py-1 text-xs font-semibold text-slate-600 hover:bg-slate-100 disabled:opacity-60 dark:text-slate-300 dark:hover:bg-white/10">
                    Yoksay
                  </button>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
