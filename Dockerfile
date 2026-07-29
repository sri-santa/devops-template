# syntax=docker/dockerfile:1

# ---- build stage --------------------------------------------------------
FROM node:20-alpine AS build

# Which Vite mode to build for: development | staging | production.
# Vite inlines VITE_* env vars into the JS bundle AT BUILD TIME, so each
# environment needs its own build (see .env.<mode> files at the repo root).
ARG APP_ENV=production

WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build -- --mode ${APP_ENV}

# ---- runtime stage --------------------------------------------------------
FROM node:20-alpine AS runtime

RUN npm install -g pm2 --no-fund --no-audit

WORKDIR /app
COPY --from=build --chown=node:node /app/dist ./dist

ENV PORT=3000
EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- "http://localhost:${PORT}/healthz" || exit 1

# Run as the built-in non-root `node` user rather than root.
USER node

# pm2-runtime keeps the static file server as PID 1, restarts it on crash,
# and gives us `pm2 logs` / `pm2 monit` on the box for free.
CMD ["sh", "-c", "pm2-runtime serve dist $PORT --spa"]
