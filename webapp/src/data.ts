import { useSyncExternalStore } from "react";
import {
  signInWithPopup,
  linkWithPopup,
  signInWithEmailAndPassword,
  createUserWithEmailAndPassword,
  updatePassword,
  deleteUser,
  signOut as fbSignOut,
  onAuthStateChanged,
  type User as FbUser,
} from "firebase/auth";
import {
  collection,
  collectionGroup,
  doc,
  getDoc,
  getDocs,
  onSnapshot,
  query,
  where,
  limit,
  setDoc,
  updateDoc,
  deleteDoc,
  addDoc,
  orderBy,
  writeBatch,
  serverTimestamp,
  deleteField,
  type Unsubscribe,
} from "firebase/firestore";
import {
  ref as storageRef,
  uploadBytes,
  getDownloadURL,
  deleteObject,
} from "firebase/storage";
import { httpsCallable } from "firebase/functions";
import { auth, db, functions, storage, googleProvider, appleProvider } from "./firebase";
import {
  applySharedDriveClientId,
  deleteDriveFile,
  downloadDriveFile,
  driveFileIdFromUrl,
  revokeDrivePublicLink,
} from "./drive";
import { playNotificationChime } from "./notifySound";
import { sanitizeTemplateHtml } from "./sanitizeHtml";
import type {
  Activity,
  ActivityType,
  AppNotification,
  ChatMessage,
  Contact,
  CustomTemplate,
  DocumentKind,
  Invite,
  LeaveKind,
  LeaveRequest,
  LeaveStatus,
  Member,
  MemberRole,
  MevzuatDoc,
  MevzuatKind,
  Office,
  PlatformLeadNotice,
  PlatformMessage,
  Professional,
  Project,
  PublicShare,
  ServiceType,
  TodoNote,
} from "./types";
import { DEFAULT_ANNUAL_LEAVE_DAYS, MAX_MEMBERS } from "./types";

// crypto.randomUUID() nispeten yeni bir API'dir (eski Safari/WebView'da ve
// bazı tarayıcılarda bulunmaz); bulunmadığında sessizce hata fırlatıp her
// "Kaydet" işlemini (proje, kişi, hizmet türü, not, vb.) çökertiyordu. Önce
// çok daha geniş desteklenen crypto.getRandomValues ile RFC4122 v4 üretimine,
// o da yoksa Math.random tabanlı üretime düşülür.
export function uid(): string {
  if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
    return crypto.randomUUID();
  }
  if (typeof crypto !== "undefined" && typeof crypto.getRandomValues === "function") {
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
  }
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === "x" ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}
export function now(): string {
  return new Date().toISOString();
}

// ---- Durum ----

export interface AppState {
  authReady: boolean;
  user: FbUser | null;
  office: Office | null;
  officeChecked: boolean;
  me: Member | null;
  platformAdmin: boolean;
  platformOfficePreview: boolean;
  members: Member[];
  invites: Invite[];
  contacts: Contact[];
  serviceTypes: ServiceType[];
  docTemplates: CustomTemplate[];
  projects: Project[];
  notifications: AppNotification[];
  activityFeed: Activity[];
  professionals: Professional[];
  mevzuat: MevzuatDoc[];
  chat: ChatMessage[];
  leaveRequests: LeaveRequest[];
  platformMessages: PlatformMessage[];
  platformLeads: PlatformLeadNotice[];
  todos: TodoNote[];
}

let state: AppState = {
  authReady: false,
  user: null,
  office: null,
  officeChecked: false,
  me: null,
  platformAdmin: false,
  platformOfficePreview: false,
  members: [],
  invites: [],
  contacts: [],
  serviceTypes: [],
  docTemplates: [],
  projects: [],
  notifications: [],
  activityFeed: [],
  professionals: [],
  mevzuat: [],
  chat: [],
  leaveRequests: [],
  platformMessages: [],
  platformLeads: [],
  todos: [],
};

const listeners = new Set<() => void>();
function emit() {
  listeners.forEach((l) => l());
}
function set(patch: Partial<AppState>) {
  state = { ...state, ...patch };
  emit();
}

export function useApp(): AppState {
  return useSyncExternalStore(
    (fn) => {
      listeners.add(fn);
      return () => {
        listeners.delete(fn);
      };
    },
    () => state
  );
}

// ---- Auth + realtime abonelikleri ----

let dataUnsubs: Unsubscribe[] = [];

function clearDataSubs() {
  dataUnsubs.forEach((u) => u());
  dataUnsubs = [];
}

function stripId<T>(d: { id: string; data: () => unknown }): T {
  return { id: d.id, ...(d.data() as object) } as T;
}

// Ofis genelinde paylaşılan Drive ayarını ilgili modüle yansıtır.
function applyOfficeSharedConfig(office: Office | null) {
  applySharedDriveClientId(office?.driveClientId);
}

function requestedPlatformOfficeId(): string | undefined {
  try {
    const params = new URLSearchParams(window.location.search);
    return params.get("platformOfficeId") || undefined;
  } catch {
    return undefined;
  }
}

function platformPreviewMember(fbUser: FbUser): Member {
  return {
    uid: fbUser.uid,
    email: fbUser.email || "platform@ruhsat360.com",
    displayName: fbUser.displayName || "Platform Yönetici",
    photoURL: fbUser.photoURL || undefined,
    role: "ADMIN",
    title: "Platform Önizleme",
    createdAt: now(),
  };
}

async function findOfficeMembershipForUser(fbUser: FbUser): Promise<{
  officeId: string;
  member: Member;
} | null> {
  try {
    const uidSnap = await getDocs(
      query(
        collectionGroup(db(), "members"),
        where("uid", "==", fbUser.uid),
        limit(1)
      )
    );

    const uidDoc = uidSnap.docs[0];

    if (uidDoc) {
      const officeId = uidDoc.ref.parent.parent?.id;

      if (officeId) {
        return {
          officeId,
          member: uidDoc.data() as Member,
        };
      }
    }
  } catch {
    // Eski kayıtlarda uid alanı yoksa e-posta ile tekrar deneyeceğiz.
  }

  const email = fbUser.email?.trim().toLowerCase();

  if (!email) {
    return null;
  }

  try {
    const emailSnap = await getDocs(
      query(
        collectionGroup(db(), "members"),
        where("email", "==", email),
        limit(1)
      )
    );

    const emailDoc = emailSnap.docs[0];

    if (emailDoc) {
      const officeId = emailDoc.ref.parent.parent?.id;

      if (officeId) {
        return {
          officeId,
          member: {
            ...(emailDoc.data() as Member),
            uid: fbUser.uid,
            email,
          },
        };
      }
    }
  } catch {
    return null;
  }

  return null;
}

async function ensureUserOfficeIndex(
  fbUser: FbUser,
  officeId: string,
  member: Member
) {
  await setDoc(
    doc(db(), "userOfficeIndex", fbUser.uid),
    {
      uid: fbUser.uid,
      email: fbUser.email || member.email,
      primaryOfficeId: officeId,
      officeIds: [officeId],
      offices: {
        [officeId]: {
          officeId,
          role: member.role || "EMPLOYEE",
          status: "ACTIVE",
        },
      },
      createdAt: member.createdAt || now(),
      updatedAt: now(),
    },
    { merge: true }
  );
}

async function findEmployeeInviteForUser(
  fbUser: FbUser
): Promise<EmployeeInviteIndex | null> {
  const email = fbUser.email?.trim().toLowerCase();

  if (!email) {
    return null;
  }

  try {
    const directSnap = await getDoc(doc(db(), "employeeInvites", email));

    if (directSnap.exists()) {
      const invite = directSnap.data() as EmployeeInviteIndex;

      if (invite.officeId) {
        return {
          ...invite,
          email,
          officeId: invite.officeId,
        };
      }
    }
  } catch {
    // Eski davetlerde employeeInvites olmayabilir; ofis içi davetlerde arayacağız.
  }

  try {
    const inviteSnap = await getDocs(
      query(
        collectionGroup(db(), "invites"),
        where("email", "==", email),
        limit(1)
      )
    );

    const inviteDoc = inviteSnap.docs[0];

    if (!inviteDoc) {
      return null;
    }

    const invite = inviteDoc.data() as Invite & { officeId?: string };
    const officeId = invite.officeId || inviteDoc.ref.parent.parent?.id;

    if (!officeId) {
      return null;
    }

    return {
      ...invite,
      email,
      officeId,
    } as EmployeeInviteIndex;
  } catch {
    return null;
  }
}

async function acceptEmployeeInviteForUser(
  fbUser: FbUser
): Promise<{
  officeId: string;
  member: Member;
} | null> {
  const email = fbUser.email?.trim().toLowerCase();

  if (!email) {
    return null;
  }

  const invite = await findEmployeeInviteForUser(fbUser);

  if (!invite?.officeId) {
    return null;
  }

  const officeId = invite.officeId;

  const member: Member = {
    uid: fbUser.uid,
    email,
    displayName:
      fbUser.displayName ||
      invite.displayName?.trim() ||
      email.split("@")[0],
    photoURL: fbUser.photoURL || undefined,
    role: invite.role || "EMPLOYEE",
    mustChangePassword: false,
    createdAt: invite.createdAt || now(),
  };

  await setDoc(
    doc(db(), "offices", officeId, "members", fbUser.uid),
    stripUndefined(member),
    { merge: true }
  );

  await ensureUserOfficeIndex(fbUser, officeId, member);

  await deleteDoc(doc(db(), "offices", officeId, "invites", email)).catch(
    () => {}
  );
  await deleteDoc(doc(db(), "employeeInvites", email)).catch(() => {});

  return {
    officeId,
    member,
  };
}

