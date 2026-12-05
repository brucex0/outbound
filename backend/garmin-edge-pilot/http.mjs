export const PATH = '/webhooks/garmin/activities';
export const MAX_BYTES = 1024 * 1024;
export class Rejection extends Error {
  constructor(status, result) { super(result); this.status = status; this.result = result; }
}
export const PRODUCTION_PATHS = [PATH, "/webhooks/garmin/deregistrations", "/webhooks/garmin/user-permissions"];
export function checkRequest(req, paths = [PATH]) {
  if (!paths.includes(req.url)) throw new Rejection(404, 'route_rejected');
  if (req.method !== 'POST') throw new Rejection(405, 'method_rejected');
  if (!/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(req.headers['content-type'] ?? '')) throw new Rejection(415, 'content_type_rejected');
  if (req.headers['content-encoding']) throw new Rejection(415, 'encoding_rejected');
}
export async function readBody(req) {
  const length = req.headers['content-length'];
  if (length && (!/^\d+$/.test(length) || Number(length) > MAX_BYTES)) throw new Rejection(413, 'payload_too_large');
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BYTES) throw new Rejection(413, 'payload_too_large');
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}
export function finish(res, log, status, result, count) {
  // Only bounded operational categories. Never include headers, URLs, errors or payload fields.
  log({event: 'garmin_pilot_result', schema_version: 1, result, status, ...(count === undefined ? {} : {count})});
  res.writeHead(status, {'content-type': 'application/json', 'cache-control': 'no-store'});
  res.end(JSON.stringify({result}));
}
export function fail(res, log, error) {
  finish(res, log, error instanceof Rejection ? error.status : 502, error instanceof Rejection ? error.result : 'operation_failed');
}
