// Package the browser preview as one HTML response. esbuild is only used here.
const { execFileSync } = require("node:child_process");
const { readFileSync } = require("node:fs");
const { join } = require("node:path");

function read(file) {
  return readFileSync(join(__dirname, "preview", file), "utf8");
}

function minify(file, loader) {
  return execFileSync("esbuild", [
    `--loader=${loader}`, "--minify", "--charset=utf8", "--target=safari15,chrome96",
  ], { input: read(file), encoding: "utf8" }).trimEnd();
}

const scripts = [];
const page = read("index.html")
  .replace(/<link rel="stylesheet" href="([^"]+)">/g, (_, file) =>
    `<style>${minify(file, "css")}</style>`)
  .replace(/<script defer src="([^"]+)"><\/script>/g, (_, file) => {
    scripts.push(`<script>${minify(file, "js")}</script>`);
    return "";
  });

if (!scripts.length || !page.includes("</body>") || /<script[^>]+\bsrc\s*=|rel=["']stylesheet["']/i.test(page)) {
  throw new Error("Check the preview's stylesheet and deferred script tags before packaging.");
}

// Keep classic scripts separate so each runs with its own directives and shared browser globals.
process.stdout.write(page.replace("</body>", () => scripts.join("\n") + "\n</body>"));
