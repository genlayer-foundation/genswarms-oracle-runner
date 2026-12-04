# Changelog

## 0.1.0 — unreleased

- Swarm (`runner.swarm.exs`): owner, router, shards, source check, health; optional
  evidence-finder agent.
- Postgres adapters for `Genswarms.Oracle.Store` and `Genswarms.Evm.Store`, a registry
  and evidence snapshots; boot-time migrations.
- Evidence proxy (`PUT/GET /e/:key`, `GET /by-url`): first write wins, 409 on
  conflict, fetches behind the URL gate.
- Headless intake API (`/v1/*`) and MCP server (`/mcp`).
- Dockerfile and compose (runner + Postgres).
