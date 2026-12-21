// Сохранённые слова и папки вошедшего пользователя. folder_id null — папка «Сохранённое».

export const LIMITS = { words: 5000, folders: 100, text: 500, answer: 4000, sentence: 800, note: 4000, folderName: 60, app: 100 };

const clip = (v, n) => (typeof v === "string" ? v.trim().slice(0, n) : null) || null;

function wordOut(r) {
  return {
    id: r.id, folderId: r.folder_id || null, text: r.text, answer: r.answer || "", sentence: r.sentence || "",
    app: r.app || "", note: r.note || "",
    createdAt: new Date(Number(r.created_at)).toISOString(), updatedAt: new Date(Number(r.updated_at)).toISOString(),
  };
}

function folderOut(r) {
  return { id: r.id, name: r.name, createdAt: new Date(Number(r.created_at)).toISOString() };
}

export async function listSaved(db, userId) {
  const folders = (await db.prepare("SELECT * FROM folders WHERE user_id = ? ORDER BY created_at").bind(userId).all()).results || [];
  const words = (await db.prepare("SELECT * FROM saved_words WHERE user_id = ? ORDER BY created_at DESC LIMIT ?").bind(userId, LIMITS.words).all()).results || [];
  return { folders: folders.map(folderOut), words: words.map(wordOut), limits: LIMITS };
}

async function ownFolder(db, userId, folderId) {
  if (folderId == null || folderId === "") return null;
  const f = await db.prepare("SELECT id FROM folders WHERE id = ? AND user_id = ?").bind(String(folderId), userId).first();
  if (!f) throw new SavedError(404, "folder_not_found");
  return f.id;
}

export class SavedError extends Error {
  constructor(status, code) { super(code); this.status = status; this.code = code; }
}

/** Сохраняет слово. То же слово в той же папке не дублируется — возвращается существующая запись. */
export async function saveWord(db, userId, body, now = Date.now()) {
  const text = clip(body.text, LIMITS.text);
  if (!text) throw new SavedError(400, "empty_text");
  const folderId = await ownFolder(db, userId, body.folderId);
  const same = await db.prepare(
    "SELECT * FROM saved_words WHERE user_id = ? AND lower(text) = lower(?) AND " + (folderId ? "folder_id = ?" : "folder_id IS NULL")
  ).bind(...(folderId ? [userId, text, folderId] : [userId, text])).first();
  if (same) return wordOut(same);
  const count = await db.prepare("SELECT COUNT(*) AS n FROM saved_words WHERE user_id = ?").bind(userId).first();
  if ((count?.n || 0) >= LIMITS.words) throw new SavedError(409, "too_many_words");
  const id = crypto.randomUUID();
  await db.prepare(
    "INSERT INTO saved_words (id, user_id, folder_id, text, answer, sentence, app, note, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
  ).bind(id, userId, folderId, text, clip(body.answer, LIMITS.answer), clip(body.sentence, LIMITS.sentence),
    clip(body.app, LIMITS.app), clip(body.note, LIMITS.note), now, now).run();
  return wordOut(await db.prepare("SELECT * FROM saved_words WHERE id = ?").bind(id).first());
}

/** Меняет заметку и/или папку. folderId: null — «Сохранённое». */
export async function updateWord(db, userId, id, body, now = Date.now()) {
  const w = await db.prepare("SELECT * FROM saved_words WHERE id = ? AND user_id = ?").bind(String(id), userId).first();
  if (!w) throw new SavedError(404, "not_found");
  const note = "note" in body ? clip(body.note, LIMITS.note) : w.note;
  const folderId = "folderId" in body ? await ownFolder(db, userId, body.folderId) : w.folder_id;
  await db.prepare("UPDATE saved_words SET note = ?, folder_id = ?, updated_at = ? WHERE id = ?").bind(note, folderId, now, w.id).run();
  return wordOut(await db.prepare("SELECT * FROM saved_words WHERE id = ?").bind(w.id).first());
}

export async function deleteWord(db, userId, id) {
  const w = await db.prepare("SELECT id FROM saved_words WHERE id = ? AND user_id = ?").bind(String(id), userId).first();
  if (!w) throw new SavedError(404, "not_found");
  await db.prepare("DELETE FROM saved_words WHERE id = ?").bind(w.id).run();
}

export async function createFolder(db, userId, body, now = Date.now()) {
  const name = clip(body.name, LIMITS.folderName);
  if (!name) throw new SavedError(400, "empty_name");
  const count = await db.prepare("SELECT COUNT(*) AS n FROM folders WHERE user_id = ?").bind(userId).first();
  if ((count?.n || 0) >= LIMITS.folders) throw new SavedError(409, "too_many_folders");
  const id = crypto.randomUUID();
  await db.prepare("INSERT INTO folders (id, user_id, name, created_at) VALUES (?, ?, ?, ?)").bind(id, userId, name, now).run();
  return folderOut({ id, name, created_at: now });
}

export async function renameFolder(db, userId, id, body) {
  const name = clip(body.name, LIMITS.folderName);
  if (!name) throw new SavedError(400, "empty_name");
  const f = await db.prepare("SELECT * FROM folders WHERE id = ? AND user_id = ?").bind(String(id), userId).first();
  if (!f) throw new SavedError(404, "folder_not_found");
  await db.prepare("UPDATE folders SET name = ? WHERE id = ?").bind(name, f.id).run();
  return folderOut({ ...f, name });
}

/** Удаляет папку; её слова переходят в «Сохранённое». */
export async function deleteFolder(db, userId, id, now = Date.now()) {
  const f = await db.prepare("SELECT id FROM folders WHERE id = ? AND user_id = ?").bind(String(id), userId).first();
  if (!f) throw new SavedError(404, "folder_not_found");
  await db.prepare("UPDATE saved_words SET folder_id = NULL, updated_at = ? WHERE folder_id = ? AND user_id = ?").bind(now, f.id, userId).run();
  await db.prepare("DELETE FROM folders WHERE id = ?").bind(f.id).run();
}

export async function deleteAllSaved(db, userId) {
  await db.prepare("DELETE FROM saved_words WHERE user_id = ?").bind(userId).run();
  await db.prepare("DELETE FROM folders WHERE user_id = ?").bind(userId).run();
}