export function currentOfficeId(): string | null {
  const office = state.office as (Office & { id?: string; officeId?: string }) | null;
  return office?.officeId || office?.id || null;
}

function currentOfficeMemberLimit(): number {
  const value = Number((state.office as { maxMembers?: number } | null)?.maxMembers);

  if (Number.isFinite(value) && value > 0) {
    return value;
  }

  return MAX_MEMBERS;
}

function currentOfficeDisplayName(): string {
  return (state.office as { name?: string } | null)?.name || "Ruhsat360 Ofisi";
}

function officeCollection(name: string) {
  const officeId = currentOfficeId();
  return officeId
    ? collection(db(), "offices", officeId, name)
    : collection(db(), name);
}

function officeDoc(name: string, id: string) {
  const officeId = currentOfficeId();
  return officeId
    ? doc(db(), "offices", officeId, name, id)
    : doc(db(), name, id);
}

function currentOfficeRef() {
  const officeId = currentOfficeId();
  if (!officeId) throw new Error("Ofis bulunamadı.");
  return doc(db(), "offices", officeId);
}

function projectActivitiesCollection(projectId: string) {
  const officeId = currentOfficeId();
  return officeId
    ? collection(db(), "offices", officeId, "projects", projectId, "activities")
    : collection(db(), "projects", projectId, "activities");
}

async function startForMember(fbUser: FbUser, requestedOfficeId?: string) {
  clearDataSubs();

  if (state.platformAdmin) {
    dataUnsubs.push(
      onSnapshot(
        collection(db(), "platformMessages"),
        (snap) => {
          const list = snap.docs
            .map((d) => stripId<PlatformMessage>(d))
            .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
          set({ platformMessages: list });
        },
        () => set({ platformMessages: [] })
      )
    );

    // Platform sitesinden gelen yeni web başvuruları (leads): bildirim
    // çanına düşer. İlk anlık görüntüdeki (sayfa yüklenirken zaten var olan)
    // kayıtlar için ses çalınmaz — yalnızca oturum açıkken sonradan gelen
    // gerçekten yeni başvurularda "docChanges" ile sesli uyarı tetiklenir.
    let leadsLoaded = false;
    dataUnsubs.push(
      onSnapshot(
        collection(db(), "platformLeads"),
        (snap) => {
          if (leadsLoaded) {
            const hasNew = snap.docChanges().some((c) => c.type === "added");
            if (hasNew) playNotificationChime();
          }
          leadsLoaded = true;
          const list = snap.docs
            .map((d) => stripId<PlatformLeadNotice>(d))
            .sort((a, b) => (b.createdAt || "").localeCompare(a.createdAt || ""));
          set({ platformLeads: list });
        },
        () => set({ platformLeads: [] })
      )
    );
  }

  let officeId = requestedOfficeId;

  if (!officeId) {
    const indexSnap = await getDoc(doc(db(), "userOfficeIndex", fbUser.uid));
    officeId = indexSnap.exists()
      ? ((indexSnap.data()?.primaryOfficeId as string | undefined) || undefined)
      : undefined;
  }

  // SaaS ofis yolu yoksa eski tek-ofis yapısına geri düş.
  if (!officeId) {
    const officeRef = doc(db(), "office", "main");
    const meRef = doc(db(), "members", fbUser.uid);

    dataUnsubs.push(
      onSnapshot(officeRef, (snap) => {
        const office = snap.exists() ? (snap.data() as Office) : null;
        applyOfficeSharedConfig(office);
        set({ office, officeChecked: true });
      })
    );

    dataUnsubs.push(
      onSnapshot(meRef, (snap) => {
        set({ me: snap.exists() ? (snap.data() as Member) : null });
      })
    );

    dataUnsubs.push(
      onSnapshot(collection(db(), "members"), (snap) => {
        set({ members: snap.docs.map((d) => d.data() as Member) });
      })
    );

    dataUnsubs.push(
      onSnapshot(
        collection(db(), "invites"),
        (snap) => set({ invites: snap.docs.map((d) => d.data() as Invite) }),
        () => set({ invites: [] })
      )
    );

    dataUnsubs.push(
      onSnapshot(collection(db(), "contacts"), (snap) => {
        set({ contacts: snap.docs.map((d) => stripId<Contact>(d)) });
      })
    );

    dataUnsubs.push(
      onSnapshot(collection(db(), "serviceTypes"), (snap) => {
        set({ serviceTypes: snap.docs.map((d) => stripId<ServiceType>(d)) });
      })
    );

    dataUnsubs.push(
      onSnapshot(collection(db(), "docTemplates"), (snap) => {
        set({ docTemplates: snap.docs.map((d) => stripId<CustomTemplate>(d)) });
      })
    );

    dataUnsubs.push(
      onSnapshot(collection(db(), "projects"), (snap) => {
        set({ projects: snap.docs.map((d) => stripId<Project>(d)) });
      })
    );

    dataUnsubs.push(
      onSnapshot(
        query(collection(db(), "notifications"), where("forUid", "==", fbUser.uid)),
        (snap) => {
          const list = snap.docs
            .map((d) => stripId<AppNotification>(d))
            .sort((a, b) => b.at.localeCompare(a.at));
          set({ notifications: list });
        }
      )
    );

    dataUnsubs.push(
      onSnapshot(
        query(officeCollection("activity"), orderBy("at", "desc"), limit(30)),
        (snap) => set({ activityFeed: snap.docs.map((d) => stripId<Activity>(d)) }),
        () => set({ activityFeed: [] })
      )
    );

    dataUnsubs.push(
      onSnapshot(collection(db(), "professionals"), (snap) => {
        set({ professionals: snap.docs.map((d) => stripId<Professional>(d)) });
      })
    );

    dataUnsubs.push(
      onSnapshot(collection(db(), "mevzuat"), (snap) => {
        set({ mevzuat: snap.docs.map((d) => stripId<MevzuatDoc>(d)) });
      })
    );

    dataUnsubs.push(
      onSnapshot(
        query(collection(db(), "chat"), orderBy("at", "desc"), limit(100)),
        (snap) => {
          const list = snap.docs
            .map((d) => stripId<ChatMessage>(d))
            .sort((a, b) => a.at.localeCompare(b.at));
          set({ chat: list });
        },
        () => set({ chat: [] })
      )
    );

    dataUnsubs.push(
      onSnapshot(
        collection(db(), "leaveRequests"),
        (snap) => {
          const list = snap.docs
            .map((d) => stripId<LeaveRequest>(d))
            .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
          set({ leaveRequests: list });
        },
        () => set({ leaveRequests: [] })
      )
    );

    dataUnsubs.push(
      onSnapshot(
        query(collection(db(), "todos"), where("uid", "==", fbUser.uid)),
        (snap) => {
          const list = snap.docs
            .map((d) => stripId<TodoNote>(d))
            .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
          set({ todos: list });
        },
        () => set({ todos: [] })
      )
    );

    return;
  }

  const officeRef = doc(db(), "offices", officeId);
  const meRef = doc(db(), "offices", officeId, "members", fbUser.uid);

  dataUnsubs.push(
    onSnapshot(officeRef, (snap) => {
      const office = snap.exists()
        ? ({ id: snap.id, officeId, ...(snap.data() as object) } as Office)
        : null;

      applyOfficeSharedConfig(office);
      set({ office, officeChecked: true });
    })
  );

  dataUnsubs.push(
    onSnapshot(meRef, (snap) => {
      const fallbackMember =
        state.platformAdmin && state.platformOfficePreview
          ? platformPreviewMember(fbUser)
          : null;

      set({ me: snap.exists() ? (snap.data() as Member) : fallbackMember });
    })
  );

  dataUnsubs.push(
    onSnapshot(collection(db(), "offices", officeId, "members"), (snap) => {
      set({ members: snap.docs.map((d) => d.data() as Member) });
    })
  );

  dataUnsubs.push(
    onSnapshot(
      collection(db(), "offices", officeId, "invites"),
      (snap) => set({ invites: snap.docs.map((d) => d.data() as Invite) }),
      () => set({ invites: [] })
    )
  );

  dataUnsubs.push(
    onSnapshot(collection(db(), "offices", officeId, "contacts"), (snap) => {
      set({ contacts: snap.docs.map((d) => stripId<Contact>(d)) });
    })
  );

  dataUnsubs.push(
    onSnapshot(collection(db(), "offices", officeId, "serviceTypes"), (snap) => {
      set({ serviceTypes: snap.docs.map((d) => stripId<ServiceType>(d)) });
    })
  );

  dataUnsubs.push(
    onSnapshot(collection(db(), "offices", officeId, "docTemplates"), (snap) => {
      set({ docTemplates: snap.docs.map((d) => stripId<CustomTemplate>(d)) });
    })
  );

  dataUnsubs.push(
    onSnapshot(collection(db(), "offices", officeId, "projects"), (snap) => {
      set({ projects: snap.docs.map((d) => stripId<Project>(d)) });
    })
  );

  dataUnsubs.push(
    onSnapshot(
      query(
        collection(db(), "offices", officeId, "notifications"),
        where("forUid", "==", fbUser.uid)
      ),
      (snap) => {
        const list = snap.docs
          .map((d) => stripId<AppNotification>(d))
          .sort((a, b) => b.at.localeCompare(a.at));
        set({ notifications: list });
      },
      () => set({ notifications: [] })
    )
  );

  dataUnsubs.push(
    onSnapshot(
      query(
        collection(db(), "offices", officeId, "activity"),
        orderBy("at", "desc"),
        limit(30)
      ),
      (snap) => set({ activityFeed: snap.docs.map((d) => stripId<Activity>(d)) }),
      () => set({ activityFeed: [] })
    )
  );

  dataUnsubs.push(
    onSnapshot(collection(db(), "offices", officeId, "professionals"), (snap) => {
      set({ professionals: snap.docs.map((d) => stripId<Professional>(d)) });
    })
  );

  dataUnsubs.push(
    onSnapshot(collection(db(), "offices", officeId, "mevzuat"), (snap) => {
      set({ mevzuat: snap.docs.map((d) => stripId<MevzuatDoc>(d)) });
    })
  );

  dataUnsubs.push(
    onSnapshot(
      query(collection(db(), "offices", officeId, "chat"), orderBy("at", "desc"), limit(100)),
      (snap) => {
        const list = snap.docs
          .map((d) => stripId<ChatMessage>(d))
          .sort((a, b) => a.at.localeCompare(b.at));
        set({ chat: list });
      },
      () => set({ chat: [] })
    )
  );

  // İzin talepleri (rapor teşhisi gibi sağlık verisi içerebilir): yönetici
  // tüm talepleri, diğer üyeler yalnızca kendi taleplerini görür. Rol
  // değişince abonelik yeniden kurulur.
  let leaveUnsub: Unsubscribe | null = null;
  let leaveScope: "all" | "own" | null = null;
  const subscribeLeave = (scope: "all" | "own") => {
    if (leaveScope === scope) return;
    leaveUnsub?.();
    leaveScope = scope;
    const base = collection(db(), "offices", officeId, "leaveRequests");
    leaveUnsub = onSnapshot(
      scope === "all" ? base : query(base, where("memberUid", "==", fbUser.uid)),
      (snap) => {
        const list = snap.docs
          .map((d) => stripId<LeaveRequest>(d))
          .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
        set({ leaveRequests: list });
      },
      () => set({ leaveRequests: [] })
    );
  };
  dataUnsubs.push(() => leaveUnsub?.());
  dataUnsubs.push(
    onSnapshot(meRef, (snap) => {
      const role = snap.exists() ? (snap.data() as Member).role : null;
      subscribeLeave(role === "ADMIN" || state.platformAdmin ? "all" : "own");
    })
  );

  dataUnsubs.push(
    onSnapshot(
      query(
        collection(db(), "offices", officeId, "todos"),
        where("uid", "==", fbUser.uid)
      ),
      (snap) => {
        const list = snap.docs
          .map((d) => stripId<TodoNote>(d))
          .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
        set({ todos: list });
      },
      () => set({ todos: [] })
    )
  );
}


