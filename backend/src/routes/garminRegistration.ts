import { Hono } from "hono";
import { productionGarmin } from "./garmin.js";
import type { AppEnv } from "../types/hono.js";

const router = new Hono<AppEnv>();

// Reserve an HTTPS redirect URI for developer registration only. Do not read,
// reflect, log, exchange, or forward OAuth query parameters before OAuth exists.
router.get("/oauth/callback", async (c) => {
  c.header("Cache-Control", "no-store");
  c.header("Referrer-Policy", "no-referrer");
  c.header("Content-Security-Policy", "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'");
  c.header("X-Content-Type-Options", "nosniff");
  const service = productionGarmin();
  if (service) {
    let success = false;
    try { success = await service.callback(new URL(c.req.url).searchParams); }
    catch { console.warn("[garmin] operation failed", { operation: "oauth_callback", category: "persistence" }); }
    return c.html(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Garmin connection — Plainstride</title></head><body><main><h1>${success ? "Garmin connected" : "Garmin connection unsuccessful"}</h1><p>${success ? "Return to Plainstride to check your connection." : "Return to Plainstride and try linking again."}</p><a href="/privacy/garmin" rel="noreferrer">Garmin privacy addendum</a></main></body></html>`);
  }
  return c.html(`<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Garmin connection — Plainstride</title></head>
<body><main><h1>Garmin linking is not available yet</h1><p>This address is reserved for Garmin developer registration. Plainstride cannot link your Garmin account until approval, credentials, and the integration are ready. No Garmin account was connected by this page.</p><p><a href="/privacy/garmin" rel="noreferrer">Garmin privacy addendum</a></p><p>Questions? <a href="mailto:info@plainstride.com" rel="noreferrer">info@plainstride.com</a></p></main></body></html>`);
});

export default router;
