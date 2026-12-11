# ForeverGold: development instructions

Spec: `docs/ForeverGold-Claude-Code.md` (binding). Target is **only** WoW
Forever (client `_forever_`, product `wowf`, build 1.60.1.x, Interface 16001); never
assume Retail, Classic Era or Vanilla APIs.

## Layout

- `ForeverGold/` is the installable addon (exactly what ships, TOC order).
  `Economy/`, `Data/`, `Strategies/` are pure and never touch client globals;
  `Compat/` holds every client call through an injected `env`; `Core/App.lua`
  wires everything and is driven offline by the tests; `Core/Init.lua` is the
  only client glue.
- `tests/` offline Lua 5.1 suites (`runner.lua`, `fakes.lua`), `bench.lua`.
- `scripts/build.ps1` package + checksum; `scripts/make-icon.ps1` texture.
- `docs/STATUS.md`, `docs/API-AUDIT.md`, `docs/DECISIONS.md` are updated at
  every milestone; `docs/TESTING-IN-GAME.md` lists the in-game checks.

## Rules

- Lua 5.1 subset only; no `goto`, `//`, bitwise operators, `require`, `io`, `os`,
  `loadstring`. No new globals besides `ForeverGoldDB`, `SLASH_FOREVERGOLD*`
  and the frame name `ForeverGoldMainFrame`.
- Analysis first: buy calls live only in `Compat/Purchase.lua` and posting
  calls only in `Compat/Post.lua`, each reached only from a button click
  (one click, one purchase or one auction); nothing ever cancels an auction
  and no timer, event or scan path spends or posts (enforced by
  `tests/test_package.lua`; posting approved by the owner 2026-11-07, D54).
- Client semantics change behaviour only when verified in game: keep
  `Capabilities.VERIFIED` and the marker in `docs/API-AUDIT.md` in sync.
- Never present mock results as in-game evidence.
- Run before every commit: `lua5.1 tests/runner.lua` and `lua5.1 tests/bench.lua`.
- Commits use the repository's configured user identity only. No AI
  co-author trailers or "generated with" credits anywhere.
- No push, release or CurseForge upload without explicit owner approval.
