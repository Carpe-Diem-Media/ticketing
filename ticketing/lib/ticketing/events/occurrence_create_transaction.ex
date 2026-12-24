defmodule Ticketing.Events.OccurrenceCreateTransaction do
  @moduledoc """
  Limits how long an Occurrence create may hold its Event lock.

  This is the only direct Repo access in the create. JIP-T0-02B §7 allows it one read
  of the two settings below and one `SET LOCAL`.
  """

  @budget_ms 1_500

  @doc """
  Starts the work deadline and the database timer in the current transaction.

  A nonzero default would leave another timer running, and a `25P04` at commit would
  then no longer prove a rollback. The create therefore requires a zero default.
  """
  @spec arm() :: {:ok, integer()} | :error
  def arm do
    settings =
      "SELECT current_setting('transaction_isolation'), current_setting('transaction_timeout')"

    with {:ok, %{rows: [["read committed", "0"]]}} <-
           Ticketing.Repo.query(settings, [], log: false),
         deadline = System.monotonic_time(:millisecond) + @budget_ms,
         {:ok, _result} <-
           Ticketing.Repo.query("SET LOCAL transaction_timeout = '1500ms'", [], log: false) do
      {:ok, deadline}
    else
      _unsafe -> :error
    end
  end

  @spec expired?(integer()) :: boolean()
  def expired?(deadline), do: System.monotonic_time(:millisecond) >= deadline
end
