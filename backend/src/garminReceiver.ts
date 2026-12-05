// Dedicated IAM-private Cloud Run entrypoint. Never mount public account/AI APIs.
import { serve } from "@hono/node-server";
import { Hono } from "hono";
import webhooks from "./routes/garminWebhooks.js";
import { garminConfig } from "./services/garmin/production.js";

if (!garminConfig()) throw new Error("garmin_configuration_required");
const app = new Hono();
app.get("/health", c => c.json({ status: "ok" }));
app.route("/webhooks/garmin", webhooks);
serve({ fetch: app.fetch, port: Number(process.env.PORT ?? 3000) });
