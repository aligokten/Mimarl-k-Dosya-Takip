import DOMPurify from "dompurify";

// Kullanıcıların yazdığı/Word'den aktarılan şablon HTML'ini güvenli hale
// getirir: betik, olay öznitelikleri (onerror vb.), javascript: bağlantıları,
// iframe/object/form gibi etkin içerikler atılır. Biçim, tablo ve görseller
// (data: URI dahil) korunur. Şablon gövdesi her ekrana basılmadan ve her
// kaydedilmeden önce buradan geçer.
export function sanitizeTemplateHtml(html: string): string {
  return DOMPurify.sanitize(html, {
    USE_PROFILES: { html: true },
    FORBID_TAGS: ["style", "form", "input", "button", "textarea", "select", "iframe", "object", "embed", "link", "meta", "base"],
    ADD_ATTR: ["data-token"],
    ALLOW_DATA_ATTR: true,
  });
}
