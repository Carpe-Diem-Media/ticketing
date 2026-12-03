defmodule TicketingWeb.Prototypes.SeatPickerLive do
  @moduledoc """
  Seat-picker UI prototype (dev-only route).

  PROTOTYPE ONLY: mock venue data, no holds, no persistence and no Ash
  actions. It exists to evaluate the interaction model and the
  server/hook split before an approved JIP defines real seating inventory.

  The server owns the flow (step, block, selection, prices, rules). The
  `SeatMap` hook owns drawing, camera and gestures, and reports taps back as
  events. URL params (`block`, `step`, `theme`) drive the step so the browser
  back button walks the flow.
  """
  use TicketingWeb, :live_view

  alias Phoenix.LiveView.JS
  alias TicketingWeb.Prototypes.SeatPicker.{ArenaVenue, MockVenue, Themes}

  @base_path "/dev/prototypes/seat-picker"
  @max_seats 10
  @mock_fee_percent 6
  @demo_hold_ms :timer.minutes(15)

  @impl true
  def mount(params, _session, socket) do
    arena? = params["venue"] == "arena"
    venue = if arena?, do: ArenaVenue.get(), else: MockVenue.get()

    {:ok,
     assign(socket,
       page_title: "Seat picker prototype",
       venue: venue,
       arena?: arena?,
       level: nil,
       categories: venue.categories,
       sections: venue.sections,
       total_seats: venue.total,
       themes: Themes.all(),
       theme: Themes.default(),
       step: :overview,
       preview?: false,
       category: nil,
       section: nil,
       selected: [],
       hold_expires_at: nil,
       qty: 2
     )
     |> assign_selection([])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    section = find_section(socket.assigns.venue.sections, params["block"])
    theme = Themes.normalize(params["theme"])
    socket = assign(socket, theme: theme)
    has_selection? = socket.assigns.selected != []
    overview? = not Map.has_key?(params, "block") and not Map.has_key?(params, "step")

    case {params["step"], section} do
      {_step, nil} when has_selection? and not overview? ->
        {:noreply,
         socket
         |> toast("Choose a valid seating block")
         |> restore_selection_path()}

      {_step, nil} when overview? ->
        socket |> select_level(params["level"], nil) |> enter_overview(params["category"], nil)

      {"preview", %{available: available} = section} when available > 0 ->
        socket
        |> select_level(params["level"], section)
        |> enter_overview(params["category"], section)

      {step, section} ->
        socket
        |> select_level(params["level"], section)
        |> enter_requested_step(step, section, has_selection?)
    end
  end

  defp select_level(%{assigns: %{arena?: false}} = socket, _requested, _section), do: socket

  defp select_level(socket, requested, section) do
    level = if section, do: section.level, else: requested

    level =
      Enum.find(socket.assigns.venue.levels, &(&1.id == level)) || hd(socket.assigns.venue.levels)

    if socket.assigns.level == level do
      socket
    else
      sections = Enum.filter(socket.assigns.venue.sections, &(&1.level == level.id))
      assign(socket, level: level, sections: sections, section: nil, category: nil)
    end
  end

  defp enter_overview(socket, category, preview) do
    blocks = Enum.filter(socket.assigns.sections, &(&1.category == category and &1.available > 0))
    category = if blocks != [], do: category
    section = preview || single_category_block(blocks)

    preview? = not is_nil(preview)
    focus = overview_focus(socket.assigns, section, category, preview?)

    {:noreply,
     socket
     |> assign(
       step: :overview,
       preview?: not is_nil(preview),
       section: section,
       category: category
     )
     |> sync(focus)}
  end

  defp overview_focus(
         %{step: :overview, section: section, category: category, preview?: preview?},
         section,
         category,
         preview?
       ),
       do: nil

  defp overview_focus(_assigns, _section, _category, true), do: "preview"
  defp overview_focus(_assigns, _section, nil, false), do: "room"
  defp overview_focus(_assigns, _section, _category, false), do: "category"

  defp single_category_block([section]), do: section
  defp single_category_block(_sections), do: nil

  defp enter_requested_step(socket, "review", %{} = section, true) do
    {:noreply, socket |> assign(section: section) |> change_step(:review)}
  end

  defp enter_requested_step(socket, "review", %{available: available} = section, false)
       when available > 0 do
    {:noreply,
     push_patch(socket, to: flow_path(socket, step: :seats, block: section.id), replace: true)}
  end

  defp enter_requested_step(socket, _step, %{available: available} = section, _has_selection?)
       when available > 0 do
    {:noreply, socket |> assign(section: section) |> change_step(:seats)}
  end

  defp enter_requested_step(socket, _step, _section, _has_selection?) do
    enter_overview(socket, nil, nil)
  end

  defp change_step(socket, step) do
    camera_focus = focus(socket.assigns.step, step)
    socket |> assign(step: step, preview?: false) |> sync(camera_focus)
  end

  defp restore_selection_path(socket) do
    push_patch(socket, to: current_view_path(socket), replace: true)
  end

  defp current_view_path(
         %{assigns: %{step: :overview, preview?: true, section: section}} = socket
       ) do
    flow_path(socket, step: :preview, block: section.id, category: socket.assigns.category)
  end

  defp current_view_path(%{assigns: %{step: :overview, category: category}} = socket) do
    flow_path(socket, category: category)
  end

  defp current_view_path(%{assigns: %{step: step, section: section}} = socket) do
    flow_path(socket, step: step, block: section.id)
  end

  defp focus(same, same), do: nil
  defp focus(_from, :seats), do: "section"
  defp focus(_from, :review), do: "selection"
  defp focus(_from, :overview), do: "room"

  # ---- events from the panel ----

  @impl true
  def handle_event("map_ready", _params, socket) do
    payload =
      socket.assigns
      |> map_venue()
      |> MockVenue.client_payload()
      |> Map.put(:state, state_payload(socket, "instant"))

    {:reply, payload, socket}
  end

  def handle_event("pick_category", %{"id" => id}, %{assigns: %{step: :overview}} = socket) do
    category = Enum.find(socket.assigns.categories, &(&1.id == id))

    cond do
      is_nil(category) ->
        {:noreply, socket}

      category_available(socket, id) == 0 ->
        {:noreply, toast(socket, "#{category.name} is sold out")}

      socket.assigns.category == id ->
        {:noreply, push_patch(socket, to: flow_path(socket, []))}

      true ->
        {:noreply, push_patch(socket, to: flow_path(socket, category: id))}
    end
  end

  def handle_event("select_block", %{"id" => id}, %{assigns: %{step: :overview}} = socket) do
    selected = socket.assigns.section

    case find_section(socket.assigns.sections, id) do
      nil ->
        {:noreply, socket}

      %{available: 0} = section ->
        {:noreply, toast(socket, "#{section.name} is sold out")}

      %{id: id} when id == selected.id ->
        {:noreply, open_section(socket, id)}

      section ->
        category = if socket.assigns.category, do: section.category, else: nil

        {:noreply,
         push_patch(socket,
           to: flow_path(socket, step: :preview, block: section.id, category: category)
         )}
    end
  end

  def handle_event("open_block", %{"id" => id}, %{assigns: %{step: :overview}} = socket) do
    case find_section(socket.assigns.sections, id) do
      %{available: available} = section when available > 0 ->
        {:noreply, open_section(socket, section.id)}

      %{} = section ->
        {:noreply, toast(socket, "#{section.name} is sold out")}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("go_overview", _params, socket) do
    {:noreply, push_patch(socket, to: flow_path(socket, []))}
  end

  def handle_event(
        "view_seats",
        _params,
        %{assigns: %{step: :overview, section: %{id: id}}} = socket
      ) do
    {:noreply, open_section(socket, id)}
  end

  def handle_event("toggle_seat", %{"key" => key}, %{assigns: %{step: :seats}} = socket) do
    seat = socket.assigns.venue.seats_by_key[key]
    {:noreply, socket |> toggle_seat(seat_on_level(seat, socket.assigns.level)) |> sync(nil)}
  end

  def handle_event("clear_selection", _params, %{assigns: %{step: step}} = socket)
      when step in [:overview, :seats] do
    {:noreply, socket |> assign_selection([]) |> sync(nil)}
  end

  def handle_event(
        "undo_seat",
        _params,
        %{assigns: %{step: :seats, last_added: %{key: key}}} = socket
      ) do
    {:noreply, socket |> assign_selection(List.delete(socket.assigns.selected, key)) |> sync(nil)}
  end

  def handle_event("remove_seat", %{"key" => key}, %{assigns: %{step: :seats}} = socket) do
    {:noreply, socket |> assign_selection(List.delete(socket.assigns.selected, key)) |> sync(nil)}
  end

  def handle_event("qty", %{"delta" => delta}, %{assigns: %{step: :seats}} = socket)
      when delta in ["-1", "1"] do
    qty = socket.assigns.qty + String.to_integer(delta)
    {:noreply, assign(socket, qty: qty |> max(1) |> min(@max_seats))}
  end

  def handle_event(
        "best_available",
        _params,
        %{assigns: %{step: :seats, section: %{} = section}} = socket
      ) do
    case best_available(
           socket.assigns.venue,
           section.id,
           socket.assigns.qty,
           socket.assigns.selected
         ) do
      nil ->
        {:noreply,
         toast(socket, "No #{socket.assigns.qty} seats together here. Try another block.")}

      keys ->
        {:noreply, add_best_available(socket, keys)}
    end
  end

  def handle_event(
        "review",
        _params,
        %{assigns: %{step: step, selected_seats: [first | _]}} = socket
      )
      when step in [:seats, :overview] do
    section = socket.assigns.section || find_section(socket.assigns.venue.sections, first.section)
    socket = start_demo_hold(socket)
    {:noreply, push_patch(socket, to: flow_path(socket, step: :review, block: section.id))}
  end

  def handle_event("checkout", _params, %{assigns: %{step: :review}} = socket) do
    {:noreply, toast(socket, "Prototype: checkout would start here")}
  end

  def handle_event("set_theme", %{"theme" => theme}, socket) do
    socket = assign(socket, theme: Themes.normalize(theme))
    {:noreply, push_patch(socket, to: current_view_path(socket), replace: true)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp open_section(socket, id) do
    push_patch(socket, to: flow_path(socket, step: :seats, block: id))
  end

  # ---- seat rules ----

  defp seat_on_level(seat, nil), do: seat
  defp seat_on_level(%{tier: level} = seat, %{id: level}), do: seat
  defp seat_on_level(_seat, _level), do: nil

  defp toggle_seat(socket, nil), do: socket

  defp toggle_seat(socket, seat) do
    selected = socket.assigns.selected

    cond do
      seat.sold ->
        toast(socket, "That seat is taken")

      seat.key in selected ->
        assign_selection(socket, List.delete(selected, seat.key))

      length(selected) >= @max_seats ->
        toast(socket, "Maximum #{@max_seats} seats per booking")

      true ->
        socket
        |> assign_selection(selected ++ [seat.key])
        |> assign(last_added: seat)
        |> activate_seat_block(seat.section)
    end
  end

  defp activate_seat_block(%{assigns: %{section: %{id: id}}} = socket, id), do: socket

  defp activate_seat_block(socket, id) do
    push_patch(socket, to: flow_path(socket, step: :seats, block: id), replace: true)
  end

  defp add_best_available(socket, keys) do
    selection = socket.assigns.selected ++ keys

    if length(selection) <= @max_seats do
      socket |> assign_selection(selection) |> sync("selection")
    else
      toast(socket, "Maximum #{@max_seats} seats per booking")
    end
  end

  defp start_demo_hold(socket) do
    now = System.system_time(:millisecond)

    if socket.assigns.hold_expires_at && socket.assigns.hold_expires_at > now do
      socket
    else
      assign(socket, hold_expires_at: now + @demo_hold_ms)
    end
  end

  # Adjacent free seats in one row, nearest the middle of the block and a little past halfway back.
  defp best_available(venue, section_id, n, selected) do
    rows =
      venue.seats
      |> Enum.filter(&(&1.section == section_id))
      |> Enum.chunk_by(& &1.row_key)

    middle = (length(rows) - 1) * 0.55
    centre_weight = if String.ends_with?(section_id, "C"), do: 8, else: 3

    rows
    |> Enum.with_index()
    |> Enum.flat_map(fn {row, ri} -> row_windows(row, ri, n, middle, centre_weight, selected) end)
    |> Enum.min_by(fn {score, _keys} -> score end, fn -> nil end)
    |> case do
      nil -> nil
      {_score, keys} -> keys
    end
  end

  defp row_windows(row, ri, n, middle, centre_weight, selected) do
    len = length(row)

    row
    |> Enum.chunk_every(n, 1, :discard)
    |> Enum.with_index()
    # Wheelchair spaces are booked deliberately, never auto-filled.
    |> Enum.reject(fn {window, _i} ->
      Enum.any?(window, &(&1.sold or &1.sym == "wheel" or &1.key in selected))
    end)
    |> Enum.map(fn {window, i} ->
      offset = abs(i + (n - 1) / 2 - (len - 1) / 2) / len
      {abs(ri - middle) + offset * centre_weight * (len / 6), Enum.map(window, & &1.key)}
    end)
  end

  # ---- helpers ----

  defp assign_selection(socket, keys) do
    seats_by_key = socket.assigns.venue.seats_by_key

    seats =
      keys
      |> Enum.map(&seats_by_key[&1])
      |> Enum.sort_by(&{&1.tier == "B", &1.tier, &1.radius, &1.num})

    subtotal = Enum.sum_by(seats, & &1.price)

    assign(socket,
      selected: keys,
      last_added: nil,
      hold_expires_at: if(keys == [], do: nil, else: socket.assigns.hold_expires_at),
      selected_seats: seats,
      across_levels?: socket.assigns.arena? and length(Enum.uniq_by(seats, & &1.tier)) > 1,
      subtotal: subtotal,
      fee: div(subtotal * @mock_fee_percent + 50, 100)
    )
  end

  defp sync(socket, focus) do
    push_event(socket, "seatmap:state", state_payload(socket, focus))
  end

  defp state_payload(socket, focus) do
    %{assigns: a} = socket

    %{
      step: a.step,
      preview: a.preview?,
      category: a.category,
      section: a.section && a.section.id,
      selected: a.selected,
      added_key: a.last_added && a.last_added.key,
      focus: focus,
      hold_expires_at: a.hold_expires_at,
      server_time: System.system_time(:millisecond)
    }
  end

  defp toast(socket, message), do: push_event(socket, "seatmap:toast", %{message: message})

  defp find_section(sections, id), do: Enum.find(sections, &(&1.id == id))

  defp map_venue(%{arena?: true, venue: venue, level: level}),
    do: ArenaVenue.level_payload(venue, level.id)

  defp map_venue(%{venue: venue}), do: venue

  defp visible_categories(assigns) do
    categories = MapSet.new(assigns.sections, & &1.category)
    Enum.filter(assigns.categories, &MapSet.member?(categories, &1.id))
  end

  defp category_available(socket, id) do
    socket.assigns.sections |> Enum.filter(&(&1.category == id)) |> Enum.sum_by(& &1.available)
  end

  defp flow_path(%Phoenix.LiveView.Socket{assigns: assigns}, opts), do: flow_path(assigns, opts)

  defp flow_path(%{theme: theme} = assigns, opts) do
    venue = if assigns.arena?, do: "arena"
    level = overview_level(assigns, opts)

    query =
      [
        venue: venue,
        level: level,
        theme: theme,
        block: opts[:block],
        step: opts[:step],
        category: opts[:category]
      ]
      |> Enum.reject(fn {k, v} -> is_nil(v) or (k == :theme and v == Themes.default()) end)

    if query == [], do: @base_path, else: @base_path <> "?" <> URI.encode_query(query)
  end

  defp venue_switch_path(true), do: @base_path
  defp venue_switch_path(false), do: @base_path <> "?venue=arena"

  defp overview_level(%{level: nil}, _opts), do: nil

  defp overview_level(assigns, opts) do
    level = opts[:level] || assigns.level.id
    if is_nil(opts[:block]) and level != "ground", do: level
  end

  defp back_path(%{step: :review, section: section} = assigns),
    do: flow_path(assigns, step: :seats, block: section.id)

  defp back_path(%{step: :seats, section: section} = assigns),
    do: flow_path(assigns, step: :preview, block: section.id)

  defp back_path(assigns), do: flow_path(assigns, [])

  defp money(amount), do: "R" <> Integer.to_string(amount)

  defp category(assigns, id), do: Enum.find(assigns.categories, &(&1.id == id))

  defp visible_sections(%{category: nil, sections: sections}),
    do: Enum.sort_by(sections, &{&1.from, &1.name})

  defp visible_sections(%{category: id, sections: sections}),
    do: sections |> Enum.filter(&(&1.category == id)) |> Enum.sort_by(&{&1.from, &1.name})

  defp step_index(:overview), do: 0
  defp step_index(:seats), do: 1
  defp step_index(:review), do: 2

  defp best_rows(%{best_rows: []}), do: nil
  defp best_rows(%{best_rows: rows}), do: "#{row_label(hd(rows))}–#{row_label(List.last(rows))}"

  defp row_label("B" <> row), do: row
  defp row_label("S" <> row), do: row

  defp seat_chip(seat) do
    prefix = if seat.tier == "B", do: "Bal. ", else: ""
    "#{prefix}Row #{seat.row_name} · #{seat.num} · #{money(seat.price)}"
  end

  # ---- render ----

  @impl true
  def render(assigns) do
    ~H"""
    <div class="sp" data-seat-theme={@theme}>
      <header class="sp-head">
        <.link
          :if={@step != :overview || @preview?}
          patch={back_path(assigns)}
          class="sp-back"
          aria-label="Back"
        >
          <.icon name="hero-chevron-left" class="size-5" />
        </.link>
        <div class="sp-titles">
          <div class="sp-event">Seat picker prototype · Sample venue</div>
          <nav class="sp-crumbs" aria-label="Steps">
            <.link :if={@step != :overview} patch={flow_path(assigns, [])}>Auditorium</.link>
            <span :if={@step == :overview} class="cur">Auditorium</span>
            <%= if @step != :overview do %>
              <span class="sep">›</span>
              <.link :if={@step == :review} patch={back_path(assigns)}>{@section.name}</.link>
              <span :if={@step == :seats} class="cur">{@section.name}</span>
            <% end %>
            <span :if={@step == :review} class="sep">›</span>
            <span :if={@step == :review} class="cur">Review</span>
          </nav>
        </div>
        <form id="sp-theme-form" phx-change="set_theme" class="sp-theme">
          <label for="sp-theme" class="sr-only">Seat map theme</label>
          <select id="sp-theme" name="theme">
            <option :for={t <- @themes} value={t.id} selected={t.id == @theme}>{t.name}</option>
          </select>
        </form>
        <div class="sp-steps" aria-hidden="true">
          <i :for={i <- 0..2} class={i <= step_index(@step) && "on"}></i>
        </div>
      </header>

      <div class="sp-venue-bar">
        <nav :if={@arena?} class="sp-levels" aria-label="Auditorium level">
          <.link
            :for={level <- @venue.levels}
            patch={flow_path(assigns, level: level.id)}
            aria-current={if level == @level, do: "location"}
          >
            {level.name}
          </.link>
        </nav>
        <.link href={venue_switch_path(@arena?)}>
          {if @arena?, do: "Cinema venue", else: "8,000-seat arena"}
        </.link>
      </div>

      <div class="sp-main">
        <div
          id={if @level, do: "seat-map-#{@level.id}", else: "seat-map"}
          class="sp-stage"
          phx-hook="SeatMap"
          phx-update="ignore"
        >
        </div>

        <aside class="sp-sheet" id="sp-sheet">
          <button
            type="button"
            class="sp-grab"
            aria-label="Expand or collapse panel"
            phx-click={JS.toggle_class("min", to: "#sp-sheet")}
          ></button>
          <div class="sp-body">
            <.overview_panel :if={@step == :overview} {assigns} />
            <.seats_panel :if={@step == :seats} {assigns} />
            <.review_panel :if={@step == :review} {assigns} />
          </div>
          <div class="sp-foot">
            <%= case @step do %>
              <% :overview -> %>
                <div :if={@selected != []} class="sp-total">
                  <span>{length(@selected)} seat{if length(@selected) != 1, do: "s"}</span>
                  <b>{money(@subtotal)}</b>
                </div>
                <button class="sp-btn" phx-click="view_seats" disabled={is_nil(@section)}>
                  {if @section, do: "View seats in #{@section.name} →", else: "Select a block"}
                </button>
                <button :if={@selected != []} class="sp-btn ghost" phx-click="review">Continue →</button>
              <% :seats -> %>
                <div class="sp-total">
                  <span>{length(@selected)} seat{if length(@selected) != 1, do: "s"}</span>
                  <b>{money(@subtotal)}</b>
                </div>
                <button class="sp-btn" phx-click="review" disabled={@selected == []}>Continue →</button>
              <% :review -> %>
                <div class="sp-total"><span>Total</span><b>{money(@subtotal + @fee)}</b></div>
                <button class="sp-btn" phx-click="checkout">Checkout</button>
                <.link patch={back_path(assigns)} class="sp-btn ghost">Change seats</.link>
            <% end %>
          </div>
        </aside>
      </div>
    </div>
    """
  end

  defp overview_panel(assigns) do
    ~H"""
    <h2 id="sp-step-heading" tabindex="-1">Choose your seats</h2>
    <p class="sp-sub">
      {if @arena?,
        do: "8,000 seats across 3 levels",
        else: "#{@total_seats} seats · prices per person"}
    </p>
    <.selection_summary :if={@selected != []} {assigns} />
    <div class="sp-cats">
      <button
        :for={c <- visible_categories(assigns)}
        class={["sp-cat", @category == c.id && "on"]}
        style={"--c: var(--c-#{c.id})"}
        phx-click="pick_category"
        phx-value-id={c.id}
      >
        <span class="sw"></span>
        <span><b>{c.name}</b><small>{c.desc}</small></span>
        <span class="p"><span class="from">from</span>{money(c.from)}</span>
      </button>
    </div>
    <div :if={@section} class="sp-card" style={"--c: var(--c-#{@section.category})"}>
      <div class="row">
        <b>{@section.name}</b><b><span class="from">from</span>{money(@section.from)}</b>
      </div>
      <div class="row sp-sub">
        <span>
          {category(assigns, @section.category).name}<span :if={best_rows(@section)}> · rows {best_rows(
            @section
          )} {money(@section.to)}</span>
        </span>
        <span>{@section.available} of {@section.total} left</span>
      </div>
    </div>
    <h3>{if @category, do: "#{category(assigns, @category).name} blocks", else: "All blocks"}</h3>
    <div class="sp-blocks">
      <button
        :for={s <- visible_sections(assigns)}
        class={["sp-blk", @section && @section.id == s.id && "on"]}
        style={"--c: var(--c-#{s.category})"}
        phx-click="select_block"
        phx-value-id={s.id}
        disabled={s.available == 0}
      >
        <span class="sw"></span>
        <span>
          <b>{s.name}</b>
          <small>
            {category(assigns, s.category).name} · {if s.available > 0,
              do: "#{s.available} left",
              else: "Sold out"}
          </small>
        </span>
        <span class="p">
          <span class="from">from</span>{money(s.from)}<small :if={s.to > s.from}>to {money(s.to)}</small>
        </span>
      </button>
    </div>
    """
  end

  defp seats_panel(assigns) do
    ~H"""
    <h2 id="sp-step-heading" tabindex="-1">{@section.name}</h2>
    <p class="sp-sub">
      {category(assigns, @section.category).name} · from {money(@section.from)}<span :if={
        best_rows(@section)
      }> · rows {best_rows(@section)} (best view) {money(@section.to)}</span>
      · {@section.available} left
    </p>
    <div class="sp-best">
      <div class="sp-qty">
        <button phx-click="qty" phx-value-delta="-1" aria-label="Fewer">−</button>
        <span>{@qty}</span>
        <button phx-click="qty" phx-value-delta="1" aria-label="More">+</button>
      </div>
      <button class="sp-btn ghost" phx-click="best_available">★ Best {@qty} together</button>
    </div>
    <details class="sp-seat-list">
      <summary>Choose individual seats</summary>
      <details :for={{row, seats} <- seat_rows(@venue.seats, @section.id)}>
        <summary>Row {row}</summary>
        <div class="sp-row-options">
          <button
            :for={seat <- seats}
            type="button"
            phx-click="toggle_seat"
            phx-value-key={seat.key}
            aria-pressed={to_string(seat.key in @selected)}
            disabled={seat.sold}
          >
            {seat.num} · {money(seat.price)}{if seat.wheel, do: " · Wheelchair"}{if seat.sold,
              do: " · Taken"}
          </button>
        </div>
      </details>
    </details>
    <.selection_summary {assigns} />
    <div class="sp-legend" style={"--c: var(--c-#{@section.category})"}>
      <span><i class="dot avail"></i>Available</span>
      <span><i class="dot yours"></i>Yours</span>
      <span><i class="dot taken"></i>Taken</span>
      <span><i class="dot wheel"></i>Wheelchair</span>
    </div>
    """
  end

  defp selection_summary(assigns) do
    ~H"""
    <div :if={@step == :seats && @last_added} class="sp-added">
      <span role="status">Added {@last_added.label} · {money(@last_added.price)}</span>
      <button type="button" class="sp-clear sp-undo" phx-click="undo_seat">Undo</button>
    </div>
    <p :if={@across_levels?} class="sp-sub">Your seats are on different levels.</p>
    <div class="sp-chips">
      <button
        :for={seat <- @selected_seats}
        class="sp-chip"
        phx-click="remove_seat"
        phx-value-key={seat.key}
        aria-label={"Remove #{seat.label}"}
      >
        {Map.get(seat, :level_name) && "#{seat.level_name} · "}{seat.section_name} · {seat_chip(seat)}
        <em>✕</em>
      </button>
    </div>
    <button
      type="button"
      class="sp-clear"
      phx-click="clear_selection"
      disabled={@selected == []}
    >
      Clear all seats
    </button>
    """
  end

  defp seat_rows(seats, section_id) do
    seats
    |> Enum.filter(&(&1.section == section_id))
    |> Enum.chunk_by(& &1.row_key)
    |> Enum.map(fn [first | _] = row -> {first.row_name, row} end)
  end

  defp review_panel(assigns) do
    groups = assigns.selected_seats |> Enum.group_by(& &1.section_name) |> Enum.sort()
    assigns = assign(assigns, :groups, groups)

    ~H"""
    <h2 id="sp-step-heading" tabindex="-1">Review your seats</h2>
    <p :if={@across_levels?} class="sp-sub">Your seats are on different levels.</p>
    <p :if={length(@groups) > 1 && !@across_levels?} class="sp-sub">
      Your seats are in different blocks.
    </p>
    <p :if={@hold_expires_at} class="sp-hold">
      Simulated hold <strong id="sp-hold-remaining" role="timer" phx-update="ignore">15:00</strong>
    </p>
    <div class="sp-lines">
      <section :for={{block, seats} <- @groups} aria-label={block}>
        <h3>
          {block} · {Map.get(hd(seats), :level_name) || category(assigns, hd(seats).category).name}
        </h3>
        <p
          :if={@arena? && hd(seats).tier == "ground"}
          class="sp-sub"
        >
          {category(assigns, hd(seats).category).name}
        </p>
        <div :for={seat <- seats}>
          <span>{seat.label}</span><span>{money(seat.price)}</span>
        </div>
      </section>
      <div><span>Sample booking fee</span><span>{money(@fee)}</span></div>
    </div>
    <p class="sp-sub" style="margin-top:12px">Prototype: no seats are actually held.</p>
    """
  end
end