// E-posta/şifreyle ilk girişte hesap oluşturulduğu anda oturum dinleyicisi
// tetiklenir; üyelik ise ardından Cloud Function'da (acceptPasswordInvite)
// oluşturulur. Dinleyici bu kapı açılana kadar bekler; aksi halde üyelik
// oluşmadan "ofis yok" sonucuna varıp yanlış ekranı gösterir.
let inviteAcceptanceGate: Promise<void> | null = null;

export function initAuth() {
  onAuthStateChanged(auth(), async (fbUser) => {
    if (!fbUser) {
      clearDataSubs();
      applyOfficeSharedConfig(null);
      set({
        authReady: true,
        user: null,
        office: null,
        officeChecked: false,
        me: null,
        platformAdmin: false,
        platformOfficePreview: false,
        members: [],
        invites: [],
        contacts: [],
        serviceTypes: [],
        docTemplates: [],
        projects: [],
        notifications: [],
        activityFeed: [],
        professionals: [],
        mevzuat: [],
        chat: [],
        leaveRequests: [],
        platformMessages: [],
        platformLeads: [],
        todos: [],
      });
      return;
    }

    if (inviteAcceptanceGate) {
      await inviteAcceptanceGate;
      // Davet reddedildiyse hesap silinmiş ve oturum kapanmış olabilir.
      if (auth().currentUser?.uid !== fbUser.uid) return;
    }

    try {
      const platformAdminSnap = await getDoc(doc(db(), "platformAdmins", fbUser.uid));
      const platformAdmin =
        platformAdminSnap.exists() &&
        platformAdminSnap.data()?.active === true;

      const previewOfficeId = platformAdmin ? requestedPlatformOfficeId() : undefined;

      if (previewOfficeId) {
        const officeRef = doc(db(), "offices", previewOfficeId);
        const officeSnap = await getDoc(officeRef);

        const office = officeSnap.exists()
          ? ({ id: officeSnap.id, officeId: previewOfficeId, ...(officeSnap.data() as object) } as Office)
          : null;

        const me = platformPreviewMember(fbUser);

        applyOfficeSharedConfig(office);

        set({
          user: fbUser,
          authReady: true,
          office,
          officeChecked: true,
          me,
          platformAdmin,
          platformOfficePreview: true,
        });

        if (office) {
          startForMember(fbUser, previewOfficeId);
        }

        return;
      }

      const indexSnap = await getDoc(doc(db(), "userOfficeIndex", fbUser.uid));

      if (indexSnap.exists()) {
        const officeId = indexSnap.data()?.primaryOfficeId as string | undefined;

        if (officeId) {
          const officeRef = doc(db(), "offices", officeId);
          const meRef = doc(db(), "offices", officeId, "members", fbUser.uid);

          const [officeSnap, meSnap] = await Promise.all([
            getDoc(officeRef),
            getDoc(meRef),
          ]);

          const office = officeSnap.exists()
            ? ({ id: officeSnap.id, officeId, ...(officeSnap.data() as object) } as Office)
            : null;

          const me = meSnap.exists() ? (meSnap.data() as Member) : null;

          if (office && me) {
            applyOfficeSharedConfig(office);

            set({
              user: fbUser,
              authReady: true,
              office,
              officeChecked: true,
              me,
              platformAdmin,
              platformOfficePreview: false,
            });

            startForMember(fbUser, officeId);
            return;
          }

          // userOfficeIndex var ama ofis üyelik kaydı yoksa burada durma.
          // Bekleyen çalışan daveti veya collectionGroup üzerinden üyelik kurtarma akışına devam et.
        }
      }

      const acceptedEmployeeInvite = await acceptEmployeeInviteForUser(fbUser);

      if (acceptedEmployeeInvite) {
        const { officeId, member } = acceptedEmployeeInvite;

        const officeRef = doc(db(), "offices", officeId);
        const officeSnap = await getDoc(officeRef);

        const office = officeSnap.exists()
          ? ({ id: officeSnap.id, officeId, ...(officeSnap.data() as object) } as Office)
          : null;

        applyOfficeSharedConfig(office);

        set({
          user: fbUser,
          authReady: true,
          office,
          officeChecked: true,
          me: member,
          platformAdmin,
          platformOfficePreview: false,
        });

        if (office) {
          startForMember(fbUser, officeId);
        }

        return;
      }

      const recoveredMembership = await findOfficeMembershipForUser(fbUser);

      if (recoveredMembership) {
        const { officeId, member } = recoveredMembership;

        await ensureUserOfficeIndex(fbUser, officeId, member);

        const officeRef = doc(db(), "offices", officeId);
        const meRef = doc(db(), "offices", officeId, "members", fbUser.uid);

        const [officeSnap, meSnap] = await Promise.all([
          getDoc(officeRef),
          getDoc(meRef),
        ]);

        const office = officeSnap.exists()
          ? ({ id: officeSnap.id, officeId, ...(officeSnap.data() as object) } as Office)
          : null;

        const me = meSnap.exists() ? (meSnap.data() as Member) : member;

        applyOfficeSharedConfig(office);

        set({
          user: fbUser,
          authReady: true,
          office,
          officeChecked: true,
          me,
          platformAdmin,
          platformOfficePreview: false,
        });

        if (office && me) {
          startForMember(fbUser, officeId);
        }

        return;
      }

      // Eski tek-ofis veri yapısı için geri uyumluluk.
      const officeSnap = await getDoc(doc(db(), "office", "main"));
      const office = officeSnap.exists() ? (officeSnap.data() as Office) : null;

      applyOfficeSharedConfig(office);

      set({
        user: fbUser,
        authReady: true,
        office,
        officeChecked: true,
        platformAdmin,
      });

      const meSnap = await getDoc(doc(db(), "members", fbUser.uid));

      if (meSnap.exists()) {
        set({ me: meSnap.data() as Member });
        startForMember(fbUser);
      } else {
        set({ me: null });
      }
    } catch (error) {
      console.error("Auth initialization failed:", error);

      set({
        user: fbUser,
        authReady: true,
        office: null,
        officeChecked: true,
        me: null,
        platformAdmin: false,
      });
    }
  });
}


export async function signInWithGoogle() {
  await signInWithPopup(auth(), googleProvider);
}

