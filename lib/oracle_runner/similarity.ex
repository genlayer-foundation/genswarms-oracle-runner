defmodule OracleRunner.Similarity do
  @moduledoc "Duplicate detection for `find_similar`: Jaccard similarity over title words."

  @stop ~w(a an the of to in on at by for and or will be is are was with from this that does do did what who which when)

  def tokens(text) do
    text
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\s]/u, " ")
    |> String.split()
    |> Enum.reject(&(&1 in @stop or String.length(&1) < 2))
    |> MapSet.new()
  end

  def score(a, b) do
    {ta, tb} = {tokens(a), tokens(b)}
    union = MapSet.size(MapSet.union(ta, tb))
    if union == 0, do: 0.0, else: Float.round(MapSet.size(MapSet.intersection(ta, tb)) / union, 3)
  end

  @doc "Rows from `candidates` (registry rows) at or above `threshold`, best first."
  def similar(title, candidates, opts \\ []) do
    threshold = Keyword.get(opts, :threshold, 0.3)
    limit = Keyword.get(opts, :limit, 5)
    exclude = Keyword.get(opts, :exclude)

    candidates
    |> Enum.reject(&(&1["id"] == exclude))
    |> Enum.map(&{score(title, &1["spec"]["title"]), &1})
    |> Enum.filter(fn {s, _} -> s >= threshold end)
    |> Enum.sort_by(fn {s, _} -> -s end)
    |> Enum.take(limit)
    |> Enum.map(fn {s, row} ->
      %{
        "id" => row["id"],
        "title" => row["spec"]["title"],
        "status" => row["status"],
        "score" => s
      }
    end)
  end
end
