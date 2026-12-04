defmodule OracleRunner.Intake do
  @moduledoc """
  Headless intake (A2): the operations behind both the HTTP API and the MCP server.
  Settings come from `Application.get_env(:oracle_runner, :intake)` (see
  `OracleRunner.Settings`).
  """

  alias Genswarms.Oracle.{Job, SourceCheck}
  alias OracleRunner.{Bus, Registry, Settings, Similarity}

  @doc "Validate a draft. Returns `{:ok, report}` | `{:error, errors}` (no side effects)."
  def validate(draft) when is_map(draft) do
    draft = Map.put_new(draft, "id", "draft")

    case spec_mod().normalize(draft, spec_opts()) do
      {:ok, spec} ->
        {:ok,
         %{
           "valid" => true,
           "spec" => spec,
           "claim" => spec_mod().claim(spec),
           "preflight" => cached_preflight(spec),
           "similar" =>
             Similarity.similar(spec["title"], Registry.list(%{"limit" => 500}),
               exclude: spec["id"]
             )
         }}

      {:error, errors} ->
        {:error, errors}
    end
  end

  def validate(_), do: {:error, [%{"field" => "spec", "message" => "must be a JSON object"}]}

  @doc "Create: validate, record, hand to the owner object. `{:ok, row}` | `{:error, status, body}`."
  def create(draft) when is_map(draft) do
    draft =
      Map.put_new_lazy(draft, "id", fn ->
        "o-" <> (:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower))
      end)

    with {:ok, spec} <- normalize(draft),
         :ok <- Registry.insert(spec["id"], spec, %{"meta" => draft["metadata"] || %{}}) do
      Bus.deliver(Settings.get(:owner, :oracle_owner), :intake, %{
        action: "intake",
        oracle_id: spec["id"],
        spec: spec
      })

      {:ok, view(Registry.get(spec["id"]))}
    else
      {:error, :exists} ->
        {:error, 409,
         %{"error" => "exists", "message" => "an oracle with this id already exists"}}

      {:error, errors} when is_list(errors) ->
        {:error, 422, %{"error" => "invalid_spec", "errors" => errors}}
    end
  end

  def create(_),
    do:
      {:error, 422,
       %{
         "error" => "invalid_spec",
         "errors" => [%{"field" => "spec", "message" => "must be a JSON object"}]
       }}

  def submit_evidence(id, url, submitter) do
    case Registry.get(id) do
      nil ->
        {:error, 404, %{"error" => "not_found"}}

      _ when not is_binary(url) ->
        {:error, 422, %{"error" => "evidence_url is required"}}

      _ ->
        Bus.deliver(Settings.get(:owner, :oracle_owner), :intake, %{
          action: "submit_evidence",
          oracle_id: id,
          evidence_url: url,
          submitter: submitter || "api"
        })

        {:ok,
         %{
           "accepted_for_review" => true,
           "note" => "the keeper replies through the oracle's events (evidence_result)"
         }}
    end
  end

  def operator(action, id, reason) when action in ["operator_void", "operator_cancel_void"] do
    case Registry.get(id) do
      nil ->
        {:error, 404, %{"error" => "not_found"}}

      _ ->
        Bus.deliver(Settings.get(:router, :oracle_router), :operator, %{
          action: action,
          oracle_id: id,
          reason: reason
        })

        {:ok, %{"requested" => action}}
    end
  end

  def get(id) do
    case Registry.get(to_string(id)) do
      nil -> nil
      row -> view(row)
    end
  end

  def discover(filters) do
    filters = Map.new(filters, fn {k, v} -> {to_string(k), v} end)
    Registry.list(filters) |> Enum.map(&view/1)
  end

  def find_similar(title, opts \\ []) do
    Similarity.similar(title, Registry.list(%{"limit" => 2000}), opts)
  end

  @doc "Public view of a registry row plus the keeper's job state."
  def view(row) do
    job =
      case Settings.get(:job_store) do
        nil ->
          nil

        store ->
          with %{} = r <- store.load_job(row["id"]),
               do:
                 Job.from_data(r.id, r.state, r.data, nil, 0)
                 |> Job.summary()
                 |> Map.drop(["spec"])
      end

    Map.put(row, "keeper", job)
  end

  defp normalize(draft) do
    case spec_mod().normalize(draft, spec_opts()) do
      {:ok, spec} -> {:ok, spec}
      {:error, errors} -> {:error, errors}
    end
  end

  defp cached_preflight(spec) do
    case Settings.get(:source_check_opts) do
      nil -> nil
      opts -> SourceCheck.cached(%{"spec" => spec}, opts)
    end
  rescue
    _ -> nil
  end

  defp spec_mod, do: Settings.get(:spec_mod, Genswarms.Oracle.Spec.Neutral)
  defp spec_opts, do: Settings.get(:spec_opts, [])
end