function appleAuthMessage(e: unknown): string {
  const code = (e as { code?: string } | null)?.code ?? "";
  const message = (e as { message?: string } | null)?.message ?? "";
  if (code === "auth/account-exists-with-different-credential" || code === "auth/email-already-in-use") {
    return "Bu e-posta adresiyle zaten bir Ruhsat360 hesabınız var. Önce Google veya şifrenizle giriş yapın, ardından Profilim sayfasından Apple hesabınızı bağlayın.";
  }
  if (code === "auth/credential-already-in-use") {
    return "Bu Apple hesabı başka bir Ruhsat360 hesabına bağlı.";
  }
  if (code === "auth/popup-blocked" || /popup/i.test(message)) {
    return "Giriş penceresi engellendi. Tarayıcı ayarlarından açılır pencereye izin verin.";
  }
  return "Apple ile işlem tamamlanamadı: " + message;
}

export function isAuthPopupCancelled(e: unknown): boolean {
  const code = (e as { code?: string } | null)?.code ?? "";
  return code === "auth/popup-closed-by-user" || code === "auth/cancelled-popup-request";
}

export async function signInWithApple() {
  try {
    await signInWithPopup(auth(), appleProvider);
  } catch (e) {
    if (isAuthPopupCancelled(e)) return;
    throw new Error(appleAuthMessage(e));
  }
}

// Oturumdaki hesaba bağlı giriş sağlayıcıları ("password", "google.com", "apple.com").
export function linkedProviders(): string[] {
  return auth().currentUser?.providerData.map((p) => p.providerId) ?? [];
}

export async function linkAppleAccount() {
  const user = auth().currentUser;
  if (!user) throw new Error("Oturum bulunamadı.");
  try {
    await linkWithPopup(user, appleProvider);
  } catch (e) {
    if (isAuthPopupCancelled(e)) return;
    if ((e as { code?: string }).code === "auth/provider-already-linked") return;
    throw new Error(appleAuthMessage(e));
  }
}

export async function signOutUser() {
  try {
    await fbSignOut(auth());
  } finally {
    clearDataSubs();
    applyOfficeSharedConfig(null);

    set({
      authReady: true,
      user: null,
      office: null,
      officeChecked: false,
      me: null,
      platformAdmin: false,
      platformOfficePreview: false,
      members: [],
      invites: [],
      contacts: [],
      serviceTypes: [],
      docTemplates: [],
      projects: [],
      notifications: [],
      activityFeed: [],
      professionals: [],
      mevzuat: [],
      chat: [],
      leaveRequests: [],
      platformMessages: [],
      platformLeads: [],
      todos: [],
    });

    try {
      sessionStorage.clear();
    } catch {
      // sessionStorage erişilemezse sessiz geç.
    }

    window.location.replace(`${window.location.origin}${window.location.pathname}?v=signout-${Date.now()}`);
  }
}

// ---- Ofis kurulumu / davet ----

export interface PlatformOfficeInvite {
  email: string;
  companyName: string;
  plan?: string;
  maxMembers?: number;
  accessStatus?: string;
  accessUntil?: string;
  status?: string;
}

interface EmployeeInviteIndex extends Invite {
  officeId: string;
  officeName?: string;
  createdByUid?: string;
  createdByEmail?: string;
}

export async function getMyPlatformInvite(): Promise<PlatformOfficeInvite | null> {
  const u = auth().currentUser;

  if (!u?.email) {
    return null;
  }

  const email = u.email.trim().toLowerCase();
  const snap = await getDoc(doc(db(), "platformInvites", email));

  if (!snap.exists()) {
    return null;
  }

  const data = snap.data() as PlatformOfficeInvite;

  if (data.status && !["PENDING", "ACTIVE"].includes(data.status)) {
    return null;
  }

  return {
    ...data,
    email,
    companyName: data.companyName || "Mimarlık Ofisi",
  };
}



export async function createOffice(_officeName?: string) {
  const u = auth().currentUser;

  if (!u) {
    throw new Error("Önce giriş yapın.");
  }

  if (!u.email) {
    throw new Error("Ofis oluşturmak için e-posta adresi gerekli.");
  }

  // Ofis sunucuda platform davetinden kurulur: paket, kullanıcı sınırı ve
  // erişim süresi davetten alınır, davet tek kullanımlıktır.
  let officeId: string;
  try {
    const create = httpsCallable<Record<string, never>, { officeId: string }>(
      functions(),
      "createOfficeFromInvite"
    );
    officeId = (await create({})).data.officeId;
  } catch (err) {
    const message = (err as { message?: string })?.message;
    throw new Error(message || "Ofis oluşturulamadı.");
  }

  const [officeSnap, meSnap] = await Promise.all([
    getDoc(doc(db(), "offices", officeId)),
    getDoc(doc(db(), "offices", officeId, "members", u.uid)),
  ]);
  const office = officeSnap.exists()
    ? ({ id: officeSnap.id, officeId, ...(officeSnap.data() as object) } as Office)
    : null;
  const me = meSnap.exists() ? (meSnap.data() as Member) : null;

  set({ office, me });
  startForMember(u, officeId);
}

// Çalışan girişi: e-posta + (ilk seferde geçici) şifre. İlk girişte hesap
// yoksa davet doğrulanıp Firebase hesabı ve üye kaydı oluşturulur.
export async function signInWithEmail(
  emailRaw: string,
  password: string
): Promise<{ ok: boolean; message: string }> {
  const email = emailRaw.trim().toLowerCase();
  if (!email || !password) {
    return { ok: false, message: "E-posta ve şifre gerekli." };
  }
  // Önce normal giriş dene (hesap zaten varsa).
  try {
    await signInWithEmailAndPassword(auth(), email, password);
    return { ok: true, message: "" };
  } catch {
    // Hesap yok (ilk giriş) ya da şifre yanlış — ayırt etmek için hesabı
    // oluşturmayı deneriz.
  }
  let releaseGate: () => void = () => {};
  inviteAcceptanceGate = new Promise<void>((resolve) => {
    releaseGate = () => {
      inviteAcceptanceGate = null;
      resolve();
    };
  });
  let cred;
  try {
    cred = await createUserWithEmailAndPassword(auth(), email, password);
  } catch (err) {
    releaseGate();
    const code = (err as { code?: string })?.code ?? "";
    if (code === "auth/email-already-in-use") {
      return { ok: false, message: "E-posta veya şifre hatalı." };
    }
    if (code === "auth/weak-password") {
      return { ok: false, message: "Şifre en az 6 karakter olmalı." };
    }
    if (code === "auth/invalid-email") {
      return { ok: false, message: "Geçersiz e-posta adresi." };
    }
    if (code === "auth/operation-not-allowed") {
      return {
        ok: false,
        message:
          "E-posta/şifre girişi Firebase'de etkin değil. Yönetici Firebase Console > Authentication'dan etkinleştirmeli.",
      };
    }
    return { ok: false, message: "Giriş yapılamadı. Bilgileri kontrol edin." };
  }
  // Hesap yeni oluşturuldu → davet sunucuda (Cloud Function) geçici şifreyle
  // doğrulanır; üyelik kaydı ve ofis dizini orada oluşturulur. Geçici şifre
  // istemciye hiçbir zaman gönderilmez.
  try {
    const accept = httpsCallable<
      { password: string },
      { officeId: string; role: MemberRole }
    >(functions(), "acceptPasswordInvite");
    await accept({ password });
    // Üyelik ve ofis dizini oluştu: bekleyen oturum dinleyicisi devam eder,
    // ofisi ve üyelik kaydını yükleyip veri aboneliklerini başlatır.
    releaseGate();

    return { ok: true, message: "" };
  } catch (err) {
    await deleteUser(cred.user).catch(() => {});
    releaseGate();
    const code = (err as { code?: string })?.code ?? "";
    const serverMessage = (err as { message?: string })?.message ?? "";
    if (
      code === "functions/not-found" ||
      code === "functions/permission-denied" ||
      code === "functions/resource-exhausted" ||
      code === "functions/failed-precondition"
    ) {
      return { ok: false, message: serverMessage };
    }
    return { ok: false, message: "Üyelik oluşturulamadı, tekrar deneyin." };
  }
}

// İlk girişte (ya da istediğinde) şifre değiştirme.
export async function changeMyPassword(newPassword: string) {
  const u = auth().currentUser;
  if (!u) throw new Error("Oturum bulunamadı.");
  await updatePassword(u, newPassword);
  // Çok ofisli yapıda üyelik kaydı offices/{officeId}/members altındadır;
  // eski tek ofisli kurulumda kökteki members koleksiyonu kullanılır.
  const memberRef = currentOfficeId()
    ? officeDoc("members", u.uid)
    : doc(db(), "members", u.uid);
  await updateDoc(memberRef, { mustChangePassword: false });
  if (state.me) {
    set({ me: { ...state.me, mustChangePassword: false } });
  }
}

// ---- Davet (yönetici e-posta ile çalışan ekler) ----

