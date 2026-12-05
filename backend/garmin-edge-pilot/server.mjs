import {createServer} from 'node:http';
import {isIP} from 'node:net';
import {pathToFileURL} from 'node:url';
import {PATH, PRODUCTION_PATHS, Rejection, checkRequest, readBody, finish, fail} from './http.mjs';

// Garmin Activity API v2.1, Push Service §4. Keep synchronized with the project firewall.
export const GARMIN_CIDRS = ['204.77.162.0/23', '204.77.163.0/24', '98.199.124.0/23', '185.132.79.0/24', '208.65.206.0/23', '185.207.94.0/23', '198.233.176.0/24'];
const ipv4 = value => value.split('.').reduce((n, part) => (n * 256 + Number(part)) >>> 0, 0);
export function allowedSource(header) {
  if (typeof header !== 'string') return false;
  // App Engine GFE appends CLIENT_IP, GLOBAL_FORWARDING_RULE_IP; all preceding entries are untrusted.
  const entries = header.split(',').map(value => value.trim());
  if (entries.length < 2 || !isIP(entries.at(-1)) || isIP(entries.at(-2)) !== 4) return false;
  const client = ipv4(entries.at(-2));
  return GARMIN_CIDRS.some(cidr => {
    const [network, bits] = cidr.split('/');
    const mask = (0xffffffff << (32 - Number(bits))) >>> 0;
    return (client & mask) === (ipv4(network) & mask);
  });
}
export function originConfig(value) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || !url.hostname.endsWith('.run.app') || url.username || url.password || url.port || url.pathname !== PATH || url.search || url.hash) throw new Error('Invalid pilot origin configuration');
  return {url: url.href, audience: url.origin};
}
const META = 'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/';
async function metadata(path, fetcher) {
  const response = await fetcher(META + path, {headers: {'Metadata-Flavor': 'Google'}, redirect: 'error', signal: AbortSignal.timeout(3000)});
  if (!response.ok) throw new Error('Metadata access failed');
  return response;
}
export async function loadSecret(version, fetcher = fetch) {
  if (!/^projects\/[a-z0-9-]+\/secrets\/[a-zA-Z0-9_-]+\/versions\/[1-9][0-9]*$/.test(version ?? '')) throw new Error('Pinned secret version required');
  const token = await (await metadata('token', fetcher)).json();
  if (typeof token.access_token !== 'string') throw new Error('Metadata token missing');
  const response = await fetcher(`https://secretmanager.googleapis.com/v1/${version}:access`, {headers: {Authorization: `Bearer ${token.access_token}`}, redirect: 'error', signal: AbortSignal.timeout(3000)});
  if (!response.ok) throw new Error('Secret access failed');
  const secret = Buffer.from((await response.json()).payload?.data ?? '', 'base64').toString('utf8');
  if (!/^[A-Za-z0-9_-]{43,128}$/.test(secret)) throw new Error('Strong base64url ingress secret required');
  return secret;
}
export function gateway({origin, secret, fetcher = fetch, identityToken, production = false, log = event => console.log(JSON.stringify(event))}) {
  const config = originConfig(origin);
  if (!/^[A-Za-z0-9_-]{43,128}$/.test(secret)) throw new Error('Strong ingress secret required');
  return async (req, res) => {
    try {
      checkRequest(req, production ? PRODUCTION_PATHS : [PATH]);
      if (req.headers['x-forwarded-proto'] !== 'https' || !allowedSource(req.headers['x-forwarded-for'])) throw new Rejection(403, 'source_rejected');
      const body = await readBody(req);
      const token = identityToken ? await identityToken(config.audience) : await (await metadata(`identity?audience=${encodeURIComponent(config.audience)}&format=full`, fetcher)).text();
      if (!token || /\s/.test(token)) throw new Error('Invalid identity token');
      // Construct fresh headers. Never forward caller Authorization, ingress secret, XFF, tracing or cookies.
      const response = await fetcher(production ? new URL(req.url, config.audience).href : config.url, {method: 'POST', headers: {'content-type': 'application/json', authorization: `Bearer ${token}`, [production ? 'x-plainstride-garmin-ingress' : 'x-plainstride-pilot-ingress']: secret}, body, redirect: 'error', signal: AbortSignal.timeout(10000)});
      // Do not read or log origin response bodies. Exact 200 only, no redirect/202 acknowledgement.
      await response.body?.cancel();
      if (response.status !== 200) throw new Rejection(502, 'origin_rejected');
      finish(res, log, 200, 'probe_accepted');
    } catch (error) { fail(res, log, error); }
  };
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    if (process.env.GAE_ENV !== 'standard') throw new Error('App Engine standard required');
    const production = process.env.GARMIN_PRODUCTION_GATEWAY_ENABLED === 'true';
    if (!production && (process.env.GARMIN_PRODUCTION_ORIGIN_URL || process.env.GARMIN_PRODUCTION_SECRET_VERSION)) throw new Error('Production gateway must be explicitly enabled');
    const secret = await loadSecret(production ? process.env.GARMIN_PRODUCTION_SECRET_VERSION : process.env.PILOT_SECRET_VERSION);
    const server = createServer(gateway({origin: production ? process.env.GARMIN_PRODUCTION_ORIGIN_URL : process.env.PILOT_ORIGIN_URL, secret, production}));
    server.requestTimeout = 20000;
    server.headersTimeout = 10000;
    server.listen(Number(process.env.PORT ?? 8080));
  } catch { console.error(JSON.stringify({event: 'garmin_pilot_startup', result: 'configuration_or_secret_failed'})); process.exitCode = 1; }
}
