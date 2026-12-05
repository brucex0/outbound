import {createServer} from 'node:http';
import {createHash, timingSafeEqual} from 'node:crypto';
import {pathToFileURL} from 'node:url';
import {Rejection, checkRequest, readBody, finish, fail} from './http.mjs';
const digest = value => createHash('sha256').update(value).digest();
const strongSecret = value => /^[A-Za-z0-9_-]{43,128}$/.test(value ?? '');
const SAMPLE_PATH = '/pilot/sample';
// Only fields consumed by the canonical summary importer; never routes, samples,
// tokens or arbitrary vendor extensions. This service has no database or AI access.
const SUMMARY_FIELDS = ['userId', 'summaryId', 'activityId', 'activityType', 'activityName',
  'startTimeInSeconds', 'startTimeOffsetInSeconds', 'durationInSeconds', 'distanceInMeters',
  'totalElevationGainInMeters', 'averagePaceInMinutesPerKilometer', 'averageSpeedInMetersPerSecond',
  'averageHeartRateInBeatsPerMinute', 'maxHeartRateInBeatsPerMinute', 'activeKilocalories', 'deviceName'];
export function captureConfig(env, now = Date.now()) {
  if (env.PILOT_CAPTURE_ENABLED !== 'true') {
    if (env.PILOT_CAPTURE_PROVIDER_SHA256 || env.PILOT_CAPTURE_PULL_SECRET || env.PILOT_CAPTURE_EXPIRES_AT || env.PILOT_CAPTURE_ACTIVITY_NAME_SHA256) throw new Error('Capture fields require explicit enablement');
    return undefined;
  }
  const expiresAt = Date.parse(env.PILOT_CAPTURE_EXPIRES_AT ?? '');
  if (!Number.isFinite(expiresAt) || expiresAt <= now || expiresAt > now + 3600000
    || !(/^[a-f0-9]{64}$/).test(env.PILOT_CAPTURE_PROVIDER_SHA256 ?? '') || !strongSecret(env.PILOT_CAPTURE_PULL_SECRET)
    || env.PILOT_CAPTURE_PULL_SECRET === env.PILOT_INGRESS_SECRET
    || (env.PILOT_CAPTURE_ACTIVITY_NAME_SHA256 !== undefined && !(/^[a-f0-9]{64}$/).test(env.PILOT_CAPTURE_ACTIVITY_NAME_SHA256))) throw new Error('Invalid bounded capture configuration');
  return {providerDigest: env.PILOT_CAPTURE_PROVIDER_SHA256, pullSecret: env.PILOT_CAPTURE_PULL_SECRET, expiresAt, activityNameDigest: env.PILOT_CAPTURE_ACTIVITY_NAME_SHA256};
}
export function probe({secret, capture, now = Date.now, log = event => console.log(JSON.stringify(event))}) {
  if (!/^[A-Za-z0-9_-]{43,128}$/.test(secret ?? '')) throw new Error('Strong ingress secret required');
  if (capture && (!strongSecret(capture.pullSecret) || capture.pullSecret === secret || !(/^[a-f0-9]{64}$/).test(capture.providerDigest ?? '')
    || !Number.isFinite(capture.expiresAt) || capture.expiresAt <= now() || capture.expiresAt > now() + 3600000
    || (capture.activityNameDigest !== undefined && !(/^[a-f0-9]{64}$/).test(capture.activityNameDigest)))) throw new Error('Invalid bounded capture configuration');
  const expected = digest(secret);
  let sample;
  let consumed = false;
  const expiry = capture && setTimeout(() => { sample = undefined; consumed = true; }, capture.expiresAt - now());
  expiry?.unref();
  return async (req, res) => {
    try {
      if (req.url === SAMPLE_PATH) {
        if (!capture || now() >= capture.expiresAt || consumed) { sample = undefined; throw new Rejection(404, 'capture_unavailable'); }
        if (req.method !== 'POST') throw new Rejection(405, 'method_rejected');
        const supplied = req.headers['x-plainstride-pilot-pull'];
        if (typeof supplied !== 'string' || !timingSafeEqual(digest(supplied), digest(capture.pullSecret))) throw new Rejection(403, 'pull_rejected');
        if (!sample) throw new Rejection(409, 'sample_pending');
        const body = sample;
        sample = undefined;
        consumed = true;
        clearTimeout(expiry);
        log({event: 'garmin_pilot_result', schema_version: 1, result: 'sample_pulled', status: 200});
        res.writeHead(200, {'content-type': 'application/json', 'cache-control': 'no-store'});
        res.end(body);
        return;
      }
      checkRequest(req);
      const provided = req.headers['x-plainstride-pilot-ingress'];
      if (typeof provided !== 'string' || !timingSafeEqual(digest(provided), expected)) throw new Rejection(403, 'ingress_rejected');
      const body = await readBody(req);
      let envelope;
      try { envelope = JSON.parse(body.toString('utf8')); } catch { throw new Rejection(400, 'invalid_json'); }
      // Activity API 2.1 §§4.1/6.2 uses a separate list key for manually
      // created/updated summaries. Accept it only for the explicit isolated
      // canary; the default discard-only probe retains its activities contract.
      const key = envelope && typeof envelope === 'object' && !Array.isArray(envelope) && Object.keys(envelope).length === 1
        ? Object.keys(envelope)[0] : undefined;
      const summaries = key === 'activities' || (capture && key === 'manuallyUpdatedActivities') ? envelope[key] : undefined;
      if (!Array.isArray(summaries) || summaries.length === 0 || summaries.length > 1000 || !summaries.every(item => item && typeof item === 'object' && !Array.isArray(item) && typeof item.userId === 'string' && item.userId.length > 0 && typeof item.summaryId === 'string' && item.summaryId.length > 0)) throw new Rejection(400, 'invalid_envelope');
      // Explicit optional canary stores one bounded filtered batch in this process
      // until one authenticated pull or absolute expiry. Restart loses it. Default
      // remains discard-only, and 200 is never a durable/import acknowledgement.
      if (capture && now() < capture.expiresAt && !consumed && !sample) {
        const matching = summaries.filter(item => digest(item.userId).toString('hex') === capture.providerDigest && item.activityType === 'RUNNING'
          && (!capture.activityNameDigest || (typeof item.activityName === 'string' && digest(item.activityName).toString('hex') === capture.activityNameDigest))).slice(0, 100);
        if (matching.length) sample = JSON.stringify({activities: matching.map(item => Object.fromEntries(SUMMARY_FIELDS.filter(key => ['string', 'number'].includes(typeof item[key])).map(key => [key, item[key]])))});
      }
      finish(res, log, 200, 'probe_accepted', summaries.length);
    } catch (error) { fail(res, log, error); }
  };
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const server = createServer(probe({secret: process.env.PILOT_INGRESS_SECRET, capture: captureConfig(process.env)}));
    server.requestTimeout = 20000;
    server.headersTimeout = 10000;
    server.listen(Number(process.env.PORT ?? 8080));
  } catch { console.error(JSON.stringify({event: 'garmin_pilot_startup', result: 'configuration_failed'})); process.exitCode = 1; }
}
