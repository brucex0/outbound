import { DatabaseSync } from "node:sqlite";
import { mkdirSync } from "node:fs";
import { dirname } from "node:path";
import { randomUUID } from "node:crypto";

export type RaceDistance = "marathon" | "half_marathon";
export type Region = { country: "US" | "CA"; state: string; label: string };
export type RaceCandidate = {
  source: "runsignup";
  sourceRaceId: string;
  sourceEventIds: string[];
  country: "US" | "CA";
  state: string;
  city: string;
  name: string;
  year: number;
  distance: RaceDistance;
  startDate: string;
  registrationUrl: string;
  courseUrl: null;
  courseStatus: "unverified";
  observedAt: string;
};
export type CollectorReport = {
  runId: string;
  source: string;
  totals: { total: number; marathons: number | null; half_marathons: number | null; missing_course_url: number | null };
  counts: Array<{ country: string; distance: string; count: number }>;
  slices: Array<{ country: string; state: string; year: number; status: string; pages: number; listings: number; candidates: number; error_category: string | null }>;
  gaps: { allCoursesUnverified: true; missingCourseUrl: string };
};
export type StoredCandidate = Omit<RaceCandidate, "sourceEventIds"|"courseUrl"|"courseStatus"|"observedAt"> & {
  courseUrl: null;
  courseStatus: "unverified";
  sourceEventIds: string[];
  firstSeenAt: string;
  lastSeenAt: string;
};
type RunSignupEvent = { event_id?: number; name?: string; details?: string | null; distance?: string | null; event_type?: string; start_time?: string | null };
type RunSignupRace = {
  race_id?: number; name?: string; last_date?: string; next_date?: string; url?: string; is_draft_race?: string; is_private_race?: string;
  address?: { city?: string; state?: string; country_code?: string };
  events?: RunSignupEvent[];
};

export const usStates: Region[] = [
  ["AL","Alabama"],["AK","Alaska"],["AZ","Arizona"],["AR","Arkansas"],["CA","California"],["CO","Colorado"],["CT","Connecticut"],["DE","Delaware"],["DC","District of Columbia"],["FL","Florida"],["GA","Georgia"],["HI","Hawaii"],["ID","Idaho"],["IL","Illinois"],["IN","Indiana"],["IA","Iowa"],["KS","Kansas"],["KY","Kentucky"],["LA","Louisiana"],["ME","Maine"],["MD","Maryland"],["MA","Massachusetts"],["MI","Michigan"],["MN","Minnesota"],["MS","Mississippi"],["MO","Missouri"],["MT","Montana"],["NE","Nebraska"],["NV","Nevada"],["NH","New Hampshire"],["NJ","New Jersey"],["NM","New Mexico"],["NY","New York"],["NC","North Carolina"],["ND","North Dakota"],["OH","Ohio"],["OK","Oklahoma"],["OR","Oregon"],["PA","Pennsylvania"],["RI","Rhode Island"],["SC","South Carolina"],["SD","South Dakota"],["TN","Tennessee"],["TX","Texas"],["UT","Utah"],["VT","Vermont"],["VA","Virginia"],["WA","Washington"],["WV","West Virginia"],["WI","Wisconsin"],["WY","Wyoming"],
].map(([state,label]) => ({ country: "US" as const, state, label }));
export const canadianProvinces: Region[] = [
  ["AB","Alberta"],["BC","British Columbia"],["MB","Manitoba"],["NB","New Brunswick"],["NL","Newfoundland and Labrador"],["NS","Nova Scotia"],["NT","Northwest Territories"],["NU","Nunavut"],["ON","Ontario"],["PE","Prince Edward Island"],["QC","Quebec"],["SK","Saskatchewan"],["YT","Yukon"],
].map(([state,label]) => ({ country: "CA" as const, state, label }));
export const northAmericanRegions = [...usStates, ...canadianProvinces];

export function classifyDistance(name: string, distance: string | null | undefined): RaceDistance | null {
  const text = `${name} ${distance ?? ""}`.toLowerCase().replace(/[,]/g, " ").replace(/\s+/g, " ").trim();
  if (/\bvirtual\b|\brelay\b|\b50\s*k\b|\bultra\b|\bvideo\b|\bviewing only\b|\bspectator\b|\bvolunteer\b|\bresults?\b/.test(text)) return null;
  const d = (distance ?? "").toLowerCase().replace(/\s+/g, " ").trim();
  if (/^(?:26\.2\s*(?:miles?|mi)?|42(?:\.195|\.2)?\s*(?:km|kilometers?))$/.test(d)) return "marathon";
  if (/^(?:13\.1\s*(?:miles?|mi)?|21(?:\.0975|\.1)?\s*(?:km|kilometers?))$/.test(d)) return "half_marathon";
  if (d && /\d/.test(d)) return null;
  if (/\bhalf\b/.test(text)) return /\bmarathon\b/.test(text) ? "half_marathon" : null;
  if (/\bmarathon\b/.test(text)) return "marathon";
  return null;
}

