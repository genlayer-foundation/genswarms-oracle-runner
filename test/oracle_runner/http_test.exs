defmodule OracleRunner.HTTPTest do
  use ExUnit.Case, async: false

  alias Genswarms.Oracle.EvidenceProxy
  alias OracleRunner.Test.{HTTP, Stack}

  setup do
    {:ok, log} = Agent.start_link(fn -> [] end)

    fetch = fn :get, url, opts ->
      Agent.update(log, &[{url, opts[:resolve]} | &1])
      {:ok, %{status: 200, body: "<html>final score 2-1</html>"}}
    end

    s = Stack.start(fetch_fn: fetch)
    {:ok, s: s, log: log}
  end

  describe "evidence proxy" do
    test "first write wins; same bytes are idempotent; different bytes conflict" do
      url = "https://x.com/someone/status/42"
      key = EvidenceProxy.key_for(url)
      assert key == "x-42"

      assert {201, %{"origin" => "pushed"}, _} =
               HTTP.call(:put, "/e/#{key}", %{source_url: url, text: "hello"}, "proxy-t")

      assert {200, _, _} =
               HTTP.call(:put, "/e/#{key}", %{source_url: url, text: "hello"}, "proxy-t")

      assert {409, %{"error" => "conflict"}, _} =
               HTTP.call(:put, "/e/#{key}", %{source_url: url, text: "edited"}, "proxy-t")

      assert {200, "hello", conn} = HTTP.call(:get, "/e/#{key}")
      assert ["text/plain; charset=utf-8"] = Plug.Conn.get_resp_header(conn, "content-type")
      assert {200, "hello", _} = HTTP.call(:get, "/by-url?url=" <> URI.encode_www_form(url))
      assert {404, _, _} = HTTP.call(:get, "/e/x-43")
    end

    test "the client in genswarms-oracle talks to this endpoint" do
      http = fn :put, url, opts ->
        path = URI.parse(url).path

        conn =
          Plug.Test.conn(:put, path, opts[:body])
          |> Plug.Conn.put_req_header("content-type", "application/json")

        conn =
          Enum.reduce(opts[:headers], conn, fn {k, v}, c ->
            Plug.Conn.put_req_header(c, String.downcase(k), v)
          end)

        conn = OracleRunner.HTTP.Router.call(conn, [])
        {:ok, %{status: conn.status, body: conn.resp_body}}
      end

      cfg = %{url: "https://proxy.example.net", write_token: "proxy-t", http: http}

      assert {:ok, %{"key" => "x-7"}} =
               EvidenceProxy.register(cfg, "https://x.com/a/status/7", "post text")

      assert {:ok, _} = EvidenceProxy.register(cfg, "https://x.com/a/status/7", "post text")

      assert {:error, :conflict} =
               EvidenceProxy.register(cfg, "https://x.com/a/status/7", "other")
    end

    test "fetch mode goes through the URL gate and pins the checked address", %{log: log} do
      url = "https://example.org/results"
      key = EvidenceProxy.key_for(url)

      assert {201, %{"origin" => "fetched"}, _} =
               HTTP.call(:put, "/e/#{key}", %{source_url: url}, "proxy-t")

      assert [{^url, {"example.org", {93, 184, 216, 34}}}] = Agent.get(log, & &1)
      assert {200, "<html>final score 2-1</html>", _} = HTTP.call(:get, "/e/#{key}")
    end

    test "private targets, bad keys and missing tokens are refused" do
      OracleRunner.Settings.put(
        Map.put(OracleRunner.Settings.all(), :resolver, fn _ -> {:ok, [{169, 254, 169, 254}]} end)
      )

      url = "https://metadata.example/x"

      assert {422, %{"error" => "host must resolve only to public addresses"}, _} =
               HTTP.call(:put, "/e/#{EvidenceProxy.key_for(url)}", %{source_url: url}, "proxy-t")

      assert {400, %{"error" => "key does not match source_url"}, _} =
               HTTP.call(
                 :put,
                 "/e/x-1",
                 %{source_url: "https://x.com/a/status/2", text: "t"},
                 "proxy-t"
               )

      assert {401, _, _} =
               HTTP.call(
                 :put,
                 "/e/x-2",
                 %{source_url: "https://x.com/a/status/2", text: "t"},
                 "wrong"
               )

      assert {401, _, _} =
               HTTP.call(:put, "/e/x-2", %{source_url: "https://x.com/a/status/2", text: "t"})

      plain = "http://example.org/a"

      assert {422, %{"error" => _}, _} =
               HTTP.call(
                 :put,
                 "/e/#{EvidenceProxy.key_for(plain)}",
                 %{source_url: plain, text: "t"},
                 "proxy-t"
               )
    end
  end

  describe "intake API" do
    test "is closed without a token and when no token is configured" do
      assert {401, _, _} = HTTP.call(:get, "/v1/oracles")
      assert {401, _, _} = HTTP.call(:get, "/v1/oracles", nil, "nope")
      OracleRunner.Settings.put(Map.delete(OracleRunner.Settings.all(), :intake_token))

      assert {401, %{"error" => "this endpoint is disabled" <> _}, _} =
               HTTP.call(:get, "/v1/oracles", nil, "intake-t")
    end

    test "validate, create, duplicate, list, read", %{s: s} do
      spec = Stack.spec("h-1", Stack.now(s) + 3_600)

      assert {200, %{"valid" => true, "claim" => claim}, _} =
               HTTP.call(:post, "/v1/validate", spec, "intake-t")

      assert claim =~ "official final score"

      assert {422, %{"valid" => false}, _} =
               HTTP.call(:post, "/v1/validate", Map.delete(spec, "outcomes"), "intake-t")

      assert {202, _, _} = HTTP.call(:post, "/v1/oracles", spec, "intake-t")
      assert {409, %{"error" => "exists"}, _} = HTTP.call(:post, "/v1/oracles", spec, "intake-t")

      assert {200, %{"oracles" => [%{"id" => "h-1"}]}, _} =
               HTTP.call(:get, "/v1/oracles?status=requested", nil, "intake-t")

      assert {200, %{"oracles" => []}, _} =
               HTTP.call(:get, "/v1/oracles?status=resolved", nil, "intake-t")

      assert {404, _, _} = HTTP.call(:get, "/v1/oracles/nope", nil, "intake-t")

      # an id is generated when absent
      assert {202, %{"id" => "o-" <> _}, _} =
               HTTP.call(:post, "/v1/oracles", Map.delete(spec, "id"), "intake-t")
    end

    test "health is public" do
      assert {200, %{"ok" => true}, _} = HTTP.call(:get, "/health")
    end
  end
end
