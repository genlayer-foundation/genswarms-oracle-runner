defmodule OracleRunner.HTTP.EvidenceProxy do
  @moduledoc """
  The evidence proxy (S13): immutable public snapshots validators read.

    * `PUT /e/:key` — `Authorization: Bearer $EVIDENCE_PROXY_WRITE_TOKEN`; JSON
      `{"source_url", "text"?}`. `key` must be `EvidenceProxy.key_for(source_url)`.
      With `text`, the text is stored (the keeper pushes post text it read from an
      API). Without it, the proxy fetches `source_url` itself through the URL gate
      (public https only, the checked address pinned, no redirects, 2 MB cap).
      `201` stored, `200` the same bytes were already stored, `409` different bytes
      are stored (first write wins).
    * `GET /e/:key` and `GET /by-url?url=<source url>` — public, `200 text/plain`.
  """

  import Plug.Conn

  alias Genswarms.Oracle.{EvidenceProxy, Http, UrlGate}
  alias OracleRunner.{Settings, Snapshots}

  @max_bytes 2_000_000

  def put(conn, key) do
    with :ok <- OracleRunner.HTTP.Auth.bearer(conn, Settings.get(:evidence_write_token)),
         %{"source_url" => url} = body when is_binary(url) <- conn.body_params,
         ^key <- EvidenceProxy.key_for(url),
         {:ok, gated} <-
           UrlGate.gate_url(url, Settings.get(:resolver, &UrlGate.resolve_host/1),
             subject: "source_url"
           ),
         {:ok, bytes, origin} <- content(body, gated) do
      case Snapshots.put(key, url, bytes, origin) do
        :created ->
          json(conn, 201, %{key: key, sha256: Snapshots.sha256(bytes), origin: origin})

        :same ->
          json(conn, 200, %{key: key, sha256: Snapshots.sha256(bytes), origin: origin})

        :conflict ->
          json(conn, 409, %{
            error: "conflict",
            message: "a different snapshot is already stored for this URL"
          })
      end
    else
      {:unauthorized, why} ->
        json(conn, 401, %{error: why})

      {:error, reason} when is_binary(reason) ->
        json(conn, 422, %{error: reason})

      {:error, {:fetch, status}} ->
        json(conn, 502, %{error: "source returned #{inspect(status)}"})

      k when is_binary(k) ->
        json(conn, 400, %{error: "key does not match source_url", expected: k})

      _ ->
        json(conn, 400, %{error: "body must be JSON with source_url"})
    end
  end

  def get(conn, key) do
    case Snapshots.get(key) do
      nil ->
        send_resp(conn, 404, "not found")

      snap ->
        conn
        |> put_resp_content_type("text/plain", "utf-8")
        |> put_resp_header("x-content-sha256", snap.sha256)
        |> put_resp_header("x-source-url", snap.source_url)
        |> put_resp_header("cache-control", "public, max-age=31536000, immutable")
        |> send_resp(200, snap.body)
    end
  end

  def by_url(conn) do
    case conn.query_params do
      %{"url" => url} when is_binary(url) and url != "" -> get(conn, EvidenceProxy.key_for(url))
      _ -> send_resp(conn, 400, "url is required")
    end
  end

  defp content(%{"text" => text}, _gated) when is_binary(text) do
    if byte_size(text) <= @max_bytes, do: {:ok, text, "pushed"}, else: {:error, "text too large"}
  end

  defp content(_body, %{url: url, host: host, address: addr}) do
    fetch = Settings.get(:fetch_fn, &Http.request/3)

    case fetch.(:get, url, resolve: {host, addr}, max_bytes: @max_bytes, timeout_s: 20) do
      {:ok, %{status: 200, body: b}} -> {:ok, b, "fetched"}
      {:ok, %{status: s}} -> {:error, {:fetch, s}}
      {:error, r} -> {:error, {:fetch, r}}
    end
  end

  defp json(conn, status, body) do
    conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(body))
  end
end
