defmodule TicketingWeb.Prototypes.SeatPicker.Themes do
  @moduledoc """
  Seat-map themes for the seat-picker UI prototype.

  A theme only changes presentation. Each id maps to a `data-seat-theme`
  token set in `assets/css/seat_picker.css`; the map reads colours from CSS
  variables, so switching theme never re-renders seats.
  """

  @themes [
    %{id: "noir", name: "Cinema Noir", use: "Evening screenings, premium formats"},
    %{id: "velvet", name: "Velvet Theatre", use: "Opera, ballet, classic theatre"},
    %{id: "neon", name: "Neon Night", use: "Concerts, premieres, launches"},
    %{id: "daylight", name: "Daylight", use: "Matinees, family and school events"}
  ]

  @ids Enum.map(@themes, & &1.id)

  def all, do: @themes
  def default, do: "noir"

  @doc "Returns a known theme id, falling back to the default for anything else."
  def normalize(id) when id in @ids, do: id
  def normalize(_id), do: default()
end
