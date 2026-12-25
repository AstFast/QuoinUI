import { planNotice, readNoticeState } from '../../../../shared/release-notice.mjs';
const VERSION = typeof __QUOIN_VERSION__ !== 'undefined' ? __QUOIN_VERSION__ : 'dev';
const KEY = 'quoin.release-notice.v1';
export function peekReleaseNotice(text, storage = undefined, version = VERSION) {
  try { const target = storage === undefined ? globalThis.localStorage : storage; return { ...planNotice(text, version, 'web', target.getItem(KEY), Date.now()), show: false }; }
  catch { return { ...planNotice(text, version, 'web', null, Date.now()), storageError: true }; }
}
export async function claimReleaseNotice(text, platform = globalThis, version = VERSION) {
  try {
    const storage = platform.localStorage;
    const locks = platform.navigator?.locks;
    if (!locks?.request) return { ...releaseNotice(text, storage, version), show: false };
    return await locks.request('quoin-release-notice', { ifAvailable: true }, lock => lock
      ? releaseNotice(text, storage, version)
      : peekReleaseNotice(text, storage, version));
  } catch { return { ...planNotice(text, version, 'web', null, Date.now()), storageError: true }; }
}
export async function changeReleaseNoticePreference(disabled, platform = globalThis) {
  try {
    const storage = platform.localStorage;
    const locks = platform.navigator?.locks;
    if (!locks?.request) return disableReleaseNotices(disabled, storage);
    return await locks.request('quoin-release-notice', { ifAvailable: true }, lock => !!lock && disableReleaseNotices(disabled, storage));
  }
  catch { return false; }
}
export function releaseNotice(text, storage = undefined, version = VERSION, now = Date.now()) {
  let plan = planNotice(text, version, 'web', null, now);
  try {
    const target = storage === undefined ? globalThis.localStorage : storage;
    plan = planNotice(text, version, 'web', target.getItem(KEY), now);
    // Failure to persist must not turn every launch into a popup.
    if (plan.next) target.setItem(KEY, JSON.stringify(plan.next));
    return plan;
  } catch { return { ...plan, show: false, storageError: true }; }
}
export function disableReleaseNotices(disabled, storage = undefined) {
  try {
    const target = storage === undefined ? globalThis.localStorage : storage;
    const state = readNoticeState(target.getItem(KEY));
    target.setItem(KEY, JSON.stringify({ ...state, disabled }));
    return true;
  } catch { return false; }
}
