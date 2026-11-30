import { accountingMounts, type AccountingBook } from './accounting-mounts';

const acceptedValue = /^[A-Za-z0-9_%+./=-]*$/u;

export function nativeCookies(header: string, book: AccountingBook) {
  const mount = accountingMounts[book];
  const aliases = new Map<string, string>([
    [mount.session, 'nexg_accounting_session'],
    [mount.xsrf, 'XSRF-TOKEN'],
  ]);
  const result: string[] = [];
  for (const entry of header.split(';')) {
    const cookie = entry.trim();
    const equals = cookie.indexOf('=');
    const name = cookie.slice(0, equals);
    const nativeName = aliases.get(name);
    const value = cookie.slice(equals + 1);
    if (equals < 1 || !nativeName || !acceptedValue.test(value)) continue;
    result.push(nativeName + '=' + value);
    aliases.delete(name);
  }
  return result.join('; ');
}

export function setAccountingCookies(source: Headers, output: Headers, book: AccountingBook) {
  const mount = accountingMounts[book];
  // Some Next fetch adapters combine Set-Cookie lines; Expires itself contains a comma.
  const lines = source.getSetCookie?.() ?? [];
  const cookies = lines.length ? lines : [source.get('set-cookie') ?? ''];
  for (const cookie of cookies.flatMap((line) => line.split(/,(?=\s*[^=;,\s]+=)/u))) {
    const [pair = '', ...attributes] = cookie.trim().split(/;\s*/u);
    const equals = pair.indexOf('=');
    if (equals < 1) continue;
    const name = pair.slice(0, equals);
    const value = pair.slice(equals + 1);
    if (!acceptedValue.test(value) || (name !== 'nexg_accounting_session' && name !== 'XSRF-TOKEN'))
      continue;
    const isSession = name === 'nexg_accounting_session';
    const flags = [
      (isSession ? mount.session : mount.xsrf) + '=' + value,
      'Path=' + mount.path,
      'Secure',
      'SameSite=Strict',
    ];
    if (isSession) flags.push('HttpOnly');
    for (const attribute of attributes) {
      if (/^max-age=-?\d+$/iu.test(attribute)) flags.push(attribute);
      if (/^expires=/iu.test(attribute)) {
        const expires = new Date(attribute.slice(8));
        if (Number.isFinite(expires.valueOf())) flags.push('Expires=' + expires.toUTCString());
      }
    }
    output.append('Set-Cookie', flags.join('; '));
  }
}
