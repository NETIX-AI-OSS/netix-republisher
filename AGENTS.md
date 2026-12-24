# AGENTS.md

Guidance for coding agents and people working in this repository.

## What this is
Two programs built from one protocol registry: `republisher`, an iced desktop GUI, and
`republisherd`, a headless web daemon shipped as a container image. Protocol, MQTT and config
logic live in the pinned netix-protocol-core crates; this repo owns the registry, the web daemon
and packaging. The worst failures are an unauthenticated path to the API and leaked secrets.

## Before you change anything
Read `REVIEWER.md`: it holds the rules a reviewer applies here. Treat every `INV-n` as a
constraint.
`CONTRIBUTING.md` explains how to develop against a local checkout of the core crates.

## Commands
- `cargo fmt --all -- --check`: formatting, as CI runs it.
- `cargo clippy --locked --all-targets -- -D warnings` and `cargo test --locked`: the GUI build;
  needs GUI system libraries on Linux.
- `cargo clippy --locked --no-default-features --features web --all-targets -- -D warnings`: lint
  of the web daemon.
- `cargo test --locked --no-default-features --features web`: auth and env override tests.
- `cargo test --locked --no-default-features --features web --lib web::auth`: one focused module.
- `cargo build --locked --no-default-features --features web --bin republisherd`: the daemon
  builds without GUI packages.

## Delivery workflow

- Read `REVIEWER.md` before changing anything: it holds the rules a reviewer applies here.
- Every pull request body has three sections: Summary (what changed and why), Evidence (output
  from running something, not reasoning) and Merge danger (can it be undone by reverting, and
  who is affected if it is wrong).
- This repository is public. Put no customer name, host name, internal repository name or
  internal reasoning in code, commits, issues or pull requests.
- Automated agents never merge, enable auto-merge, push to the default branch or create
  release tags.

## Traps
- The default feature set builds the iced GUI and needs windowing libraries on Linux. The web
  build needs none, so prefer the `--features web` commands in a sandbox.
- A push to the default branch publishes the container image (`.github/workflows/docker.yml`), so
  a merge here reaches anyone who pulls the `edge` tag.
- `vendor/bacnet-transport/` is a patched third-party crate. `[patch.crates-io]` is silently
  ignored when its version stops matching the one in `Cargo.lock`.
- `src/web/dto.rs` mirrors core types by hand. A core bump that adds a field needs the matching
  edit there and in `web/app.js`; nothing else catches a dropped field.
- `REPUBLISHER_*` variable names and the image name are used in operators' compose files.
  Renaming either is a breaking change. CI does not run on pull requests from forks.
