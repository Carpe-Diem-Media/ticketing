defmodule Ticketing.Outbox do
  @moduledoc """
  Owns tenant-scoped persistence for durable outbox events, finite dedupe
  reservations, and ordering cursors.
  """

  use Ash.Domain

  resources do
    resource Ticketing.Outbox.OutboxEvent
    resource Ticketing.Outbox.OutboxDedupeKey
    resource Ticketing.Outbox.OutboxStreamCursor
  end
end