function dateYear(value: string | null | undefined): { year: number; date: string } | null {
  if (!value) return null;
  const match = /^(\d{1,2})\/(\d{1,2})\/(\d{4})/.exec(value);
  if (match) return { year: Number(match[3]), date: `${match[3]}-${match[1].padStart(2,"0")}-${match[2].padStart(2,"0")}` };
  const iso = /^(\d{4})-(\d{2})-(\d{2})/.exec(value);
  return iso ? { year: Number(iso[1]), date: `${iso[1]}-${iso[2]}-${iso[3]}` } : null;
}

export function candidatesFromRace(race: RunSignupRace, region: Region, requestedYear: number, observedAt: string): RaceCandidate[] {
  if (!Number.isInteger(race.race_id) || !race.name || !race.url || race.is_draft_race === "T" || race.is_private_race === "T") return [];
  const address = race.address;
  if (!address?.city || address.state !== region.state || address.country_code !== region.country) return [];
  const candidates = new Map<RaceDistance, RaceCandidate>();
  for (const event of race.events ?? []) {
    if (event.event_type && !/running|race/i.test(event.event_type)) continue;
    const when = dateYear(event.start_time) ?? dateYear(race.next_date) ?? dateYear(race.last_date);
    if (!when || when.year !== requestedYear) continue;
    const distance = classifyDistance(`${race.name} ${event.name ?? ""} ${event.details ?? ""}`, event.distance);
    if (!distance) continue;
    const current = candidates.get(distance);
    if (current) {
      if (event.event_id != null) current.sourceEventIds.push(String(event.event_id));
      continue;
    }
    candidates.set(distance, { source: "runsignup", sourceRaceId: String(race.race_id), sourceEventIds: event.event_id == null ? [] : [String(event.event_id)],
      country: region.country, state: region.state, city: address.city, name: race.name, year: when.year, distance, startDate: when.date,
      registrationUrl: race.url, courseUrl: null, courseStatus: "unverified", observedAt });
  }
  return [...candidates.values()];
}

async function readJsonLimited<T>(response: Response, maxBytes = 8_000_000): Promise<T> {
  const reader = response.body?.getReader();
  if (!reader) throw new Error("empty_response");
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const next = await reader.read();
      if (next.done) break;
      size += next.value.byteLength;
      if (size > maxBytes) { await reader.cancel(); throw new Error("response_too_large"); }
      chunks.push(next.value);
    }
  } finally { reader.releaseLock(); }
  return JSON.parse(new TextDecoder().decode(Buffer.concat(chunks))) as T;
}

