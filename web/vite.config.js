import process from 'node:process'
import { fileURLToPath, URL } from 'node:url'
import preact from '@preact/preset-vite'
import { vanillaExtractPlugin } from '@vanilla-extract/vite-plugin'
import { VitePWA } from 'vite-plugin-pwa'
import { defineConfig } from 'vitest/config'

// Storybook sets this before loading the Vite config.
const isStorybook = process.env.STORYBOOK === 'true'

export default defineConfig({
  base: process.env.VITE_BASE_PATH || '/',
  plugins: [
    preact(),
    vanillaExtractPlugin(),
    !isStorybook &&
      VitePWA({
        registerType: 'autoUpdate',
        pwaAssets: {
          image: 'public/favicon.svg',
          preset: 'minimal-2023',
        },
        manifest: {
          name: 'App starter',
          short_name: 'App starter',
          description: 'A starter for building a web app.',
          theme_color: '#2563eb',
          background_color: '#ffffff',
          display: 'standalone',
        },
        workbox: {
          globPatterns: ['**/*.{js,css,html,svg,png,ico}'],
          globIgnores: ['_worker.js'],
          navigateFallbackDenylist: [/^\/api(?:\/|$)/],
        },
      }),
  ],
  publicDir: isStorybook ? false : 'public',
  resolve: {
    alias: {
      '@/worker': fileURLToPath(new URL('./worker', import.meta.url)),
      '@': fileURLToPath(new URL('./src', import.meta.url)),
    },
  },
  server: {
    host: '127.0.0.1',
    port: 3000,
    strictPort: true,
    cors: {
      origin: 'http://localhost:3003',
      credentials: true,
      methods: ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
      allowedHeaders: ['Accept', 'Authorization', 'Content-Type', 'Idempotency-Key'],
    },
    proxy: {
      '^/api(?:/|$)': {
        headers: { 'Accept-Encoding': 'gzip' },
        target: 'http://127.0.0.1:8080',
        xfwd: true,
      },
    },
  },
  test: {
    environment: 'node',
    restoreMocks: true,
    unstubGlobals: true,
  },
})
