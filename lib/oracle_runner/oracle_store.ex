defmodule OracleRunner.OracleStore do
  @moduledoc "Postgres `Genswarms.Oracle.Store` (tables from `priv/migrations/001_init.sql`)."
  @behaviour Genswarms.Oracle.Store

  import OracleRunner.DB, only: [query!: 2]

  # JSONB is passed as text and cast, so integers above 2^64 survive (Jason keeps them
  # exact; Postgres numeric inside JSONB is arbitrary precision).
  @impl true
  def save_job(id, state, data) do
    query!(
      "INSERT INTO oracle_jobs (id, state, data, updated_at) VALUES ($1, $2, $3::text::jsonb, now())
       ON CONFLICT (id) DO UPDATE SET state = EXCLUDED.state, data = EXCLUDED.data, updated_at = now()",
      [to_string(id), state, Jason.encode!(data)]
    )

    :ok
  end

  @impl true
  def load_job(id) do
    case query!("SELECT id, state, data::text FROM oracle_jobs WHERE id = $1", [to_string(id)]).rows do
      [[id, state, data]] -> %{id: id, state: state, data: Jason.decode!(data)}
      [] -> nil
    end
  end

  @impl true
  def load_jobs(:all),
    do: rows(query!("SELECT id, state, data::text FROM oracle_jobs ORDER BY id", []))

  def load_jobs(states) when is_list(states),
    do:
      rows(
        query!(
          "SELECT id, state, data::text FROM oracle_jobs WHERE state = ANY($1) ORDER BY id",
          [states]
        )
      )

  defp rows(%{rows: rows}),
    do: Enum.map(rows, fn [id, st, d] -> %{id: id, state: st, data: Jason.decode!(d)} end)

  @impl true
  def save_action(key, oracle_id, kind, status, request, result, last_error) do
    query!(
      "INSERT INTO oracle_actions (action_key, oracle_id, kind, status, request, result, last_error, updated_at)
       VALUES ($1, $2, $3, $4, $5::text::jsonb, $6::text::jsonb, $7, now())
       ON CONFLICT (action_key) DO UPDATE SET status = EXCLUDED.status, request = EXCLUDED.request,
         result = EXCLUDED.result, last_error = EXCLUDED.last_error, updated_at = now()",
      [key, to_string(oracle_id), kind, status, json(request), json(result), last_error]
    )

    :ok
  end

  @impl true
  def load_action(key) do
    case query!(
           "SELECT action_key, oracle_id, kind, status, request::text, result::text, last_error FROM oracle_actions WHERE action_key = $1",
           [key]
         ).rows do
      [[k, o, kind, s, req, res, err]] ->
        %{
          action_key: k,
          oracle_id: o,
          kind: kind,
          status: s,
          request: dec(req),
          result: dec(res),
          last_error: err
        }

      [] ->
        nil
    end
  end

  @impl true
  def source_verdict(key, ttl_s, now_s) do
    case query!(
           "SELECT result::text FROM oracle_source_verdicts WHERE cache_key = $1 AND verified_at > $2",
           [key, now_s - ttl_s]
         ).rows do
      [[r]] -> Jason.decode!(r)
      [] -> nil
    end
  end

  @impl true
  def save_source_verdict(key, result, verified_at) do
    query!(
      "INSERT INTO oracle_source_verdicts (cache_key, result, verified_at) VALUES ($1, $2::text::jsonb, $3)
       ON CONFLICT (cache_key) DO UPDATE SET result = EXCLUDED.result, verified_at = EXCLUDED.verified_at",
      [key, Jason.encode!(result), verified_at]
    )

    :ok
  end

  defp json(nil), do: nil
  defp json(v), do: Jason.encode!(v)
  defp dec(nil), do: nil
  defp dec(s), do: Jason.decode!(s)
end