export class RaceCollectorStore {
  readonly db: DatabaseSync;
  constructor(path: string) {
    mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
    this.db = new DatabaseSync(path);
    this.db.exec(`PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000;
      CREATE TABLE IF NOT EXISTS source_run (
        run_id TEXT NOT NULL, source TEXT NOT NULL, country TEXT NOT NULL, state TEXT NOT NULL, year INTEGER NOT NULL,
        status TEXT NOT NULL, pages INTEGER NOT NULL, listings INTEGER NOT NULL, candidates INTEGER NOT NULL,
        error_category TEXT, started_at TEXT NOT NULL, completed_at TEXT, PRIMARY KEY(run_id,source,country,state,year));
      CREATE TABLE IF NOT EXISTS race_candidate (
        source TEXT NOT NULL, source_race_id TEXT NOT NULL, country TEXT NOT NULL, state TEXT NOT NULL, city TEXT NOT NULL,
        name TEXT NOT NULL, year INTEGER NOT NULL, distance TEXT NOT NULL, start_date TEXT NOT NULL,
        registration_url TEXT NOT NULL, source_event_ids_json TEXT NOT NULL, course_url TEXT, course_status TEXT NOT NULL,
        first_seen_at TEXT NOT NULL, last_seen_at TEXT NOT NULL, last_run_id TEXT NOT NULL DEFAULT '',
        PRIMARY KEY(source,source_race_id,year,distance));
      CREATE INDEX IF NOT EXISTS race_candidate_region_year ON race_candidate(country,state,year,distance);
      CREATE INDEX IF NOT EXISTS race_candidate_name ON race_candidate(name);`);
    const columns = this.db.prepare("PRAGMA table_info(race_candidate)").all() as Array<{ name: string }>;
    if (!columns.some(column => column.name === "last_run_id")) this.db.exec("ALTER TABLE race_candidate ADD COLUMN last_run_id TEXT NOT NULL DEFAULT ''");
  }
  startSlice(runId: string, region: Region, year: number, at: string) {
    this.db.prepare(`INSERT INTO source_run(run_id,source,country,state,year,status,pages,listings,candidates,started_at) VALUES(?, 'runsignup', ?, ?, ?, 'running', 0, 0, 0, ?)`)
      .run(runId, region.country, region.state, year, at);
  }
  finishSlice(runId: string, region: Region, year: number, status: "complete"|"incomplete", pages: number, listings: number, candidates: number, at: string, category?: string) {
    this.db.prepare(`UPDATE source_run SET status=?,pages=?,listings=?,candidates=?,completed_at=?,error_category=? WHERE run_id=? AND source='runsignup' AND country=? AND state=? AND year=?`)
      .run(status, pages, listings, candidates, at, category ?? null, runId, region.country, region.state, year);
    if (status === "complete") this.db.prepare(`DELETE FROM race_candidate WHERE source='runsignup' AND country=? AND state=? AND year=? AND last_run_id != ?`)
      .run(region.country, region.state, year, runId);
  }
  upsert(candidates: RaceCandidate[], runId: string) {
    const statement = this.db.prepare(`INSERT INTO race_candidate(source,source_race_id,country,state,city,name,year,distance,start_date,registration_url,source_event_ids_json,course_url,course_status,first_seen_at,last_seen_at,last_run_id)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,NULL,'unverified',?,?,?) ON CONFLICT(source,source_race_id,year,distance) DO UPDATE SET
      country=excluded.country,state=excluded.state,city=excluded.city,name=excluded.name,start_date=excluded.start_date,registration_url=excluded.registration_url,
      source_event_ids_json=excluded.source_event_ids_json,last_seen_at=excluded.last_seen_at,last_run_id=excluded.last_run_id`);
    this.db.exec("BEGIN IMMEDIATE");
    try {
      for (const c of candidates) statement.run(c.source,c.sourceRaceId,c.country,c.state,c.city,c.name,c.year,c.distance,c.startDate,c.registrationUrl,JSON.stringify(c.sourceEventIds),c.observedAt,c.observedAt,runId);
      this.db.exec("COMMIT");
    } catch (error) { this.db.exec("ROLLBACK"); throw error; }
  }
  report(runId: string, fromYear: number, throughYear: number): CollectorReport {
    const slices = this.db.prepare(`SELECT country,state,year,status,pages,listings,candidates,error_category FROM source_run WHERE run_id=? ORDER BY country,state,year`).all(runId) as CollectorReport["slices"];
    const totals = this.db.prepare(`SELECT count(*) AS total, sum(CASE WHEN distance='marathon' THEN 1 ELSE 0 END) AS marathons, sum(CASE WHEN distance='half_marathon' THEN 1 ELSE 0 END) AS half_marathons,
      sum(CASE WHEN course_url IS NULL THEN 1 ELSE 0 END) AS missing_course_url FROM race_candidate WHERE year BETWEEN ? AND ?`).get(fromYear,throughYear) as CollectorReport["totals"] | undefined;
    const counts = this.db.prepare(`SELECT country,distance,count(*) AS count FROM race_candidate WHERE year BETWEEN ? AND ? GROUP BY country,distance ORDER BY country,distance`).all(fromYear,throughYear) as CollectorReport["counts"];
    return { runId, source: "RunSignup public race listing API", totals: totals ?? { total: 0, marathons: 0, half_marathons: 0, missing_course_url: 0 }, counts, slices,
      gaps: { allCoursesUnverified: true, missingCourseUrl: "RunSignup listings identify race/edition/distance; they do not prove an official course map or route geometry." } };
  }
  candidates(fromYear: number, throughYear: number): StoredCandidate[] {
    const rows = this.db.prepare(`SELECT source,source_race_id,country,state,city,name,year,distance,start_date,registration_url,source_event_ids_json,course_url,course_status,first_seen_at,last_seen_at
      FROM race_candidate WHERE year BETWEEN ? AND ? ORDER BY country,state,year,name,distance`).all(fromYear,throughYear) as Array<Record<string, string | number | null>>;
    return rows.map(row => ({ source: "runsignup", sourceRaceId: String(row.source_race_id), country: row.country as "US"|"CA", state: String(row.state), city: String(row.city), name: String(row.name),
      year: Number(row.year), distance: row.distance as RaceDistance, startDate: String(row.start_date), registrationUrl: String(row.registration_url), courseUrl: null,
      courseStatus: "unverified", sourceEventIds: JSON.parse(String(row.source_event_ids_json)) as string[], firstSeenAt: String(row.first_seen_at), lastSeenAt: String(row.last_seen_at) }));
  }
  close() { this.db.close(); }
}

