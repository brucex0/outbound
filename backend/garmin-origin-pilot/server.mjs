import {createServer} from 'node:http';
import {createHash, timingSafeEqual} from 'node:crypto';
import {pathToFileURL} from 'node:url';
import {Rejection, checkRequest, readBody, finish, fail} from './http.mjs';
const digest = value => createHash('sha256').update(value).digest();
export function probe({secret, log = event => console.log(JSON.stringify(event))}) {
  if (!/^[A-Za-z0-9_-]{43,128}$/.test(secret ?? '')) throw new Error('Strong ingress secret required');
  const expected = digest(secret);
  return async (req, res) => {
    try {
      checkRequest(req);
      const provided = req.headers['x-plainstride-pilot-ingress'];
      if (typeof provided !== 'string' || !timingSafeEqual(digest(provided), expected)) throw new Rejection(403, 'ingress_rejected');
      const body = await readBody(req);
      let envelope;
      try { envelope = JSON.parse(body.toString('utf8')); } catch { throw new Rejection(400, 'invalid_json'); }
      if (!envelope || typeof envelope !== 'object' || Array.isArray(envelope) || Object.keys(envelope).length !== 1 || !Array.isArray(envelope.activities) || envelope.activities.length === 0 || envelope.activities.length > 1000 || !envelope.activities.every(item => item && typeof item === 'object' && !Array.isArray(item) && typeof item.userId === 'string' && item.userId.length > 0 && typeof item.summaryId === 'string' && item.summaryId.length > 0)) throw new Rejection(400, 'invalid_envelope');
      // Deliberately discard all data. No app imports, database, callbacks or asynchronous work.
      finish(res, log, 200, 'probe_accepted', envelope.activities.length);
    } catch (error) { fail(res, log, error); }
  };
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const server = createServer(probe({secret: process.env.PILOT_INGRESS_SECRET}));
    server.requestTimeout = 20000;
    server.headersTimeout = 10000;
    server.listen(Number(process.env.PORT ?? 8080));
  } catch { console.error(JSON.stringify({event: 'garmin_pilot_startup', result: 'configuration_failed'})); process.exitCode = 1; }
}
