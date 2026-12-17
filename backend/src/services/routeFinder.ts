import { createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { Prisma } from "@prisma/client";
import { z } from "zod";
import { getPrismaClient } from "./prisma.js";
import { raceSearch, searchTerms, type Manifest } from "./raceCatalog/domain.js";

export const findSchema = z.object({
  q: z.string().trim().max(200).default(""), activityType: z.string().trim().min(1).max(40).optional(),
  savedOnly: z.boolean().default(false), raceOnly: z.boolean().default(false),
  near: z.object({ latitude: z.number().finite().min(-90).max(90), longitude: z.number().finite().min(-180).max(180), radiusKm: z.number().finite().positive().max(500) }).strict().optional(),
  limit: z.number().int().min(1).max(100).default(30), cursor: z.string().max(2000).optional(),
}).strict();
export type FindRequest = z.infer<typeof findSchema>;
if ((process.env.NODE_ENV === "production" || process.env.K_SERVICE) && (process.env.ROUTE_FINDER_CURSOR_SECRET?.length ?? 0) < 32) throw new Error("ROUTE_FINDER_CURSOR_SECRET must contain at least 32 characters in production");
const cursorSecret = process.env.ROUTE_FINDER_CURSOR_SECRET || randomBytes(32).toString("hex");
const cursorSchema = z.object({ scope: z.string(), asOf: z.string().datetime(), score: z.number().finite(), key: z.string(), expires: z.number() }).strict();
function scopeFor(userId: string, request: FindRequest) { return createHash("sha256").update(JSON.stringify({ userId, ...request, q: request.q, cursor: undefined })).digest("hex"); }
function encodeCursor(value: z.infer<typeof cursorSchema>) { const data = Buffer.from(JSON.stringify(value)).toString("base64url"); return `${data}.${createHmac("sha256", cursorSecret).update(data).digest("base64url")}`; }
export function decodeCursor(cursor: string, scope: string) {
  try {
    const [data, signature, extra] = cursor.split("."); const actual = Buffer.from(signature || "", "base64url"), expected = createHmac("sha256", cursorSecret).update(data).digest();
    if (extra || actual.length !== expected.length || !timingSafeEqual(actual, expected)) throw new Error();
    const result = cursorSchema.parse(JSON.parse(Buffer.from(data, "base64url").toString()));
    if (result.scope !== scope || result.expires < Date.now()) throw new Error();
    return result;
  } catch { throw new Error("invalid_cursor"); }
}
export function raceSummary(row: { id: string; courseId: string; document: unknown; distanceM: number | null }, year: { id: string; year: number }, isSaved: boolean) {
  const doc = row.document as Manifest & { geometry?: unknown };
  return { id: year.id, source: "race_course" as const, name: doc.name, activityType: "running", distanceM: row.distanceM,
    start: doc.start, isSaved, race: { year: year.year, courseId: row.courseId, distanceCategory: doc.distanceCategory, city: doc.city, revisionId: row.id,
      sourceUrl: doc.sourceUrl, attribution: doc.attribution ?? null, access: doc.access, hasGeometry: Boolean(doc.geometry) } };
}
export async function findRoutes(userId: string, request: FindRequest) {
  const scope = scopeFor(userId, request), cursor = request.cursor ? decodeCursor(request.cursor, scope) : null;
  const asOf = cursor?.asOf ?? new Date().toISOString();
  const terms = searchTerms(request.q), { category, terms: raceTerms } = raceSearch(request.q);
  const escaped = (value: string) => `%${value.replace(/[\\%_]/g, "\\$&")}%`;
  const communityMatch = terms.map(t => Prisma.sql`regexp_replace(regexp_replace(normalize(lower(r.name || ' ' || coalesce(r.description,'')), NFKD), '[' || chr(768) || '-' || chr(879) || ']', '', 'g'), '[^[:alnum:]]+', ' ', 'g') LIKE ${escaped(t)}`);
  const raceYears = raceTerms.filter(t => /^\d{4}$/.test(t) && Number(t) >= 1896 && Number(t) <= 2200);
  const raceTextTerms = raceTerms.filter(t => !raceYears.includes(t));
  const raceYearMatch = raceYears.map(year => Prisma.sql`y.year = ${Number(year)}`);
  const raceMatch = raceTextTerms.map(t => Prisma.sql`(v."searchText" || ' ' || y.year::text) LIKE ${escaped(t)}`);
  const near = request.near;
  // Spherical cosine uses periodic longitude, including antimeridian/polar searches.
  const score = near ? Prisma.sql`6371000.0 * acos(least(1.0, greatest(-1.0, sin(radians(lat))*sin(radians(${near.latitude}::float8)) + cos(radians(lat))*cos(radians(${near.latitude}::float8))*cos(radians(lon - ${near.longitude}::float8)))))` : Prisma.sql`0::float8`;
  const rows = await getPrismaClient().$queryRaw<Array<{ payload: any; score: number; key: string }>>(Prisma.sql`
    WITH candidates AS (
      SELECT 'community:' || r.id AS key, r."startLatitude" AS lat, r."startLongitude" AS lon,
        jsonb_build_object('id',r.id,'source','community','name',r.name,'activityType',r."activityType",'distanceM',r."distanceM",'elevationGainM',r."elevationGainM",'start',jsonb_build_object('latitude',r."startLatitude",'longitude',r."startLongitude"),'isSaved',(b.id IS NOT NULL OR r."ownerId"=${userId}),'routeShape',r."routeShape") AS payload
      FROM "Route" r LEFT JOIN "RouteBookmark" b ON b."routeId"=r.id AND b."userId"=${userId}
      WHERE NOT ${request.raceOnly} AND r.status='active' AND (r.visibility='public' OR r."ownerId"=${userId})
        AND r."createdAt" <= ${asOf}::timestamp AND (${!request.savedOnly} OR b.id IS NOT NULL OR r."ownerId"=${userId})
        ${request.activityType ? Prisma.sql`AND r."activityType"=${request.activityType}` : Prisma.empty}
        ${communityMatch.length ? Prisma.sql`AND ${Prisma.join(communityMatch, " AND ")}` : Prisma.empty}
      UNION ALL
      SELECT 'race_course:' || y.id AS key, v."startLatitude" AS lat, v."startLongitude" AS lon,
        jsonb_build_object('id',y.id,'source','race_course','name',v.name,'activityType',v."activityType",'distanceM',v."distanceM",'start',v.summary->'start','isSaved',(pin.id IS NOT NULL AND pv.id IS NOT NULL),
          'race',jsonb_build_object('year',y.year,'courseId',c.id,'distanceCategory',v."distanceCategory",'city',v.city,'revisionId',v.id,'sourceUrl',v.summary->>'sourceUrl','attribution',v.summary->'attribution','access',v.summary->>'access','hasGeometry',v.summary->'hasGeometry')) AS payload
      FROM "RaceCourse" c JOIN "RaceCourseYear" y ON y."courseId"=c.id
      LEFT JOIN "RaceCourseBookmark" b ON b."yearId"=y.id AND b."userId"=${userId}
      LEFT JOIN "RaceCourseYearAssociation" pin ON pin.id=b."associationId" AND pin."yearId"=y.id AND pin."revisionId"=b."revisionId" AND pin.state='published' AND pin."withdrawnAt" IS NULL
      LEFT JOIN "RaceCourseRevision" pv ON pv.id=pin."revisionId" AND pv.state='published' AND pv."withdrawnAt" IS NULL
      JOIN "RaceCourseYearAssociation" a ON a.id=CASE WHEN ${request.savedOnly} THEN b."associationId" ELSE y."publishedAssociationId" END AND a."yearId"=y.id
      JOIN "RaceCourseRevision" v ON v.id=a."revisionId" AND v."courseId"=c.id
      WHERE c."withdrawnAt" IS NULL AND y."withdrawnAt" IS NULL AND a.state='published' AND a."withdrawnAt" IS NULL
        AND v.state='published' AND v."withdrawnAt" IS NULL AND a."publishedAt" <= ${asOf}::timestamp AND v."publishedAt" <= ${asOf}::timestamp
        ${request.activityType ? Prisma.sql`AND v."activityType"=${request.activityType}` : Prisma.empty}
        ${raceYearMatch.length ? Prisma.sql`AND ${Prisma.join(raceYearMatch, " AND ")}` : Prisma.empty}
        ${category ? Prisma.sql`AND v."distanceCategory"=${category}` : Prisma.empty}
        ${raceMatch.length ? Prisma.sql`AND ${Prisma.join(raceMatch, " AND ")}` : Prisma.empty}
    ), scored AS (SELECT *, ${score} AS score FROM candidates)
    SELECT payload, score, key FROM scored WHERE ${near ? Prisma.sql`lat IS NOT NULL AND lon IS NOT NULL AND score <= ${near.radiusKm * 1000}` : Prisma.sql`true`}
      ${cursor ? Prisma.sql`AND (score, key COLLATE "C") > (${cursor.score}::float8, ${cursor.key} COLLATE "C")` : Prisma.empty}
    ORDER BY score, key COLLATE "C" LIMIT ${request.limit + 1}
  `);
  const page = rows.slice(0, request.limit), last = page.at(-1);
  return { routes: page.map(r => ({ ...r.payload, ...(near ? { distanceFromSearchM: r.score } : {}) })),
    nextCursor: rows.length > request.limit && last ? encodeCursor({ scope, asOf, score: last.score, key: last.key, expires: cursor?.expires ?? Date.now() + 30 * 60000 }) : null };
}
