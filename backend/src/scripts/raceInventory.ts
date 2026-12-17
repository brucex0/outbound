import { readFile, writeFile, stat } from "node:fs/promises";
import { calendarInventory, certificationExport } from "../services/raceCatalog/inventory.js";
const [format, input, output, sourceUrl, observedAt] = process.argv.slice(2);
try {
  if (!input || !output || !observedAt || (await stat(input)).size > 8000000) throw new Error("invalid_arguments");
  const text = await readFile(input, "utf8");
  const rows = format === "calendar" ? calendarInventory(text, sourceUrl, observedAt) : format === "certification-json" ? certificationExport(JSON.parse(text), observedAt) : null;
  if (!rows) throw new Error("unsupported_format");
  await writeFile(output, JSON.stringify(rows, null, 2) + "\n", { flag: "wx" });
  console.log(JSON.stringify({ operation: "race_inventory", result: "success", count: rows.length }));
} catch { console.error(JSON.stringify({ operation: "race_inventory", result: "failed", category: "validation_or_io" })); process.exitCode = 1; }