export async function createInvite(
  emailRaw: string,
  tempPassword: string,
  role: MemberRole,
  displayName?: string
): Promise<{ ok: boolean; message: string }> {
  const email = emailRaw.trim().toLowerCase();

  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    return { ok: false, message: "Geçerli bir e-posta girin." };
  }

  if (tempPassword.trim().length < 6) {
    return { ok: false, message: "Geçici şifre en az 6 karakter olmalı." };
  }

  const memberLimit = currentOfficeMemberLimit();
  const activeCount = state.members.length + state.invites.length;
  const alreadyMember = state.members.some(
    (m) => m.email.toLowerCase() === email
  );
  const alreadyInvited = state.invites.some((i) => i.email === email);

  if (!alreadyMember && !alreadyInvited && activeCount >= memberLimit) {
    return {
      ok: false,
      message: `Bu plan en fazla ${memberLimit} kullanıcıya izin verir. Yeni kullanıcı eklemek için önce bir üye/davet çıkarın veya planınızı yükseltin.`,
    };
  }

  if (alreadyMember) {
    return { ok: false, message: "Bu e-posta zaten üye." };
  }

  if (alreadyInvited) {
    return { ok: false, message: "Bu e-posta için zaten bekleyen davet var." };
  }

  const officeId = currentOfficeId();
  const createdAt = now();

  const invite: Invite = {
    email,
    tempPassword: tempPassword.trim(),
    role,
    displayName: displayName?.trim() || undefined,
    officeId: officeId || undefined,
    officeName: officeId ? currentOfficeDisplayName() : undefined,
    status: "PENDING",
    createdAt,
  };

  if (officeId) {
    const payload = stripUndefined(invite);

    await setDoc(officeDoc("invites", email), payload);

    // Genel davet dizininde geçici şifre tutulmaz: bu belgeyi davetli e-posta
    // sahibi okuyabilir. Şifre yalnızca ofis içi davette (yöneticiler görür)
    // durur ve sunucuda kontrol edilir.
    const { tempPassword: _tempPassword, ...indexPayload } = payload;
    void _tempPassword;
    await setDoc(
      doc(db(), "employeeInvites", email),
      stripUndefined({
        ...indexPayload,
        officeId,
        createdByUid: auth().currentUser?.uid,
        createdByEmail: auth().currentUser?.email || undefined,
      })
    );
  } else {
    await setDoc(doc(db(), "invites", email), stripUndefined(invite));
  }

  return { ok: true, message: "Çalışan eklendi. Geçici şifreyi paylaşın." };
}

export async function deleteInvite(emailRaw: string) {
  const email = emailRaw.trim().toLowerCase();
  const officeId = currentOfficeId();

  if (officeId) {
    await deleteDoc(officeDoc("invites", email)).catch(() => {});
    await deleteDoc(doc(db(), "employeeInvites", email)).catch(() => {});
    return;
  }

  await deleteDoc(doc(db(), "invites", email));
}

// ---- Onboarding ----

export async function updateOfficeOnboarding(patch: {
  onboardingHidden?: boolean;
  onboardingCompletedAt?: string;
}) {
  const updatedAt = now();
  const payload = stripUndefined({
    ...patch,
    updatedAt,
  });

  await setDoc(currentOfficeRef(), payload, { merge: true });

  if (state.office) {
    set({
      office: {
        ...state.office,
        ...payload,
      } as Office,
    });
  }
}

// ---- Ofis paylaşımlı ayarları (yalnızca yönetici) ----

export async function updateOfficeConfig(patch: {
  driveClientId?: string;
}) {
  await updateDoc(currentOfficeRef(), patch);
}

// ---- Dış paydaşlar (uzmanlar) ----

export async function addProfessional(
  data: Omit<Professional, "id" | "createdAt">
) {
  const id = uid();
  await setDoc(
    officeDoc("professionals", id),
    stripUndefined({ ...data, createdAt: now() })
  );
  return id;
}
export async function updateProfessional(
  id: string,
  data: Partial<Omit<Professional, "id" | "createdAt">>
) {
  await setDoc(officeDoc("professionals", id), stripUndefined(data), {
    merge: true,
  });
}
export async function deleteProfessional(id: string) {
  await deleteDoc(officeDoc("professionals", id));
}

// ---- Mevzuat / İmar Plan Notu (PDF Google Drive'da) ----

export async function addMevzuat(meta: {
  title: string;
  category?: string;
  kind: MevzuatKind;
  fileId?: string;
  previewUrl?: string;
  webViewLink?: string;
}): Promise<string> {
  const id = uid();
  await setDoc(
    officeDoc("mevzuat", id),
    stripUndefined({
      kind: meta.kind,
      title: meta.title.trim(),
      category: meta.category?.trim() || undefined,
      fileId: meta.fileId,
      previewUrl: meta.previewUrl,
      webViewLink: meta.webViewLink,
      byName: currentName().name,
      createdAt: now(),
    })
  );
  return id;
}

export async function deleteMevzuat(item: MevzuatDoc) {
  await deleteDoc(officeDoc("mevzuat", item.id));
  // Drive dosyasını da temizle (bağlıysa); eski Storage dosyalarını da sil.
  if (item.fileId) await deleteDriveFile(item.fileId).catch(() => {});
  if (item.storagePath)
    await deleteObject(storageRef(storage(), item.storagePath)).catch(() => {});
}

// ---- Ofis içi sohbet ----

export async function sendChatMessage(text: string) {
  const t = text.trim();
  if (!t) return;
  const who = currentName();
  await addDoc(officeCollection("chat"), {
    fromUid: who.uid,
    fromName: who.name,
    text: t,
    at: now(),
    ts: serverTimestamp(),
  });
}

export async function sendChatFile(file: File) {
  const who = currentName();
  const id = uid();
  const officeId = currentOfficeId();
  if (!officeId) throw new Error("Ofis bulunamadı.");
  if (file.size >= 25 * 1024 * 1024) throw new Error("Dosya 25 MB'tan büyük olamaz.");
  const safeName = file.name.replace(/[\\/]/g, "_");
  const path = `offices/${officeId}/chat/${id}-${safeName}`;
  const r = storageRef(storage(), path);
  await uploadBytes(r, file, {
    contentType: file.type || "application/octet-stream",
    // Yükleyen kişi kendi mesajını silerken dosyayı da silebilsin.
    customMetadata: { uid: who.uid },
  });
  const fileUrl = await getDownloadURL(r);
  const kind = file.type.startsWith("image/")
    ? "image"
    : file.type === "application/pdf"
      ? "pdf"
      : "file";
  await addDoc(officeCollection("chat"), {
    fromUid: who.uid,
    fromName: who.name,
    fileUrl,
    fileName: file.name,
    fileKind: kind,
    storagePath: path,
    at: now(),
    ts: serverTimestamp(),
  });
}

// Sohbeti temizle (mesajları ve yüklenen dosyaları siler).
export async function clearChat() {
  const snap = await getDocs(officeCollection("chat"));
  await Promise.all(
    snap.docs.map(async (d) => {
      const path = (d.data() as ChatMessage).storagePath;
      if (path)
        await deleteObject(storageRef(storage(), path)).catch(() => {});
      await deleteDoc(d.ref);
    })
  );
}

// ---- Üye / profil ----

export async function updateMyProfile(patch: {
  displayName?: string;
  phone?: string;
  title?: string;
}) {
  const u = auth().currentUser;
  if (!u) return;
  await updateDoc(officeDoc("members", u.uid), stripUndefined(patch));
}

export async function setMemberRole(uidToSet: string, role: MemberRole) {
  await updateDoc(officeDoc("members", uidToSet), { role });
}

export async function removeMember(uidToRemove: string) {
  await deleteDoc(officeDoc("members", uidToRemove));
}

// ---- Yardımcılar ----

/* eslint-disable @typescript-eslint/no-explicit-any */
function stripUndefined<T extends Record<string, any>>(obj: T): T {
  const out: any = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v !== undefined) out[k] = v;
  }
  return out;
}

function currentName(): { uid: string; name: string } {
  const m = state.me;
  const u = auth().currentUser;
  return {
    uid: u?.uid ?? "",
    name: m?.displayName ?? u?.displayName ?? u?.email ?? "Bilinmeyen",
  };
}

// ---- Aktivite + bildirim ----

export async function addActivity(
  projectId: string,
  type: ActivityType,
  text: string
) {
  const who = currentName();
  const at = now();
  const projectName = state.projects.find((p) => p.id === projectId)?.name;
  const payload = {
    projectId,
    projectName,
    type,
    text,
    byUid: who.uid,
    byName: who.name,
    at,
  };
  // Projeye ait aktivite geçmişi
  await addDoc(projectActivitiesCollection(projectId), {
    ...stripUndefined(payload),
    ts: serverTimestamp(),
  });
  // Panel "Son İşlemler" için ofis geneli akış (hata olsa da ana akışı kesme)
  await addDoc(
    officeCollection("activity"),
    stripUndefined({ ...payload, ts: serverTimestamp() })
  ).catch(() => {});
}

async function notifyMembers(project: Project, text: string) {
  const who = currentName();
  const targets = new Set(project.memberIds ?? []);
  targets.delete(who.uid); // kendine bildirim gönderme
  if (targets.size === 0) return;
  const batch = writeBatch(db());
  for (const forUid of targets) {
    const ref = doc(officeCollection("notifications"));
    batch.set(ref, {
      forUid,
      projectId: project.id,
      projectName: project.name,
      text,
      byName: who.name,
      byUid: who.uid,
      read: false,
      at: now(),
    });
  }
  await batch.commit();
}

export async function markNotificationRead(id: string) {
  await updateDoc(officeDoc("notifications", id), { read: true });
}

export async function markAllNotificationsRead() {
  const unread = state.notifications.filter((n) => !n.read);
  const batch = writeBatch(db());
  for (const n of unread) {
    batch.update(officeDoc("notifications", n.id), { read: true });
  }
  if (unread.length) await batch.commit();
}

