defmodule OracleRunner.EvmStore do
  @moduledoc "Postgres `Genswarms.Evm.Store` (the signer's write-ahead tx ledger)."
  @behaviour Genswarms.Evm.Store

  import OracleRunner.DB, only: [query!: 2]

  @cols "chain_id, sender, action_key, nonce, to_addr, data, value::text, gas, gas_price::text, hash, status, attempts"

  @impl true
  def record_tx(row) do
    query!(
      "INSERT INTO evm_txs (chain_id, sender, action_key, nonce, to_addr, data, value, gas, gas_price, hash, status)
       VALUES ($1, lower($2), $3, $4, $5, $6, $7::text::numeric, $8, $9::text::numeric, $10, 'pending')
       ON CONFLICT (chain_id, sender, action_key) DO UPDATE SET
         nonce = $4, to_addr = $5, data = $6, value = $7::text::numeric, gas = $8, gas_price = $9::text::numeric,
         hash = $10, status = 'pending', attempts = 1, updated_at = now()",
      [
        row.chain_id,
        row.sender,
        row.action_key,
        row.nonce,
        Map.get(row, :to),
        Map.get(row, :data, "0x"),
        Integer.to_string(Map.get(row, :value, 0)),
        row.gas,
        Integer.to_string(row.gas_price),
        row.hash
      ]
    )

    :ok
  end

  @impl true
  def get_tx(chain_id, sender, action_key) do
    case query!(
           "SELECT #{@cols} FROM evm_txs WHERE chain_id = $1 AND sender = lower($2) AND action_key = $3",
           [chain_id, sender, action_key]
         ).rows do
      [r] -> row(r)
      [] -> nil
    end
  end

  @impl true
  def bump_tx(chain_id, sender, action_key, gas_price, hash) do
    query!(
      "UPDATE evm_txs SET gas_price = $4::text::numeric, hash = $5, attempts = attempts + 1, updated_at = now()
       WHERE chain_id = $1 AND sender = lower($2) AND action_key = $3",
      [chain_id, sender, action_key, Integer.to_string(gas_price), hash]
    )

    :ok
  end

  @impl true
  def mark_tx(chain_id, sender, action_key, status)
      when status in ["mined", "failed", "pending"] do
    query!(
      "UPDATE evm_txs SET status = $4, updated_at = now() WHERE chain_id = $1 AND sender = lower($2) AND action_key = $3",
      [chain_id, sender, action_key, status]
    )

    :ok
  end

  @impl true
  def load_pending_txs(chain_id, sender) do
    query!(
      "SELECT #{@cols} FROM evm_txs WHERE chain_id = $1 AND sender = lower($2) AND status = 'pending' ORDER BY nonce",
      [chain_id, sender]
    ).rows
    |> Enum.map(&row/1)
  end

  @impl true
  def max_tx_nonce(chain_id, sender) do
    case query!("SELECT MAX(nonce) FROM evm_txs WHERE chain_id = $1 AND sender = lower($2)", [
           chain_id,
           sender
         ]).rows do
      [[n]] -> n
      _ -> nil
    end
  end

  defp row([
         chain_id,
         sender,
         key,
         nonce,
         to,
         data,
         value,
         gas,
         gas_price,
         hash,
         status,
         attempts
       ]) do
    %{
      chain_id: chain_id,
      sender: sender,
      action_key: key,
      nonce: nonce,
      to: to,
      data: data,
      value: String.to_integer(value),
      gas: gas,
      gas_price: String.to_integer(gas_price),
      hash: hash,
      status: status,
      attempts: attempts
    }
  end
end
