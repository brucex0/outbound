#!/usr/bin/env node

import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import process from "node:process";

const scriptDir = dirname(new URL(import.meta.url).pathname);
const repo = resolve(scriptDir, "../..");
const configPath = resolve(scriptDir, "../localization/android-modules.json");
const config = JSON.parse(await readFile(configPath, "utf8"));
const catalogPath = resolve(dirname(configPath), config.catalog);
const catalog = JSON.parse(await readFile(catalogPath, "utf8"));
const check = process.argv.includes("--check");
const adopt = process.argv.includes("--adopt-existing");
const nativeResource = process.argv.find(argument => argument.startsWith("--adopt-existing="))?.slice("--adopt-existing=".length);
const moduleFilter = process.argv.find(argument => argument.startsWith("--module="))?.slice("--module=".length);
const outputModules = moduleFilter ? config.modules.filter(module => module.keyPrefix === moduleFilter) : config.modules;

function decodeXML(value) {
  return value.replaceAll("\\'", "'").replaceAll("&lt;", "<").replaceAll("&gt;", ">").replaceAll("&quot;", '"').replaceAll("&apos;", "'").replaceAll("&amp;", "&");
}

function encodeXML(value) {
  return value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll("'", "\\'");
}

function appleFormat(value) {
  return decodeXML(value).replace(formatPattern, (match, position, sign, conversion) =>
    conversion === "s" ? `%${position ? `${position}$` : ""}${sign}@` : match);
}

const formatPattern = /%(?:%|(?:(\d+)\$)?(\+?)(lld|ld|d|@|s|[.0-9]*f))/g;

function androidConversion(conversion) {
  if (conversion === "@") return "s";
  if (conversion === "lld" || conversion === "ld") return "d";
  return conversion;
}

function androidFormat(value) {
  // AAPT2 requires positional arguments for multiple substitutions. A literal
  // percent sign does not consume an argument. Keep explicit locale reorderings.
  let ordinal = 0;
  return encodeXML(value.replace(formatPattern, (match, explicitPosition, sign, conversion) => {
    if (match === "%%") return match;
    ordinal += 1;
    return `%${explicitPosition ?? ordinal}$${sign}${androidConversion(conversion)}`;
  }));
}

function placeholders(value) {
  let ordinal = 0;
  return [...value.matchAll(formatPattern)].filter(([match]) => match !== "%%")
    .map(([, position, , conversion]) => {
      ordinal += 1;
      return [Number(position ?? ordinal), androidConversion(conversion)];
    })
    .sort((left, right) => left[0] - right[0] || left[1].localeCompare(right[1]))
    .map(([position, conversion]) => `%${position}$${conversion}`);
}

function catalogKey(module, androidName) {
  const source = [...sourceDefinitions(module)]
    .sort((left, right) => right.androidPrefix.length - left.androidPrefix.length)
    .find(candidate => androidName.startsWith(candidate.androidPrefix))
    ?? { keyPrefix: module.keyPrefix, androidPrefix: module.androidPrefix };
  const stem = androidName.startsWith(source.androidPrefix) ? androidName.slice(source.androidPrefix.length) : androidName;
  return `${source.keyPrefix}.${stem.replaceAll("_", ".")}`;
}

const ownershipMarker = keyPrefix => `[android:${keyPrefix}]`;

function moduleLocales(module) {
  return Object.entries(config.locales).filter(([locale]) => !module.locales || module.locales.includes(locale));
}

function sourceDefinitions(module) {
  return module.sources ?? [{ keyPrefix: module.keyPrefix, androidPrefix: module.androidPrefix }];
}

function androidName(source, key) {
  return source.androidPrefix + key.slice(source.keyPrefix.length + 1).replaceAll(".", "_");
}

function parseResources(xml) {
  const result = new Map();
  for (const match of xml.matchAll(/<string\s+name="([^"]+)"[^>]*>([\s\S]*?)<\/string>/g)) {
    result.set(match[1], { type: "string", value: appleFormat(match[2]) });
  }
  for (const match of xml.matchAll(/<plurals\s+name="([^"]+)"[^>]*>([\s\S]*?)<\/plurals>/g)) {
    const forms = {};
    for (const item of match[2].matchAll(/<item\s+quantity="([^"]+)">([\s\S]*?)<\/item>/g)) forms[item[1]] = appleFormat(item[2]);
    result.set(match[1], { type: "plural", forms });
  }
  return result;
}

async function adoptExisting() {
  for (const module of outputModules) {
    for (const [appleLocale, directory] of moduleLocales(module)) {
      const path = join(repo, module.resourceRoot, directory, module.file);
      const resources = parseResources(await readFile(path, "utf8"));
      for (const [name, resource] of resources) {
        adoptLocalization(module, catalogKey(module, name), name, appleLocale, resource);
      }
    }
  }
  await writeFile(catalogPath, `${JSON.stringify(catalog, null, 2)}\n`);
}