// ---- Platforma mesaj gönderme (ofis yöneticisi → Ruhsat360) ----
// Ofis bazlı değil; tek bir platform geneli koleksiyonda tutulur ve yalnızca
// platform yöneticileri tarafından "Platform > Gelen Kutusu"nda görülür.

export async function sendPlatformMessage(text: string): Promise<void> {
  const who = currentName();
  const u = auth().currentUser;
  await addDoc(
    collection(db(), "platformMessages"),
    stripUndefined({
      officeId: currentOfficeId() ?? undefined,
      officeName: currentOfficeDisplayName(),
      fromUid: who.uid,
      fromName: who.name,
      fromEmail: u?.email ?? undefined,
      text,
      read: false,
      createdAt: now(),
    })
  );
}

export async function markPlatformMessageRead(id: string): Promise<void> {
  await updateDoc(doc(db(), "platformMessages", id), { read: true });
}

export async function markAllPlatformMessagesRead(): Promise<void> {
  const unread = state.platformMessages.filter((m) => !m.read);
  const batch = writeBatch(db());
  for (const m of unread) {
    batch.update(doc(db(), "platformMessages", m.id), { read: true });
  }
  if (unread.length) await batch.commit();
}

// ---- Platform web başvuruları (leads) bildirim durumu ----

export async function markPlatformLeadNoticeSeen(id: string): Promise<void> {
  await updateDoc(doc(db(), "platformLeads", id), { notifSeen: true });
}

export async function markAllPlatformLeadNoticesSeen(): Promise<void> {
  const unseen = state.platformLeads.filter((l) => !l.notifSeen);
  const batch = writeBatch(db());
  for (const l of unseen) {
    batch.update(doc(db(), "platformLeads", l.id), { notifSeen: true });
  }
  if (unseen.length) await batch.commit();
}

export async function loadActivities(projectId: string): Promise<Activity[]> {
  const snap = await getDocs(
    query(
      projectActivitiesCollection(projectId),
      orderBy("at", "desc")
    )
  );
  return snap.docs.map((d) => stripId<Activity>(d));
}

// ---- İzin yönetimi ----

// Proje bildirimlerinden bağımsız, tek bir kullanıcıya genel bildirim gönderir.
async function notifyUser(
  forUid: string,
  text: string,
  extra?: { kind?: "IZIN"; leaveRequestId?: string }
) {
  const who = currentName();
  await addDoc(
    officeCollection("notifications"),
    stripUndefined({
      forUid,
      text,
      byName: who.name,
      byUid: who.uid,
      read: false,
      at: now(),
      ...extra,
    })
  );
}

// İki tarih arasındaki gün sayısını (başlangıç ve bitiş dahil) hesaplar.
function leaveDaysBetween(startDate: string, endDate: string): number {
  const start = new Date(`${startDate}T00:00:00`);
  const end = new Date(`${endDate}T00:00:00`);
  const diff = Math.round((end.getTime() - start.getTime()) / 86_400_000);
  return Math.max(1, diff + 1);
}

// Bir çalışanın belirli bir yıl için kullandığı/kalan yıllık izin gün sayısı
// (yalnızca onaylanmış yıllık izin talepleri sayılır).
export function computeLeaveBalance(
  leaveRequests: LeaveRequest[],
  memberUid: string,
  quota: number,
  year: number = new Date().getFullYear()
): { used: number; remaining: number } {
  const used = leaveRequests
    .filter(
      (r) =>
        r.memberUid === memberUid &&
        r.kind === "YILLIK" &&
        r.status === "ONAYLANDI" &&
        r.startDate.slice(0, 4) === String(year)
    )
    .reduce((sum, r) => sum + r.days, 0);
  return { used, remaining: quota - used };
}

export function memberLeaveQuota(member: Member | null | undefined): number {
  const value = Number(member?.annualLeaveQuota);
  return Number.isFinite(value) && value > 0 ? value : DEFAULT_ANNUAL_LEAVE_DAYS;
}

export async function createLeaveRequest(input: {
  kind: LeaveKind;
  startDate: string;
  endDate: string;
  reason?: string;
  reportDiagnosis?: string;
  reportHospital?: string;
  reportDoctor?: string;
  reportStoragePath?: string;
}): Promise<void> {
  const who = currentName();
  const days = leaveDaysBetween(input.startDate, input.endDate);

  await addDoc(
    officeCollection("leaveRequests"),
    stripUndefined({
      memberUid: who.uid,
      memberName: who.name,
      kind: input.kind,
      startDate: input.startDate,
      endDate: input.endDate,
      days,
      reason: input.reason,
      reportDiagnosis: input.reportDiagnosis,
      reportHospital: input.reportHospital,
      reportDoctor: input.reportDoctor,
      reportStoragePath: input.reportStoragePath,
      status: "BEKLIYOR" as LeaveStatus,
      createdAt: now(),
    })
  );

  const admins = state.members.filter(
    (m) => m.role === "ADMIN" && m.uid !== who.uid
  );
  const kindLabel = input.kind === "YILLIK" ? "yıllık izin" : "sağlık raporu";
  for (const admin of admins) {
    await notifyUser(
      admin.uid,
      `${who.name}, ${input.startDate} - ${input.endDate} tarihleri için ${kindLabel} talebi oluşturdu.`,
      { kind: "IZIN" }
    );
  }
}

export async function updateLeaveRequestDates(
  id: string,
  startDate: string,
  endDate: string
): Promise<void> {
  await updateDoc(officeDoc("leaveRequests", id), {
    startDate,
    endDate,
    days: leaveDaysBetween(startDate, endDate),
  });
}

export async function deleteLeaveRequest(id: string): Promise<void> {
  await deleteDoc(officeDoc("leaveRequests", id));
}

export async function decideLeaveRequest(
  id: string,
  status: Extract<LeaveStatus, "ONAYLANDI" | "REDDEDILDI">,
  note?: string
): Promise<void> {
  const req = state.leaveRequests.find((r) => r.id === id);
  const who = currentName();

  await updateDoc(
    officeDoc("leaveRequests", id),
    stripUndefined({
      status,
      decidedByUid: who.uid,
      decidedByName: who.name,
      decidedAt: now(),
      decisionNote: note,
    })
  );

  if (!req) return;

  const rangeText = `${req.startDate} - ${req.endDate}`;
  await notifyUser(
    req.memberUid,
    status === "ONAYLANDI"
      ? `${rangeText} tarihli izin talebiniz onaylandı.`
      : `${rangeText} tarihli izin talebiniz reddedildi.${note ? ` Not: ${note}` : ""}`,
    { kind: "IZIN", leaveRequestId: id }
  );

  if (status === "ONAYLANDI" && req.kind === "YILLIK") {
    const member = state.members.find((m) => m.uid === req.memberUid);
    const quota = memberLeaveQuota(member);
    const year = Number(req.startDate.slice(0, 4));
    const { used } = computeLeaveBalance(
      state.leaveRequests,
      req.memberUid,
      quota,
      year
    );
    const remaining = quota - (used + req.days);

    if (remaining <= 0) {
      await notifyUser(
        req.memberUid,
        `Yıllık izin hakkınız doldu (${quota} günlük limitinizin tamamını kullandınız).`,
        { kind: "IZIN", leaveRequestId: id }
      );
    } else if (remaining <= 3) {
      await notifyUser(
        req.memberUid,
        `Yıllık izin hakkınız azalıyor: ${remaining} gün kaldı.`,
        { kind: "IZIN", leaveRequestId: id }
      );
    }
  }
}

export async function setMemberLeaveQuota(
  uidToSet: string,
  quota: number
): Promise<void> {
  await updateDoc(officeDoc("members", uidToSet), { annualLeaveQuota: quota });
}

// ---- Kişiler ----

export async function addContact(data: Omit<Contact, "id" | "createdAt">) {
  const id = uid();
  await setDoc(
    officeDoc("contacts", id),
    stripUndefined({ ...data, createdAt: now() })
  );
  return id;
}
export async function updateContact(
  id: string,
  data: Partial<Omit<Contact, "id" | "createdAt">>
) {
  await setDoc(officeDoc("contacts", id), stripUndefined(data), {
    merge: true,
  });
}
export async function deleteContact(id: string) {
  await deleteDoc(officeDoc("contacts", id));
}

// ---- Panel anasayfası: Yapılacak İşler (kişisel not defteri) ----

export async function addTodo(text: string): Promise<void> {
  const u = auth().currentUser;
  if (!u) return;
  const id = uid();
  await setDoc(
    officeDoc("todos", id),
    stripUndefined({ uid: u.uid, text, done: false, createdAt: now() })
  );
}

export async function setTodoDone(id: string, done: boolean): Promise<void> {
  await updateDoc(officeDoc("todos", id), { done });
}

export async function updateTodoText(id: string, text: string): Promise<void> {
  await updateDoc(officeDoc("todos", id), { text });
}

export async function deleteTodo(id: string): Promise<void> {
  await deleteDoc(officeDoc("todos", id));
}

// ---- Hizmet türleri ----

