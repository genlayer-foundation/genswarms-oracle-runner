defmodule OracleRunner.Settings do
  @moduledoc """
  Runtime settings shared by the HTTP layer (set once at boot by
  `OracleRunner.Application`, or directly by tests): `intake_token`, `mcp_token`,
  `operator_token`, `evidence_write_token`, `resolver`, `fetch_fn`, `spec_mod`,
  `spec_opts`, `job_store`, `source_check_opts`, `owner`, `router`, `mode`.
  """

  def put(map), do: Application.put_env(:oracle_runner, :settings, Map.new(map))
  def all, do: Application.get_env(:oracle_runner, :settings, %{})
  def get(key, default \\ nil), do: Map.get(all(), key, default)
end
