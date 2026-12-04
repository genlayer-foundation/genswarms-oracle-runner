# INTEGRATIONS — genswarms-oracle-runner

The reference app for genswarms-oracle. It runs a genswarms swarm (owner + oracle
keeper objects), Postgres, and one HTTP listener. Chain-side connections (GenLayer
RPCs, IO v2 factory/oracles, SourceCheck, Sorsa, evidence-proxy writes) are made by the
genswarms-oracle objects; their transport details are in
genswarms-oracle's `INTEGRATIONS.md`. This file lists what the runner wires and exposes.

## Outbound

| # | To | Transport | Auth | Endpoint | Cadence | Degrades to | Code |
|---|---|---|---|---|---|---|---|
| 1 | Postgres | Postgrex pool | credentials in `DATABASE_URL` | `DATABASE_URL` | every keeper transition, intake call, proxy read/write; migrations at boot | boot fails; without `DATABASE_URL` memory stores (dev only, refused in prod) | `lib/oracle_runner/db.ex:10`, `lib/oracle_runner/db.ex:37` |
| 2 | GenLayer chain RPC (writes, status) via genswarms-evm signer | HTTPS JSON-RPC | `ORACLE_SIGNER`, `ORACLE_PRIVATE_KEY` (dev only), `ORACLE_KMS_KEY_ID`, `ORACLE_KMS_REGION`, `ORACLE_ADDRESS` | `GENLAYER_CHAIN_RPC` or the `GENLAYER_NETWORK` profile | per keeper step | keeper retries with backoff | `lib/oracle_runner/runtime.ex:121` |
| 3 | GenLayer node RPC (`gen_call` reads) | HTTPS JSON-RPC | none | `GENLAYER_NODE_RPC` (required for the live client; no public Bradbury URL is assumed here) | per keeper step / preflight | keeper retries | `lib/oracle_runner/runtime.ex:138` |
| 4 | IO v2 factory, SourceCheck | via 2 and 3 | signer is the oracle owner | `ORACLE_FACTORY`, `SOURCE_CHECK_CONTRACT` | see genswarms-oracle | — | `lib/oracle_runner/swarm_config.ex` |
| 5 | Sorsa (X timelines) | HTTPS via genswarms-oracle reader | `SORSA_API_KEY` | `SORSA_BASE_URL` (default `https://api.sorsa.io`) | while `tweet_proxy` oracles wait | grace, then refund | `lib/oracle_runner/runtime.ex:67` |
| 6 | Evidence proxy (its own public URL) | HTTPS `PUT /e/{key}` from the keeper | `EVIDENCE_PROXY_WRITE_TOKEN` | `EVIDENCE_PROXY_URL` | once per settling post | 409 tolerated; 5xx retried | genswarms-oracle `evidence_proxy.ex` |
| 7 | Arbitrary public web pages (proxy fetch mode) | HTTPS GET via `curl`, URL gate, address pinned, no redirects, 2 MB cap | none | the `source_url` in a write request | per authorized `PUT /e/:key` without `text` | 502 / 422 | `lib/oracle_runner/http/evidence_proxy.ex:91` |
| 8 | genswarms runtime (objects, router, agents) | in-node `ObjectServer.deliver_message/4`, `Router.route/4` | swarm topology | swarm `oracle-runner` from `runner.swarm.exs` (`RUNNER_SWARM_FILE`) | per message | — | `lib/oracle_runner/application.ex:41`, `lib/oracle_runner/delivery.ex:13` |
| 9 | Evidence-finder agent (optional) | genswarms local backend (subzeroclaw) | the agent's model credentials, handled by genswarms (`ORACLE_FINDER_MODEL` picks the model) | — | one message per opened evidence window | no finder; humans submit evidence | `lib/oracle_runner/swarm_config.ex` |

## Inbound

One HTTP listener (Bandit, `PORT`, default 4000) — `lib/oracle_runner/application.ex:35`, routes in `lib/oracle_runner/http/router.ex`:

| Route | Auth | Consumer |
|---|---|---|
| `GET /health` | none | compose healthcheck, monitors |
| `PUT /e/:key` | `EVIDENCE_PROXY_WRITE_TOKEN` (closed when unset) | the keeper (genswarms-oracle `EvidenceProxy.register/3`) |
| `GET /e/:key`, `GET /by-url?url=` | none (public) | GenLayer validators executing `tweet_proxy` oracles (`evidence_proxy_url` template) |
| `POST /v1/validate`, `POST /v1/oracles`, `GET /v1/oracles[/:id]`, `POST /v1/oracles/:id/evidence` | `INTAKE_API_TOKEN` (closed when unset) | platforms creating oracles headlessly (A2) |
| `POST /v1/oracles/:id/void`, `/cancel_void` | `OPERATOR_API_TOKEN` (closed when unset) | operators (admin void) |
| `POST /mcp` | `MCP_API_TOKEN` (open, read-only, when unset) | MCP clients / coding agents (A12) |

## Storage

Postgres tables (`priv/migrations/001_init.sql`): `oracle_jobs`, `oracle_actions`,
`oracle_source_verdicts`, `evm_txs`, `runner_oracles`, `evidence_snapshots`,
`runner_migrations`. genswarms keeps its own SQLite registry under `SWARM_DATA_DIR`.

## Environment variables

Read by `lib/oracle_runner/config.ex` (and `Genswarms.Evm.Key.load/1` for `ORACLE_*` key
material): `RUNNER_MODE`, `ORACLE_CLIENT`, `GENLAYER_NETWORK`, `GENLAYER_CHAIN_RPC`,
`GENLAYER_NODE_RPC`, `ORACLE_SIGNER`, `ORACLE_PRIVATE_KEY`, `ORACLE_ADDRESS`,
`ORACLE_KMS_KEY_ID`, `ORACLE_KMS_REGION`, `ORACLE_FACTORY`,
`ORACLE_CREATE_MESSAGE_FEES`, `SOURCE_CHECK_CONTRACT`, `EVIDENCE_PROXY_URL`,
`EVIDENCE_PROXY_WRITE_TOKEN`, `SORSA_API_KEY`, `SORSA_BASE_URL`, `DATABASE_URL`,
`INTAKE_API_TOKEN`, `OPERATOR_API_TOKEN`, `MCP_API_TOKEN`, `PORT`, `ORACLE_SHARDS`,
`ORACLE_FREEZE`, `SOURCE_BLOCKLIST_PATH`, `ORACLE_FINDER_MODEL`. Also
`RUNNER_SWARM_FILE`, `SWARM_DATA_DIR` (genswarms), and build-time `GENSWARMS_PATH`,
`GENSWARMS_ORACLE_PATH`, `GENSWARMS_GENLAYER_PATH`, `GENSWARMS_EVM_PATH` (absolute paths to
local checkouts; `mix.exs` of this repo and of genswarms-oracle).

## Build-time sources

`mix deps.get` fetches the libraries from GitHub (`genlayer-foundation/genswarms-oracle`,
`genlayer-foundation/genswarms-genlayer`, `genlayer-foundation/genswarms-evm`,
`genlayerlabs/genswarms`) unless a sibling checkout or one of the path variables above
points at a local copy (`mix.exs:46`). The Docker build always uses GitHub.
