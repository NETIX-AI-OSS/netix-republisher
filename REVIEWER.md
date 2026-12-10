# Review guide: netix-republisher

## What this is
Public (Apache-2.0) thin binary crate over netix-protocol-core. It builds two programs from one protocol registry: `republisher`, the iced desktop GUI (feature `gui`, all UI code lives in `republish-core`), and `republisherd`, a headless web daemon (feature `web`: axum API, SSE stream, embedded browser UI) shipped as a distroless container image.
Almost all protocol, MQTT and config logic is in the pinned `republish-core` and `proto-*` crates; this repo owns the registry, the web daemon (auth, API, env bootstrap) and packaging. There is no tenant model: one admin credential guards the daemon. The worst failures are an unauthenticated or cross-origin path to the API, secrets leaking through the API or onto disk, and a protocol-core pin that drifts or breaks the build.

## Map
- `src/registry.rs` `build_registry`, the one place protocols are compiled in; `src/main.rs` GUI entry; `src/bin/republisherd.rs` daemon CLI, `USAGE`, `healthcheck`; `src/bin/write_config.rs` sample config writer
- `src/web/mod.rs` `ServerOptions`, `boot_config`, `router`, `is_public`, `auth_middleware`, `security_middleware` (Origin check, CSP)
- `src/web/auth.rs` `Auth` (admin credential, sessions, login throttle, cookie); `src/web/api.rs` handlers; `src/web/state.rs` `WebState`, `save_config`, worker event drain
- `src/web/dto.rs` JSON shapes for the browser UI, `redacted_config`; `src/web/envcfg.rs` `apply_env_overrides` (`REPUBLISHER_*`)
- `web/` browser UI embedded with `include_str!` by `src/web/assets.rs`
- `Dockerfile`, `docker-compose.yml`, `docker-compose.bacnet.yml`; `.github/workflows/docker.yml` multi-arch GHCR image on `main` and `v*` tags
- Never review line by line: `Cargo.lock`, `vendor/bacnet-transport/` beyond its noted fix, `web/*.png`

## Invariants
- INV-1 Every route except the static shell, `/healthz` and `/api/session` requires a session. A new route goes under the `/api` nest; adding a path to `is_public` is a finding unless it serves only embedded static bytes. Why: `auth_middleware` trusts `is_public` alone. Check: `rg -n "is_public" -A14 src/web/mod.rs`; new `.route(` lines outside `/api`.
- INV-2 `REPUBLISHER_AUTH=disabled` keeps working only on loopback binds, and with no configured password a random one is generated, never an empty or fixed default. Session tokens come from `OsRng`, the cookie stays `HttpOnly; SameSite=Strict` (plus `Secure` under TLS or `REPUBLISHER_COOKIE_SECURE`), plain passwords compare with `ct_eq`, and failed logins go through `throttled`/`record_failure`. Why: the daemon listens on `0.0.0.0:8080` by default on plant networks. Check: any `-` line in `src/web/auth.rs` or the `login` handler.
- INV-3 `security_middleware` keeps rejecting state-changing requests whose `Origin` host differs from `Host`, and keeps the CSP (`script-src 'self'`, no inline) and `X-Frame-Options: DENY`. Mutations stay non-GET. Why: the session cookie is the only credential, so a GET that changes state or a loosened Origin check is CSRF. Check: new `get(` routes in `router` that write; edits to the CSP string.
- INV-4 Secrets are write-only over the API. Every JSON that carries config goes through `redacted_config` (HTTP responses and SSE `config` events). A new secret field is stripped there with a `*_set` flag, and `PUT /api/settings` keeps the keep/clear/replace rule of `apply_secret` (absent keeps, `""` clears). Why: any logged-in browser, log or proxy would see the broker password. Check: `rg -n "\"config\"|shared.config\b" src/web/api.rs src/web/state.rs`; no raw `AppConfig` serialised.
- INV-5 The browser UI builds DOM with the `el()` helper and text nodes only: no `innerHTML`, `insertAdjacentHTML`, `eval`, inline `<script>` or `style=`. Why: device names, units and descriptions come from the field network, and the CSP blocks inline code anyway. Check: `rg -n "innerHTML|insertAdjacentHTML|outerHTML|eval\(|style=" web/`.
- INV-6 All five netix-protocol-core crates in `Cargo.toml` use the same immutable `tag = "vX.Y.Z-core"`, never `branch` or bare `git`, and `Cargo.lock` moves to that tag's commit in the same PR. Why: a branch pin let `cargo update` pull breaking core changes (PR #4 moved to tags; PR #15 and #21 pinned security fixes by tag). Check: `rg -n "netix-protocol-core" Cargo.toml`; `rg -n "netix-protocol-core\?tag=" Cargo.lock`.
- INV-7 A core bump that changes a trait, `AppConfig` field or `Capabilities` field needs the matching edit here in `src/web/dto.rs`, `src/web/api.rs` and `web/app.js` in the same PR, and a new protocol is one `register_republish` line in `src/registry.rs` plus its `proto-*` dependency with feature `republish`. Why: the DTOs mirror core types by hand; nothing else catches a dropped field. Check: the core release notes against `CapabilitiesDto`, `FieldSpecDto`, `point_dto`.
- INV-8 `vendor/bacnet-transport/` keeps its broadcast-port fix and its version matches the `bacnet-transport` that `proto-bacnet` requires in `Cargo.lock`. Why: `[patch.crates-io]` applies only from this root and is silently ignored on a version mismatch, which breaks BACnet Who-Is from an ephemeral port. Check: `rg -n -A1 'name = "bacnet-transport"' Cargo.lock` against `vendor/bacnet-transport/Cargo.toml`; a vendor change needs a `NOTICE` note and the same change in netix-protocol-core's vendored copy.
- INV-9 Features stay separated. `web` dependencies are `optional = true` and listed under `web`; `src/web/` is only compiled under `#[cfg(feature = "web")]`; `republisherd` builds with `--no-default-features --features web` and must not pull `iced`. Why: the musl static image and the headless CI job have no GUI libraries. Check: `cargo tree --no-default-features --features web -e normal | grep -w iced` prints nothing.
- INV-10 A new `REPUBLISHER_*` variable is parsed in `apply_env_overrides` with a strict parser (`env_bool`/`env_parse`, bail on bad input) and documented in `USAGE` in `src/bin/republisherd.rs` and in `README.md`. Env overrides apply in memory at boot and reach disk only through `save_config`, which goes through core's `sanitized_for_save`. Why: a silently ignored typo leaves a plant pointing at the wrong broker. Check: `rg -n "REPUBLISHER_" <changed file>` against `USAGE`.

