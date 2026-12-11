defmodule TicketingWeb.Prototypes.SeatPickerLiveTest do
  use TicketingWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias TicketingWeb.Prototypes.SeatPicker.{ArenaVenue, MockVenue}

  @path "/dev/prototypes/seat-picker"

  defp free_seats(section_id) do
    MockVenue.get().seats |> Enum.filter(&(&1.section == section_id and not &1.sold))
  end

  defp sold_seat(section_id) do
    Enum.find(MockVenue.get().seats, &(&1.section == section_id and &1.sold))
  end

  describe "mock venue" do
    test "is deterministic, has unique seat keys and per-block from prices" do
      venue = MockVenue.build()
      assert venue == MockVenue.build()
      assert venue.total == length(venue.seats)
      assert venue.total > 1_000
      assert map_size(venue.seats_by_key) == venue.total
      assert length(venue.sections) == 12

      for section <- venue.sections do
        prices = venue.seats |> Enum.filter(&(&1.section == section.id)) |> Enum.map(& &1.price)
        assert Enum.min(prices) == section.from
        assert Enum.max(prices) == section.to
      end
    end
  end

  test "the arena shows and loads one level at a time", %{conn: conn} do
    path = @path <> "?venue=arena"
    {:ok, view, _html} = live(conn, path)
    assert has_element?(view, ".sp-sub", "8,000 seats across 3 levels")
    assert has_element?(view, ".sp-blk", "Block A")
    refute has_element?(view, ".sp-blk", "Block K")

    render_hook(view, "map_ready", %{})
    assert_reply(view, %{seats: ground, sections: ground_blocks})
    assert length(ground) == 3_600
    assert length(ground_blocks) == 10

    view |> element(".sp-levels a", "Balcony 1") |> render_click()
    assert_patch(view, path <> "&level=balcony-1")
    assert has_element?(view, ".sp-blk", "Block K")
    refute has_element?(view, ".sp-blk", "Block A")

    render_hook(view, "map_ready", %{})
    assert_reply(view, %{seats: balcony, sections: balcony_blocks})
    assert length(balcony) == 2_400
    assert length(balcony_blocks) == 7
  end

  test "arena seats carry their level into a shared selection and review", %{conn: conn} do
    path = @path <> "?venue=arena"
    arena = ArenaVenue.get()
    assert arena.total == 8_000
    assert map_size(arena.seats_by_key) == 8_000
    ground = Enum.find(arena.seats, &(&1.section == "A" and not &1.sold))
    balcony = Enum.find(arena.seats, &(&1.section == "R" and not &1.sold))
    {:ok, view, _html} = live(conn, path <> "&block=A&step=seats")
    render_hook(view, "toggle_seat", %{"key" => ground.key})
    render_hook(view, "toggle_seat", %{"key" => balcony.key})
    assert has_element?(view, ".sp-total", "1 seat")
    refute has_element?(view, ".sp-chip", "Balcony 2")

    view |> element(".sp-levels a", "Balcony 2") |> render_click()
    render_hook(view, "map_ready", %{})
    assert_reply(view, %{seats: floor_seats, sections: blocks})
    assert length(floor_seats) == 2_000
    assert Enum.map(blocks, & &1.id) == ~w(R S T U V W X)
    assert has_element?(view, ".sp-chip", "Ground")

    render_hook(view, "open_block", %{"id" => "R"})
    render_hook(view, "toggle_seat", %{"key" => balcony.key})
    assert has_element?(view, ".sp-total", "2 seats")
    assert has_element?(view, ".sp-chip", "Balcony 2")
    view |> element("button", "Continue") |> render_click()

    assert has_element?(view, ".sp-sub", "Your seats are on different levels.")
    assert has_element?(view, ".sp-lines h3", "Block A · Ground")
    assert has_element?(view, ".sp-lines h3", "Block R · Balcony 2")
  end

  describe "overview" do
    test "lists seat types and blocks with from prices", %{conn: conn} do
      {:ok, view, html} = live(conn, @path)
      assert html =~ "Choose your seats"
      assert html =~ "Prime Centre"
      assert has_element?(view, ~s|button[phx-value-id="PC"]|, "R185")
      assert has_element?(view, "button.sp-btn[disabled]", "Select a block")
    end

    test "map_ready replies with the full layout and current state", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_hook(view, "map_ready", %{})
      assert_reply(view, %{seats: seats, sections: sections, state: %{step: :overview}})
      assert length(seats) == MockVenue.get().total
      assert length(sections) == 12
    end

    test "picking a seat type filters the block list", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      html = view |> element(~s|button.sp-cat[phx-value-id="recl"]|) |> render_click()
      assert html =~ "Luxe Recliner blocks"
      refute has_element?(view, ~s|button.sp-blk[phx-value-id="PC"]|)
      assert_push_event(view, "seatmap:state", %{category: "recl", focus: "category"})
    end

    test "selecting a block from the map shows its card and enables view seats", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_hook(view, "select_block", %{"id" => "PC"})
      assert has_element?(view, ".sp-card", "Prime Centre")
      assert has_element?(view, "button.sp-btn", "View seats in Prime Centre")
    end

    test "selecting the same block again opens seats without selecting one", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_hook(view, "select_block", %{"id" => "PC"})
      assert_push_event(view, "seatmap:state", %{section: "PC", step: :overview})

      render_hook(view, "select_block", %{"id" => "PC"})
      assert_patch(view, @path <> "?block=PC&step=seats")
      assert has_element?(view, "h2", "Prime Centre")
      assert has_element?(view, ".sp-total b", "R0")
    end

    test "the full auditorium control clears block and category focus", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?theme=daylight")
      render_hook(view, "pick_category", %{"id" => "prime"})
      assert has_element?(view, ".sp-card", "Prime Centre")

      render_hook(view, "go_overview", %{})
      assert_push_event(view, "seatmap:state", %{section: nil, category: nil, focus: "room"})
      refute has_element?(view, ".sp-card")
      assert has_element?(view, "h3", "All blocks")
      assert has_element?(view, ~s|[data-seat-theme="daylight"]|)
    end

    test "block preview gets its own URL and Back restores the level overview", %{conn: conn} do
      path = @path <> "?venue=arena"
      balcony = path <> "&level=balcony-1"
      preview = path <> "&block=K&step=preview"
      {:ok, view, _html} = live(conn, balcony)
      render_hook(view, "select_block", %{"id" => "K"})
      assert_patch(view, preview)
      assert has_element?(view, ".sp-card", "Block K")
      assert_push_event(view, "seatmap:state", %{step: :overview, section: "K", focus: "preview"})

      render_patch(view, balcony)
      assert_push_event(view, "seatmap:state", %{step: :overview, section: nil, focus: "room"})
      refute has_element?(view, ".sp-card")
      assert has_element?(view, ~s|.sp-levels [aria-current="location"]|, "Balcony 1")

      render_patch(view, preview)
      render_hook(view, "select_block", %{"id" => "K"})
      assert_patch(view, path <> "&block=K&step=seats")
      render_patch(view, preview)
      assert has_element?(view, ".sp-card", "Block K")
    end

    test "double-tap (open_block) goes straight to the seat step", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      render_hook(view, "open_block", %{"id" => "BC"})
      assert_patch(view, @path <> "?block=BC&step=seats")
      assert has_element?(view, "h2", "Balcony Centre")
    end
  end

  describe "seat step" do
    setup %{conn: conn} do
      {:ok, view, _html} = live(conn, @path <> "?block=SL&step=seats")
      %{view: view}
    end

    test "toggles free seats and updates the total", %{view: view} do
      [a, b | _] = free_seats("SL")
      render_hook(view, "toggle_seat", %{"key" => a.key})
      render_hook(view, "toggle_seat", %{"key" => b.key})
      assert has_element?(view, ".sp-total b", "R#{a.price + b.price}")
      render_hook(view, "toggle_seat", %{"key" => a.key})
      assert has_element?(view, ".sp-total b", "R#{b.price}")
    end

    test "clears every selected seat and keeps the current block", %{view: view} do
      [first, second | _] = free_seats("SL")
      assert has_element?(view, ~s|button[phx-click="clear_selection"][disabled]|)
      for seat <- [first, second], do: render_hook(view, "toggle_seat", %{"key" => seat.key})

      view |> element("button", "Clear all seats") |> render_click()
      assert_push_event(view, "seatmap:state", %{section: "SL", step: :seats, selected: []})
      assert has_element?(view, "h2", "Stalls Left")
      assert has_element?(view, ".sp-total b", "R0")
      assert has_element?(view, ~s|button[phx-click="review"][disabled]|)
      refute has_element?(view, ".sp-chips button")
    end

    test "rejects taken seats", %{view: view} do
      seat = sold_seat("SL")
      render_hook(view, "toggle_seat", %{"key" => seat.key})
      assert_push_event(view, "seatmap:toast", %{message: "That seat is taken"})
      assert has_element?(view, "button.sp-btn[disabled]", "Continue")
    end

    test "caps a booking at 10 seats", %{view: view} do
      seats = free_seats("SL")
      for seat <- Enum.take(seats, 11), do: render_hook(view, "toggle_seat", %{"key" => seat.key})
      assert_push_event(view, "seatmap:toast", %{message: "Maximum 10 seats per booking"})
      assert view |> render() |> then(&Regex.scan(~r/class="sp-chip"/, &1)) |> length() == 10
    end

    test "adds a seat in another price category and can undo only that addition", %{view: view} do
      [mine | _] = free_seats("SL")
      [other | _] = free_seats("PC")
      render_hook(view, "toggle_seat", %{"key" => mine.key})
      render_hook(view, "toggle_seat", %{"key" => other.key})

      assert_patch(view, @path <> "?block=PC&step=seats")
      assert has_element?(view, "h2", "Prime Centre")
      assert has_element?(view, ".sp-total b", "R#{mine.price + other.price}")
      assert has_element?(view, ".sp-added", "Added #{other.label} · R#{other.price}")
      view |> element("button", "Undo") |> render_click()
      assert has_element?(view, ".sp-total b", "R#{mine.price}")
      refute has_element?(view, ".sp-added")
    end

    test "preserves selected seats when a delayed block event arrives", %{view: view} do
      [seat | _] = free_seats("SL")
      render_hook(view, "toggle_seat", %{"key" => seat.key})
      render_hook(view, "open_block", %{"id" => "PC"})
      assert has_element?(view, "h2", "Stalls Left")
      assert has_element?(view, ".sp-chip")
    end

    test "reviews seats by block and preserves the selection and demo deadline on back", %{
      view: view
    } do
      [mine | _] = free_seats("SL")
      [other | _] = free_seats("PC")
      render_hook(view, "toggle_seat", %{"key" => mine.key})
      render_patch(view, @path <> "?block=PC&step=seats")
      render_hook(view, "toggle_seat", %{"key" => other.key})
      refute has_element?(view, "#sp-hold-remaining")

      render_hook(view, "go_overview", %{})
      assert has_element?(view, ".sp-total", "2 seats")
      view |> element("button", "Continue") |> render_click()
      assert has_element?(view, ".sp-lines h3", "Stalls Left")
      assert has_element?(view, ".sp-lines h3", "Prime Centre")
      assert has_element?(view, ".sp-lines", "R#{other.price}")
      assert_push_event(view, "seatmap:state", %{step: :review, hold_expires_at: deadline})

      assert deadline in (System.system_time(:millisecond) + 895_000)..(System.system_time(
                                                                          :millisecond
                                                                        ) + 900_000)

      view |> element("a.sp-btn", "Change seats") |> render_click()
      view |> element("button", "Continue") |> render_click()
      assert_push_event(view, "seatmap:state", %{step: :review, hold_expires_at: ^deadline})
    end

    test "keeps review and selected seats when a block URL is invalid", %{view: view} do
      [seat | _] = free_seats("SL")
      render_hook(view, "toggle_seat", %{"key" => seat.key})
      render_hook(view, "review", %{})
      assert_patch(view, @path <> "?block=SL&step=review")

      for query <- ["block=bogus&step=seats", "step=review", "block%5Bid%5D=SL&step=seats"] do
        render_patch(view, @path <> "?" <> query)
        assert_patch(view, @path <> "?block=SL&step=review")
        assert has_element?(view, ".sp-lines", seat.label)
      end

      render_patch(view, @path)
      assert has_element?(view, "h2", "Choose your seats")
      render_patch(view, @path <> "?block=SL&step=seats")
      assert has_element?(view, ".sp-chip")
    end

    test "offers keyboard-operable wheelchair selection with server-owned pressed state", %{
      view: view
    } do
      render_patch(view, @path <> "?block=RL&step=seats")
      seat = Enum.find(free_seats("RL"), & &1.wheel)
      selector = ~s|.sp-row-options button[phx-value-key="#{seat.key}"]|
      assert has_element?(view, selector, "Wheelchair")
      view |> element(selector) |> render_click()
      assert has_element?(view, selector <> ~s|[aria-pressed="true"]|)
      assert has_element?(view, ".sp-chip")
    end

    test "best available picks adjacent free seats in one row", %{view: view} do
      view |> element(~s|button[phx-value-delta="1"]|) |> render_click()
      view |> element("button", "Best 3 together") |> render_click()
      assert_push_event(view, "seatmap:state", %{selected: keys, focus: "selection"})
      seats = Enum.map(keys, &MockVenue.get().seats_by_key[&1])
      assert length(seats) == 3
      assert seats |> Enum.map(& &1.row_key) |> Enum.uniq() |> length() == 1
      refute Enum.any?(seats, &(&1.sold or &1.sym == "wheel"))
      nums = seats |> Enum.map(& &1.num) |> Enum.sort()
      assert nums == Enum.to_list(hd(nums)..(hd(nums) + 2))
    end

    test "best available adds seats without replacing the draft or exceeding the booking limit",
         %{
           view: view
         } do
      seats = free_seats("SL")
      for seat <- Enum.take(seats, 7), do: render_hook(view, "toggle_seat", %{"key" => seat.key})
      render_patch(view, @path <> "?block=BC&step=seats")

      render_hook(view, "best_available", %{})
      assert has_element?(view, ".sp-total", "9 seats")

      for seat <- Enum.take(seats, 7),
          do: assert(has_element?(view, ~s|.sp-chip[phx-value-key="#{seat.key}"]|))

      render_hook(view, "best_available", %{})
      assert_push_event(view, "seatmap:toast", %{message: "Maximum 10 seats per booking"})
      assert has_element?(view, ".sp-total", "9 seats")
    end

    test "keeps the current selection when no contiguous group fits", %{view: view} do
      render_patch(view, @path <> "?block=FL&step=seats")
      [seat | _] = free_seats("FL")
      render_hook(view, "toggle_seat", %{"key" => seat.key})
      for _ <- 1..9, do: render_hook(view, "qty", %{"delta" => "1"})

      render_hook(view, "best_available", %{})
      assert_push_event(view, "seatmap:toast", %{message: "No 10 seats together here." <> _})
      assert has_element?(view, ".sp-chip", "Row #{seat.row_name} · #{seat.num}")
    end

    test "continue leads to review with fee; back returns to seats", %{view: view} do
      [a | _] = free_seats("SL")
      render_hook(view, "toggle_seat", %{"key" => a.key})
      view |> element("button", "Continue") |> render_click()
      assert_patch(view, @path <> "?block=SL&step=review")
      fee = round(a.price * 0.06)
      assert has_element?(view, ".sp-total b", "R#{a.price + fee}")
      assert has_element?(view, ".sp-lines", a.label)
      view |> element("a.sp-btn", "Change seats") |> render_click()
      assert_patch(view, @path <> "?block=SL&step=seats")
    end
  end

  test "ignores malformed and out-of-step events without crashing", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path <> "?block=SL&step=seats")

    for delta <- ["abc", "", "1.5", "99", 1, [], %{}, nil],
        do: render_hook(view, "qty", %{"delta" => delta})

    render_hook(view, "toggle_seat", %{"key" => "nope"})
    render_hook(view, "pick_category", %{"id" => "recl"})
    render_hook(view, "select_block", %{"id" => "PC"})
    assert has_element?(view, "h2", "Stalls Left")

    {:ok, _view, html} = live(conn, @path <> "?block=bogus&step=seats")
    assert html =~ "Choose your seats"
  end

  test "review without a selection falls back to the seat step", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: @path <> "?block=PC&step=seats"}}} =
             live(conn, @path <> "?block=PC&step=review")
  end

  test "switching themes keeps the highlighted category and block", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)
    render_hook(view, "pick_category", %{"id" => "prime"})

    view |> form(".sp-theme", %{"theme" => "daylight"}) |> render_change()
    assert_patch(view, @path <> "?theme=daylight&category=prime")
    assert has_element?(view, ~s|[data-seat-theme="daylight"]|)
    assert has_element?(view, ".sp-cat.on", "Prime Centre")
    assert has_element?(view, ~s|button[phx-click="view_seats"]:not([disabled])|, "Prime Centre")
  end

  test "themes switch via the picker and unknown themes fall back", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)
    view |> form(".sp-theme", %{"theme" => "neon"}) |> render_change()
    assert_patch(view, @path <> "?theme=neon")
    assert has_element?(view, ~s|[data-seat-theme="neon"]|)

    {:ok, view, _html} = live(conn, @path <> "?theme=bogus")
    assert has_element?(view, ~s|[data-seat-theme="noir"]|)
  end
end
