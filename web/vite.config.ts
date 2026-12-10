import path from "node:path";
import { fileURLToPath } from "node:url";
import { defineConfig } from "vite";

const rootDir = path.dirname(fileURLToPath(import.meta.url));

export default defineConfig({
  base: "./",
  build: {
    outDir: path.resolve(rootDir, "../server/web/dist"),
    emptyOutDir: false,
    cssCodeSplit: false,
    rollupOptions: {
      input: {
        index: path.resolve(rootDir, "index.html"),
        account: path.resolve(rootDir, "account.html"),
      },
      output: {
        entryFileNames: "[name].js",
        chunkFileNames: "[name].js",
        assetFileNames: "style[extname]",
      },
    },
  },
});
