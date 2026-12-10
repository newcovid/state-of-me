import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "vite";

const rootDir = path.dirname(fileURLToPath(import.meta.url));
const distDir = path.resolve(rootDir, "../server/web/dist");

async function buildCssAndHtml() {
  fs.rmSync(distDir, { recursive: true, force: true });
  fs.mkdirSync(distDir, { recursive: true });

  await build({
    configFile: false,
    root: rootDir,
    base: "./",
    logLevel: "warn",
    build: {
      outDir: distDir,
      emptyOutDir: false,
      cssCodeSplit: true,
      rollupOptions: {
        input: path.resolve(rootDir, "src/styles/main.css"),
        output: {
          entryFileNames: "__css_entry.js",
          assetFileNames: "style[extname]",
        },
      },
    },
  });
  fs.rmSync(path.resolve(distDir, "__css_entry.js"), { force: true });

  for (const htmlFile of ["index.html", "account.html"]) {
    const content = fs.readFileSync(path.resolve(rootDir, htmlFile), "utf8");
    if (/<style\b/i.test(content)) {
      throw new Error(`${htmlFile} must not contain inline <style> tags (CSP style-src 'self')`);
    }
    fs.writeFileSync(path.resolve(distDir, htmlFile), content, "utf8");
  }
}

async function buildIife({ entry, fileName, globalName, footer }) {
  await build({
    configFile: false,
    root: rootDir,
    base: "./",
    logLevel: "warn",
    build: {
      outDir: distDir,
      emptyOutDir: false,
      lib: {
        entry: path.resolve(rootDir, entry),
        formats: ["iife"],
        name: globalName,
        fileName: () => fileName,
      },
      rollupOptions: {
        output: {
          inlineDynamicImports: true,
        },
      },
    },
  });

  if (footer) {
    const outPath = path.resolve(distDir, fileName);
    const current = fs.readFileSync(outPath, "utf8");
    fs.writeFileSync(outPath, `${current.trimEnd()}\n${footer}\n`, "utf8");
  }
}

await buildCssAndHtml();

await buildIife({
  entry: "src/playback.ts",
  fileName: "playback.js",
  globalName: "__SomPlayback",
  footer:
    'if (typeof module !== "undefined" && module.exports) { module.exports = { position: __SomPlayback.position, lyric: __SomPlayback.lyric, context: __SomPlayback.context }; } else { globalThis.Playback = { position: __SomPlayback.position, lyric: __SomPlayback.lyric, context: __SomPlayback.context }; }',
});

await buildIife({
  entry: "src/ui.ts",
  fileName: "ui.js",
  globalName: "__SomUi",
});

await buildIife({
  entry: "src/account.ts",
  fileName: "account.js",
  globalName: "__SomAccount",
});

await buildIife({
  entry: "src/widget.ts",
  fileName: "widget.js",
  globalName: "__SomWidget",
  footer:
    'if (typeof module !== "undefined" && module.exports) { module.exports = { model: __SomWidget.model, playback: __SomWidget.playback, formatValue: __SomWidget.formatValue }; }',
});

console.log(`Built web assets to ${distDir}`);
