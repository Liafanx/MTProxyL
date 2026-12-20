import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { readFileSync } from 'node:fs'
import path from 'node:path'

export default defineConfig({
  base: './',
  plugins: [
    react(),
    {
      name: 'inline-default-icon',
      transformIndexHtml: {
        order: 'pre',
        handler(html) {
          // Chromium повторно запрашивает значок при каждом переходе внутри SPA.
          const icon = readFileSync(new URL('./public/favicon.svg', import.meta.url), 'base64')
          return html.replace('href="/favicon.svg"', `href="data:image/svg+xml;base64,${icon}"`)
        },
      },
    },
  ],
  define: {
    // @iarna/toml references Node's `global`, which is absent in the browser.
    global: 'globalThis',
  },
  resolve: {
    alias: {
      '@': path.resolve(import.meta.dirname, './src'),
    },
  },
  build: {
    outDir: '../dist',
    emptyOutDir: true,
  },
  server: {
    proxy: {
      // ws:true forwards the dashboard's /api/ws WebSocket upgrade too.
      '/api': { target: 'http://localhost:8080', ws: true },
    },
  },
})
