# genswarms-oracle-runner

The reference app for [genswarms-oracle](https://github.com/genlayer-foundation/genswarms-oracle). It runs an oracle keeper
on GenLayer (Intelligent Oracle v2) as a genswarms swarm. It adds what a deployment
needs:

- Postgres stores
- an **evidence proxy** that validators read
- a **headless intake API**
- an **MCP server**

```
platform / agent ──HTTP──▶ intake API ─┐            ┌─▶ oracle_router ─▶ oracle_shard_N ─▶ GenLayer
MCP client ───────▶ /mcp (read-only)   ├─▶ oracle_owner                    │
validators ───────▶ GET /by-url ◀──────┘   (acks, registry)  oracle_source_check, oracle_health
```

`oracle_owner` is the reference owner. It forwards intake requests, acknowledges every
keeper message, and records the results. A product replaces it with its own owner,
for example one that freezes trading on `freeze` and pays out on `resolve`.

## Quickstart: no chain (mock)

```sh
ORACLE_CLIENT=mock INTAKE_API_TOKEN=dev mix run --no-halt
```

```sh
curl -s localhost:4000/v1/oracles -H 'Authorization: Bearer dev' -H 'content-type: application/json' -d '{
  "kind": "web", "title": "Will the example team win the final?",
  "description": "Resolves on the official results page.",
  "outcomes": ["Yes", "No"], "rules": ["The official final score decides."],
  "resolution_date": "2030-07-20T22:00:00Z", "sources": {"domains": ["example.org"]}}'
curl -s localhost:4000/v1/oracles/<id> -H 'Authorization: Bearer dev'
```

The mock chain answers UNDETERMINED by default. That opens the evidence window
(`POST /v1/oracles/:id/evidence`).

Add `DATABASE_URL=postgres://localhost/oracle_dev` to use Postgres. Migrations run at
boot.

## Quickstart: Bradbury with a throwaway key

Use a fresh key that holds testnet funds only. **Never use a production key, or a key
belonging to the Foundation or anyone else.**

1. Make a throwaway key, for example `cast wallet new`, and fund it from the testnet faucet.
2. Deploy a factory, or use one you were given:

   ```sh
   cd ../genswarms-oracle   # a checkout of genlayer-foundation/genswarms-oracle
   ORACLE_SIGNER=local ORACLE_PRIVATE_KEY=0x<throwaway> GENLAYER_NODE_RPC=<genlayer node rpc> \
     mix genswarms.oracle.deploy_factory --code-dir <io-v2>/intelligent-contracts/dist
   ```

3. Run the runner:

   ```sh
   cp .env.example .env    # fill in the values below
   #   ORACLE_SIGNER=local  ORACLE_PRIVATE_KEY=0x<throwaway>
   #   GENLAYER_NODE_RPC=<a GenLayer node endpoint serving gen_call>
   #   ORACLE_FACTORY=0x<factory>   INTAKE_API_TOKEN=<random>
   #   SOURCE_CHECK_CONTRACT=0x<optional>
   #   EVIDENCE_PROXY_URL=https://<public URL of this runner>   (needed for tweet_proxy oracles)
   #   EVIDENCE_PROXY_WRITE_TOKEN=<random>  SORSA_API_KEY=<for tweet_proxy>
   docker compose up --build        # or: set -a; . ./.env; set +a; mix run --no-halt
   ```

Notes:

- **`GENLAYER_NODE_RPC` is required.** The public chain RPC does not serve `gen_call`.
  This repo assumes no public Bradbury node URL; use one you run or were given.
- **Funding the child deploy.** `create_oracle` deploys the oracle as a child message,
  which the create transaction must fund: set `ORACLE_CREATE_MESSAGE_FEES` (wei). With 0 a
  Bradbury create finishes with an error and nothing is registered. Verified 2026-12-04:
  `2000000000000008470` (the fee value of the deploy message's default parameters, ~2 GEN;
  the unused part is refunded) funds it. The oracle answers reads only once the create
  transaction is FINALIZED (~30 minutes on Bradbury), so the job stays in `preparing` until
  then.
- **Public RPC rate limits.** The public chain RPC answers bursts with "Rate Limit Exceeded";
  the keeper retries, but a dedicated RPC (`GENLAYER_CHAIN_RPC`) is better for anything long
  running.
- **The proxy URL is baked into each oracle.** `EVIDENCE_PROXY_URL` is stored in every
  `tweet_proxy` oracle at creation, so it must be a stable public https URL that
  validators can reach.

## HTTP

| Route | Auth | |
|---|---|---|
| `GET /health` | — | |
| `POST /v1/validate` | `INTAKE_API_TOKEN` | errors, normalized spec, claim, cached source verdicts, similar oracles |
| `POST /v1/oracles` | `INTAKE_API_TOKEN` | create (202); `id` optional |
| `GET /v1/oracles?status=&kind=&query=&limit=` | `INTAKE_API_TOKEN` | list |
| `GET /v1/oracles/:id` | `INTAKE_API_TOKEN` | record + keeper state + events |
| `POST /v1/oracles/:id/evidence` | `INTAKE_API_TOKEN` | `{evidence_url, submitter}` during the evidence window |
| `POST /v1/oracles/:id/void`, `/cancel_void` | `OPERATOR_API_TOKEN` | admin void (only oracles created with `allow_admin_void`) |
| `PUT /e/:key` | `EVIDENCE_PROXY_WRITE_TOKEN` | snapshot `{source_url, text?}`; without `text` the proxy fetches it through the URL gate. 201 / 200 same / 409 conflict |
| `GET /e/:key`, `GET /by-url?url=` | public | snapshot as `text/plain` |
| `POST /mcp` | `MCP_API_TOKEN` (optional) | MCP |

Each token route is closed when its token is unset.

The spec format is `Genswarms.Oracle.Spec.Neutral`; see genswarms-oracle's README.

The registry statuses are:

```
requested → ready → frozen → (evidence_window) → resolved | refund | void | rejected
```

## MCP

The MCP endpoint is streamable HTTP at `POST /mcp`, carrying one JSON-RPC message per
request. It offers these tools:

- `validate_draft`
- `get_oracle` (alias `get_market`)
- `discover` (alias `discover_markets`)
- `find_similar`

It is read-only. Creating an oracle goes through the intake API.

## Swarm

`runner.swarm.exs` evaluates `OracleRunner.SwarmConfig.build/1` after boot. It defines
these objects:

- `oracle_owner`, `oracle_router`, `oracle_shard_0..N-1` (`ORACLE_SHARDS`)
- `oracle_source_check`, when `SOURCE_CHECK_CONTRACT` is set
- `oracle_health`

Set `ORACLE_FINDER_MODEL` to add the `evidence_finder` agent (A11,
`priv/skills/evidence_finder.md`). It proposes settling URLs when an evidence window
opens.

genswarms refuses a swarm with no agents. Without a finder, the swarm therefore carries
an inert `oracle_idle` agent on the mock backend.

## Development

```sh
mix test                                                       # offline
DATABASE_URL=postgres://localhost/oracle_runner_test mix test  # + Postgres adapters (throwaway DB)
checks/run.sh                                                  # brand gate + format + tests
```

The libraries come from GitHub: `genlayer-foundation/genswarms-oracle` and
`genlayerlabs/genswarms`, and through genswarms-oracle `genlayer-foundation/genswarms-genlayer`
and `genlayer-foundation/genswarms-evm`. To develop against local checkouts, keep them next
to this one (`../genswarms-oracle`, `../genswarms`, `../genswarms-genlayer`,
`../genswarms-evm`), or set `GENSWARMS_ORACLE_PATH`, `GENSWARMS_PATH`,
`GENSWARMS_GENLAYER_PATH` and `GENSWARMS_EVM_PATH` to absolute paths. The Docker build
always fetches the libraries from GitHub.

See [INTEGRATIONS.md](INTEGRATIONS.md) for every connection and env var.

## License

MIT
