// SeatMap hook: draws the auditorium, owns the camera and gestures, and reports
// taps to the LiveView. The server owns the flow and the selection and sends it
// back as "seatmap:state"; this hook only renders that state.
//
// Every colour comes from CSS variables on [data-seat-theme], so a theme switch
// is a pure CSS change and never re-renders seats.

const NS = "http://www.w3.org/2000/svg"
const SAFE_PX = 24 // seats must be at least this big on screen before they can be tapped
const reduceMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches
const f1 = n => n.toFixed(1)
const rad = d => (d * Math.PI) / 180
const deg = r => (r * 180) / Math.PI
const money = n => "R" + n.toLocaleString("en-ZA")
const ease = t => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2)

function el(tag, attrs = {}, parent) {
  const e = document.createElementNS(NS, tag)
  for (const k in attrs) e.setAttribute(k, attrs[k])
  if (parent) parent.appendChild(e)
  return e
}

const P = (r, phi) => [r * Math.sin(phi), r * Math.cos(phi)]

function arcPath(r0, r1, p0, p1, n = 40) {
  const a = []
  for (let i = 0; i <= n; i++) a.push(P(r1, p0 + ((p1 - p0) * i) / n))
  for (let i = n; i >= 0; i--) a.push(P(r0, p0 + ((p1 - p0) * i) / n))
  return "M" + a.map(q => f1(q[0]) + "," + f1(q[1])).join("L") + "Z"
}

function arcLine(r, p0, p1, n = 40) {
  const a = []
  for (let i = 0; i <= n; i++) a.push(P(r, p0 + ((p1 - p0) * i) / n))
  return "M" + a.map(q => f1(q[0]) + "," + f1(q[1])).join("L")
}

const DEFS = `
<g id="sp-chair">
  <rect x="-14" y="-9" width="28" height="22" rx="7" fill="#000" opacity=".35" transform="translate(1.5 2)"/>
  <rect x="-12" y="-9" width="24" height="15" rx="5"/>
  <rect x="-12" y="-9" width="24" height="5" rx="2.5" fill="#fff" opacity=".18"/>
  <rect x="-13" y="4" width="26" height="9" rx="4"/>
  <rect x="-13" y="4" width="26" height="9" rx="4" fill="#000" opacity=".32"/>
  <rect x="-16" y="-8" width="4.5" height="19" rx="2.2" style="fill:var(--arm)"/>
  <rect x="11.5" y="-8" width="4.5" height="19" rx="2.2" style="fill:var(--arm)"/>
</g>
<g id="sp-recliner">
  <rect x="-21" y="-17" width="42" height="36" rx="10" fill="#000" opacity=".35" transform="translate(2 2.5)"/>
  <rect x="-15" y="-19" width="30" height="8" rx="4"/>
  <rect x="-15" y="-19" width="30" height="8" rx="4" fill="#000" opacity=".2"/>
  <rect x="-15" y="-11" width="30" height="20" rx="7"/>
  <rect x="-15" y="-11" width="30" height="6" rx="3" fill="#fff" opacity=".2"/>
  <rect x="-17" y="7" width="34" height="12" rx="5"/>
  <rect x="-17" y="7" width="34" height="12" rx="5" fill="#000" opacity=".35"/>
  <rect x="-22" y="-10" width="6" height="27" rx="3" style="fill:var(--arm)"/>
  <rect x="16" y="-10" width="6" height="27" rx="3" style="fill:var(--arm)"/>
</g>
<g id="sp-wheel">
  <rect x="-20" y="-18" width="40" height="36" rx="8" stroke="currentColor" stroke-width="3" stroke-dasharray="5 4" fill-opacity=".18"/>
  <g fill="none" style="stroke:var(--wheel-icon)" stroke-width="2.6" stroke-linecap="round" transform="translate(-1 1)">
    <circle cx="-1" cy="-9" r="2.4" style="fill:var(--wheel-icon)" stroke="none"/><path d="M-1 -5v7h7l3 6"/><path d="M-5 -2a7 7 0 1 0 9 9"/>
  </g>
</g>
<pattern id="sp-carpet" width="24" height="24" patternUnits="userSpaceOnUse">
  <rect width="24" height="24" style="fill:var(--carpet-a)"/>
  <circle cx="6" cy="6" r="1.4" style="fill:var(--carpet-b)"/><circle cx="18" cy="18" r="1.4" style="fill:var(--carpet-b)"/>
  <path d="M0 12h24M12 0v24" style="stroke:var(--carpet-line)" stroke-width="1"/>
</pattern>
<linearGradient id="sp-screen" x1="0" x2="0" y1="0" y2="1"><stop offset="0" style="stop-color:var(--screen-a)"/><stop offset="1" style="stop-color:var(--screen-b)"/></linearGradient>
<radialGradient id="sp-glow" cx=".5" cy="0" r="1"><stop offset="0" style="stop-color:var(--screen-b);stop-opacity:.45"/><stop offset="1" style="stop-color:var(--screen-b);stop-opacity:0"/></radialGradient>
<linearGradient id="sp-beam" x1="0" x2="0" y1="1" y2="0"><stop offset="0" style="stop-color:var(--screen-a);stop-opacity:var(--beam)"/><stop offset="1" style="stop-color:var(--screen-a);stop-opacity:.02"/></linearGradient>
<linearGradient id="sp-curtain" x1="0" x2="1"><stop offset="0" style="stop-color:var(--curtain-b)"/><stop offset=".25" style="stop-color:var(--curtain-a)"/><stop offset=".5" style="stop-color:var(--curtain-b)"/><stop offset=".75" style="stop-color:var(--curtain-a)"/><stop offset="1" style="stop-color:var(--curtain-b)"/></linearGradient>
<linearGradient id="sp-rail" x1="0" x2="0" y1="0" y2="1"><stop offset="0" style="stop-color:var(--rail-a)"/><stop offset="1" style="stop-color:var(--rail-b)"/></linearGradient>
<radialGradient id="sp-sconce"><stop offset="0" style="stop-color:var(--sconce);stop-opacity:.9"/><stop offset=".3" style="stop-color:var(--sconce);stop-opacity:.35"/><stop offset="1" style="stop-color:var(--sconce);stop-opacity:0"/></radialGradient>
<filter id="sp-blur" x="-20%" y="-50%" width="140%" height="200%"><feGaussianBlur stdDeviation="10"/></filter>`

