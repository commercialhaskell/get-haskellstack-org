# Roadmap: get.haskellstack.org on Haskell Foundation infrastructure

## Context

get.haskellstack.org is served by Cloudflare Pages from this repository's
`_redirects` file. Cloudflare Pages is a legacy product, and the Haskell
Foundation wants fewer third-party dependencies. This repository now also
holds a small Haskell server that serves the same `_redirects` file and
reloads it when `main` changes. It is meant to run on the stackage-builder
host behind Caddy.

## Goals

- get.haskellstack.org is served from HF infrastructure, redirecting exactly
  as it does today.
- Stack developers still update the redirects at release time with one edit
  to `_redirects`, and the new rules take effect within a minute of the push.
- A `_redirects` edit the server would reject fails CI on the pull request,
  before it reaches `main`.
- Anyone editing `_redirects` can see which parts of the Cloudflare syntax
  the server supports.

## Non-goals

- Implementing all of the Cloudflare `_redirects` syntax. The server supports
  path redirects with placeholders and a splat; proxying, query matching and
  the rest wait until a rule needs them.
- Serving any content. Every response is a redirect, a 404, or a
  `/_refresh` acknowledgement.

## Design

### Refresh triggers

`POST /_refresh` triggers a reload. It has two callers:

- **GitHub's push webhook**, which reaches the server through Caddy and must
  carry a valid `X-Hub-Signature-256`: HMAC-SHA256 of the request body,
  keyed by the webhook secret.
- **A systemd timer on the same host**, as a fallback for missed webhook
  deliveries. It calls the server on 127.0.0.1 directly, without a
  signature.

Every request reaches the server from 127.0.0.1, because Caddy proxies over
loopback, so the peer address alone can't tell the two callers apart. A
request counts as local when its peer is loopback *and* it has no
`X-Forwarded-For` header. Caddy adds that header to every request it
proxies, and a client can't make Caddy remove it.

The server reads the secret through systemd's `LoadCredential`, like the
other services on the host. It never logs the secret.

### CI

A GitHub Actions workflow runs `stack test` on pull requests and pushes. The
suite includes a test that parses the committed `_redirects`. The Stack
build is cached across runs, so a run that only touches `_redirects` finishes
quickly.

### Syntax documentation

A README section lists the Cloudflare `_redirects` features the server
rejects. It is checked against Cloudflare's documentation, and each entry
names the parse error it produces.

## Cross-cutting concerns

- **The live site during the transition.** Cloudflare Pages may publish
  every file on `main`, so the server's code stays on a branch until cutover.
  The hf-infrastructure deployment pins a commit from that branch. `main`'s
  `_redirects`, which both sites read, is unchanged throughout.
- **Cloudflare in front.** If haskellstack.org's DNS stays proxied through
  Cloudflare, as stackage.org's is, the move removes the Pages dependency
  but not Cloudflare. The server lets shared caches keep each response for a
  minute, which a Cloudflare Cache Rule can use to spare the origin. Nothing
  else depends on Cloudflare.
- **Rollout check.** `scripts/smoke-test.sh` checks a deployment against
  the requests Stack's installers make. It runs against the staging host
  before DNS moves, and against get.haskellstack.org afterwards.
- **Observability.** The server writes one JSON line per refresh, including
  failed ones, and Caddy keeps the request logs. A refresh that keeps
  failing leaves the previous rules in force, so it shows up only in the
  logs. The host's service watchdog could alert on it.

## Milestones

### 1. Ready to deploy (this repository)

Demo: a signed webhook request triggers a reload, and an unsigned one sent
through a proxy is refused. A pull request that breaks `_redirects` fails CI.

1. Verify webhook signatures on non-local `POST /_refresh` requests.
2. Add the CI workflow.
3. Document the supported `_redirects` syntax.

### 2. Running in parallel (hf-infrastructure)

Demo: `scripts/smoke-test.sh https://<staging host>` passes, and a push to this
repository changes the staging redirects within seconds.

1. NixOS module: the service, its user, `LoadCredential` for the webhook
   secret, a Caddy vhost on a staging hostname, and the fallback timer.
2. Confirm that an unsigned `POST /_refresh` through Caddy is refused, even
   when the client sends its own `X-Forwarded-For`. The local-request rule
   above relies on Caddy always setting that header.
3. Add the webhook to this repository and confirm delivery.

### 3. Cutover

Demo: get.haskellstack.org is served by the new deployment, and
`scripts/smoke-test.sh` passes against it.

1. Move get.haskellstack.org's DNS to the new host, and switch the Caddy
   vhost over.
2. If Cloudflare proxies the host, add a Cache Rule making its responses
   eligible for cache, and confirm `cf-cache-status: HIT` on a repeated
   request.
3. Delete the Cloudflare Pages project, then merge the server's branch into
   `main`.
