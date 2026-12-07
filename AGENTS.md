# AGENTS.md

This file provides guidance to coding agents when working with code in this repository.

## Project

vindu — a dynamic tiling window manager for macOS (repo: github.com/yarlson/vindu; the folder name "macland" is the project's old name, kept intentionally). SwiftPM, macOS 15+, one exact-pinned TOML dependency. Five targets: `VinduCore` (pure logic), `VinduDaemonSupport` (testable daemon/app support), `VinduBorderEngine` (internal C border integration), `vindud` (packaged as `Vindu.app`), and `vinductl` (bundled CLI).

## Architecture docs

Current-state docs live in `docs/context/` — index at `docs/context/context-map.md`:

- `summary.md` — architecture, core flow; read before structural work
- `practices.md` — binding invariants (geometry origin, threading, membership APIs), configuration contract, platform constraints, conventions; read before changing daemon or layout behavior
- `terminology.md`, `domains/*` (config, layout, workspaces, window-management, input, ipc), `platform/distribution.md` (CI, app bundle, DMG, signing, notarization, release pipeline)

These docs describe current state only. When a change affects something they cover, update them in the same change — no changelogs, no history.

## Commands

- `make build` — debug build
- `make test` — run all tests (swift-testing). Always use this instead of bare `swift test`: when the Command Line Tools are the active developer directory (`xcode-select -p`), it injects the framework search paths Testing.framework needs. With Xcode active it adds nothing, so the compiler and Testing.framework come from the same toolchain. Without them, `swift test` exits 0 having run zero tests — a silent false green.
- Single suite: `swift test --filter LayoutTests`, adding the same `-Xswiftc`/`-Xlinker` flags from the Makefile when the Command Line Tools are active.
- `make release` — release build + Hardened Runtime signing (`SIGN_IDENTITY`, default ad-hoc `-`)
- `make app` — builds and signs `.build/Vindu.app` (`dev.yarlson.vindu`) with bundled `vinductl` and compiled app icon
- `make dmg` — builds a verified headless styled `.build/Vindu.dmg` via `dmgbuild`
- `make check-template` — verifies `examples/vindu.toml` is byte-identical to the template in `Sources/vindud/DefaultConfig.swift` (also runs as part of `make test`)

## Rules

- Never run `vindud` or `Vindu.app` yourself: it re-tiles the user's real windows. Verify daemon behavior only with explicit user consent; pure logic belongs in `VinduCore` and `VinduDaemonSupport` where `make test` covers it.
- Keep private WindowServer calls inside `VinduBorderEngine` and load them dynamically from the fixed system framework path. A missing symbol or reported setup or runtime failure must disable only the border. Never link `vindud` directly to SkyLight.
- Never change the version (`VinduVersion`) unless explicitly asked.
- Keep user-facing strings focused on Vindu. Mention legacy behavior only where a migration or retained public protocol requires it.
