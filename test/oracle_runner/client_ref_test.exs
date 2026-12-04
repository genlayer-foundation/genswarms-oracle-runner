defmodule OracleRunner.ClientRefTest do
  use ExUnit.Case, async: true

  alias OracleRunner.ClientRef

  defmodule Fake do
    def mode(ctx), do: {:mode, ctx}
    def address(%{addr: a}), do: a

    def write(ctx, key, to, m, args, opts),
      do: {:ok, %{tx_id: {ctx.addr, key, to, m, args, opts}}}

    def tx_status(_ctx, id), do: {:ok, %{tx_id: id}}
    def read(_ctx, to, m, args), do: {:ok, {to, m, args}}
  end

  defmodule Ctx do
    defstruct [:addr]
  end

  test "delegates every call to the stored {mod, ctx}" do
    ctx = %Ctx{addr: "0xabc"}
    assert {ClientRef, key} = ClientRef.put(:client_ref_test, Fake, ctx)
    assert ClientRef.address(key) == "0xabc"

    assert {:ok, %{tx_id: {"0xabc", "k", "0xto", "m", [1], []}}} =
             ClientRef.write(key, "k", "0xto", "m", [1])

    assert {:ok, {"0xto", "m", []}} = ClientRef.read(key, "0xto", "m", [])
    assert ClientRef.health(key) == :ok
  end

  test "a swarm config holding the reference survives the genswarms loader's map walk" do
    # The loader rebuilds every map with Map.new/2; a struct there raised Protocol.UndefinedError.
    {mod, key} = ClientRef.put(:client_ref_test2, Fake, %Ctx{addr: "0x1"})
    config = %{objects: [%{config: %{client_mod: mod, client_ctx: key}}]}

    walk = fn
      walk, m when is_map(m) -> Map.new(m, fn {k, v} -> {k, walk.(walk, v)} end)
      walk, l when is_list(l) -> Enum.map(l, &walk.(walk, &1))
      _walk, v -> v
    end

    assert walk.(walk, config) == config
    assert_raise Protocol.UndefinedError, fn -> walk.(walk, %{ctx: %Ctx{addr: "0x1"}}) end
  end
end
