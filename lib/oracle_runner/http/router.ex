defmodule OracleRunner.HTTP.Router do
  @moduledoc """
  The runner's HTTP surface (Bandit):

  | Route | Auth | |
  |---|---|---|
  | `GET /health` | none | liveness |
  | `PUT /e/:key` | `EVIDENCE_PROXY_WRITE_TOKEN` | evidence snapshot (first write wins) |
  | `GET /e/:key`, `GET /by-url?url=` | none | public snapshot |
  | `POST /v1/validate` | `INTAKE_API_TOKEN` | validate a draft |
  | `POST /v1/oracles` | `INTAKE_API_TOKEN` | create (202) |
  | `GET /v1/oracles`, `GET /v1/oracles/:id` | `INTAKE_API_TOKEN` | list / read |
  | `POST /v1/oracles/:id/evidence` | `INTAKE_API_TOKEN` | evidence-window submission |
  | `POST /v1/oracles/:id/void`, `/cancel_void` | `OPERATOR_API_TOKEN` | admin void |
  | `POST /mcp` | `MCP_API_TOKEN` (optional) | MCP server |

  A route whose token is not configured answers 401 (fail closed), except `/mcp`,
  which is open when `MCP_API_TOKEN` is unset (it is read-only).
  """

  use Plug.Router

  alias OracleRunner.HTTP.{Auth, EvidenceProxy}
  alias OracleRunner.{Intake, MCP, Settings}

  plug(Plug.Parsers, parsers: [:json], pass: ["*/*"], json_decoder: Jason, length: 4_000_000)
  plug(:match)
  plug(:dispatch)

  get "/health" do
    json(conn, 200, %{
      ok: true,
      mode: Settings.get(:mode, :dev),
      version: to_string(Application.spec(:oracle_runner, :vsn))
    })
  end

  put "/e/:key" do
    EvidenceProxy.put(conn, key)
  end

  get "/e/:key" do
    EvidenceProxy.get(conn, key)
  end

  get "/by-url" do
    conn |> fetch_query_params() |> EvidenceProxy.by_url()
  end

  post "/v1/validate" do
    with_token(conn, :intake_token, fn ->
      case Intake.validate(conn.body_params) do
        {:ok, report} -> json(conn, 200, report)
        {:error, errors} -> json(conn, 422, %{valid: false, errors: errors})
      end
    end)
  end

  post "/v1/oracles" do
    with_token(conn, :intake_token, fn ->
      case Intake.create(conn.body_params) do
        {:ok, row} -> json(conn, 202, row)
        {:error, status, body} -> json(conn, status, body)
      end
    end)
  end

  get "/v1/oracles" do
    with_token(conn, :intake_token, fn ->
      conn = fetch_query_params(conn)

      json(conn, 200, %{
        oracles: Intake.discover(Map.take(conn.query_params, ~w(status kind query limit)))
      })
    end)
  end

  get "/v1/oracles/:id" do
    with_token(conn, :intake_token, fn ->
      case Intake.get(id) do
        nil -> json(conn, 404, %{error: "not_found"})
        row -> json(conn, 200, row)
      end
    end)
  end

  post "/v1/oracles/:id/evidence" do
    with_token(conn, :intake_token, fn ->
      respond(
        conn,
        Intake.submit_evidence(
          id,
          conn.body_params["evidence_url"],
          conn.body_params["submitter"]
        ),
        202
      )
    end)
  end

  post "/v1/oracles/:id/void" do
    with_token(conn, :operator_token, fn ->
      respond(conn, Intake.operator("operator_void", id, conn.body_params["reason"]), 202)
    end)
  end

  post "/v1/oracles/:id/cancel_void" do
    with_token(conn, :operator_token, fn ->
      respond(conn, Intake.operator("operator_cancel_void", id, nil), 202)
    end)
  end

  post "/mcp" do
    case Auth.optional_bearer(conn, Settings.get(:mcp_token)) do
      :ok ->
        case MCP.handle(conn.body_params) do
          :no_content -> send_resp(conn, 202, "")
          {:ok, body} -> json(conn, 200, body)
        end

      {:unauthorized, why} ->
        json(conn, 401, %{error: why})
    end
  end

  match _ do
    json(conn, 404, %{error: "not_found"})
  end

  defp with_token(conn, key, fun) do
    case Auth.bearer(conn, Settings.get(key)) do
      :ok -> fun.()
      {:unauthorized, why} -> json(conn, 401, %{error: why})
    end
  end

  defp respond(conn, {:ok, body}, status), do: json(conn, status, body)
  defp respond(conn, {:error, status, body}, _), do: json(conn, status, body)

  defp json(conn, status, body) do
    conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(body))
  end
end