function adoptLocalization(module, key, name, locale, resource) {
  const entry = catalog.strings[key] ??= { localizations: {} };
  const marker = ownershipMarker(module.keyPrefix);
  if (!entry.comment?.includes(marker)) {
    const comment = entry.comment?.replace("[platform:ios]", "").replace(`[android-native:${module.keyPrefix}]`, "").trim();
    entry.comment = `${comment ? `${comment} ` : ""}${marker} Generated Android name: ${name}.`;
  }
  entry.localizations ??= {};
  const unit = value => ({ stringUnit: { state: "translated", value } });
  entry.localizations[locale] = resource.type === "string" ? unit(resource.value) : {
    variations: { plural: Object.fromEntries(Object.entries(resource.forms).map(([quantity, value]) => [quantity, unit(value)])) }
  };
}

async function migrateNativeResource(name) {
  const [module] = outputModules;
  if (!moduleFilter || !module || module.editorialCatalog || module.file === "strings.xml" || !/^[a-z][a-z0-9_]*$/.test(name)) {
    throw new Error("Use --module=<configured module> --adopt-existing=<native resource name> to move a resource out of strings.xml");
  }
  const matchingKeys = sourceDefinitions(module).flatMap(source => Object.keys(catalog.strings)
    .filter(key => key.startsWith(`${source.keyPrefix}.`) && androidName(source, key) === name));
  if (matchingKeys.length > 1) throw new Error(`Multiple catalog keys map to ${name}: ${matchingKeys.join(", ")}`);
  const key = matchingKeys[0] ?? catalogKey(module, name);
  const updates = [];
  const resourcePattern = /<!--[\s\S]*?-->|<(string|plurals)\s+name="([^"]+)"([^>]*)>([\s\S]*?)<\/\1>/g;
  for (const [locale, directory] of moduleLocales(module)) {
    const path = join(repo, module.resourceRoot, directory, "strings.xml");
    let xml;
    try { xml = await readFile(path, "utf8"); } catch (error) {
      if (error.code === "ENOENT") continue;
      throw error;
    }
    const matches = [...xml.matchAll(resourcePattern)].filter(match => match[2] === name);
    const [match] = matches;
    if (!match) continue;
    if (matches.length > 1) throw new Error(`Duplicate native resource ${name} in ${path}`);
    const [element, type, , attributes, contents] = match;
    const simpleContent = type === "string" ? !contents.includes("<") : /^(?:\s*<item quantity="[a-z]+">[^<]*<\/item>)+\s*$/.test(contents);
    if (attributes.trim() || !simpleContent || contents.includes("&#")) {
      throw new Error(`Cannot migrate attributes or markup for ${name} in ${path}`);
    }
    const resource = parseResources(element).get(name);
    adoptLocalization(module, key, name, locale, resource);

    const before = xml.slice(0, match.index);
    const after = xml.slice(match.index + element.length);
    const ownLine = /\n[\t ]*$/.test(before) && /^[\t ]*\r?\n/.test(after);
    updates.push({ path, xml: ownLine ? before.replace(/[\t ]*$/, "") + after.replace(/^[\t ]*\r?\n/, "") : before + after });
  }
  if (updates.length === 0) throw new Error(`No native resource ${name} found in ${module.resourceRoot}/values*/strings.xml`);

  // Validate all translations and outputs before updating the catalog or removing any source definitions.
  const locales = moduleLocales(module).map(([locale]) => locale);
  const types = new Set(locales.map(locale => localized(catalog.strings[key], locale, key).type));
  if (types.size !== 1) throw new Error(`Resource type differs across locales: ${name}`);
  for (const locale of locales) {
    if (!parseResources(render(module, locale)).has(name)) throw new Error(`Module ${module.keyPrefix} cannot generate ${name}`);
  }
  await writeFile(catalogPath, `${JSON.stringify(catalog, null, 2)}\n`);
  return updates;
}

function localized(entry, locale, key) {
  const localization = entry.localizations?.[locale];
  if (!localization) throw new Error(`Missing ${locale} translation: ${key}`);
  if (localization.stringUnit?.state === "translated" && localization.stringUnit.value !== undefined) return { type: "string", value: localization.stringUnit.value };
  const plural = localization.variations?.plural;
  if (plural) return { type: "plural", forms: Object.fromEntries(Object.entries(plural).map(([quantity, item]) => {
    if (item.stringUnit?.state !== "translated") throw new Error(`Unreviewed ${locale} plural (${quantity}): ${key}`);
    return [quantity, item.stringUnit.value];
  })) };
  throw new Error(`Unsupported or unreviewed ${locale} catalog entry: ${key}`);
}

