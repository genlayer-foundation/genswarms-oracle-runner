defmodule OracleRunner.HTTP.Auth do
  @moduledoc false
  import Plug.Conn

  @doc "Bearer check. A nil/empty expected token means the route is disabled (fail closed)."
  def bearer(_conn, expected) when expected in [nil, ""],
    do: {:unauthorized, "this endpoint is disabled (no token configured)"}

  def bearer(conn, expected) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> got] ->
        if Plug.Crypto.secure_compare(got, expected), do: :ok, else: {:unauthorized, "bad token"}

      _ ->
        {:unauthorized, "missing bearer token"}
    end
  end

  @doc "Like `bearer/2`, but a nil expected token means the route is open."
  def optional_bearer(_conn, expected) when expected in [nil, ""], do: :ok
  def optional_bearer(conn, expected), do: bearer(conn, expected)
end
