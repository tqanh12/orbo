import { defineConfig, loadEnv } from 'vite';
import { borrowLive } from './live-config';
// Build id: shown in Profile and compared with /version.json so a home-screen app resumed from the background reloads itself when a newer build is live.
const BUILD = new Date().toISOString().slice(5, 16).replace(/[-:T]/g, '');
export default defineConfig(async ({ command, mode }) => {
  const env = loadEnv(mode, process.cwd(), 'VITE_');
  const define: Record<string, string> = { __BUILD__: JSON.stringify(BUILD) };
  if (command === 'build' && !env.VITE_SUPABASE_URL && !process.env.VITE_SUPABASE_URL) {
    for (const [k, v] of Object.entries(await borrowLive())) if (!env[k] && !process.env[k]) define[`import.meta.env.${k}`] = JSON.stringify(v);
  }
  return {
    define,
    build: { outDir: 'dist', target: 'es2020', rollupOptions: { input: { main: 'index.html', tv: 'tv.html' } } },
    plugins: [{ name: 'version-json', generateBundle() { this.emitFile({ type: 'asset', fileName: 'version.json', source: JSON.stringify({ build: BUILD }) }); } }],
  };
});
