import { defineConfig } from 'cf/config';

// The site is only static files: `cf deploy ./out` uploads the export.
// No secrets or account identifiers live in this file.
export default defineConfig({
  worker: {
    name: 'syncter-site',
    compatibilityDate: '2026-12-15',
    assets: { notFoundHandling: '404-page' },
    domains: ['syncter.com', 'www.syncter.com'],
    workersDev: false,
  },
});
