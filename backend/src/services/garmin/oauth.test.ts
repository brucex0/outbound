import assert from "node:assert/strict";
import test from "node:test";
import { createHash, randomBytes } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { EncryptedLocalLinkStore, GarminOAuth } from "./oauth.js";

function setup() {
  const dir = mkdtempSync(join(tmpdir(), "garmin-oauth-test-"));
  const key = randomBytes(32), path = join(dir, "connections.enc");
  const store = new EncryptedLocalLinkStore(path, key);
  let now = 1000;
  const calls: Array<{ url: string; init?: RequestInit }> = [];
  const events: string[] = [];
  let fail = false;
  let wait: Promise<void> | undefined;
  const request: typeof fetch = async (url, init) => {
    calls.push({ url: String(url), init });
    if (wait) await wait;
    if (fail) return new Response("private provider error", { status: 401 });
    if (String(url).endsWith("/token")) return Response.json({ access_token: "private-access", refresh_token: "private-refresh", expires_in: 3600, token_type: "bearer" });
    if (String(url).endsWith("/id")) return Response.json({ userId: "private-provider-id" });
    if (String(url).endsWith("/permissions")) return Response.json({ permissions: ["ACTIVITY_EXPORT", "WORKOUT_IMPORT", "COURSE_IMPORT"] });
    return new Response(null, { status: 204 });
  };
  const oauth = new GarminOAuth({ clientId: "fixture-client", clientSecret: "fixture-secret", redirectUri: "http://127.0.0.1:8787/callback" }, store, request, () => now, result => events.push(result));
  const start = (user = "alice") => new URL(oauth.start(user).authorizationUrl);
  const query = (url: URL) => new URLSearchParams({ state: url.searchParams.get("state")!, code: "private-code" });
  return { oauth, start, query, calls, events, store, key, path, advance: () => now += 600001, fail: () => fail = true, wait: (value: Promise<void>) => wait = value,
    cleanup: () => rmSync(dir, { recursive: true, force: true }) };
}

test("successful PKCE exchange uses latest Basic contract, verified identity, encrypted persistence and account isolation", async () => {
  const f = setup(); try {
    const url = f.start();
    assert.equal(url.origin, "https://connect.garmin.com"); assert.equal(url.searchParams.get("code_challenge_method"), "S256");
    assert.equal(await f.oauth.callback(f.query(url)), "connected");
    const tokenCall = f.calls[0]!;
    assert.equal(tokenCall.url, "https://diauth.garmin.com/di-oauth2-service/oauth/token");
    const headers = tokenCall.init!.headers as Record<string, string>;
    assert.equal(headers.Authorization, `Basic ${Buffer.from("fixture-client:fixture-secret").toString("base64")}`);
    const body = tokenCall.init!.body as URLSearchParams;
    assert.equal(body.get("client_secret"), null);
    assert.equal(createHash("sha256").update(body.get("code_verifier")!).digest("base64url"), url.searchParams.get("code_challenge"));
    assert.deepEqual(f.oauth.status("bob"), { connected: false });
    assert.equal(f.oauth.status("alice").connected, true);
    assert.equal(new EncryptedLocalLinkStore(f.path, f.key).get("alice")?.providerUserId, "private-provider-id");
    assert.doesNotMatch(readFileSync(f.path).toString(), /private-access|private-refresh|private-provider-id|alice/);
    assert.equal(await f.oauth.callback(f.query(url)), "invalid_state");
    assert.equal(f.calls.length, 3);
    assert.deepEqual(f.events, ["started", "connected", "invalid_state"]);
  } finally { f.cleanup(); }
});
test("unknown, expired, duplicate, denied and missing-code callbacks never exchange and cannot replay", async () => {
  const f = setup(); try {
    assert.equal(await f.oauth.callback(new URLSearchParams({ state: "unknown", code: "x" })), "invalid_state");
    const expired = f.start(); f.advance(); assert.equal(await f.oauth.callback(f.query(expired)), "invalid_state");
    const denied = f.start(); const denial = f.query(denied); denial.set("error", "access_denied");
    assert.equal(await f.oauth.callback(denial), "denied"); assert.equal(await f.oauth.callback(f.query(denied)), "invalid_state");
    const malformed = f.start(); const duplicate = f.query(malformed); duplicate.append("code", "second");
    assert.equal(await f.oauth.callback(duplicate), "invalid_callback");
    const missing = f.start(); assert.equal(await f.oauth.callback(new URLSearchParams({ state: missing.searchParams.get("state")! })), "invalid_callback");
    const duplicateState = f.start(); const duplicated = f.query(duplicateState); duplicated.append("state", "other");
    assert.equal(await f.oauth.callback(duplicated), "invalid_state");
    assert.equal(f.calls.length, 0);
  } finally { f.cleanup(); }
});
test("provider failure consumes state and never writes a link", async () => {
  const f = setup(); try { const url = f.start(); f.fail(); assert.equal(await f.oauth.callback(f.query(url)), "provider_failed");
    assert.equal(await f.oauth.callback(f.query(url)), "invalid_state"); assert.equal(f.oauth.status("alice").connected, false);
  } finally { f.cleanup(); }
});
test("provider identity cannot silently transfer between local users", async () => {
  const f = setup(); try { assert.equal(await f.oauth.callback(f.query(f.start())), "connected");
    assert.equal(await f.oauth.callback(f.query(f.start("bob"))), "identity_conflict"); assert.equal(f.oauth.status("bob").connected, false);
  } finally { f.cleanup(); }
});
test("disconnect and superseding starts invalidate in-flight callbacks", async () => {
  for (const action of ["disconnect", "restart"]) {
    const f = setup(); try {
      let release!: () => void; f.wait(new Promise<void>(resolve => release = resolve));
      const pending = f.oauth.callback(f.query(f.start()));
      if (action === "disconnect") await f.oauth.disconnect("alice"); else f.start();
      release(); assert.equal(await pending, "invalid_state"); assert.equal(f.oauth.status("alice").connected, false);
    } finally { f.cleanup(); }
  }
});
test("disconnect calls provider before removing credentials and failures preserve retry", async () => {
  const f = setup(); try { await f.oauth.callback(f.query(f.start())); await f.oauth.disconnect("alice");
    assert.equal(f.calls.at(-1)?.url, "https://apis.garmin.com/partner-gateway/rest/user/registration");
    assert.equal(f.calls.at(-1)?.init?.method, "DELETE"); assert.equal(f.oauth.status("alice").connected, false);
    await f.oauth.callback(f.query(f.start())); f.fail(); await assert.rejects(f.oauth.disconnect("alice"));
    assert.equal(f.oauth.status("alice").connected, true);
  } finally { f.cleanup(); }
});

test("start is blocked while provider revocation is in flight", async () => {
  const f = setup(); try {
    await f.oauth.callback(f.query(f.start()));
    let release!: () => void; f.wait(new Promise<void>(resolve => release = resolve));
    const disconnecting = f.oauth.disconnect("alice");
    assert.throws(() => f.start(), /provider_failed/);
    release(); await disconnecting;
    assert.equal(f.oauth.status("alice").connected, false);
  } finally { f.cleanup(); }
});