export const SeatMap = {
  mounted() {
    this.cam = {cx: 0, cy: 0, s: 1}
    this.W = 1
    this.H = 1
    this.state = {step: "overview", selected: []}
    this.active = true
    this.gestureListeners = new AbortController()
    this.buildShell()
    this.pushEvent("map_ready", {}, reply => {
      if (!this.active) return
      this.load(reply)
      this.applyState(reply.state)
    })
    this.handleEvent("seatmap:state", s => this.applyState(s))
    this.handleEvent("seatmap:toast", ({message}) => this.toast(message))
  },

  destroyed() {
    this.active = false
    clearTimeout(this.toastTimer)
    clearInterval(this.holdTimer)
    this.gestureListeners.abort()
    cancelAnimationFrame(this.anim)
    cancelAnimationFrame(this.pendingPaint)
    if (this.resizeObserver) this.resizeObserver.disconnect()
  },

  // ---------- DOM shell ----------
  buildShell() {
    this.el.innerHTML = `
      <svg class="sp-map" preserveAspectRatio="xMidYMid meet" role="img" aria-label="Auditorium seating plan"><defs>${DEFS}</defs><g class="sp-world"></g></svg>
      <button class="sp-mini" type="button">
        <span class="sp-mini-map" aria-hidden="true"></span>
        <span>Full auditorium</span>
      </button>
      <div class="sp-zoom">
        <button type="button" data-zoom="in" aria-label="Zoom in">+</button>
        <button type="button" data-zoom="out" aria-label="Zoom out">−</button>
        <button type="button" data-zoom="fit" aria-label="Fit to screen">⤢</button>
      </div>
      <div class="sp-hint off" aria-live="polite"></div>
      <div class="sp-toast" role="status"></div>`
    this.svg = this.el.querySelector(".sp-map")
    this.world = this.el.querySelector(".sp-world")
    this.mini = this.el.querySelector(".sp-mini")
    this.el.querySelectorAll("[data-zoom]").forEach(b => (b.onclick = () => this.zoomButton(b.dataset.zoom)))
    this.mini.onclick = () => this.pushEvent("go_overview", {})
    this.bindGestures()
  },

  // ---------- data ----------
  load(data) {
    this.geo = data.geometry
    if (this.geo.arena) this.svg.setAttribute("aria-label", `${this.geo.level_name} seating plan`)
    this.sections = {}
    data.sections.forEach(s => (this.sections[s.id] = {...s, seats: [], rows: {}}))
    this.seats = new Map()
    data.seats.forEach(([key, sec, rowKey, rowLabel, radius, phi, sym, price, sold, label]) => {
      const [x, y] = P(radius, phi)
      const s = {key, sec: this.sections[sec], rowKey, rowLabel, radius, phi, sym, price, sold: sold === 1, label, x, y}
      s.sec.seats.push(s)
      ;(s.sec.rows[rowKey] = s.sec.rows[rowKey] || []).push(s)
      this.seats.set(key, s)
    })
    this.sectionList = Object.values(this.sections)
    if (this.geo.arena) this.drawArenaRoom()
    else this.drawRoom()
    this.drawSections()
    this.pillOrder = this.orderPills()
    this.drawSeats()
    this.measure()
    this.minS = this.geo.seat_width / 70
    this.maxS = this.fitS(this.room, 1.6)
    this.resizeObserver = new ResizeObserver(() => {
      this.measure()
      this.maxS = this.fitS(this.room, 1.6)
      this.clamp()
      this.apply()
    })
    this.resizeObserver.observe(this.el)
  },

  // ---------- drawing ----------
  drawArenaRoom() {
    const room = el("g", {}, this.world)
    const radius = this.geo.back_r + 70
    const edge = radius * Math.sin(1.02)
    el("path", {d: arcPath(1980, radius, -1.02, 1.02), style: "fill:var(--shell);stroke:var(--wall)", "stroke-width": 8}, room)
    el("rect", {x: -680, y: 820, width: 1360, height: 250, rx: 24, style: "fill:var(--stage);stroke:var(--wall)", "stroke-width": 8}, room)
    el("text", {x: 0, y: 975, "text-anchor": "middle", "font-size": 76, style: "fill:var(--sp-text)", "letter-spacing": 18}, room).textContent = "STAGE"
    this.room = {x: -edge - 32, y: 780, w: 2 * edge + 64, h: radius - 730}
    this.bounds = this.room
  },

  drawRoom() {
    const g = this.geo
    const room = el("g", {}, this.world)
    const STALL = g.stall_phi
    const BALC = g.balcony_phi
    el("path", {d: arcPath(160, g.back_r + 40, -BALC - rad(6), BALC + rad(6)), style: "fill:var(--shell);stroke:var(--wall)", "stroke-width": 6}, room)
    el("path", {d: arcPath(230, g.stall_back, -STALL - rad(4), STALL + rad(4)), fill: "url(#sp-carpet)"}, room)
    el("path", {d: arcPath(g.rail_r + 10, g.back_r + 20, -BALC - rad(3), BALC + rad(3)), fill: "url(#sp-carpet)"}, room)
    el("path", {d: arcPath(g.rail_r + 10, g.rail_r + 70, -BALC - rad(3), BALC + rad(3)), fill: "#000", opacity: 0.3}, room)
    el("path", {d: arcPath(g.cross_r - 16, g.cross_r + 16, -STALL - rad(4), STALL + rad(4)), style: "fill:var(--aisle)"}, room)

    // aisle stairs with LED step lights
    const half = g.aisle / 2 - 4
    ;[-g.aisle_angle, g.aisle_angle].forEach(a => {
      const segs = [[300, g.cross_r - 16, 36], [g.cross_r + 16, g.stall_back - 10, 58], [g.balc0 - 18, g.back_r, 36]]
      segs.forEach(([r0, r1, stepH]) => {
        const p0 = P(r0, a), p1 = P(r1, a), nx = Math.cos(a), ny = -Math.sin(a)
        el("path", {
          d: `M${f1(p0[0] - nx * half)},${f1(p0[1] - ny * half)}L${f1(p1[0] - nx * half)},${f1(p1[1] - ny * half)}L${f1(p1[0] + nx * half)},${f1(p1[1] + ny * half)}L${f1(p0[0] + nx * half)},${f1(p0[1] + ny * half)}Z`,
          style: "fill:var(--aisle)"
        }, room)
        for (let r = r0 + stepH / 2; r < r1; r += stepH) {
          const c = P(r, a)
          el("line", {x1: f1(c[0] - nx * half), y1: f1(c[1] - ny * half), x2: f1(c[0] + nx * half), y2: f1(c[1] + ny * half), style: "stroke:var(--step-line)", "stroke-width": 2}, room)
          el("circle", {cx: f1(c[0] - nx * (half - 3)), cy: f1(c[1] - ny * (half - 3)), r: 2.2, style: "fill:var(--led)"}, room)
          el("circle", {cx: f1(c[0] + nx * (half - 3)), cy: f1(c[1] + ny * (half - 3)), r: 2.2, style: "fill:var(--led)"}, room)
        }
      })
    })

    // side walls with sconces
    ;[-1, 1].forEach(k => {
      ;[[STALL + rad(4), 230, g.stall_back], [BALC + rad(3), g.rail_r + 10, g.back_r + 20]].forEach(([a, r0, r1]) => {
        const p0 = P(r0, k * a), p1 = P(r1, k * a)
        el("line", {x1: p0[0], y1: p0[1], x2: p1[0], y2: p1[1], style: "stroke:var(--wall)", "stroke-width": 14, "stroke-linecap": "round"}, room)
        for (let r = r0 + 80; r < r1 - 40; r += 170) {
          const c = P(r, k * a)
          el("circle", {cx: c[0], cy: c[1], r: 42, fill: "url(#sp-sconce)"}, room)
          el("circle", {cx: c[0], cy: c[1], r: 4, style: "fill:var(--sconce)"}, room)
        }
      })
    })

    // exit signs
    const exit = (r, a, rot) => {
      const c = P(r, a)
      const e = el("g", {transform: `translate(${f1(c[0])} ${f1(c[1])}) rotate(${rot})`}, room)
      el("rect", {x: -26, y: -10, width: 52, height: 20, rx: 4, fill: "#0f7a3d"}, e)
      el("text", {x: 0, y: 1, "text-anchor": "middle", "dominant-baseline": "central", "font-size": 12, "font-weight": 800, fill: "#d8ffe6", "letter-spacing": 1.5}, e).textContent = "EXIT"
    }
    ;[-1, 1].forEach(k => {
      exit(250, k * (STALL + rad(9)), -k * deg(STALL))
      exit(g.cross_r, k * (STALL + rad(7)), 0)
    })

    // balcony rail
    el("path", {d: arcLine(g.rail_r, -BALC - rad(3), BALC + rad(3)), stroke: "#000", opacity: 0.45, "stroke-width": 16, fill: "none", transform: "translate(0 5)"}, room)
    el("path", {d: arcLine(g.rail_r, -BALC - rad(3), BALC + rad(3)), stroke: "url(#sp-rail)", "stroke-width": 9, fill: "none", "stroke-linecap": "round"}, room)

    // stage, curtains, screen
    el("path", {d: "M-560,40 Q0,0 560,40 L600,150 Q0,110 -600,150Z", style: "fill:var(--stage)"}, room)
    el("ellipse", {cx: 0, cy: 120, rx: 560, ry: 150, fill: "url(#sp-glow)"}, room)
    el("rect", {x: -610, y: -40, width: 70, height: 150, rx: 10, fill: "url(#sp-curtain)"}, room)
    el("rect", {x: 540, y: -40, width: 70, height: 150, rx: 10, fill: "url(#sp-curtain)"}, room)
    el("path", {d: "M-520,70 Q0,30 520,70", style: "stroke:var(--screen-b)", "stroke-width": 30, fill: "none", filter: "url(#sp-blur)", opacity: 0.8}, room)
    el("path", {d: "M-520,70 Q0,30 520,70", stroke: "url(#sp-screen)", "stroke-width": 12, fill: "none", "stroke-linecap": "round"}, room)
    el("text", {x: 0, y: -4, "text-anchor": "middle", "font-size": 26, "font-weight": 800, style: "fill:var(--screen-label)", "letter-spacing": 14}, room).textContent = "SCREEN"

    // projection booth
    const pb = P(g.back_r + 28, 0)
    this.booth = pb
    el("rect", {x: pb[0] - 60, y: pb[1] - 16, width: 120, height: 34, rx: 6, style: "fill:var(--stage);stroke:var(--wall)"}, room)
    el("circle", {cx: pb[0], cy: pb[1] - 14, r: 6, style: "fill:var(--screen-a)"}, room)

    const edge = P(g.back_r + 40, BALC + rad(6))[0]
    this.room = {x: -edge - 20, y: -60, w: 2 * edge + 40, h: g.back_r + 120}
    this.bounds = this.room
  },

  drawSections() {
    const g = this.geo
    const secG = el("g", {}, this.world)
    this.sectionList.forEach(sec => {
      const wide = sec.category === "recl"
      const sw = wide ? g.recliner_width : g.seat_width
      const rh = wide ? 27 : 17
      const left = [], right = []
      Object.values(sec.rows).forEach(rs => {
        const a = rs[0], b = rs[rs.length - 1], pa = (sw * 0.62) / a.radius
        left.push(P(a.radius - rh, a.phi - pa), P(a.radius + rh, a.phi - pa))
        right.push(P(b.radius - rh, b.phi + pa), P(b.radius + rh, b.phi + pa))
      })
      const pts = left.concat(right.reverse())
      sec.d = "M" + pts.map(q => f1(q[0]) + "," + f1(q[1])).join("L") + "Z"
      sec.el = el("path", {d: sec.d, class: "sp-sec", style: `--c:var(--c-${sec.category})`, "data-sec": sec.id}, secG)
      const xs = pts.map(p => p[0]), ys = pts.map(p => p[1])
      sec.bbox = {x: Math.min(...xs), y: Math.min(...ys), w: Math.max(...xs) - Math.min(...xs), h: Math.max(...ys) - Math.min(...ys)}
      const n = sec.seats.length
      sec.center = sec.seats.reduce((acc, s) => [acc[0] + s.x / n, acc[1] + s.y / n], [0, 0])
    })

    // row letters at both ends of every row
    const rl = el("g", {}, this.world)
    const ends = new Map()
    this.sectionList.forEach(sec =>
      Object.values(sec.rows).forEach(rs => {
        const e = ends.get(rs[0].rowKey) || {label: rs[0].rowLabel, radius: rs[0].radius, min: Infinity, max: -Infinity, w: sec.category === "recl" ? g.recliner_width : g.seat_width}
        e.min = Math.min(e.min, rs[0].phi)
        e.max = Math.max(e.max, rs[rs.length - 1].phi)
        ends.set(rs[0].rowKey, e)
      })
    )
    ends.forEach(e => {
      const pad = (e.w * 0.9) / e.radius
      ;[e.min - pad, e.max + pad].forEach(phi => {
        const c = P(e.radius, phi)
        el("text", {x: f1(c[0]), y: f1(c[1]), class: "sp-rowlbl", transform: `rotate(${f1(-deg(phi))} ${f1(c[0])} ${f1(c[1])})`}, rl).textContent = e.label
      })
    })
  },

  drawSeats() {
    this.secSeatGroups = {}
    this.sectionList.forEach(sec => {
      const gs = el("g", {class: "sp-seats", "data-sec": sec.id, style: `--c:var(--c-${sec.category})`}, this.world)
      this.secSeatGroups[sec.id] = gs
      sec.seats.forEach(s => {
        const u = el("use", {
          href: "#sp-" + s.sym,
          transform: `translate(${f1(s.x)} ${f1(s.y)}) rotate(${f1(-deg(s.phi))})`,
          class: "sp-seat" + (s.sold ? " sold" : ""),
          "data-key": s.key,
          "aria-label": `${s.label}, ${money(s.price)}${s.sold ? " (taken)" : ""}`
        }, gs)
        el("title", {}, u).textContent = `${s.label} · ${money(s.price)}${s.sold ? " · taken" : ""}`
        s.el = u
      })
    })
    // projector beam over everything, non interactive
    if (this.booth) {
      const pb = this.booth
      el("path", {d: `M${pb[0] - 8},${pb[1] - 14}L520,70Q0,30 -520,70Z`, fill: "url(#sp-beam)", "pointer-events": "none"}, this.world)
    }
    this.badges = el("g", {"pointer-events": "none"}, this.world)
    this.drawPills()
  },

  // Block labels are sized in screen pixels and counter-scaled by the camera.
  drawPills() {
    const gl = el("g", {}, this.world)
    this.sectionList.forEach(sec => {
      const p = el("g", {class: "sp-pill", "data-sec": sec.id, style: `--c:var(--c-${sec.category})`}, gl)
      const full = el("g", {}, p), comp = el("g", {}, p)
      const fb = el("rect", {class: "bg", rx: 9}, full)
      const t1 = el("text", {class: "nm", "font-size": 12.5, "text-anchor": "middle", y: -8}, full)
      t1.textContent = sec.name
      const t2 = el("text", {"font-size": 12.5, "text-anchor": "middle", y: 8}, full)
      el("tspan", {class: "fr", "font-size": 10.5}, t2).textContent = "from "
      el("tspan", {}, t2).textContent = money(sec.from)
      const cb = el("rect", {class: "bg", rx: 9}, comp)
      const t3 = el("text", {"font-size": 11.5, "text-anchor": "middle", y: 0}, comp)
      el("tspan", {class: "nm"}, t3).textContent = sec.short + " "
      el("tspan", {}, t3).textContent = money(sec.from)
      sec.pill = {g: p, full, comp, fb, cb, t1, t2, t3, size: null}
    })
  },

  measurePill(pl) {
    const w1 = Math.max(pl.t1.getComputedTextLength(), pl.t2.getComputedTextLength()) + 20
    const w2 = pl.t3.getComputedTextLength() + 16
    if (!w1 || w1 <= 20) return false
    Object.entries({x: -w1 / 2, y: -19, width: w1, height: 38}).forEach(([k, v]) => pl.fb.setAttribute(k, v))
    Object.entries({x: -w2 / 2, y: -11, width: w2, height: 22}).forEach(([k, v]) => pl.cb.setAttribute(k, v))
    pl.size = {full: [w1, 38], comp: [w2, 22]}
    return true
  },

  // Prefer one label per seat type, then fill remaining space with the largest blocks.
  orderPills() {
    const area = sec => sec.bbox.w * sec.bbox.h
    const lead = new Set()
    const categories = new Set(this.sectionList.map(sec => sec.category))
    for (const category of categories) {
      const blocks = this.sectionList.filter(sec => sec.category === category)
      blocks.sort((a, b) => (b.id[1] === "C") - (a.id[1] === "C") || area(b) - area(a))
      lead.add(blocks[0])
    }
    return this.sectionList.slice().sort((a, b) =>
      lead.has(b) - lead.has(a) || (lead.has(a) ? b.from - a.from : 0) || area(b) - area(a)
    )
  },

  // Work in screen pixels so label size and overlap remain stable when zooming.
  layoutPills() {
    if (!this.pillOrder) return
    const st = this.state
    const show = st.step === "overview" || this.seatPx() < 18
    const placed = []
    const current = this.sections[st.section]
    const ordered = current ? [current, ...this.pillOrder.filter(sec => sec !== current)] : this.pillOrder
    ordered
      .forEach(sec => {
        const pl = sec.pill
        if (!pl.size && !this.measurePill(pl)) return
        const mode = sec.bbox.w / this.cam.s > pl.size.full[0] + 16 ? "full" : "comp"
        const [w, h] = pl.size[mode]
        const sx = (sec.center[0] - this.cam.cx) / this.cam.s, sy = (sec.center[1] - this.cam.cy) / this.cam.s
        const r = {x: sx - w / 2 - 3, y: sy - h / 2 - 3, w: w + 6, h: h + 6}
        const hit = placed.some(q => r.x < q.x + q.w && q.x < r.x + r.w && r.y < q.y + q.h && q.y < r.y + r.h)
        const vis = show && !hit && (st.step === "overview" || sec.id !== st.section)
        pl.g.classList.toggle("off", !vis)
        if (!vis) return
        placed.push(r)
        pl.full.style.display = mode === "full" ? "" : "none"
        pl.comp.style.display = mode === "comp" ? "" : "none"
        pl.g.setAttribute("transform", `translate(${f1(sec.center[0])} ${f1(sec.center[1])}) scale(${this.cam.s})`)
        pl.g.classList.toggle("pick", st.section === sec.id)
        pl.g.classList.toggle("dim", st.step === "overview" && !!st.category && sec.category !== st.category)
      })
  },

  // ---------- state from the server ----------
  applyState(s) {
    if (!s) return
    const stepChanged = this.state.step !== s.step
    const blockChanged = this.state.section !== s.section
    this.state = s
    this.updateHoldTimer(s)
    if (stepChanged) document.getElementById("sp-step-heading")?.focus({preventScroll: true})
    if (!this.sectionList) return
    this.paint()
    const showOverview = s.step !== "overview" || Boolean(s.section || s.category)
    this.mini.classList.toggle("on", showOverview)
    if (showOverview) this.buildMini()
    const sec = this.sections[s.section]
    const instant = s.focus === "instant"
    const dur = ms => (instant ? 0 : ms)
    const initialOverview = s.preview ? "preview" : s.category ? "category" : "room"
    const target = instant ? {overview: initialOverview, seats: "section", review: "selection"}[s.step] : s.focus
    switch (target) {
      case "room": this.flyToBox(this.room, 1.02, dur(800)); break
      case "section": if (sec) this.flyToBox(sec.bbox, 1.06, dur(900)); break
      case "selection": if (s.selected.length) this.focusSelected(dur(600)); else if (sec) this.flyToBox(sec.bbox, 1.06, dur(600)); break
      case "category": this.focusCategory(s.category, dur(700)); break
      case "preview": if (sec) this.flyToBox(sec.bbox, 3.2, dur(500)); break
    }
    if (!stepChanged && blockChanged && s.step === "seats" && s.added_key) {
      this.keepSeatVisible(this.seats.get(s.added_key))
    }
    this.updateHint()
  },

  updateHoldTimer(state) {
    clearInterval(this.holdTimer)
    const display = document.getElementById("sp-hold-remaining")
    if (state.step !== "review" || !state.hold_expires_at || !display) return

    const end = performance.now() + state.hold_expires_at - state.server_time
    const render = () => {
      const remaining = Math.max(0, Math.ceil((end - performance.now()) / 1000))
      if (remaining === 0) {
        display.textContent = "expired"
        clearInterval(this.holdTimer)
        return
      }
      display.textContent = `${Math.floor(remaining / 60)}:${String(remaining % 60).padStart(2, "0")}`
    }
    this.holdTimer = setInterval(render, 250)
    render()
  },

  keepSeatVisible(seat) {
    if (!seat) return
    const bounds = seat.el.getBoundingClientRect()
    const map = this.svg.getBoundingClientRect()
    if (bounds.left < map.left || bounds.right > map.right ||
        bounds.top < map.top || bounds.bottom > map.bottom) {
      this.flyTo(seat.x, seat.y, this.cam.s, 280)
    }
  },

  paint() {
    const st = this.state
    const selected = new Set(st.selected)
    this.sectionList.forEach(sec => {
      sec.el.classList.toggle("hl", !!st.category && sec.category === st.category)
      sec.el.classList.toggle("pick", st.section === sec.id)
      sec.el.style.display = st.step === "overview" || (st.step === "seats" && sec.id === st.section) ? "" : "none"
      sec.el.style.pointerEvents = st.step === "overview" ? "" : "none"
      const dim = st.step === "overview" && !!st.category && sec.category !== st.category
      this.secSeatGroups[sec.id].classList.toggle("dim", dim)
    })
    this.seats.forEach(s => s.el.classList.toggle("on", selected.has(s.key)))
    this.badges.innerHTML = ""
    st.selected.forEach(key => {
      const s = this.seats.get(key)
      if (!s) return
      const b = el("g", {transform: `translate(${f1(s.x)} ${f1(s.y)})`}, this.badges)
      el("circle", {r: 8, cy: -1, class: "sp-badge"}, b)
      el("path", {d: "M-3.5,-1 L-1,1.8 L4,-3.6", class: "sp-badge-tick", "stroke-width": 2.2, fill: "none", "stroke-linecap": "round", "stroke-linejoin": "round"}, b)
    })
    this.layoutPills()
  },

  buildMini() {
    const map = this.mini.querySelector(".sp-mini-map")
    map.replaceChildren()
    const s = el("svg", {viewBox: `${this.room.x} ${this.room.y} ${this.room.w} ${this.room.h}`}, map)
    const stage = this.geo.arena ? "M-520,945 H520" : "M-520,70 Q0,30 520,70"
    el("path", {d: stage, style: "stroke:var(--screen-b)", "stroke-width": 30, fill: "none"}, s)
    this.sectionList.forEach(x => el("path", {d: x.d, style: x.id === this.state.section ? `fill:var(--c-${x.category})` : "fill:var(--mini-off)"}, s))
  },

  updateHint() {
    const st = this.state
    let text = ""
    if (st.step === "overview") text = st.section ? "Click or tap this block again to choose seats" : "Choose a seat type, or tap a block"
    else if (st.step === "seats") text = this.seatPx() < SAFE_PX ? "Tap the seats area to zoom in" : st.selected.length ? "" : "Tap a seat to select it"
    const h = this.el.querySelector(".sp-hint")
    if (h.textContent !== text) h.textContent = text
    h.classList.toggle("off", !text)
  },

  toast(message) {
    const t = this.el.querySelector(".sp-toast")
    t.textContent = message
    t.classList.add("on")
    clearTimeout(this.toastTimer)
    this.toastTimer = setTimeout(() => t.classList.remove("on"), 2400)
  },

  // ---------- camera ----------
  measure() {
    const r = this.svg.getBoundingClientRect()
    this.W = Math.max(1, r.width)
    this.H = Math.max(1, r.height)
  },
  apply() {
    const w = this.W * this.cam.s, h = this.H * this.cam.s
    this.svg.setAttribute("viewBox", `${this.cam.cx - w / 2} ${this.cam.cy - h / 2} ${w} ${h}`)
    this.svg.classList.toggle("far", this.seatPx() < SAFE_PX)
    this.layoutPills()
    this.updateHint()
  },
  schedulePaint() {
    if (this.pendingPaint) return
    this.pendingPaint = requestAnimationFrame(() => {
      this.pendingPaint = null
      this.apply()
    })
  },
  seatPx() { return this.geo ? this.geo.seat_width / this.cam.s : 0 },
  fitS(b, pad = 1.08) { return Math.max(b.w / this.W, b.h / this.H) * pad },
  clampS(s) { return Math.min(this.maxS, Math.max(this.minS, s)) },
  clamp() {
    const b = this.bounds
    this.cam.s = this.clampS(this.cam.s)
    this.cam.cx = Math.min(b.x + b.w, Math.max(b.x, this.cam.cx))
    this.cam.cy = Math.min(b.y + b.h, Math.max(b.y, this.cam.cy))
  },
  toWorld(px, py) {
    const r = this.svg.getBoundingClientRect()
    return [this.cam.cx + (px - r.left - this.W / 2) * this.cam.s, this.cam.cy + (py - r.top - this.H / 2) * this.cam.s]
  },
  flyTo(cx, cy, s, dur = 700) {
    cancelAnimationFrame(this.anim)
    s = this.clampS(s)
    if (reduceMotion()) dur = 0
    const a = {...this.cam}, t0 = performance.now(), l0 = Math.log(a.s), l1 = Math.log(s)
    // pull back a little mid-flight on long moves: reads as a camera move, not a jump
    const dist = Math.hypot(cx - a.cx, cy - a.cy)
    const lift = Math.min(0.5, (dist / (this.W * Math.max(a.s, s))) * 0.35)
    return new Promise(res => {
      const tick = now => {
        const t = dur ? Math.min(1, (now - t0) / dur) : 1, e = ease(t)
        this.cam.cx = a.cx + (cx - a.cx) * e
        this.cam.cy = a.cy + (cy - a.cy) * e
        this.cam.s = this.clampS(Math.exp(l0 + (l1 - l0) * e + lift * Math.sin(Math.PI * e)))
        this.apply()
        if (t < 1) this.anim = requestAnimationFrame(tick)
        else res()
      }
      this.anim = requestAnimationFrame(tick)
    })
  },
  flyToBox(b, pad, dur) { return this.flyTo(b.x + b.w / 2, b.y + b.h / 2, this.fitS(b, pad), dur) },
  zoomSmooth(px, py, f) {
    const [wx, wy] = this.toWorld(px, py)
    const s = this.clampS(this.cam.s / f)
    const r = this.svg.getBoundingClientRect()
    return this.flyTo(wx - (px - r.left - this.W / 2) * s, wy - (py - r.top - this.H / 2) * s, s, 320)
  },
  zoomButton(kind) {
    if (!this.geo) return
    if (kind === "in") this.flyTo(this.cam.cx, this.cam.cy, this.cam.s / 1.8, 260)
    else if (kind === "out") this.flyTo(this.cam.cx, this.cam.cy, this.cam.s * 1.8, 260)
    else if (this.state.step === "overview" || !this.sections[this.state.section]) this.flyToBox(this.room, 1.02, 500)
    else this.flyToBox(this.sections[this.state.section].bbox, 1.1, 500)
  },
  focusSelected(dur) {
    const ss = this.state.selected.map(k => this.seats.get(k)).filter(Boolean)
    if (!ss.length) return
    const xs = ss.map(s => s.x), ys = ss.map(s => s.y)
    const b = {x: Math.min(...xs) - 110, y: Math.min(...ys) - 110, w: Math.max(...xs) - Math.min(...xs) + 220, h: Math.max(...ys) - Math.min(...ys) + 220}
    return this.flyTo(b.x + b.w / 2, b.y + b.h / 2, Math.min(this.fitS(b, 1), this.geo.seat_width / 40), dur)
  },
  focusCategory(category, duration) {
    const bs = this.sectionList.filter(s => s.category === category).map(s => s.bbox)
    if (!bs.length) return this.flyToBox(this.room, 1.02, duration)
    const x0 = Math.min(...bs.map(b => b.x)), y0 = Math.min(...bs.map(b => b.y))
    const x1 = Math.max(...bs.map(b => b.x + b.w)), y1 = Math.max(...bs.map(b => b.y + b.h))
    return this.flyToBox({x: x0, y: y0, w: x1 - x0, h: y1 - y0}, 1.12, duration)
  },

  // ---------- gestures: drag, pinch, wheel, tap, double-tap ----------
  bindGestures() {
    const svg = this.svg
    const ptrs = new Map()
    let g = null, lastTap = null
    const signal = this.gestureListeners.signal

    svg.addEventListener("pointerdown", e => {
      if (!this.geo || e.button !== 0) return
      cancelAnimationFrame(this.anim)
      svg.setPointerCapture(e.pointerId)
      ptrs.set(e.pointerId, [e.clientX, e.clientY])
      if (ptrs.size === 1) g = {x0: e.clientX, y0: e.clientY, moved: false, multi: false, target: e.target}
      else if (g) g.multi = true
    }, {signal})

    svg.addEventListener("pointermove", e => {
      if (!ptrs.has(e.pointerId)) return
      const prev = [...ptrs.values()].map(p => [...p])
      ptrs.set(e.pointerId, [e.clientX, e.clientY])
      const now = [...ptrs.values()]
      if (ptrs.size === 1) {
        const [px, py] = prev[0]
        if (Math.hypot(e.clientX - g.x0, e.clientY - g.y0) > 7) g.moved = true
        if (g.moved) {
          this.cam.cx -= (e.clientX - px) * this.cam.s
          this.cam.cy -= (e.clientY - py) * this.cam.s
          this.clamp()
          this.schedulePaint()
        }
      } else if (ptrs.size === 2) {
        g.moved = true
        const m0 = [(prev[0][0] + prev[1][0]) / 2, (prev[0][1] + prev[1][1]) / 2]
        const m1 = [(now[0][0] + now[1][0]) / 2, (now[0][1] + now[1][1]) / 2]
        const d0 = Math.hypot(prev[0][0] - prev[1][0], prev[0][1] - prev[1][1])
        const d1 = Math.hypot(now[0][0] - now[1][0], now[0][1] - now[1][1])
        const [wx, wy] = this.toWorld(m0[0], m0[1])
        const r = svg.getBoundingClientRect()
        this.cam.s = this.clampS((this.cam.s * d0) / Math.max(1, d1))
        this.cam.cx = wx - (m1[0] - r.left - this.W / 2) * this.cam.s
        this.cam.cy = wy - (m1[1] - r.top - this.H / 2) * this.cam.s
        this.clamp()
        this.schedulePaint()
      }
    }, {signal})

    const end = e => {
      if (!ptrs.has(e.pointerId)) return
      ptrs.delete(e.pointerId)
      if (ptrs.size || !g) return
      if (!g.moved && !g.multi && e.type === "pointerup") {
        const now = performance.now()
        const onSeat = g.target.closest && g.target.closest(".sp-seat")
        const secNode = g.target.closest && g.target.closest("[data-sec]")
        const section = secNode?.dataset.sec
        const dbl = lastTap && lastTap.section === section && lastTap.step === this.state.step &&
          now - lastTap.time < 320 && Math.hypot(e.clientX - lastTap.x, e.clientY - lastTap.y) < 30
        if (dbl && this.state.step === "overview" && secNode) {
          lastTap = null
          this.pushEvent("open_block", {id: secNode.dataset.sec})
        } else if (dbl && !onSeat) {
          lastTap = null
          this.zoomSmooth(e.clientX, e.clientY, 2.2)
        } else {
          lastTap = {time: now, x: e.clientX, y: e.clientY, section, step: this.state.step}
          this.onTap(g.target, e.clientX, e.clientY)
        }
      } else {
        lastTap = null
      }
      g = null
    }
    svg.addEventListener("pointerup", end, {signal})
    svg.addEventListener("pointercancel", end, {signal})
    svg.addEventListener("lostpointercapture", end, {signal})
    svg.addEventListener("wheel", e => {
      if (!this.geo) return
      e.preventDefault()
      cancelAnimationFrame(this.anim)
      const [wx, wy] = this.toWorld(e.clientX, e.clientY)
      const r = svg.getBoundingClientRect()
      const delta = e.deltaY * (e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? this.H : 1)
      this.cam.s = this.clampS(this.cam.s * Math.exp(delta * 0.0018))
      this.cam.cx = wx - (e.clientX - r.left - this.W / 2) * this.cam.s
      this.cam.cy = wy - (e.clientY - r.top - this.H / 2) * this.cam.s
      this.clamp()
      this.schedulePaint()
    }, {passive: false, signal})
  },

  onTap(target, px, py) {
    const st = this.state
    const secNode = target.closest && target.closest("[data-sec]")
    if (st.step === "overview") {
      if (secNode) this.pushEvent("select_block", {id: secNode.dataset.sec})
      return
    }
    if (st.step !== "seats") return
    if (this.seatPx() < SAFE_PX) {
      this.zoomSmooth(px, py, Math.max(1.6, (SAFE_PX * 1.5) / this.seatPx()))
      return
    }
    const key = target.dataset && target.dataset.key
    if (!key) return
    this.pushEvent("toggle_seat", {key})
  }
}
