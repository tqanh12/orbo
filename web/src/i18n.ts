// UI strings come from the iOS app's tables (scripts/gen-i18n.py) so both apps always say the same thing.
export interface Lang { code: string; name: string }
export const LANGS: Lang[] = [
  ['en', 'English'], ['vi', 'Tiếng Việt'], ['de', 'Deutsch'], ['fr', 'Français'], ['es', 'Español'], ['it', 'Italiano'],
  ['pt', 'Português'], ['nl', 'Nederlands'], ['pl', 'Polski'], ['tr', 'Türkçe'], ['ru', 'Русский'], ['ja', '日本語'],
  ['ko', '한국어'], ['zh', '中文'], ['th', 'ไทย'], ['id', 'Indonesia'], ['ar', 'العربية'], ['hi', 'हिन्दी'],
].map(([code, name]) => ({ code, name })).sort((a, b) => a.name.localeCompare(b.name));

const files = import.meta.glob('./i18n/*.json', { import: 'default' }) as Record<string, () => Promise<Record<string, string>>>;
// Strings only the web app needs (others fall back to English).
const WEB: Record<string, Record<string, string>> = {
  appColor: { en: 'App colour', vi: 'Màu ứng dụng', de: 'App-Farbe' },
  appColorDesc: { en: 'Logo, intro and highlights. Saved on this device.', vi: 'Logo, intro và các điểm nhấn. Lưu trên thiết bị này.', de: 'Logo, Intro und Akzente. Auf diesem Gerät gespeichert.' },
  colorWhite: { en: 'White', vi: 'Trắng', de: 'Weiß' },
  colorPurple: { en: 'Purple', vi: 'Tím', de: 'Lila' },
  colorRed: { en: 'Red', vi: 'Đỏ', de: 'Rot' },
  colorGreen: { en: 'Green', vi: 'Xanh lá', de: 'Grün' },
  colorYellow: { en: 'Yellow', vi: 'Vàng', de: 'Gelb' },
  colorBlue: { en: 'Blue', vi: 'Xanh dương', de: 'Blau' },
  recent: { en: 'Recent searches', vi: 'Tìm gần đây', de: 'Zuletzt gesucht' },
  clear: { en: 'Clear', vi: 'Xoá', de: 'Löschen' },
  showAll: { en: 'Show all results for "%@"', vi: 'Hiện tất cả kết quả cho "%@"', de: 'Alle Ergebnisse für "%@" anzeigen' },
  openIn: { en: 'Open in…', vi: 'Mở bằng…', de: 'Öffnen mit…' },
  copyLink: { en: 'Copy link', vi: 'Sao chép link', de: 'Link kopieren' },
  copied: { en: 'Copied', vi: 'Đã sao chép', de: 'Kopiert' },
  externalPlayer: { en: 'Player app', vi: 'Trình phát', de: 'Player-App' },
  externalHint: { en: 'Streams open in an app installed on this device.', vi: 'Luồng phát sẽ mở trong app cài trên thiết bị này.', de: 'Streams öffnen in einer App auf diesem Gerät.' },
  browser: { en: 'Browser', vi: 'Trình duyệt', de: 'Browser' },
  noPlayable: { en: 'No direct streams (torrent-only sources can\'t play in the web app).', vi: 'Không có luồng trực tiếp (nguồn torrent không phát được trên bản web).', de: 'Keine direkten Streams (Torrents gehen im Web nicht).' },
  loadMore: { en: 'Load more', vi: 'Xem thêm', de: 'Mehr laden' },
  setupMissing: { en: 'Supabase is not configured for this build.', vi: 'Bản build này chưa cấu hình Supabase.', de: 'Supabase ist für diesen Build nicht konfiguriert.' },
  installHint: { en: 'Tip: Share → Add to Home Screen to use Orbo like an app.', vi: 'Mẹo: Chia sẻ → Thêm vào Màn hình chính để dùng như app.', de: 'Tipp: Teilen → Zum Home-Bildschirm.' },
  watched: { en: 'Watched', vi: 'Đã xem', de: 'Gesehen' },
  addons2: { en: 'Installed addons', vi: 'Addon đã cài', de: 'Installierte Addons' },
  addonAdded: { en: 'Addon added', vi: 'Đã thêm addon', de: 'Addon hinzugefügt' },
  addonFail: { en: 'Could not load that addon', vi: 'Không tải được addon này', de: 'Addon konnte nicht geladen werden' },
  remove: { en: 'Remove', vi: 'Gỡ', de: 'Entfernen' },
  newProfile: { en: 'New profile', vi: 'Profile mới', de: 'Neues Profil' },
  manage: { en: 'Manage profiles', vi: 'Quản lý profile', de: 'Profile verwalten' },
  autoSubDl: { en: 'Download subtitle file when playing', vi: 'Tải file sub khi phát', de: 'Untertitel-Datei beim Abspielen laden' },
  autoSubDlDesc: { en: 'Saves one subtitle file (original name) in the background, then opens the player. In the player, pick it from Files.', vi: 'Tải 1 file sub (giữ tên gốc) ở nền rồi mở player. Trong player hãy chọn file từ Tệp.', de: 'Lädt eine Untertitel-Datei (Originalname) im Hintergrund und öffnet dann den Player. Im Player aus Dateien wählen.' },
  skipped: { en: 'Skipped', vi: 'Bỏ qua', de: 'Übersprungen' },
};

let cur: Record<string, string> = {}, en: Record<string, string> = {}, code = 'en';
export function deviceLang(): string {
  const c = (navigator.language || 'en').slice(0, 2).toLowerCase();
  return LANGS.some((l) => l.code === c) ? c : 'en';
}
export function lang(): string { return code; }
export async function setLang(c: string): Promise<void> {
  if (!LANGS.some((l) => l.code === c)) c = 'en';
  const load = async (x: string) => (await files[`./i18n/${x}.json`]?.()) ?? {};
  if (!Object.keys(en).length) en = await load('en');
  cur = c === 'en' ? en : await load(c);
  code = c;
  document.documentElement.lang = c;
  document.documentElement.dir = c === 'ar' ? 'rtl' : 'ltr';
}
export function t(key: string, ...args: (string | number)[]): string {
  let s = cur[key] ?? WEB[key]?.[code] ?? en[key] ?? WEB[key]?.en ?? key;
  for (const a of args) s = s.replace('%@', String(a)).replace('%d', String(a));
  return s;
}
