defmodule OracleRunner.Owner do
  @moduledoc """
  The runner's owner object (`oracle_owner`): the reference owner for headless use.
  It forwards intake requests to the keeper, records everything the keeper reports in
  the `Registry`, and acknowledges every lifecycle message, so the keeper never waits
  on a human. A product would put its own logic here (freeze trading on `freeze`, pay
  out on `resolve`).

  In (from `intake`, the HTTP bridge):
  `{"action":"intake","oracle_id","spec","meta?","preflight?"}`,
  `{"action":"submit_evidence","oracle_id","evidence_url","submitter"}`.

  In (from the router): `oracle_ready`, `freeze`, `resolve`, `create_rejected`,
  `evidence_window`, `evidence_result`, `void`. In (from the source check):
  `source_check_result`.

  Every ack is idempotent: a re-sent message is acked again, the registry is updated
  with the same values.
  """

  alias OracleRunner.Registry

  def init(config) do
    config = Map.new(config)

    {:ok,
     %{
       name: Map.get(config, :name, :oracle_owner),
       router: Map.get(config, :router, :oracle_router),
       source_check: Map.get(config, :source_check, :oracle_source_check),
       intake_sources: Enum.map(Map.get(config, :intake_sources, [:intake]), &to_string/1),
       preflight?: Map.get(config, :preflight, true),
       deliver_fn:
         Map.get(config, :deliver_fn) ||
           Genswarms.Oracle.Deliver.default(Map.get(config, :swarm_name))
     }}
  end

  def interface do
    %{
      "intake" => %{
        input: ~s({"action":"intake","oracle_id":"m-1","spec":{…}}),
        output: "create sent to the keeper"
      },
      "submit_evidence" => %{
        input:
          ~s({"action":"submit_evidence","oracle_id":"m-1","evidence_url":"https://…","submitter":"u1"}),
        output: "forwarded"
      }
    }
  end

  def handle_message(from, content, state) do
    from = to_string(from)

    case Jason.decode(content) do
      {:ok, %{"action" => a} = m} ->
        cond do
          from == to_string(state.router) ->
            from_keeper(a, m, state)

          from == to_string(state.source_check) and a == "source_check_result" ->
            preflight_result(m, state)

          from in state.intake_sources ->
            from_intake(a, m, state)

          true ->
            {:noreply, state}
        end

      _ ->
        {:noreply, state}
    end
  end

  defp from_intake("intake", %{"oracle_id" => id, "spec" => spec} = m, state) do
    send_router(state, %{
      action: "create",
      oracle_id: id,
      spec: spec,
      meta: m["meta"],
      commitment: m["commitment"]
    })

    if state.preflight? and m["preflight"] != false do
      state.deliver_fn.(
        state.source_check,
        state.name,
        Jason.encode!(%{action: "check_sources", request_id: id, spec: spec})
      )
    end

    {:noreply, state}
  end

  defp from_intake("submit_evidence", %{"oracle_id" => id} = m, state) do
    send_router(state, %{
      action: "submit_evidence",
      oracle_id: id,
      evidence_url: m["evidence_url"],
      submitter: m["submitter"]
    })

    {:noreply, state}
  end

  defp from_intake(_a, _m, state), do: {:noreply, state}

  defp from_keeper("oracle_ready", %{"oracle_id" => id} = m, state) do
    Registry.update(
      id,
      "ready",
      %{oracle_address: m["oracle_address"], meta: m["meta"]},
      event("oracle_ready", %{oracle_address: m["oracle_address"]})
    )

    ack(state, %{action: "ready_ack", oracle_id: id})
  end

  defp from_keeper("freeze", %{"oracle_id" => id, "nonce" => nonce} = m, state) do
    Registry.update(
      id,
      "frozen",
      %{evidence_url: m["evidence_url"]},
      event("freeze", %{evidence_url: m["evidence_url"]})
    )

    ack(state, %{action: "freeze_ack", oracle_id: id, nonce: nonce})
  end

  defp from_keeper("resolve", %{"oracle_id" => id} = m, state) do
    status =
      %{"resolved" => "resolved", "refund" => "refund", "void" => "void"}[m["result"]] ||
        "resolved"

    patch =
      Map.take(
        m,
        ~w(result outcome outcome_index outcome_code reason evidence submission resolved_by oracle_address)
      )

    Registry.update(id, status, patch, event("resolve", Map.take(m, ~w(result outcome reason))))
    ack(state, %{action: "resolution_ack", oracle_id: id})
  end

  defp from_keeper("create_rejected", %{"oracle_id" => id} = m, state) do
    Registry.update(
      id,
      "rejected",
      %{errors: m["errors"]},
      event("create_rejected", %{errors: m["errors"]})
    )

    {:noreply, state}
  end

  defp from_keeper("evidence_window", %{"oracle_id" => id} = m, state) do
    status = if m["status"] in ["open", "undetermined"], do: "evidence_window", else: nil

    Registry.update(
      id,
      status,
      %{window: Map.take(m, ~w(status deadline_at accepted_domains reason))},
      event("evidence_window", Map.take(m, ~w(status deadline_at)))
    )

    {:noreply, state}
  end

  defp from_keeper(a, %{"oracle_id" => id} = m, state) when a in ["evidence_result", "void"] do
    patch =
      if a == "void",
        do: %{void: Map.take(m, ~w(status reason executable_at))},
        else: %{last_evidence_result: Map.delete(m, "_from")}

    Registry.update(id, nil, patch, event(a, Map.drop(m, ["action", "oracle_id"])))
    {:noreply, state}
  end

  defp from_keeper(_a, _m, state), do: {:noreply, state}

  defp preflight_result(%{"request_id" => id} = m, state) do
    Registry.update(
      id,
      nil,
      %{preflight: Map.take(m, ~w(confidence advisory results claim_fingerprint error))},
      event("preflight", %{confidence: m["confidence"]})
    )

    {:noreply, state}
  end

  defp preflight_result(_m, state), do: {:noreply, state}

  defp ack(state, msg) do
    send_router(state, msg)
    {:noreply, state}
  end

  defp send_router(state, msg),
    do: state.deliver_fn.(state.router, state.name, Jason.encode!(msg))

  defp event(kind, data),
    do: %{"kind" => kind, "at" => DateTime.utc_now() |> DateTime.to_iso8601(), "data" => data}
end
