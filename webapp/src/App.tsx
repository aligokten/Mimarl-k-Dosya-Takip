import { useState } from "react";
import { Link, Navigate, NavLink, Route, Routes } from "react-router-dom";
import clsx from "clsx";
import { signOutUser, useApp } from "./data";
import { toggleTheme, useTheme } from "./theme";
import { useHeaderFaded } from "./useHeaderFaded";
import NotificationBell from "./components/NotificationBell";
import GlobalSearch from "./components/GlobalSearch";
import ChatWidget from "./components/ChatWidget";
import ArsapayModal from "./components/ArsapayModal";
import RuhsatHesapModal from "./components/RuhsatHesapModal";
import SuDeposuModal from "./components/SuDeposuModal";
import {
  BuildingIcon,
  CalculatorIcon,
  CoinsIcon,
  DropletIcon,
  FileIcon,
  FolderIcon,
  GearIcon,
  GridIcon,
  MoonIcon,
  PaperclipIcon,
  ScaleIcon,
  SunIcon,
  UsersIcon,
} from "./components/icons";
import Dashboard from "./pages/Dashboard";
import Contacts from "./pages/Contacts";
import ContactNew from "./pages/ContactNew";
import ContactDetail from "./pages/ContactDetail";
import Projects from "./pages/Projects";
import ProjectNew from "./pages/ProjectNew";
import ProjectDetail from "./pages/ProjectDetail";
import Settings from "./pages/Settings";
import Templates from "./pages/Templates";
import TemplateEditor from "./pages/TemplateEditor";
import TemplateUpload from "./pages/TemplateUpload";
import TaahhutnameUpload from "./pages/TaahhutnameUpload";
import Profile from "./pages/Profile";
import Team from "./pages/Team";
import Mevzuat from "./pages/Mevzuat";
import OfficeDocuments from "./pages/OfficeDocuments";
import Uzmanlar from "./pages/Uzmanlar";
import PlatformAdmin from "./pages/PlatformAdmin";

const NAV_ITEMS = [
  { to: "/", label: "Panel", end: true, icon: GridIcon },
  { to: "/projeler", label: "Projeler", end: false, icon: FolderIcon },
  { to: "/kisiler", label: "Kişiler", end: false, icon: UsersIcon },
  { to: "/uzmanlar", label: "Uzmanlar", end: false, icon: BuildingIcon },
  { to: "/sablonlar", label: "Şablonlar", end: false, icon: FileIcon },
  { to: "/mevzuat", label: "Mevzuat", end: false, icon: ScaleIcon },
  { to: "/ofis-evraki", label: "Ofis Evrakı", end: false, icon: PaperclipIcon },
  { to: "/ayarlar", label: "Ayarlar", end: false, icon: GearIcon },
];

function daysUntilAccessEnd(value?: string) {
  if (!value) return null;

  const end = new Date(`${value}T23:59:59`);
  if (Number.isNaN(end.getTime())) return null;

  return Math.ceil((end.getTime() - Date.now()) / (24 * 60 * 60 * 1000));
}

function accessWarningForDate(value?: string) {
  const days = daysUntilAccessEnd(value);

  if (days === null || days > 7) return null;

  if (days < 0) {
    return {
      title: "Erişim süreniz doldu",
      text: "Ruhsat360 erişiminizin devam etmesi için platform yöneticisiyle iletişime geçin.",
      danger: true,
    };
  }

  if (days === 0) {
    return {
      title: "Erişim süreniz bugün bitiyor",
      text: "Kesintisiz kullanıma devam etmek için aboneliğinizi bugün yenileyin.",
      danger: true,
    };
  }

  return {
    title: `Erişim sürenizin bitmesine ${days} gün kaldı`,
    text: "Kesintisiz kullanıma devam etmek için abonelik durumunuzu kontrol edin.",
    danger: false,
  };
}

