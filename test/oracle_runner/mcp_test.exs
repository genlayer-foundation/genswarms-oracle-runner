defmodule OracleRunner.MCPTest do
  use ExUnit.Case, async: false

  alias OracleRunner.Test.{HTTP, Stack}

  defp rpc(method, params \\ %{}, token \\ nil) do
    HTTP.call(:post, "/mcp", %{jsonrpc: "2.0", id: 1, method: method, params: params}, token)
  end

  setup do
    s = Stack.start()
    {:ok, s: s}
  end

  test "initialize and tools/list" do
    {200, %{"result" => r}, _} =
      rpc("initialize", %{
        protocolVersion: "2025-06-18",
        capabilities: %{},
        clientInfo: %{name: "t", version: "0"}
      })

    assert r["capabilities"]["tools"]
    {200, %{"result" => %{"tools" => tools}}, _} = rpc("tools/list")

    assert Enum.map(tools, & &1["name"]) |> Enum.sort() ==
             ~w(discover find_similar get_oracle validate_draft)

    assert {202, _, _} =
             HTTP.call(:post, "/mcp", %{jsonrpc: "2.0", method: "notifications/initialized"})

    assert {200, %{"error" => %{"code" => -32601}}, _} = rpc("nope")
  end

  test "validate_draft reports errors and normalizes a good draft", %{s: s} do
    {200, %{"result" => r}, _} =
      rpc("tools/call", %{name: "validate_draft", arguments: %{spec: %{kind: "web"}}})

    assert r["isError"] == true
    assert r["structuredContent"]["valid"] == false

    good = Stack.spec("d-1", Stack.now(s) + 3_600)

    {200, %{"result" => r}, _} =
      rpc("tools/call", %{name: "validate_draft", arguments: %{spec: good}})

    assert r["isError"] == false
    assert r["structuredContent"]["spec"]["sources"]["domains"] == ["example.org"]
    assert r["structuredContent"]["preflight"]["advisory"] == true
  end

  test "get_market / discover_markets aliases, find_similar", %{s: s} do
    {202, _, _} =
      HTTP.call(:post, "/v1/oracles", Stack.spec("d-2", Stack.now(s) + 3_600), "intake-t")

    {200, %{"result" => r}, _} = rpc("tools/call", %{name: "get_market", arguments: %{id: "d-2"}})
    assert r["structuredContent"]["id"] == "d-2"

    {200, %{"result" => r}, _} =
      rpc("tools/call", %{name: "get_oracle", arguments: %{id: "missing"}})

    assert r["isError"]

    {200, %{"result" => r}, _} =
      rpc("tools/call", %{name: "discover_markets", arguments: %{query: "final"}})

    assert [%{"id" => "d-2"}] = r["structuredContent"]["oracles"]

    {200, %{"result" => r}, _} =
      rpc("tools/call", %{
        name: "find_similar",
        arguments: %{title: "Will the example team win the final?"}
      })

    assert [%{"id" => "d-2", "score" => score}] = r["structuredContent"]["similar"]
    assert score > 0.5
  end

  test "a configured token is enforced" do
    Stack.start(mcp_token: "m-t")
    assert {401, _, _} = rpc("tools/list")
    assert {200, _, _} = rpc("tools/list", %{}, "m-t")
  end
end
