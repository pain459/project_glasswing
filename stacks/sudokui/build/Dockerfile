# sudokUI — self-hosted sudoku (Glasswing build)
# Static PWA + a small Node server that renders /p/ and /daily/ share pages.
# The daily global-stats API and telemetry are Cloudflare-specific (D1 /
# Analytics Engine) and are not available here; the app still plays fully.

FROM node:22-bookworm AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
# The build runs build-indexnow.ts, which fails unless the IndexNow key file
# (public/<32-hex>.txt) is present and correct. It ships in the repo, so the
# build succeeds as-is.
RUN npm run build

# Bundle the share server (TS imports + JSON import attribute) into a single
# ESM file so the runtime stage needs no TS loader (vite-node bin linking is
# unreliable against the lockfile — MODULE_NOT_FOUND at startup).
RUN npx esbuild server.mjs --bundle --format=esm --platform=node --target=node22 --outfile=server.bundle.mjs --packages=external

FROM node:22-bookworm AS runtime
ENV NODE_ENV=production
WORKDIR /app
# Copy the built site, the bundled server, and the content modules the server
# may read at runtime (share.tpl etc.).
COPY --from=build /app/dist ./dist
COPY --from=build /app/server.bundle.mjs ./server.bundle.mjs
COPY --from=build /app/src/content ./src/content
COPY --from=build /app/src/engine ./src/engine
COPY --from=build /app/src/state ./src/state
COPY --from=build /app/package.json ./package.json
COPY --from=build /app/package-lock.json ./package-lock.json
RUN npm ci --omit=dev
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=10s --retries=5 --start-period=60s \
  CMD node -e "fetch('http://127.0.0.1:3000/').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "server.bundle.mjs"]