export async function addServiceType(name: string) {
  const id = uid();
  const order = state.serviceTypes.length;
  await setDoc(officeDoc("serviceTypes", id), { name, order, stages: [] });
}
export async function deleteServiceType(id: string) {
  await deleteDoc(officeDoc("serviceTypes", id));
}
export async function addStage(serviceTypeId: string, name: string) {
  const st = state.serviceTypes.find((s) => s.id === serviceTypeId);
  if (!st) return;
  await updateDoc(officeDoc("serviceTypes", serviceTypeId), {
    stages: [...st.stages, { id: uid(), name }],
  });
}
export async function deleteStage(serviceTypeId: string, stageId: string) {
  const st = state.serviceTypes.find((s) => s.id === serviceTypeId);
  if (!st) return;
  await updateDoc(officeDoc("serviceTypes", serviceTypeId), {
    stages: st.stages.filter((s) => s.id !== stageId),
  });
}

// ---- Şablonlar ----

export async function addDocTemplate(
  t: Omit<CustomTemplate, "id" | "createdAt">
) {
  const id = uid();
  await setDoc(
    officeDoc("docTemplates", id),
    stripUndefined({
      ...t,
      body: typeof t.body === "string" ? sanitizeTemplateHtml(t.body) : t.body,
      createdAt: now(),
    })
  );
  return id;
}
export async function deleteDocTemplate(id: string) {
  await deleteDoc(officeDoc("docTemplates", id));
}

// ---- Projeler ----

export async function addProject(
  data: Omit<
    Project,
    | "id"
    | "createdAt"
    | "updatedAt"
    | "status"
    | "services"
    | "documents"
    | "noteList"
    | "memberIds"
  >
) {
  const id = uid();
  const who = currentName();
  const project: Project = {
    ...data,
    id,
    status: "DEVAM_EDIYOR",
    services: [],
    documents: [],
    noteList: [],
    memberIds: who.uid ? [who.uid] : [],
    createdAt: now(),
    updatedAt: now(),
  };
  await setDoc(officeDoc("projects", id), stripUndefined(project));
  await addActivity(id, "PROJE_OLUSTURULDU", `${who.name} projeyi oluşturdu`);
  return id;
}

// Projeyi kısmi günceller; opsiyonel aktivite ve bildirim yazar.
export async function patchProject(
  projectId: string,
  patch: Partial<Project>,
  activity?: { type: ActivityType; text: string; notify?: boolean }
) {
  await updateDoc(officeDoc("projects", projectId), {
    ...stripUndefined(patch),
    updatedAt: now(),
  });
  // Müşteri takip linki açıksa, herkese açık takip kopyasını güncel tut.
  void syncPublicShare(projectId, patch);
  if (activity) {
    await addActivity(projectId, activity.type, activity.text);
    if (activity.notify) {
      const project = state.projects.find((p) => p.id === projectId);
      if (project) await notifyMembers(project, activity.text);
    }
  }
}

export async function deleteProject(projectId: string) {
  const project = state.projects.find((p) => p.id === projectId);
  await deleteDoc(officeDoc("projects", projectId));
  if (project?.shareToken) {
    await deleteDoc(doc(db(), "publicShares", project.shareToken)).catch(() => {});
  }
}

// ---- Müşteri Takip Linki (girişsiz salt-okunur paylaşım) ----

