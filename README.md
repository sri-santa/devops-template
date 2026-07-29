# webapp

React 19 + TypeScript + Vite. Ships as a Docker image, served by `pm2-runtime`, deployed via `docker compose` for dev/staging/prod on a single Ubuntu box.

## Local dev

```bash
npm install
npm run dev          # http://localhost:5173
npm run test          # vitest
npm run lint           # oxlint
npm run format:check  # prettier --check
```

## Getting this onto the box

This was built in a sandbox, not on your Ubuntu machine directly. Move the `webapp/` folder to `~/000Development/webapp` on the box (`scp`/`rsync`, or just `git clone` once it's pushed to GitHub), then `git init` / push to a new GitHub repo if you haven't already:

```bash
cd ~/000Development/webapp
git init -b main
git add .
git commit -m "Initial commit: Vite React app + CI/CD"
git remote add origin git@github.com:<OWNER>/webapp.git
git push -u origin main
git checkout -b develop && git push -u origin develop
git checkout -b staging && git push -u origin staging
```

On the box you'll need Docker + the Compose plugin:

```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker "$USER"   # log out/in after this
sudo apt-get install -y docker-compose-plugin
```

## Branch strategy

| Branch    | GitHub Environment | Image tag | Compose file                 | Port |
| --------- | ------------------ | --------- | ---------------------------- | ---- |
| `develop` | `development`      | `dev`     | `docker-compose.dev.yml`     | 3000 |
| `staging` | `staging`          | `staging` | `docker-compose.staging.yml` | 3001 |
| `main`    | `production`       | `prod`    | `docker-compose.prod.yml`    | 3002 |

Feature branches PR into `develop`. `CI` (`.github/workflows/ci.yml`) runs lint/format/test/build on every PR and push to those three branches. `CD` (`.github/workflows/cd.yml`) runs only on push, builds the Vite app in the matching mode (see below), and pushes the image to `ghcr.io/<OWNER>/webapp`.

Promote code forward with merges: `develop` -> `staging` -> `main`. Each merge triggers a fresh build/push for that environment.

### Manual approval gates

In GitHub: **Settings > Environments**, create `development`, `staging`, `production`. Add required reviewers on `staging` and, especially, `production` — the CD job pauses for approval before it's allowed to push that environment's image. This is the actual "gate" in this pipeline; there's no infrastructure access for GitHub to gate otherwise.

## Why three Docker builds, not one

Vite inlines `VITE_*` env vars into the JS bundle at **build time**, not runtime. That means a single image can't serve dev/staging/prod correctly by swapping env vars at container start — the values would already be baked into the wrong bundle. Instead:

- `.env.development`, `.env.staging`, `.env.production` hold the per-environment `VITE_*` values (these are public — anything shipped to the browser — never put secrets in them).
- The `Dockerfile` takes an `APP_ENV` build arg and runs `vite build --mode $APP_ENV`, which loads the matching `.env.<mode>` file.
- CD passes `APP_ENV` per branch, so you get three distinct images (`:dev`, `:staging`, `:prod`), not three copies of the same one.

## Runtime

`Dockerfile` is a two-stage build: Node builds the static bundle, then a slim runtime stage serves `dist/` with `pm2-runtime serve dist $PORT --spa` — gives you process supervision (auto-restart on crash), `pm2 logs`/`pm2 monit` inside the container, and a SPA-aware static server, without needing Nginx. A `/healthz` static file backs the container `HEALTHCHECK` and the deploy script's readiness check.

## Deploying on the box

CD only builds and pushes images — nothing SSHes into your box (by your choice, since it's not reachable from GitHub-hosted runners). Deployment is a deliberate step you run locally:

```bash
cd ~/000Development/webapp

# dev: builds from local source
./deploy/deploy.sh dev

# staging/prod: pulls the image CD just pushed
git pull                              # get the latest compose/env files
WEBAPP_IMAGE=ghcr.io/<OWNER>/webapp:staging ./deploy/deploy.sh staging
WEBAPP_IMAGE=ghcr.io/<OWNER>/webapp:prod    ./deploy/deploy.sh prod
```

If the GHCR package is private, `docker login ghcr.io -u <github-username>` first (a classic PAT with `read:packages` as the password works fine).

The script pulls/builds, brings the stack up with `docker compose up -d`, polls `/healthz`, and prints the last 100 log lines if it doesn't come up healthy within 30s.

**Rollback**: re-run `deploy.sh` with the previous image tag, e.g. `WEBAPP_IMAGE=ghcr.io/<OWNER>/webapp:prod-<previous-sha> ./deploy/deploy.sh prod`. Every CD run also pushes a `:<env>-<sha>` tag alongside the floating `:<env>` tag specifically so you can pin to it.

## Closing the loop (optional next step)

Right now, getting an image from GHCR onto the box is manual. To make deploys automatic:

- **Self-hosted Actions runner** (recommended for a home/local box): install a runner on the box (Settings > Actions > Runners > New self-hosted runner), then add a deploy job to `cd.yml` gated on the same GitHub Environment, with a final step that just calls `./deploy/deploy.sh <env>`. No inbound network access needed — the runner polls GitHub.
- **Webhook receiver**: run a small listener on the box (e.g. `webhook` or a tiny Node/Express endpoint) that GitHub Actions calls after a successful push, which then runs `deploy.sh`. Needs the box reachable from GitHub (port-forward, Cloudflare Tunnel, Tailscale Funnel, etc.).

Say the word if you want either of these wired up — happy to add the runner install script or the webhook receiver.

## Project layout

```
webapp/
  src/                       # app code
  .github/workflows/ci.yml   # lint/format/test/build on PRs + pushes
  .github/workflows/cd.yml   # build + push image to GHCR per branch
  Dockerfile                  # build stage (vite) + runtime stage (pm2-runtime)
  docker-compose.yml          # shared base (restart policy, network)
  docker-compose.{dev,staging,prod}.yml  # per-env overrides (port, image, env file)
  .env.{development,staging,production}  # VITE_* values baked in at build time
  deploy/deploy.sh            # run on the box to pull/build + bring the stack up
```
