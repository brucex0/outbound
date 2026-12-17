import { readFile, stat } from "node:fs/promises";
import { getPrismaClient } from "../services/prisma.js";
import { prepareDocument, prepareYearAssociation } from "../services/raceCatalog/domain.js";
import { collectDocument, transitionRevision, withdrawCourse, associateYear, transitionYearAssociation, withdrawYear } from "../services/raceCatalog/store.js";
async function readBounded(path: string, max: number) { if ((await stat(path)).size > max) throw new Error("file_too_large"); return readFile(path); }
async function main() {
  const [command, target, artifact, ...extra] = process.argv.slice(2);
  if (!target || extra.length) throw new Error("invalid_arguments");
  if (command === "collect") {
    const original = artifact ? await readBounded(artifact, 8000000) : undefined;
    const document = prepareDocument(JSON.parse((await readBounded(target, 64000)).toString()), original);
    const revision = await collectDocument(document, original); console.log(JSON.stringify({ revisionId: revision.id, state: revision.state }));
  } else if (command === "associate-year" && !artifact) {
    const association = await associateYear(prepareYearAssociation(JSON.parse((await readBounded(target, 64000)).toString())));
    console.log(JSON.stringify({ associationId: association.id, yearId: association.yearId, state: association.state }));
  } else if (["validate-year", "stage-year", "publish-year", "withdraw-association"].includes(command) && !artifact) {
    await transitionYearAssociation(target, command === "withdraw-association" ? "withdraw" : command.split("-")[0] as "validate" | "stage" | "publish");
    console.log(JSON.stringify({ result: "success", operation: command }));
  } else if (command === "withdraw-year" && !artifact) { await withdrawYear(target); console.log(JSON.stringify({ result: "success", operation: command }));
  } else if (["validate", "stage", "publish", "withdraw"].includes(command) && !artifact) {
    await transitionRevision(target, command as "validate" | "stage" | "publish" | "withdraw"); console.log(JSON.stringify({ result: "success", operation: command }));
  } else if (command === "withdraw-course" && !artifact) { await withdrawCourse(target); console.log(JSON.stringify({ result: "success", operation: command })); }
  else throw new Error("invalid_command");
}
const safeReasons = new Set(["course_identity_mismatch", "file_too_large", "invalid_arguments", "invalid_command", "artifact_too_large", "invalid_xml", "invalid_coordinate", "single_linestring_required", "single_continuous_track_required", "format_required", "artifact_required", "degenerate_geometry", "edition_mismatch", "future_evidence", "synthetic_publication_forbidden", "edition_evidence_required", "geometry_review_and_rights_required", "invalid_catalog_transition", "revision_integrity_failed", "association_integrity_failed", "object_read_timeout", "object_missing", "object_read_failed", "geometry_decode_failed", "artifact_integrity_failed", "object_reference_invalid", "object_integrity_failed", "object_too_large", "geometry_codec_unsupported", "geometry_point_limit", "geometry_integrity_failed", "catalog_storage_not_configured", "local_catalog_storage_forbidden", "catalog_bucket_invalid"]);
main().catch((error: unknown) => { const detail = error instanceof Error && safeReasons.has(error.message) ? error.message : "validation_or_persistence"; console.error(JSON.stringify({ operation: "race_catalog", result: "failed", category: detail, ...(typeof (error as any)?.code === "string" && /^(P[0-9]{4}|ENOENT|EACCES)$/.test((error as any).code) ? { code: (error as any).code } : {}) })); process.exitCode = 1; }).finally(() => getPrismaClient().$disconnect());
