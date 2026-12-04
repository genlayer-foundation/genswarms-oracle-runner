defmodule OracleRunner.MCP do
  @moduledoc """
  MCP server (A12) over streamable HTTP (`POST /mcp`, one JSON-RPC message per request,
  JSON response). Tools:

    * `validate_draft {spec}` — field errors, the normalized spec, the claim the
      validators will judge, cached source verdicts, similar oracles. No side effects.
    * `get_oracle {id}` (alias `get_market`) — registry record + keeper state.
    * `discover {status?, kind?, query?, limit?}` (alias `discover_markets`).
    * `find_similar {title, limit?, threshold?}`.

  Read-only by design: creating an oracle goes through the intake API, which needs its
  own token. Auth: optional `Authorization: Bearer $MCP_API_TOKEN`.
  """

  alias OracleRunner.Intake

  @protocol "2025-06-18"

  @tools [
    %{
      name: "validate_draft",
      description:
        "Validate an oracle draft (neutral spec JSON) without creating it. Returns field errors, the normalized spec, the claim validators will judge, cached source verdicts and similar existing oracles.",
      inputSchema: %{
        type: "object",
        properties: %{
          spec: %{
            type: "object",
            description:
              "Neutral oracle spec: kind, title, description, outcomes, rules, resolution_date, sources | target_handle, ..."
          }
        },
        required: ["spec"]
      }
    },
    %{
      name: "get_oracle",
      description:
        "Get one oracle by id: requested spec, status, address, result and the keeper's state.",
      inputSchema: %{type: "object", properties: %{id: %{type: "string"}}, required: ["id"]}
    },
    %{
      name: "discover",
      description:
        "List oracles, newest first. Filters: status (requested, ready, frozen, evidence_window, resolved, refund, void, rejected), kind (web, tweet_proxy), query (title/description substring).",
      inputSchema: %{
        type: "object",
        properties: %{
          status: %{type: "string"},
          kind: %{type: "string"},
          query: %{type: "string"},
          limit: %{type: "integer", minimum: 1, maximum: 200}
        }
      }
    },
    %{
      name: "find_similar",
      description:
        "Find existing oracles whose titles resemble this one (duplicate check before creating).",
      inputSchema: %{
        type: "object",
        properties: %{
          title: %{type: "string"},
          limit: %{type: "integer"},
          threshold: %{type: "number"}
        },
        required: ["title"]
      }
    }
  ]

  @aliases %{"get_market" => "get_oracle", "discover_markets" => "discover"}

  def handle(%{"jsonrpc" => "2.0", "method" => method} = req) do
    id = req["id"]
    params = req["params"] || %{}

    case dispatch(method, params) do
      :notification -> :no_content
      {:ok, result} -> reply(id, %{result: result})
      {:error, code, message} -> reply(id, %{error: %{code: code, message: message}})
    end
  end

  def handle(_), do: reply(nil, %{error: %{code: -32600, message: "invalid request"}})

  defp reply(id, body), do: {:ok, Map.merge(%{jsonrpc: "2.0", id: id}, body)}

  defp dispatch("initialize", _p) do
    {:ok,
     %{
       protocolVersion: @protocol,
       capabilities: %{tools: %{listChanged: false}},
       serverInfo: %{
         name: "genswarms-oracle-runner",
         version: to_string(Application.spec(:oracle_runner, :vsn))
       },
       instructions:
         "Draft and inspect Intelligent Oracle v2 oracles. Validate with validate_draft and check find_similar before creating through the intake API."
     }}
  end

  defp dispatch("notifications/" <> _, _p), do: :notification
  defp dispatch("ping", _p), do: {:ok, %{}}
  defp dispatch("tools/list", _p), do: {:ok, %{tools: @tools}}

  defp dispatch("tools/call", %{"name" => name} = p) do
    args = p["arguments"] || %{}

    case call(Map.get(@aliases, name, name), args) do
      {:ok, data} ->
        {:ok,
         %{
           content: [%{type: "text", text: Jason.encode!(data)}],
           structuredContent: data,
           isError: false
         }}

      {:tool_error, data} ->
        {:ok,
         %{
           content: [%{type: "text", text: Jason.encode!(data)}],
           structuredContent: data,
           isError: true
         }}

      :unknown ->
        {:error, -32602, "unknown tool #{name}"}
    end
  end

  defp dispatch(method, _p), do: {:error, -32601, "method not found: #{method}"}

  defp call("validate_draft", %{"spec" => spec}) do
    case Intake.validate(spec) do
      {:ok, report} -> {:ok, report}
      {:error, errors} -> {:tool_error, %{"valid" => false, "errors" => errors}}
    end
  end

  defp call("get_oracle", %{"id" => id}) do
    case Intake.get(id) do
      nil -> {:tool_error, %{"error" => "not_found", "id" => id}}
      row -> {:ok, row}
    end
  end

  defp call("discover", args), do: {:ok, %{"oracles" => Intake.discover(args)}}

  defp call("find_similar", %{"title" => t} = a),
    do:
      {:ok,
       %{
         "similar" =>
           Intake.find_similar(t, limit: a["limit"] || 5, threshold: a["threshold"] || 0.3)
       }}

  defp call(name, _args) when name in ["validate_draft", "get_oracle", "find_similar"],
    do: {:tool_error, %{"error" => "missing required arguments"}}

  defp call(_name, _args), do: :unknown
end
