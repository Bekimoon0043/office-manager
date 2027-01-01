// Signed tokens (HS256), shared by the service, the key generator and the tests.
import { createHmac, timingSafeEqual } from 'node:crypto';

const part = (v) => Buffer.from(JSON.stringify(v)).toString('base64url');
const mac = (secret, text) => createHmac('sha256', secret).update(text).digest();

export function sign(secret, claims) {
  const body = `${part({ alg: 'HS256', typ: 'JWT' })}.${part(claims)}`;
  return `${body}.${mac(secret, body).toString('base64url')}`;
}

/** The claims of a valid token, otherwise null. */
export function verify(secret, token) {
  const [h, p, s] = String(token ?? '').split('.');
  if (!h || !p || !s) return null;
  try {
    if (JSON.parse(Buffer.from(h, 'base64url')).alg !== 'HS256') return null;
    const got = Buffer.from(s, 'base64url'), expected = mac(secret, `${h}.${p}`);
    if (got.length !== expected.length || !timingSafeEqual(got, expected)) return null;
    const claims = JSON.parse(Buffer.from(p, 'base64url'));
    return typeof claims.exp === 'number' && claims.exp > Date.now() / 1000 ? claims : null;
  } catch { return null; }
}

/** The two fixed keys of the platform: one for every visitor, one for the server alone. */
export function platformKeys(secret) {
  const iat = Math.floor(Date.now() / 1000), exp = iat + 10 * 365 * 86400;
  return { anon: sign(secret, { role: 'anon', iss: 'luxurycon', iat, exp }), service: sign(secret, { role: 'service_role', iss: 'luxurycon', iat, exp }) };
}