function validatePlaceholders(resources, key) {
  const signatures = resources.flatMap(resource => resource.type === "string"
    ? [placeholders(resource.value).join(",")]
    : Object.values(resource.forms).map(value => placeholders(value).join(",")));
  if (new Set(signatures).size !== 1) throw new Error(`Placeholder mismatch across locales: ${key} (${signatures.join(" / ")})`);
}

function render(module, locale) {
  const rows = [];
  const ownedKeys = sourceDefinitions(module).flatMap(source => {
    const prefix = `${source.keyPrefix}.`;
    return Object.keys(catalog.strings)
      .filter(key => key.startsWith(prefix) && (source.keys?.includes(key) || source.includeUnmarked ||
        catalog.strings[key].comment?.includes(ownershipMarker(module.keyPrefix))))
      .map(key => ({ key, source }));
  }).sort((left, right) => left.key.localeCompare(right.key));
  for (const { key, source } of ownedKeys) {
    const entry = catalog.strings[key];
    const resource = localized(entry, locale, key);
    const allLocales = moduleLocales(module).map(([candidate]) => localized(entry, candidate, key));
    validatePlaceholders(allLocales, key);
    const name = androidName(source, key);
    if (resource.type === "string") rows.push(`    <string name="${name}">${androidFormat(resource.value)}</string>`);
    else {
      rows.push(`    <plurals name="${name}">`);
      for (const [quantity, value] of Object.entries(resource.forms)) rows.push(`        <item quantity="${quantity}">${androidFormat(value)}</item>`);
      rows.push("    </plurals>");
    }
  }
  return ['<?xml version="1.0" encoding="utf-8"?>', "<!-- Generated from ios/Outbound/Outbound/Localizable.xcstrings. Do not edit by hand. -->", "<resources>", ...rows, "</resources>", ""].join("\n");
}

/** Catalog-owned phase prose uses its English editorial key, not semantic UI keys.
 * Derive the bounded vocabulary from current catalog segments; adding a phase fails
 * generation until both translated locales exist in the canonical editorial table.
 */
async function renderEditorialPhases(module, locale) {
  const editorialPath = resolve(dirname(configPath), module.editorialCatalog);
  const editorial = JSON.parse(await readFile(editorialPath, "utf8"));
  const workouts = JSON.parse(await readFile(resolve(dirname(configPath), module.workoutSource), "utf8"));
  const keys = [...new Set(workouts.workouts.flatMap(workout => workout.guideInstructions.segments
    .flatMap(segment => [segment.effort.feel, segment.instruction, segment.cue, segment.fallback])))].sort();
  const values = keys.map(key => {
    const entry = editorial.strings[key];
    if (!entry) throw new Error(`Missing canonical curated phase: ${key}`);
    const translations = Object.keys(config.locales).map(language => language === editorial.sourceLanguage
      ? { type: "string", value: key } : localized(entry, language, key));
    validatePlaceholders(translations, key);
    const value = locale === editorial.sourceLanguage ? key : localized(entry, locale, key).value;
    return `        <item>${androidFormat(value)}</item>`;
  });
  // English lookup keys are intentionally inherited from values/ in every locale.
  const source = locale === editorial.sourceLanguage
    ? ['    <string-array name="curated_workout_phase_sources">', ...keys.map(key => `        <item>${androidFormat(key)}</item>`), '    </string-array>'] : [];
  return ['<?xml version="1.0" encoding="utf-8"?>',
    '<!-- Generated from CuratedWorkouts.xcstrings and current catalog phase vocabulary. Do not edit by hand. -->',
    '<resources>', ...source, '    <string-array name="curated_workout_phase_text">', ...values, '    </string-array>', '</resources>', ''].join("\n");
}

if ((adopt || nativeResource !== undefined) && check) throw new Error("Use --check separately from --adopt-existing");
if (adopt && nativeResource !== undefined) throw new Error("Choose one form of --adopt-existing");
if (adopt) await adoptExisting();
const nativeUpdates = nativeResource !== undefined ? await migrateNativeResource(nativeResource) : [];

let stale = false;
for (const module of outputModules) {
  for (const [appleLocale, directory] of moduleLocales(module)) {
    const output = join(repo, module.resourceRoot, directory, module.file);
    const expected = module.editorialCatalog ? await renderEditorialPhases(module, appleLocale) : render(module, appleLocale);
    let actual = "";
    try { actual = await readFile(output, "utf8"); } catch (error) { if (error.code !== "ENOENT") throw error; }
    if (actual === expected) continue;
    stale = true;
    process.stderr.write(`${check ? "stale" : "updated"}: ${output}\n`);
    if (!check) { await mkdir(dirname(output), { recursive: true }); await writeFile(output, expected); }
  }
}
for (const { path, xml } of nativeUpdates) await writeFile(path, xml);
if (check && stale) process.exitCode = 1;