// Projeden yalnızca güvenli/özet alanları içeren public takip kopyası üretir.
function buildPublicShare(
  project: Project,
  token: string,
  officeId: string
): PublicShare {
  let total = 0;
  let done = 0;
  const services: PublicShare["services"] = project.services.map((s) => {
    const st = state.serviceTypes.find((t) => t.id === s.serviceTypeId);
    const stages = st?.stages ?? [];
    const completed = new Set(s.completedStageIds ?? []);
    if (stages.length > 0) {
      total += stages.length;
      done += stages.filter((x) => completed.has(x.id)).length;
    } else {
      total += 1;
      if (s.status === "TAMAMLANDI") done += 1;
    }
    // Firestore iç içe undefined kabul etmez: targetDate yalnızca varsa
    // eklenir.
    return {
      serviceName: st?.name ?? "Hizmet",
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
  return {
    token,
    officeId,
    projectId: project.id,
    officeName: currentOfficeDisplayName(),
    projectName: project.name,
    status: project.status,
    province: project.province,
    district: project.district,
    neighborhood: project.neighborhood,
    ada: project.ada,
    parsel: project.parsel,
    percent,
    services,
    updatedAt: now(),
  };
}

// Paylaşım açıksa herkese açık takip kopyasını yeniden yazar (sessizdir —
// hata olsa da ofisin normal akışını bozmaz).
async function syncPublicShare(projectId: string, patch?: Partial<Project>) {
  const base = state.projects.find((p) => p.id === projectId);
  const project = { ...(base ?? {}), ...(patch ?? {}) } as Project;
  if (!project.shareEnabled || !project.shareToken || !project.id) return;
  const officeId = currentOfficeId();
  if (!officeId) return;
  try {
    await setDoc(
      doc(db(), "publicShares", project.shareToken),
      stripUndefined(buildPublicShare(project, project.shareToken, officeId))
    );
  } catch (err) {
    console.error("Takip kopyası güncellenemedi:", err);
  }
}

// Bir proje için takip linkini açar; token yoksa üretir. Döndürülen token ile
// link oluşturulur. publicShares yazımı Firestore kuralı gerektirir.
export async function enableProjectShare(projectId: string): Promise<string> {
  const project = state.projects.find((p) => p.id === projectId);
  if (!project) throw new Error("Proje bulunamadı.");
  const token = project.shareToken || uid().replace(/-/g, "");
  const officeId = currentOfficeId();
  if (!officeId) throw new Error("Ofis bulunamadı.");
  // Önce public kopyayı yaz (kural sorunu varsa burada anlaşılır hata verir),
  // sonra projede paylaşımı işaretle.
  await setDoc(
    doc(db(), "publicShares", token),
    stripUndefined(
      buildPublicShare({ ...project, shareToken: token }, token, officeId)
    )
  );
  await updateDoc(officeDoc("projects", projectId), {
    shareToken: token,
    shareEnabled: true,
    updatedAt: now(),
  });
  return token;
}

export async function disableProjectShare(projectId: string): Promise<void> {
  const project = state.projects.find((p) => p.id === projectId);
  await updateDoc(officeDoc("projects", projectId), {
    shareEnabled: false,
    updatedAt: now(),
  });
  if (project?.shareToken) {
    await deleteDoc(doc(db(), "publicShares", project.shareToken)).catch(() => {});
  }
}

// Girişsiz takip sayfasının okuduğu public kopyayı getirir (auth gerektirmez).
export async function loadPublicShare(token: string): Promise<PublicShare | null> {
  const snap = await getDoc(doc(db(), "publicShares", token));
  return snap.exists() ? (snap.data() as PublicShare) : null;
}

// Masaüstü uygulaması (Electron) paneli ?source=desktop ile açar. Çıkış/yeniden
// yüklemede adres değişse de pencere boyunca hatırlansın diye sessionStorage'a yazılır.
const DESKTOP_KEY = "r360.desktop";
function detectDesktopApp(): boolean {
  try {
    if (new URLSearchParams(window.location.search).get("source") === "desktop") {
      sessionStorage.setItem(DESKTOP_KEY, "1");
      return true;
    }
    return sessionStorage.getItem(DESKTOP_KEY) === "1";
  } catch {
    return false;
  }
}
const IS_DESKTOP_APP = typeof window !== "undefined" && detectDesktopApp();

// ---- Ofis dosyaları (Firebase Storage) ----
// Evrak, vekaletname ve sağlık raporu Drive'a "bağlantıya sahip herkes"
// izniyle değil, ofis üyeliğini denetleyen Storage kurallarının arkasına
// yüklenir. Kayıtta kalıcı bağlantı tutulmaz; dosya açılırken yetkili
// bağlantı alınır (openStorageDocument).

export const OFFICE_FILE_MAX_BYTES = 25 * 1024 * 1024;

// Uzantıya göre içerik türü: storage.rules / functions isAllowedDocumentType
// ile aynı liste.
const OFFICE_FILE_TYPES: Record<string, string> = {
  pdf: "application/pdf",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  png: "image/png",
  heic: "image/heic",
  webp: "image/webp",
  gif: "image/gif",
  tif: "image/tiff",
  tiff: "image/tiff",
  dwg: "application/acad",
  dxf: "application/dxf",
  doc: "application/msword",
  docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  xls: "application/vnd.ms-excel",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  zip: "application/zip",
};

function fileExtension(name: string): string {
  const m = /\.([a-z0-9]{1,8})$/i.exec(name);
  return m ? m[1].toLowerCase() : "";
}

export function officeFileContentType(file: File, { pdfOrImageOnly = false } = {}): string {
  const ext = fileExtension(file.name);
  let type = OFFICE_FILE_TYPES[ext] ?? "";
  if (!type && file.type.startsWith("image/")) type = file.type;
  if (!type && file.type === "application/pdf") type = "application/pdf";
  if (!type) throw new Error("Bu dosya türü yüklenemez (PDF, görsel, DWG/DXF, Word, Excel ya da ZIP).");
  if (pdfOrImageOnly && !(type === "application/pdf" || type.startsWith("image/"))) {
    throw new Error("Yalnızca PDF ya da görsel yükleyebilirsiniz.");
  }
  if (file.size >= OFFICE_FILE_MAX_BYTES) throw new Error("Dosya 25 MB'tan büyük olamaz.");
  return type;
}

function storageFileName(file: File, label: string): string {
  const ext = fileExtension(file.name) || "bin";
  const slug = label
    .toLocaleLowerCase("tr-TR")
    .replace(/ğ/g, "g").replace(/ü/g, "u").replace(/ş/g, "s")
    .replace(/ı/g, "i").replace(/ö/g, "o").replace(/ç/g, "c")
    .replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 60) || "dosya";
  return `${uid().replace(/-/g, "")}-${slug}.${ext}`;
}

function requireOfficeId(): string {
  const officeId = currentOfficeId();
  if (!officeId) throw new Error("Ofis bulunamadı.");
  return officeId;
}

// Proje evrakı: Storage'a yüklenir, kayıt addProjectDocument ile sunucuda
// açılır (hareket kaydı ve bildirim orada üretilir). Fiziksel konum gibi ek
// alanlar projectAction/updateDocument ile işlenir.
export async function uploadProjectDocument(
  projectId: string,
  file: File,
  name: string,
  extra: { projectServiceId?: string; kind?: DocumentKind; physicalLocation?: string } = {}
): Promise<string | null> {
  const officeId = requireOfficeId();
  const contentType = officeFileContentType(file);
  const storagePath = `offices/${officeId}/projects/${projectId}/documents/${storageFileName(file, name)}`;
  await uploadBytes(storageRef(storage(), storagePath), file, { contentType });
  const add = httpsCallable<Record<string, unknown>, { documentId: string | null }>(
    functions(),
    "addProjectDocument"
  );
  const res = await add({
    officeId,
    projectId,
    storagePath,
    name,
    contentType,
    size: file.size,
    ...(extra.projectServiceId ? { projectServiceId: extra.projectServiceId } : {}),
  });
  const documentId = res.data.documentId;
  if (documentId && extra.kind && extra.kind !== "DIJITAL") {
    await projectActionCall({
      action: "updateDocument",
      projectId,
      documentId,
      kind: extra.kind,
      ...(extra.physicalLocation ? { physicalLocation: extra.physicalLocation } : {}),
    });
  }
  return documentId;
}

async function projectActionCall(data: Record<string, unknown>): Promise<void> {
  const call = httpsCallable(functions(), "projectAction");
  await call({ officeId: requireOfficeId(), ...data });
}

// Proje notları sunucuda yazılır: kurallar notList'i yöneticiler dışında
// doğrudan değiştirmeye kapalıdır; not yalnızca yazanı ya da yönetici siler.
export async function addProjectNote(projectId: string, text: string): Promise<void> {
  const call = httpsCallable(functions(), "addProjectNote");
  await call({ officeId: requireOfficeId(), projectId, text });
}

export async function deleteProjectNote(projectId: string, noteId: string): Promise<void> {
  await projectActionCall({ action: "deleteNote", projectId, noteId });
}

// Sağlık raporu: yalnızca talep eden ve ofis yöneticisi okuyabilir.
export async function uploadLeaveReport(file: File): Promise<string> {
  const officeId = requireOfficeId();
  const me = currentName();
  const contentType = officeFileContentType(file, { pdfOrImageOnly: true });
  const storagePath = `offices/${officeId}/leave/${me.uid}/${storageFileName(file, "saglik-raporu")}`;
  await uploadBytes(storageRef(storage(), storagePath), file, { contentType });
  return storagePath;
}

// Vekaletname: ofis üyeleri okur.
export async function uploadPoaFile(contactId: string, file: File): Promise<string> {
  const officeId = requireOfficeId();
  const contentType = officeFileContentType(file, { pdfOrImageOnly: true });
  const storagePath = `offices/${officeId}/contacts/${contactId}/${storageFileName(file, "vekaletname")}`;
  await uploadBytes(storageRef(storage(), storagePath), file, { contentType });
  await updateDoc(officeDoc("contacts", contactId), {
    poaStoragePath: storagePath,
    poaUrl: deleteField(),
  });
  return storagePath;
}

// ---- Eski Drive dosyalarını güvene alma ----
// Önceki sürümler evrakı, vekaletnameyi ve sağlık raporunu Drive'a
// "bağlantıya sahip herkes görüntüleyebilir" izniyle yüklüyordu. Bu araç,
// Drive'ı bağlı kullanıcının yüklediği dosyaları Storage'a kopyalar, kaydı
// Storage yoluna çevirir ve Drive'daki herkese açık izni kaldırır.
// drive.file kapsamı gereği her kullanıcı yalnızca kendi yüklediği dosyaları
// taşıyabilir; diğerleri "başkasına ait" olarak sayılır.
export interface DriveSecureResult {
  moved: number;
  notMine: number;
  failed: number;
}

export async function secureLegacyDriveFiles(
  onProgress?: (done: number, total: number) => void
): Promise<DriveSecureResult> {
  const officeId = requireOfficeId();
  const me = currentName();
  const result: DriveSecureResult = { moved: 0, notMine: 0, failed: 0 };

  type Job = { fileId: string; run: (file: File, contentType: string) => Promise<void>; pdfOrImageOnly?: boolean };
  const jobs: Job[] = [];

  for (const project of state.projects) {
    for (const d of project.documents ?? []) {
      if (d.storagePath) continue;
      const fileId = driveFileIdFromUrl(d.url) ?? driveFileIdFromUrl(d.previewUrl);
      if (!fileId) continue;
      jobs.push({
        fileId,
        run: async (file, contentType) => {
          const storagePath = `offices/${officeId}/projects/${project.id}/documents/${storageFileName(file, d.name || "evrak")}`;
          await uploadBytes(storageRef(storage(), storagePath), file, { contentType });
          const ref = officeDoc("projects", project.id);
          const fresh = await getDoc(ref);
          const docs = ((fresh.data()?.documents ?? []) as ProjectDocumentRecord[]).map((x) => {
            if (x.id !== d.id) return x;
            const { url: _u, previewUrl: _p, ...rest } = x;
            void _u;
            void _p;
            return { ...rest, storagePath, contentType, size: file.size };
          });
          await updateDoc(ref, { documents: docs });
        },
      });
    }
  }

  for (const c of state.contacts) {
    if (c.poaStoragePath) continue;
    const fileId = driveFileIdFromUrl(c.poaUrl);
    if (!fileId) continue;
    jobs.push({
      fileId,
      pdfOrImageOnly: true,
      run: async (file, contentType) => {
        const storagePath = `offices/${officeId}/contacts/${c.id}/${storageFileName(file, "vekaletname")}`;
        await uploadBytes(storageRef(storage(), storagePath), file, { contentType });
        await updateDoc(officeDoc("contacts", c.id), { poaStoragePath: storagePath, poaUrl: deleteField() });
      },
    });
  }

  for (const r of state.leaveRequests) {
    if (r.memberUid !== me.uid || r.reportStoragePath) continue;
    const fileId = driveFileIdFromUrl(r.reportFileUrl) ?? driveFileIdFromUrl(r.reportPreviewUrl);
    if (!fileId) continue;
    jobs.push({
      fileId,
      pdfOrImageOnly: true,
      run: async (file, contentType) => {
        const storagePath = `offices/${officeId}/leave/${me.uid}/${storageFileName(file, "saglik-raporu")}`;
        await uploadBytes(storageRef(storage(), storagePath), file, { contentType });
        await updateDoc(officeDoc("leaveRequests", r.id), {
          reportStoragePath: storagePath,
          reportFileUrl: deleteField(),
          reportPreviewUrl: deleteField(),
        });
      },
    });
  }

  let done = 0;
  onProgress?.(0, jobs.length);
  for (const job of jobs) {
    try {
      let downloaded;
      try {
        downloaded = await downloadDriveFile(job.fileId);
      } catch {
        result.notMine += 1; // başka kullanıcının Drive'ında ya da silinmiş
        continue;
      }
      const file = new File([downloaded.blob], downloaded.name, { type: downloaded.mimeType });
      const contentType = officeFileContentType(file, { pdfOrImageOnly: job.pdfOrImageOnly });
      await job.run(file, contentType);
      await revokeDrivePublicLink(job.fileId);
      result.moved += 1;
    } catch (err) {
      console.warn("Drive dosyası taşınamadı", job.fileId, err);
      result.failed += 1;
    } finally {
      done += 1;
      onProgress?.(done, jobs.length);
    }
  }
  return result;
}

type ProjectDocumentRecord = { id: string; url?: string; previewUrl?: string; [key: string]: unknown };

// Ofis ortak alanındaki (Firebase Storage) evrakı yeni sekmede açar.
// Bağlantı her açılışta alınır; Storage kuralları ofis üyeliğini denetler.
export async function openStorageDocument(storagePath: string): Promise<void> {
  if (IS_DESKTOP_APP) {
    // Masaüstünde boş sekme açılamaz (Windows "about" bağlantısını açacak uygulama
    // arar); bağlantı alınınca açılır, uygulama onu varsayılan tarayıcıya gönderir.
    const url = await getDownloadURL(storageRef(storage(), storagePath));
    window.open(url, "_blank");
    return;
  }
  // Açılır pencere engelleyicisine takılmamak için sekme hemen açılır.
  const tab = window.open("", "_blank");
  try {
    const url = await getDownloadURL(storageRef(storage(), storagePath));
    if (tab) tab.location.href = url;
    else window.location.assign(url);
  } catch (err) {
    tab?.close();
    throw err;
  }
}