## Quality checks
- Q-1 Handlers take `state.lock()` (a `std::sync::Mutex`) only for short in-memory work and file save; discovery, browse, poll and the republisher run on core's `spawn_*` threads, never inline in a handler.
- Q-2 Path indexes (`/points/{index}`, `/devices/{index}/browse`, `/browsed/{index}/add`) are looked up with `.get(`/`get_mut(` or a bounds check and return `not_found`; never `vec[index]`.
- Q-3 Errors return `bad_request`/`conflict`/`not_found` JSON; no `.unwrap()`/`.expect(` on request data. Start/stop handlers keep the lifecycle check.
- Q-4 The image stays distroless static `:nonroot` with `REPUBLISHER_CONFIG=/data/config.toml`; `HEALTHCHECK` uses `republisherd healthcheck` (there is no shell). A new runtime file must be embedded or live under `/data`.
- Q-5 New auth, env or redaction behaviour gets a unit test next to the existing ones in `src/web/auth.rs` or `src/web/envcfg.rs`. `src/web/mod.rs` and `src/web/api.rs` have no tests yet, so a change to `is_public` or the Origin check deserves one.
- Q-6 Comments are single-line (PR #8); docs and `USAGE` stay in step with behaviour.

## Cross-repo contracts
- netix-protocol-core: `republish_core::run`, `RepublishRegistry`, `AppConfig`, `worker::spawn_*`, `register_republish` and the `proto_api` types. A core change lands and is tagged there first, then this repo bumps the tag.
- MQTT topic and payload formats (scalar or NETIX envelope, `payload_format`) are produced by `republish-core`; this repo only exposes the `REPUBLISHER_MQTT_*` knobs. netix-simulator emits republisher configs this daemon loads.
- The GHCR image name and `REPUBLISHER_*` variables are used by operators' compose files; renaming either is breaking.

## Verify
`rust-toolchain.toml` says `stable`. The default build needs the iced GUI libraries on Linux; the web build does not. CI runs:
- `cargo fmt --all -- --check`
- `cargo clippy --locked --all-targets -- -D warnings` and `cargo test --locked` (gui)
- `cargo clippy --locked --no-default-features --features web --all-targets -- -D warnings`
- `cargo test --locked --no-default-features --features web` auth, env overrides
- `cargo build --locked --no-default-features --features web --bin republisherd`
Focused: `cargo test --locked --no-default-features --features web --lib web::auth` and `--lib web::envcfg`.

## Do not flag
- `Cargo.lock` churn that accompanies a core or dependency bump.
- Printing the generated admin password once at boot in `Auth::from_env`: deliberate so first boot never locks out.
- Requests without an `Origin` header passing `security_middleware`: non-browser clients; the cookie is `SameSite=Strict`.
- `unwrap_or_else(|p| p.into_inner())` on poisoned mutexes in `src/web/auth.rs` and `src/web/state.rs`.
- `std::env::set_var` in `src/web/envcfg.rs` tests, and test literals like `hunter2hunter2`.
- The `.expect(` when spawning the event drain thread in `src/web/state.rs`: boot-time only.
- The `0.0.0.0:8080` default bind: the container needs it and auth is mandatory off loopback.
- MPL-2.0 OPC UA crates noted in `NOTICE`.
