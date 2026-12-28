import { createPrivateKey, sign } from 'node:crypto';
import { setTimeout as sleep } from 'node:timers/promises';

export function appleCredentials(env = process.env) {
  const keyId = env.ASC_KEY_ID ?? '';
  const issuerId = env.ASC_ISSUER_ID ?? '';
  const privateKey = env.ASC_PRIVATE_KEY?.trim() ?? '';
  if (!/^[A-Z0-9]{10}$/.test(keyId))
    throw new Error('Set ASC_KEY_ID in the testflight environment.');
  if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(issuerId))
    throw new Error('Set ASC_ISSUER_ID to the team key issuer UUID.');
  try {
    if (
      !privateKey.startsWith('-----BEGIN PRIVATE KEY-----') ||
      !privateKey.endsWith('-----END PRIVATE KEY-----')
    )
      throw new Error();
    const key = createPrivateKey(privateKey);
    if (key.asymmetricKeyDetails?.namedCurve !== 'prime256v1') throw new Error();
  } catch {
    throw new Error(
      'Set ASC_PRIVATE_KEY to the complete, unencrypted App Store Connect team .p8 file.',
    );
  }
  return { keyId, issuerId, privateKey };
}

/** @param {object} value */
function encode(value) {
  return Buffer.from(JSON.stringify(value)).toString('base64url');
}

/** @param {ReturnType<typeof appleCredentials>} credentials */
export function appStoreClient({ keyId, issuerId, privateKey }, request = fetch, wait = sleep) {
  const key = createPrivateKey(privateKey);
  let renewAt = 0;
  let token = '';
  function authorization() {
    const now = Math.floor(Date.now() / 1000);
    if (now >= renewAt) {
      const header = encode({ alg: 'ES256', kid: keyId, typ: 'JWT' });
      const claims = encode({ iss: issuerId, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' });
      const input = header + '.' + claims;
      const signature = sign('sha256', Buffer.from(input), { key, dsaEncoding: 'ieee-p1363' });
      token = 'Bearer ' + input + '.' + signature.toString('base64url');
      renewAt = now + 540;
    }
    return token;
  }

  /**
   * @param {'GET'|'POST'|'PATCH'} method
   * @param {string} path
   * @param {Record<string, unknown>} [payload]
   */
  async function send(method, path, payload) {
    if (!/^[a-zA-Z0-9_-]+(?:\/[a-zA-Z0-9_-]+)*$/.test(path))
      throw new Error('Invalid Apple API path.');
    const url = new URL('https://api.appstoreconnect.apple.com/v1/' + path);
    if (method === 'GET')
      url.search = new URLSearchParams(/** @type {Record<string, string>} */ (payload)).toString();
    for (let attempt = 0; ; attempt++) {
      const response = await request(url, {
        method,
        redirect: 'error',
        signal: AbortSignal.timeout(30000),
        headers: { Authorization: authorization(), 'Content-Type': 'application/json' },
        body: method === 'GET' ? undefined : JSON.stringify({ data: payload }),
      });
      if (response.status === 204) return;
      if (response.ok) {
        const result = await response.json().catch(() => null);
        if (!result || !Object.hasOwn(result, 'data'))
          throw new Error('Invalid Apple response for ' + path);
        return result;
      }
      // Never replay a write after an ambiguous response. On a rerun we read the current review state.
      if (method === 'GET' && attempt < 2 && (response.status === 429 || response.status >= 500)) {
        await response.body?.cancel();
        await wait(
          Math.min(60, Math.max(2 ** attempt, Number(response.headers.get('Retry-After')) || 0)) *
            1000,
        );
        continue;
      }
      const problem = await response.json().catch(() => null);
      const codes = [];
      if (Array.isArray(problem?.errors)) {
        for (const error of problem.errors) {
          if (typeof error?.code === 'string' && /^[A-Z0-9_.-]{1,120}$/.test(error.code))
            codes.push(error.code);
        }
      }
      throw new Error(
        `Apple rejected ${method} ${path} (HTTP ${response.status} ${codes.join(', ')}). Check App Store Connect.`,
      );
    }
  }

  /**
   * @param {'GET'|'POST'|'PATCH'} method
   * @param {string} path
   * @param {Record<string, unknown>} [payload]
   */
  return async function api(method, path, payload) {
    const response = await send(method, path, payload);
    if (!response) return;
    const { data } = response;
    let next = response.links?.next;
    const seen = new Set();
    while (next) {
      // Only carry the pagination cursor forward, never send a token to a URL from a response.
      const cursor = new URL(next).searchParams.get('cursor');
      if (
        method !== 'GET' ||
        !Array.isArray(data) ||
        !cursor ||
        seen.has(cursor) ||
        seen.size >= 50
      )
        throw new Error('Invalid Apple pagination for ' + path);
      seen.add(cursor);
      const page = await send('GET', path, { ...payload, cursor });
      data.push(...page.data);
      next = page.links?.next;
    }
    return data;
  };
}
