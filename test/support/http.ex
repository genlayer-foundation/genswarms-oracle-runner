defmodule OracleRunner.Test.HTTP do
  @moduledoc false
  import Plug.Test
  import Plug.Conn

  def call(method, path, body \\ nil, token \\ nil) do
    conn =
      if body,
        do:
          conn(method, path, Jason.encode!(body))
          |> put_req_header("content-type", "application/json"),
        else: conn(method, path)

    conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
    conn = OracleRunner.HTTP.Router.call(conn, OracleRunner.HTTP.Router.init([]))

    decoded =
      case Jason.decode(conn.resp_body) do
        {:ok, v} -> v
        _ -> conn.resp_body
      end

    {conn.status, decoded, conn}
  end
end
