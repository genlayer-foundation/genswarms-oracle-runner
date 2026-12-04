-- genswarms-oracle-runner schema. Applied in order at boot (OracleRunner.DB.migrate!/1);
-- each file runs once, recorded in runner_migrations.

-- Genswarms.Oracle.Store (genswarms-oracle priv/reference_schema.sql)
CREATE TABLE IF NOT EXISTS oracle_jobs (
  id          TEXT PRIMARY KEY,
  state       TEXT NOT NULL,
  data        JSONB NOT NULL,
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS oracle_jobs_state ON oracle_jobs (state);

CREATE TABLE IF NOT EXISTS oracle_actions (
  action_key  TEXT PRIMARY KEY,
  oracle_id   TEXT NOT NULL,
  kind        TEXT NOT NULL,
  status      TEXT NOT NULL,
  request     JSONB,
  result      JSONB,
  last_error  TEXT,
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS oracle_actions_oracle ON oracle_actions (oracle_id);

CREATE TABLE IF NOT EXISTS oracle_source_verdicts (
  cache_key    TEXT PRIMARY KEY,
  result       JSONB NOT NULL,
  verified_at  BIGINT NOT NULL
);

-- Genswarms.Evm.Store (genswarms-evm priv/reference_schema.sql)
CREATE TABLE IF NOT EXISTS evm_txs (
  chain_id    BIGINT NOT NULL,
  sender      TEXT   NOT NULL,
  action_key  TEXT   NOT NULL,
  nonce       BIGINT NOT NULL,
  to_addr     TEXT,
  data        TEXT   NOT NULL DEFAULT '0x',
  value       NUMERIC(78,0) NOT NULL DEFAULT 0,
  gas         BIGINT NOT NULL,
  gas_price   NUMERIC(78,0) NOT NULL,
  hash        TEXT   NOT NULL,
  status      TEXT   NOT NULL CHECK (status IN ('pending', 'mined', 'failed')),
  attempts    INT    NOT NULL DEFAULT 1,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (chain_id, sender, action_key)
);
CREATE INDEX IF NOT EXISTS evm_txs_scope_status_nonce ON evm_txs (chain_id, sender, status, nonce);

-- Owner registry: what intake asked for and what the keeper reported.
CREATE TABLE IF NOT EXISTS runner_oracles (
  id          TEXT PRIMARY KEY,
  status      TEXT NOT NULL,
  spec        JSONB NOT NULL,
  record      JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS runner_oracles_status ON runner_oracles (status);

-- Evidence proxy: immutable snapshots, first write wins.
CREATE TABLE IF NOT EXISTS evidence_snapshots (
  key         TEXT PRIMARY KEY,
  source_url  TEXT NOT NULL,
  body        BYTEA NOT NULL,
  sha256      TEXT NOT NULL,
  origin      TEXT NOT NULL CHECK (origin IN ('pushed', 'fetched')),
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
