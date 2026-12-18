import { defineConfig } from 'vite';
// Build id: shown in Profile and compared with /version.json so a home-screen app resumed from the background reloads itself when a newer build is live.
const BUILD = new Date().toISOString().slice(5, 16).replace(/[-:T]/g, '');
export default defineConfig({
  define: { __BUILD__: JSON.stringify(BUILD) },
  build: { outDir: 'dist', target: 'es2020', rollupOptions: { input: { main: 'index.html', tv: 'tv.html' } } },
  plugins: [{ name: 'version-json', generateBundle() { this.emitFile({ type: 'asset', fileName: 'version.json', source: JSON.stringify({ build: BUILD }) }); } }],
});
