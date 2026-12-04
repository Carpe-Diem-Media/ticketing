defmodule Ticketing.Outbox.DeliveryBackoff do
  @moduledoc "The approved recovery delays for the six retries of an outbox job."

  @delays {15, 30, 60, 300, 900, 3_600}

  @doc "Applies up to ten percent positive jitter to the failed attempt's base delay."
  @spec delay(1..6) :: pos_integer()
  def delay(attempt) when attempt in 1..6 do
    attempt |> base() |> Oban.Backoff.jitter(mode: :inc)
  end

  @doc "Returns the recovery delay before jitter."
  @spec base(1..6) :: pos_integer()
  def base(attempt) when attempt in 1..6, do: elem(@delays, attempt - 1)
end
