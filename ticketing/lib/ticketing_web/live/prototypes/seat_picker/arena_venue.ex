defmodule TicketingWeb.Prototypes.SeatPicker.ArenaVenue do
  @moduledoc """
  An 8,000-seat sample layout with separate ground and balcony plans.

  Seat counts, prices, and availability are generated prototype data.
  """

  @levels [
    %{id: "ground", name: "Ground"},
    %{id: "balcony-1", name: "Balcony 1"},
    %{id: "balcony-2", name: "Balcony 2"}
  ]

  @categories [
    %{id: "arena-side", name: "Front sides", from: 180, desc: "Ground · stage sides"},
    %{id: "arena-front", name: "Ground front", from: 250, desc: "Closest to the stage"},
    %{id: "arena-rear", name: "Ground rear", from: 190, desc: "Behind the front blocks"},
    %{id: "arena-balcony-1", name: "Balcony 1", from: 160, desc: "First elevated level"},
    %{id: "arena-balcony-2", name: "Balcony 2", from: 120, desc: "Second elevated level"}
  ]

  @seat_width 32
  @cache_key {__MODULE__, :venue}

  def get do
    case :persistent_term.get(@cache_key, nil) do
      nil ->
        venue = build()
        :persistent_term.put(@cache_key, venue)
        venue

      venue ->
        venue
    end
  end

  @doc false
  def build do
    rows = [
      {:front, "ground", 2200, ~w(A B C D E), [20, 20, 20, 20, 20], 18},
      {:rear, "ground", 3030, ~w(F G H I J), [20, 20, 20, 20, 20], 18},
      {:balcony_1, "balcony-1", 2200, ~w(K L M N O P Q), [17, 17, 17, 18, 17, 17, 17], 20},
      {:balcony_2, "balcony-2", 2200, ~w(R S T U V W X), [14, 14, 14, 16, 14, 14, 14], 20}
    ]

    {sections, seats} =
      rows
      |> Enum.flat_map(&build_band/1)
      |> Enum.unzip()

    seats = List.flatten(seats)

    %{
      levels: @levels,
      categories: @categories,
      sections: sections,
      seats: seats,
      seats_by_key: Map.new(seats, &{&1.key, &1}),
      total: length(seats)
    }
  end

  defp build_band({band, level, radius, blocks, counts, rows}) do
    angle_step = 1.9 / length(blocks)
    level_name = Enum.find(@levels, &(&1.id == level)).name

    blocks
    |> Enum.zip(counts)
    |> Enum.with_index()
    |> Enum.map(fn {{id, width}, index} ->
      angle = -0.95 + (index + 0.5) * angle_step
      category = category(band, id)
      build_block(id, level, level_name, category, {radius, angle, rows, width})
    end)
  end

  defp build_block(id, level, level_name, category, {radius, angle, rows, width}) do
    name = "Block #{id}"

    seats =
      for row <- 1..rows, col <- 1..width do
        r = radius + (row - 1) * 36
        wheel? = row == 1 and col == 1

        %{
          key: "#{id}-#{row}-#{col}",
          section: id,
          section_name: name,
          level_name: level_name,
          category: category.id,
          tier: level,
          row_name: Integer.to_string(row),
          row_key: "#{id}-#{row}",
          num: col,
          radius: r,
          phi: angle + (col - (width + 1) / 2) * @seat_width / r,
          sym: if(wheel?, do: "wheel", else: "chair"),
          wheel: wheel?,
          sold: not wheel? and rem(row * 19 + col * 13 + :binary.first(id), 9) < 2,
          price: category.from,
          label: "#{level_name} · Row #{row}, Seat #{col}"
        }
      end

    section = %{
      id: id,
      name: name,
      short: id,
      level: level,
      level_name: level_name,
      category: category.id,
      from: category.from,
      to: category.from,
      best_rows: [],
      total: length(seats),
      available: Enum.count(seats, &(!&1.sold))
    }

    {section, seats}
  end

  defp category(band, id) do
    key =
      case band do
        :front when id in ["A", "E"] -> "arena-side"
        :front -> "arena-front"
        :rear -> "arena-rear"
        :balcony_1 -> "arena-balcony-1"
        :balcony_2 -> "arena-balcony-2"
      end

    Enum.find(@categories, &(&1.id == key))
  end

  def level_payload(venue, level) do
    seats = Enum.filter(venue.seats, &(&1.tier == level))
    back = Enum.max_by(seats, & &1.radius).radius + 32

    %{
      sections: Enum.filter(venue.sections, &(&1.level == level)),
      seats: seats,
      geometry: %{
        arena: true,
        level_name: Enum.find(venue.levels, &(&1.id == level)).name,
        seat_width: @seat_width,
        recliner_width: @seat_width,
        back_r: back
      }
    }
  end
end