export default function App() {
  const app = useApp();
  const theme = useTheme();
  const { faded: headerFaded, scrolled: headerScrolled } = useHeaderFaded();
  const me = app.me!;
  const [arsapayOpen, setArsapayOpen] = useState(false);
  const [ruhsatHesapOpen, setRuhsatHesapOpen] = useState(false);
  const [suDeposuOpen, setSuDeposuOpen] = useState(false);

  const navItems = app.platformAdmin
    ? [
        ...NAV_ITEMS,
        { to: "/platform", label: "Platform", end: false, icon: BuildingIcon },
      ]
    : NAV_ITEMS;

  const officeAccessUntil = (app.office as { accessUntil?: string } | null)?.accessUntil;
  const accessWarning = accessWarningForDate(officeAccessUntil);

  return (
    <div className="min-h-screen px-2 py-3 sm:px-4 sm:py-6">
      {/* Genişlik sınırı yok: içerik her ekranda (mobil, web, Windows
          uygulaması) pencereyi doldurur. */}
      <div className="glass mx-auto w-full rounded-[2rem]">
        <header
          className={clsx(
            // Tüm sayfalarda kaydırma boyunca üstte kalır. Altından geçen
            // içeriği örtmesi için kendi cam zemini var.
            "app-header no-print sticky top-0 z-40 flex items-center justify-between gap-2 px-5 pb-4 pt-5 transition-opacity duration-300 sm:px-8 sm:pt-6",
            // Tepeye yapışmadan önce kartın yuvarlak üst köşelerini izler;
            // yapışınca köşeler düzleşir ki altındaki içerik köşelerden sızmasın.
            headerScrolled ? "rounded-t-none" : "rounded-t-[2rem]",
            headerFaded ? "opacity-40" : "opacity-100"
          )}
        >
          {/* min-w-0 + truncate şart: uzun ofis adlarında başlık aksi halde
              ekrandan taşıyor, sağdaki düğmeler kartın dışına kayıyordu. */}
          <Link to="/" className="flex min-w-0 items-center gap-2.5">
            <img
              src={`${import.meta.env.BASE_URL}brand/app-icon-512.png`}
              alt="Ruhsat360"
              className="h-10 w-10 shrink-0 rounded-xl shadow-sm"
            />
            <span className="min-w-0 leading-tight">
              <span className="block truncate text-lg font-extrabold tracking-tight text-slate-900 dark:text-white sm:text-xl">
                {app.office?.name ?? (
                  <>
                    Ruhsat<span className="text-orange-500">360</span>
                  </>
                )}
              </span>
              <span className="hidden truncate text-[11px] font-medium text-slate-500 dark:text-slate-400 sm:block">
                Ruhsat360 · mimarlık ofisi
              </span>
            </span>
          </Link>
          {/* Panel geneli arama (Ctrl/⌘+K) — referanstaki gibi üst barın
              ortasında, her sayfada erişilebilir. */}
          <div className="flex min-w-0 flex-1 justify-end px-2 md:justify-center md:px-6">
            <GlobalSearch />
          </div>

          <div className="flex shrink-0 items-center gap-2">
            <NotificationBell />
            <button
              type="button"
              onClick={toggleTheme}
              title={theme === "dark" ? "Açık moda geç" : "Koyu moda geç"}
              className="flex h-9 w-9 items-center justify-center rounded-full border border-slate-200/70 bg-white/60 text-slate-600 backdrop-blur-md transition hover:border-brand-300 hover:text-brand-600 dark:border-white/10 dark:bg-white/[0.07] dark:text-brand-300 dark:hover:border-brand-500/40 dark:hover:text-brand-400"
            >
              {theme === "dark" ? (
                <SunIcon className="h-4.5 w-4.5" />
              ) : (
                <MoonIcon className="h-4.5 w-4.5" />
              )}
            </button>
            <Link
              to="/profil"
              title="Profilim"
              className="flex items-center gap-2 rounded-full border border-slate-200/70 bg-white/60 py-1 pl-1 pr-3 text-xs font-medium text-slate-600 backdrop-blur-md transition hover:border-brand-300 hover:text-slate-900 dark:border-white/10 dark:bg-white/[0.07] dark:text-slate-300 dark:hover:border-brand-500/40 dark:hover:text-white"
            >
              <Avatar member={me} />
              <span className="hidden max-w-[7rem] truncate sm:block">
                {me.displayName}
              </span>
            </Link>
          </div>
        </header>

        {app.platformOfficePreview && (
          <div className="no-print mx-5 mt-4 rounded-2xl border border-blue-200 bg-blue-50 px-4 py-3 text-sm text-blue-800 dark:border-blue-900/60 dark:bg-blue-950/40 dark:text-blue-200 sm:mx-8">
            <div className="font-extrabold">Platform önizleme modu</div>
            <div className="mt-0.5 text-xs opacity-85">
              Bu ofisi platform yöneticisi olarak görüntülüyorsunuz.
            </div>
          </div>
        )}

        {accessWarning && (
          <div
            className={clsx(
              "no-print mx-5 mt-4 rounded-2xl border px-4 py-3 text-sm sm:mx-8",
              accessWarning.danger
                ? "border-red-200 bg-red-50 text-red-800 dark:border-red-900/60 dark:bg-red-950/40 dark:text-red-200"
                : "border-amber-200 bg-amber-50 text-amber-800 dark:border-amber-900/60 dark:bg-amber-950/40 dark:text-amber-200"
            )}
          >
            <div className="font-extrabold">{accessWarning.title}</div>
            <div className="mt-0.5 text-xs opacity-85">{accessWarning.text}</div>
          </div>
        )}

        {/* Mobil gezinme */}
        <nav className="no-print mt-4 flex gap-1 overflow-x-auto px-4 md:hidden">
          {navItems.map((item) => (
            <NavLink
              key={item.to}
              to={item.to}
              end={item.end}
              className={({ isActive }) =>
                clsx(
                  "whitespace-nowrap rounded-full border px-3.5 py-1.5 text-sm font-medium backdrop-blur-md transition",
                  isActive
                    ? "border-brand-500/60 bg-brand-500 text-white shadow-[0_6px_18px_-6px_rgba(255,109,41,0.9)]"
                    : "border-slate-200/70 bg-white/60 text-slate-600 dark:border-white/10 dark:bg-white/[0.07] dark:text-slate-300"
                )
              }
            >
              {item.label}
            </NavLink>
          ))}
          <button
            type="button"
            onClick={() => setArsapayOpen(true)}
            className="neon flex items-center gap-1.5 whitespace-nowrap rounded-full bg-white/50 px-3.5 py-1.5 text-sm font-medium backdrop-blur-md dark:bg-white/[0.06]"
          >
            <CoinsIcon className="h-4 w-4" />
            Arsapay
          </button>
          <button
            type="button"
            onClick={() => setRuhsatHesapOpen(true)}
            className="neon flex items-center gap-1.5 whitespace-nowrap rounded-full bg-white/50 px-3.5 py-1.5 text-sm font-medium backdrop-blur-md dark:bg-white/[0.06]"
          >
            <CalculatorIcon className="h-4 w-4" />
            Ruhsat Hesap
          </button>
          <button
            type="button"
            onClick={() => setSuDeposuOpen(true)}
            className="neon flex items-center gap-1.5 whitespace-nowrap rounded-full bg-white/50 px-3.5 py-1.5 text-sm font-medium backdrop-blur-md dark:bg-white/[0.06]"
          >
            <DropletIcon className="h-4 w-4" />
            Su Deposu
          </button>
        </nav>

        <div className="flex gap-3 px-3 pb-8 pt-5 sm:px-5 md:gap-6 md:pl-4">
          <aside className="no-print hidden w-20 shrink-0 flex-col items-center gap-3 pt-2 md:flex">
            {navItems.map((item) => {
              const Icon = item.icon;
              return (
                <NavLink
                  key={item.to}
                  to={item.to}
                  end={item.end}
                  title={item.label}
                  className="group flex flex-col items-center gap-1"
                >
                  {({ isActive }) => (
                    <>
                      <span
                        className={clsx(
                          "flex h-12 w-12 items-center justify-center rounded-full border backdrop-blur-md transition",
                          isActive
                            ? "border-brand-500/60 bg-brand-500 text-white shadow-[0_8px_22px_-8px_rgba(255,109,41,1)]"
                            : "border-slate-200/70 bg-white/60 text-slate-500 group-hover:border-brand-300 group-hover:text-brand-600 dark:border-white/10 dark:bg-white/[0.07] dark:text-slate-400 dark:group-hover:border-brand-500/40 dark:group-hover:text-brand-300"
                        )}
                      >
                        <Icon className="h-5 w-5" />
                      </span>
                      <span
                        className={clsx(
                          "max-w-[4.5rem] truncate text-center text-[10px] font-medium transition",
                          isActive
                            ? "text-brand-600 dark:text-brand-400"
                            : "text-slate-500 dark:text-slate-400"
                        )}
                      >
                        {item.label}
                      </span>
                    </>
                  )}
                </NavLink>
              );
            })}
            <button
              type="button"
              onClick={() => setArsapayOpen(true)}
              title="Arsapay"
              className="group flex flex-col items-center gap-1"
            >
              <span className="neon flex h-12 w-12 items-center justify-center rounded-full bg-white/50 backdrop-blur-md transition group-hover:brightness-110 dark:bg-white/[0.06]">
                <CoinsIcon className="h-5 w-5" />
              </span>
              <span className="max-w-[4.5rem] truncate text-center text-[10px] font-medium text-slate-500 dark:text-slate-400">
                Arsapay
              </span>
            </button>
            <button
              type="button"
              onClick={() => setRuhsatHesapOpen(true)}
              title="Ruhsat Hesap Paneli"
              className="group flex flex-col items-center gap-1"
            >
              <span className="neon flex h-12 w-12 items-center justify-center rounded-full bg-white/50 backdrop-blur-md transition group-hover:brightness-110 dark:bg-white/[0.06]">
                <CalculatorIcon className="h-5 w-5" />
              </span>
              <span className="max-w-[4.5rem] truncate text-center text-[10px] font-medium text-slate-500 dark:text-slate-400">
                Ruhsat Hesap
              </span>
            </button>
            <button
              type="button"
              onClick={() => setSuDeposuOpen(true)}
              title="Su Deposu Hesapları"
              className="group flex flex-col items-center gap-1"
            >
              <span className="neon flex h-12 w-12 items-center justify-center rounded-full bg-white/50 backdrop-blur-md transition group-hover:brightness-110 dark:bg-white/[0.06]">
                <DropletIcon className="h-5 w-5" />
              </span>
              <span className="max-w-[4.5rem] truncate text-center text-[10px] font-medium text-slate-500 dark:text-slate-400">
                Su Deposu
              </span>
            </button>
            <button
              onClick={() => signOutUser()}
              title="Çıkış Yap"
              className="mt-1 flex h-12 w-12 items-center justify-center rounded-full border border-slate-200/70 bg-white/60 text-slate-400 backdrop-blur-md transition hover:border-red-300 hover:text-red-500 dark:border-white/10 dark:bg-white/[0.07] dark:text-slate-500 dark:hover:border-red-500/40 dark:hover:text-red-400"
            >
              <svg
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.8"
                strokeLinecap="round"
                strokeLinejoin="round"
                className="h-5 w-5"
              >
                <path d="M15 12H4M10 7l-5 5 5 5M14 4h4a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-4" />
              </svg>
            </button>
          </aside>

          <main className="min-w-0 flex-1">
            <Routes>
              <Route path="/" element={<Dashboard />} />
              <Route path="/projeler" element={<Projects />} />
              <Route path="/projeler/yeni" element={<ProjectNew />} />
              <Route path="/projeler/:id" element={<ProjectDetail />} />
              <Route path="/kisiler" element={<Contacts />} />
              <Route path="/kisiler/yeni" element={<ContactNew />} />
              <Route path="/kisiler/:id" element={<ContactDetail />} />
              <Route path="/uzmanlar" element={<Uzmanlar />} />
              <Route path="/sablonlar" element={<Templates />} />
              <Route path="/sablonlar/yukle" element={<TemplateUpload />} />
              <Route
                path="/sablonlar/taahhutname-yukle"
                element={<TaahhutnameUpload />}
              />
              <Route path="/sablonlar/:id" element={<TemplateEditor />} />
              <Route path="/mevzuat" element={<Mevzuat />} />
              <Route path="/ofis-evraki" element={<OfficeDocuments />} />
              <Route path="/profil" element={<Profile />} />
              <Route path="/ekip" element={<Team />} />
              <Route path="/ayarlar" element={<Settings />} />
              <Route path="/platform" element={<PlatformAdmin />} />
              <Route path="*" element={<Navigate to="/" replace />} />
            </Routes>
          </main>
        </div>
      </div>
      <ChatWidget />
      {arsapayOpen && <ArsapayModal onClose={() => setArsapayOpen(false)} />}
      {ruhsatHesapOpen && (
        <RuhsatHesapModal onClose={() => setRuhsatHesapOpen(false)} />
      )}
      {suDeposuOpen && <SuDeposuModal onClose={() => setSuDeposuOpen(false)} />}
    </div>
  );
}

export function Avatar({
  member,
}: {
  member: { displayName: string; photoURL?: string };
}) {
  if (member.photoURL) {
    return (
      <img
        src={member.photoURL}
        alt=""
        className="h-7 w-7 rounded-full object-cover"
      />
    );
  }
  const initial = member.displayName?.trim()?.[0]?.toUpperCase() ?? "?";
  return (
    <span className="flex h-7 w-7 items-center justify-center rounded-full bg-gradient-to-br from-slate-500 to-slate-700 text-[11px] font-bold text-white">
      {initial}
    </span>
  );
}
