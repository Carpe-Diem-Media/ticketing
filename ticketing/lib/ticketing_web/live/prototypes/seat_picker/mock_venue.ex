defmodule TicketingWeb.Prototypes.SeatPicker.MockVenue do
  @moduledoc """
  Deterministic mock auditorium for the seat-picker UI prototype.

  PROTOTYPE ONLY. This is generated presentation data, not canonical venue,
  inventory or pricing state. It is not an Ash resource and nothing here is
  persisted. Real layouts, availability and holds require an approved JIP.

  Rows curve around a focus point at the screen (0, 0); each seat is described
  by its row radius and angle so the client can draw it facing the screen.
  """

  @seat_width 32
  @recliner_width 50
  @aisle 48
  @aisle_angle 16 * :math.pi() / 180
  @stall_phi 48 * :math.pi() / 180
  @balcony_phi 56 * :math.pi() / 180
  @premium 20
  @row_letters ~w(A B C D E F G H J K L M N P Q R S T U V W X Y Z)

  @categories [
    %{id: "front", name: "Front Stalls", price: 95, desc: "Close to the screen"},
    %{id: "stalls", name: "Stalls", price: 140, desc: "Side blocks, great sightlines"},
    %{id: "prime", name: "Prime Centre", price: 185, desc: "The sweet spot for picture & sound"},
    %{id: "recl", name: "Luxe Recliner", price: 290, desc: "Powered recliners, extra legroom"},
    %{id: "balc", name: "Balcony", price: 160, desc: "Elevated view over the stalls"}
  ]

  @sold_rate %{"front" => 0.25, "stalls" => 0.35, "prime" => 0.62, "recl" => 0.5, "balc" => 0.3}
  @short %{
    "FL" => "Front L",
    "FC" => "Front C",
    "FR" => "Front R",
    "SL" => "Stalls L",
    "SR" => "Stalls R",
    "PC" => "Prime",
    "RL" => "Recl. L",
    "RC" => "Recl. C",
    "RR" => "Recl. R",
    "BL" => "Bal. L",
    "BC" => "Bal. C",
    "BR" => "Bal. R"
  }

  @cache_key {__MODULE__, :venue}

  @doc "Returns the cached venue. Built once per node; the data is deterministic."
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

  def premium, do: @premium

  @doc false
  def build do
    cross_r = 300 + 13 * 36 + 44
    stall_back = cross_r + 44 + 3 * 58 + 40
    rail_r = stall_back + 50
    balc0 = rail_r + 50
    back_r = balc0 + 9 * 36 + 46

    rows =
      for(r <- 0..3, do: stall_row(r, "front")) ++
        for(r <- 4..13, do: stall_row(r, "mid")) ++
        for(k <- 0..3, do: recliner_row(k, cross_r)) ++
        for(k <- 0..9, do: balcony_row(k, balc0))

    {seats, _rng} =
      rows
      |> Enum.flat_map(&place_row/1)
      |> Enum.map_reduce(:rand.seed_s(:exsss, {7, 7, 7}), &assign_sold/2)

    sections = build_sections(seats)
    seats = Enum.map(seats, &Map.put(&1, :price, price_for(&1, sections)))
    categories = Enum.map(@categories, &Map.put(&1, :from, category_from(&1.id, sections)))

    %{
      categories: categories,
      sections: sections,
      seats: seats,
      seats_by_key: Map.new(seats, &{&1.key, &1}),
      total: length(seats),
      geometry: %{
        seat_width: @seat_width,
        recliner_width: @recliner_width,
        aisle: @aisle,
        aisle_angle: @aisle_angle,
        stall_phi: @stall_phi,
        balcony_phi: @balcony_phi,
        cross_r: cross_r,
        stall_back: stall_back,
        rail_r: rail_r,
        balc0: balc0,
        back_r: back_r
      }
    }
  end

  defp stall_row(r, kind) do
    %{
      tier: "S",
      row_name: Enum.at(@row_letters, r),
      radius: 300 + r * 36,
      width: @seat_width,
      phi_max: @stall_phi,
      sym: "chair",
      wheel_ends: false,
      section_for: fn block -> stall_section(kind, block) end
    }
  end

  defp stall_section("front", block),
    do: {"F" <> block, "Front " <> block_name(block), "front"}

  defp stall_section("mid", "C"), do: {"PC", "Prime Centre", "prime"}
  defp stall_section("mid", block), do: {"S" <> block, "Stalls " <> block_name(block), "stalls"}

  defp recliner_row(k, cross_r) do
    %{
      tier: "S",
      row_name: Enum.at(@row_letters, 14 + k),
      radius: cross_r + 44 + k * 58,
      width: @recliner_width,
      phi_max: @stall_phi,
      sym: "recliner",
      wheel_ends: k == 0,
      section_for: fn block -> {"R" <> block, "Recliners " <> block_name(block), "recl"} end
    }
  end

  defp balcony_row(k, balc0) do
    %{
      tier: "B",
      row_name: Enum.at(@row_letters, k),
      radius: balc0 + k * 36,
      width: @seat_width,
      phi_max: @balcony_phi,
      sym: "chair",
      wheel_ends: false,
      section_for: fn block -> {"B" <> block, "Balcony " <> block_name(block), "balc"} end
    }
  end

  defp block_name("L"), do: "Left"
  defp block_name("C"), do: "Centre"
  defp block_name("R"), do: "Right"

  # Three blocks per row separated by two constant-width radial aisles.
  defp place_row(row) do
    %{radius: radius, width: sw, phi_max: phi_max} = row
    gap = (@aisle / 2 + sw / 2) / radius
    edge = phi_max - sw / 2 / radius

    blocks = [
      {-edge, -@aisle_angle - gap, "L"},
      {-@aisle_angle + gap, @aisle_angle - gap, "C"},
      {@aisle_angle + gap, edge, "R"}
    ]

    blocks
    |> Enum.flat_map(fn {a0, a1, block} -> block_seats(row, a0, a1, block) end)
    |> Enum.with_index(1)
    |> Enum.map(fn {seat, num} ->
      prefix = if row.tier == "B", do: "Balcony ", else: ""

      Map.merge(seat, %{
        num: num,
        key: "#{row.tier}#{row.row_name}-#{num}",
        label: "#{prefix}Row #{row.row_name}, Seat #{num}"
      })
    end)
  end

  defp block_seats(row, a0, a1, block) do
    %{radius: radius, width: sw} = row
    n = floor((a1 - a0) * radius / sw) + 1
    span = (n - 1) * sw / radius
    start = (a0 + a1) / 2 - span / 2
    {section, name, category} = row.section_for.(block)

    for i <- 0..(n - 1) do
      wheel = row.wheel_ends and ((block == "L" and i < 2) or (block == "R" and i >= n - 2))

      %{
        section: section,
        section_name: name,
        category: category,
        tier: row.tier,
        row_name: row.row_name,
        row_key: row.tier <> row.row_name,
        radius: radius,
        phi: start + i * sw / radius,
        sym: if(wheel, do: "wheel", else: row.sym),
        wheel: wheel
      }
    end
  end

  defp assign_sold(seat, rng) do
    {roll, rng} = :rand.uniform_s(rng)

    rate =
      @sold_rate[seat.category] * (1 - abs(seat.phi) * 0.6) - if(seat.wheel, do: 0.3, else: 0)

    {Map.put(seat, :sold, roll < rate), rng}
  end

  defp build_sections(seats) do
    seats
    |> Enum.group_by(& &1.section)
    |> Enum.map(fn {id, section_seats} -> section_summary(id, section_seats) end)
    |> Enum.sort_by(&section_order/1)
  end

  defp section_summary(id, [first | _] = section_seats) do
    rows = section_seats |> Enum.map(& &1.row_key) |> Enum.uniq()
    count = length(rows)
    {best_from, best_to} = best_band(count)
    from = base_price(id, first.category)
    premium? = count > 2

    %{
      id: id,
      name: first.section_name,
      short: @short[id],
      category: first.category,
      from: from,
      to: if(premium?, do: from + @premium, else: from),
      rows: rows,
      best_rows: if(premium?, do: Enum.slice(rows, best_from..(best_to - 1)), else: []),
      total: length(section_seats),
      available: Enum.count(section_seats, &(!&1.sold))
    }
  end

  # The middle third of a block's rows is the best view and costs a premium.
  defp best_band(count) do
    a = div(count, 3)
    {a, max(a + 1, ceil(2 * count / 3))}
  end

  defp base_price(id, category) do
    price = Enum.find(@categories, &(&1.id == category)).price
    side? = String.at(id, 1) != "C"
    if side? and category in ~w(front recl balc), do: price - 10, else: price
  end

  defp price_for(seat, sections) do
    section = Enum.find(sections, &(&1.id == seat.section))
    if seat.row_key in section.best_rows, do: section.from + @premium, else: section.from
  end

  defp category_from(category, sections) do
    sections |> Enum.filter(&(&1.category == category)) |> Enum.map(& &1.from) |> Enum.min()
  end

  defp section_order(%{id: id}) do
    Enum.find_index(~w(FL FC FR SL PC SR RL RC RR BL BC BR), &(&1 == id))
  end

  @doc "Compact payload for the seat-map hook. Positions only; selection lives on the server."
  def client_payload(venue) do
    %{
      geometry: venue.geometry,
      categories: Enum.map(venue.categories, &Map.take(&1, [:id, :name])),
      sections: Enum.map(venue.sections, &Map.take(&1, [:id, :name, :short, :category, :from])),
      # [key, section, row_key, row_label, radius, phi, symbol, price, sold?, label]
      seats:
        Enum.map(venue.seats, fn s ->
          row_label = if s.tier == "B", do: "B" <> s.row_name, else: s.row_name

          [
            s.key,
            s.section,
            s.row_key,
            row_label,
            s.radius,
            Float.round(s.phi, 5),
            s.sym,
            s.price,
            if(s.sold, do: 1, else: 0),
            s.label
          ]
        end)
    }
  end
end
