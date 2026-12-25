// Shared by the browser and Qt's ECMAScript engine. Data is never interpreted as markup or code.
const DAY = 24 * 60 * 60 * 1000;
const ownKeys = (value, allowed) => value && typeof value === 'object' && !Array.isArray(value) && Object.keys(value).every(key => allowed.includes(key));
const safeText = (value, limit) => typeof value === 'string' && value.trim().length > 0 && value.length <= limit && !/[\u0000-\u0008\u000b-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(value);

export function parseNotice(text, version, platform) {
  if (typeof text !== 'string' || text.length > 4096 || text.trim().length === 0) return null;
  try {
    const data = JSON.parse(text);
    if (!ownKeys(data, ['schema', 'enabled', 'version', 'sequence', 'platforms', 'content']) || data.schema !== 1 || typeof data.enabled !== 'boolean' ||
        data.version !== version || !Number.isSafeInteger(data.sequence) || data.sequence < 1 ||
        !Array.isArray(data.platforms) || data.platforms.length < 1 || data.platforms.length > 2 ||
        !data.platforms.every(value => value === 'web' || value === 'qt') || !data.platforms.includes(platform) ||
        !ownKeys(data.content, ['en', 'zh-CN']) || !data.content.en) return null;
    for (const language of Object.keys(data.content)) {
      const entry = data.content[language];
      if (!ownKeys(entry, ['title', 'items']) || !safeText(entry.title, 100) || !Array.isArray(entry.items) ||
          entry.items.length < 1 || entry.items.length > 8 || !entry.items.every(item => safeText(item, 300))) return null;
    }
    return data;
  } catch (error) { return null; }
}

export function readNoticeState(text) {
  try {
    if (typeof text !== 'string' || text.length > 512) throw new Error('state');
    const data = JSON.parse(text);
    if (!ownKeys(data, ['sequence', 'lastShown', 'disabled']) || !Number.isSafeInteger(data.sequence) || data.sequence < 0 ||
        !Number.isSafeInteger(data.lastShown) || data.lastShown < 0 || typeof data.disabled !== 'boolean') throw new Error('state');
    return data;
  } catch (error) { return { sequence: 0, lastShown: 0, disabled: false }; }
}

export function planNotice(text, version, platform, savedState, now) {
  const notice = parseNotice(text, version, platform);
  if (!notice || !notice.enabled || !Number.isSafeInteger(now) || now < 0) return { notice: null, next: null, show: false };
  const state = readNoticeState(savedState);
  // First installation establishes a baseline. Rollbacks and edits to an existing sequence never nag.
  const show = state.sequence > 0 && notice.sequence > state.sequence && !state.disabled && now - state.lastShown >= DAY;
  return { notice, show, next: { sequence: Math.max(state.sequence, notice.sequence), lastShown: show ? now : state.lastShown, disabled: state.disabled } };
}

export function noticeContent(notice, language) {
  return notice.content[String(language).toLowerCase().startsWith('zh') ? 'zh-CN' : 'en'] || notice.content.en;
}
