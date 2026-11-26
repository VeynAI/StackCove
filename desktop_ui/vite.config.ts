import { defineConfig } from "vite";
import tailwind from "@tailwindcss/vite";
import { fileURLToPath } from "node:url";

export default defineConfig({
  define: { "process.env.NODE_ENV": JSON.stringify("production") },
  plugins: [tailwind()],
  resolve: { alias: { "@": fileURLToPath(new URL("./src", import.meta.url)) } },
  build: {
    license: { fileName: "ui-licenses.md" },
    target: "es2020",
    lib: { entry: "src/main.tsx", name: "StackCove", formats: ["iife"], fileName: () => "app.js", cssFileName: "app" },
    rollupOptions: { output: { inlineDynamicImports: true } },
  },
});
