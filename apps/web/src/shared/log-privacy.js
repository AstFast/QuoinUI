// Keep these rules aligned with shared/log-privacy.rs; both run the same fixtures.
export const MAX_LOG_LINE = 16384;
export const MAX_LOG_BYTES = 256 * 1024;
const MAX_INPUT = 1024 * 1024;
const encoder = new TextEncoder(), decoder = new TextDecoder();
const marker = '\n[truncated]\n';
const extensions = 'mod|mif|bar|sig|dat|bin|sav|save|zip|bbf|json|lua|png|jpg|jpeg|mp3|wav|mmf|txt|log|rs|cpp|h|c|qml|js|mjs|wasm|dll|so|exe';
const ending = new RegExp(`\\.(${extensions})(:[0-9]+(?::[0-9]+)?)?$`, 'i');
const extension = new RegExp(`\\.(${extensions})\\b(?::[0-9]+(?::[0-9]+)?)?`, 'gi');
const files = new RegExp(`<(?:path|file|application)#(?:[0-9]+|overflow)(?:\\.(?:${extensions}))?>|[^\\s"'<>;:,()=]+`, 'g');
const knownAlias = new RegExp(`^<(?:path|file|application)#(?:[0-9]+|overflow)(?:\\.(?:${extensions}))?>$`);
const hasExtension = new RegExp(`\\.(${extensions})\\b`, 'i');
const path = /(^|[\s=(:<\[])((?:[a-z]:[\\/]|\\\\|\/)[^\r\n"'<>;,]*)/im;
const boundary = /\s+[a-z_][a-z0-9_.-]*\s*=|:\s+|\s+\((?:os error|error|code)\b|\s+(?:failed|permission denied|not found|access denied)\b/i;

export function logBytes(text) { return encoder.encode(text).length; }
function floorBoundary(bytes, end) {
  while (end > 0 && (bytes[end] & 0xc0) === 0x80) end--;
  return end;
}
export function truncateLog(text) {
  const bytes = encoder.encode(text);
  if (bytes.length <= MAX_LOG_LINE) return text;
  const budget = MAX_LOG_LINE - marker.length;
  const headBudget = Math.floor(budget * 3 / 4);
  const head = floorBoundary(bytes, headBudget);
  let tail = bytes.length - (budget - headBudget);
  while ((bytes[tail] & 0xc0) === 0x80) tail++;
  return decoder.decode(bytes.subarray(0, head)) + marker + decoder.decode(bytes.subarray(tail));
}

function isIPv6(candidate) {
  const address = candidate.split('%')[0];
  // URL's host parser validates compressed and IPv4-mapped IPv6 in every target browser.
  if (!address.includes(':')) return false;
  try { return new URL(`http://[${address}]/`).hostname.startsWith('['); } catch { return false; }
}

export function createLogFilter() {
  const aliases = new Map(); let bytes = 0;
  function alias(kind, text) {
    const key = `${kind}:${text}`;
    let id = aliases.get(key);
    if (!id) {
      const size = logBytes(key);
      if (aliases.size < 256 && bytes + size <= 64 * 1024) {
        id = aliases.size + 1; aliases.set(key, id); bytes += size;
      } else id = 'overflow';
    }
    const end = ending.exec(text);
    return `<${kind}#${id}${end ? '.' + end[1].toLowerCase() : ''}>${end?.[2] ?? ''}`;
  }
  function redact(text) {
    const inputBytes = encoder.encode(text.slice(0, MAX_INPUT));
    const oversized = text.length > MAX_INPUT || inputBytes.length > MAX_INPUT;
    let value = oversized ? decoder.decode(inputBytes.subarray(0, floorBoundary(inputBytes, Math.min(MAX_INPUT, inputBytes.length)))) : text;
    if (oversized) value = value.slice(0, Math.max(0, value.lastIndexOf('\n')));
    value = value.replace(/\r\n?/g, '\n').replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/g, '');
    value = value.replace(/["']?\b(?:authorization|cookie|set-cookie|x-api-key)["']?[ \t]*[:=][ \t]*(?:"(?:\\.|[^"\\\r\n])*(?:"|$)|'(?:\\.|[^'\\\r\n])*(?:'|$)|[^\r\n]*)|["']?\b(?:password|passwd|token|secret|api[_-]?key|access_token|refresh_token)["']?[ \t]*[:=][ \t]*(?:"(?:\\.|[^"\\\r\n])*(?:"|$)|'(?:\\.|[^'\\\r\n])*(?:'|$)|[^\s,;]+)/gim, '<credentials>');
    value = value.replace(/\b(?:https?|wss?|ftp|file|content):\/\/[^\s<>"']+/gi, '<url>');
    value = value.replace(/(\b(?:unsafe path|linked directory entry|unsafe directory entry):[ \t]*)([^"'\r\n<>;]+)/gim, (whole, prefix, candidate) => {
      const end=boundary.exec(candidate)?.index ?? candidate.length;
      return prefix+alias('path',candidate.slice(0,end))+candidate.slice(end);
    });
    value = value.replace(/^(Starting |Guest session started: |HLE core took over: |Game exited: |Scanning the library: )([^\r\n]*)/gm, (whole, prefix, body) => {
      const end = body.includes(' · ') ? body.indexOf(' · ') : body.length;
      if (knownAlias.test(body.slice(0, end))) return whole;
      return prefix + alias(prefix.startsWith('Scanning') ? 'path' : 'application', body.slice(0, end)) + body.slice(end);
    });
    value = value.replace(/"[^"\r\n]*(?:"|$)|'[^'\r\n]*(?:'|$)/gm, whole => {
      const inner = whole.slice(1, whole.length>1 && whole.endsWith(whole[0]) ? -1 : undefined);
      if (/^(?:\/|\\\\|[a-z]:)/i.test(inner)) return `"${alias('path', inner)}"`;
      if (ending.test(inner)) return `"${alias('file', inner)}"`;
      return whole;
    });
    let paths = '', offset = 0, match;
    while ((match = path.exec(value.slice(offset)))) {
      paths += value.slice(offset, offset + match.index) + match[1];
      const candidate = match[2];
      let end = boundary.exec(candidate)?.index ?? candidate.length;
      extension.lastIndex = 0;
      for (const item of candidate.matchAll(extension)) {
        const after = item.index + item[0].length;
        if (after === candidate.length || /[\s)]/.test(candidate[after])) { end = Math.min(end, after); break; }
      }
      end = candidate.slice(0, end).trimEnd().length;
      paths += alias('path', candidate.slice(0, end));
      offset += match.index + match[1].length + end;
    }
    value = paths + value.slice(offset);
    value = value.replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, '<email>');
    // Do not mistake fragments of qualified service names for IPv6 addresses.
    const symbols = [...value.matchAll(/\b[A-Za-z_][A-Za-z_0-9]*(?:::[A-Za-z_][A-Za-z_0-9]*)+/g)]
      .filter(match => /[g-z_]/i.test(match[0])).map(match => [match.index, match.index + match[0].length]);
    let symbol = 0;
    value = value.replace(/[0-9a-fA-F:.]+(?:%[A-Za-z0-9_.-]+)?/g, (text, offset) => {
      while (symbols[symbol]?.[1] <= offset) symbol++;
      if (symbols[symbol]?.[0] <= offset && offset + text.length <= symbols[symbol][1]) return text;
      return isIPv6(text) ? '<ip>' : text;
    });
    value = value.replace(/\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}\b/g, '<ip>');
    value = value.replace(/\b0x[0-9a-f]{9,}\b/gi, text => text.slice(2).replace(/^0+/, '').length > 8 ? '<host-address>' : text);
    value = value.replace(files, text => text.startsWith('<') || !hasExtension.test(text) ? text : alias('file', text));
    if (oversized) value += '\n[input truncated]';
    return truncateLog(value);
  }
  return { redact, clear() { aliases.clear(); bytes = 0; } };
}
