import { html, useT } from './runtime.js';
import { noticeContent } from '../../../../shared/release-notice.mjs';
export function ReleaseNotice({ notice, enabled, onEnabled, onClose, preferenceError }) {
  const T = useT();
  const content = noticeContent(notice, T.lang);
  return html`<div class="overlay" onClick=${event => { if(event.target === event.currentTarget) onClose(); }}>
    <section class="modal release-notice" role="dialog" aria-modal="true">
      <h2>${content.title}</h2><p class="release-version">Quoin · ${notice.version}</p>
      <ul>${content.items.map(item => html`<li>${item}</li>`)}</ul>
      <label><input type="checkbox" checked=${enabled} onChange=${event => onEnabled(event.target.checked)} />${T('notice.auto')}</label>
      ${preferenceError && html`<p role="alert">${T('notice.storageError')}</p>`}
      <div class="buttons"><button class="primary" onClick=${onClose}>${T('notice.close')}</button></div>
    </section>
  </div>`;
}
