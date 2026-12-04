defmodule OracleRunner.E2ETest do
  # Intake API → owner → keeper (Client.Mock) → owner acks → registry:
  # create → preflight → wait → resolve UNDETERMINED → evidence window → resolve → ack.
  use ExUnit.Case, async: false

  alias Genswarms.Oracle.{Client, Store}
  alias OracleRunner.Test.{HTTP, Stack}

  @t "intake-t"

  test "headless lifecycle through the intake API" do
    s = Stack.start()
    t0 = Stack.now(s)

    {202, row, _} = HTTP.call(:post, "/v1/oracles", Stack.spec("e-1", t0 + 3_600), @t)
    Stack.settle(s)
    assert row["status"] == "requested"

    # preflight is advisory and lands in the record
    pre =
      Stack.await(fn ->
        get_in(HTTP.call(:get, "/v1/oracles/e-1", nil, @t) |> elem(1), ["record", "preflight"])
      end)

    assert pre["confidence"] == "sources_look_good"

    # create tx → registry read → oracle_ready → owner acks
    Stack.tick(s)
    Stack.tick(s)
    {200, r, _} = HTTP.call(:get, "/v1/oracles/e-1", nil, @t)
    assert r["status"] == "ready", inspect({r["keeper"], r["record"]})
    assert "0x" <> _ = r["record"]["oracle_address"]
    assert r["keeper"]["state"] == "waiting_resolution"

    # the date passes; owner auto-acks the freeze; first attempt is UNDETERMINED
    Stack.advance(s, 3_600)
    Stack.tick(s)
    Stack.tick(s)
    Stack.tick(s)
    {200, r, _} = HTTP.call(:get, "/v1/oracles/e-1", nil, @t)
    assert r["status"] == "evidence_window"
    assert r["record"]["window"]["accepted_domains"] == ["example.org"]

    # a submission settles it
    Client.Mock.push_verdict(s.mock, "e-1", "Yes")

    {202, _, _} =
      HTTP.call(
        :post,
        "/v1/oracles/e-1/evidence",
        %{evidence_url: "https://news.example.org/final", submitter: "alice"},
        @t
      )

    Stack.settle(s)
    Stack.tick(s)
    Stack.tick(s)
    Stack.tick(s)

    {200, r, _} = HTTP.call(:get, "/v1/oracles/e-1", nil, @t)
    assert r["status"] == "resolved"
    assert r["record"]["outcome"] == "Yes"
    assert r["record"]["resolved_by"]["submitter"] == "alice"
    assert r["record"]["last_evidence_result"]["accepted"] == true
    # the owner acked: the keeper is done
    assert %{state: "resolved"} = Store.Memory.load_job("e-1")
    assert r["keeper"]["state"] == "resolved"
  end

  test "admin void through the operator route" do
    s = Stack.start()
    t0 = Stack.now(s)

    {202, _, _} =
      HTTP.call(
        :post,
        "/v1/oracles",
        Stack.spec("e-2", t0 + 86_400, %{"allow_admin_void" => true, "void_delay_seconds" => 60}),
        @t
      )

    Stack.settle(s)
    Stack.tick(s)
    Stack.tick(s)

    assert {401, _, _} = HTTP.call(:post, "/v1/oracles/e-2/void", %{reason: "x"}, @t)
    {202, _, _} = HTTP.call(:post, "/v1/oracles/e-2/void", %{reason: "duplicate market"}, "op-t")
    Stack.settle(s)
    Stack.tick(s)
    Stack.tick(s)
    {200, r, _} = HTTP.call(:get, "/v1/oracles/e-2", nil, @t)
    assert r["record"]["void"]["status"] == "announced"

    Stack.advance(s, 120)
    Stack.tick(s)
    Stack.tick(s)
    Stack.tick(s)
    {200, r, _} = HTTP.call(:get, "/v1/oracles/e-2", nil, @t)
    assert r["status"] == "void"
    assert r["record"]["reason"] == "admin void: duplicate market"
  end

  test "an invalid spec is refused before anything reaches the keeper" do
    s = Stack.start()
    {422, body, _} = HTTP.call(:post, "/v1/oracles", %{"kind" => "web", "title" => "x"}, @t)
    assert [_ | _] = body["errors"]
    assert Client.Mock.txs(s.mock) == %{}
  end
end