export type CollectorOptions = { store: RaceCollectorStore; regions?: Region[]; years: number[]; limit: number; requestDelayMs?: number; fetcher?: typeof fetch; now?: () => Date };
export async function runSignupCollection(options: CollectorOptions) {
  const { store, regions = northAmericanRegions, years, limit, fetcher = fetch, now = () => new Date() } = options;
  const delay = options.requestDelayMs ?? 300;
  const runId = `rsu_${now().toISOString().replace(/[-:.TZ]/g, "").slice(0,14)}_${randomUUID().slice(0,8)}`;
  const pageSize = 50;
  let totalCandidates = 0, totalListings = 0, incomplete = 0, requestCount = 0;
  outer: for (const year of years) {
    for (const region of regions) {
      if (totalCandidates >= limit) break outer;
      const startedAt = now().toISOString(); store.startSlice(runId, region, year, startedAt);
      let page = 1, pages = 0, listings = 0, accepted = 0, complete = false, truncated = false;
      try {
        while (true) {
          if (totalCandidates >= limit) break;
          const url = new URL("https://runsignup.com/Rest/races");
          url.search = new URLSearchParams({ format: "json", results_per_page: String(pageSize), page: String(page), start_date: `${year}-01-01`, end_date: `${year}-12-31`, name: "marathon", country: region.country, state: region.state, events: "T" }).toString();
          if (requestCount > 0 && delay > 0) await new Promise(resolve => setTimeout(resolve, delay));
          requestCount++;
          let response: Response | undefined;
          for (let attempt = 0; attempt < 3; attempt++) {
            response = await fetcher(url, { headers: { accept: "application/json", "user-agent": "PlainstrideRaceCollector/0.1 (local operator run)" }, signal: AbortSignal.timeout(15000) });
            if ((response.status === 429 || response.status >= 500) && attempt < 2) {
              const retryAfter = Number(response.headers.get("retry-after"));
              const waitMs = Number.isFinite(retryAfter) && retryAfter > 0 ? Math.min(10000,retryAfter * 1000) : 500 * (attempt + 1);
              await new Promise(resolve => setTimeout(resolve, waitMs));
              continue;
            }
            break;
          }
          if (!response) throw new Error("network_failure");
          if (!response.ok) throw new Error(`http_${response.status}`);
          const payload = await readJsonLimited<{ races?: Array<{ race?: RunSignupRace }>; error?: unknown }>(response);
          if (!Array.isArray(payload.races)) throw new Error("invalid_payload");
          const races = payload.races.map(row => row.race).filter((r): r is RunSignupRace => Boolean(r));
          pages++; listings += races.length;
          const discovered = races.flatMap(r => candidatesFromRace(r, region, year, now().toISOString()));
          if (discovered.length) { const remaining = Math.max(0, limit - totalCandidates); const bounded = discovered.slice(0, remaining); store.upsert(bounded, runId); accepted += bounded.length; totalCandidates += bounded.length; if (bounded.length < discovered.length) truncated = true; }
          totalListings += races.length;
          if (races.length < pageSize) { complete = true; break; }
          page++;
          if (page > 1000) throw new Error("page_limit");
        }
      } catch (error) {
        incomplete++;
        const category = error instanceof Error && /^http_\d{3}$/.test(error.message) ? error.message : error instanceof Error && error.message === "page_limit" ? "page_limit" : "network_or_payload";
        store.finishSlice(runId, region, year, "incomplete", pages, listings, accepted, now().toISOString(), category);
        continue;
      }
      if (!complete || truncated || totalCandidates >= limit) { incomplete++; store.finishSlice(runId,region,year,"incomplete",pages,listings,accepted,now().toISOString(),"collection_cap"); }
      else store.finishSlice(runId,region,year,"complete",pages,listings,accepted,now().toISOString());
    }
  }
  return { runId, totalCandidates, totalListings, incompleteSlices: incomplete, limitReached: totalCandidates >= limit };
}
