# Relational Cold-Start Urban Model — Specification

*A network-anchored agent-based model of endogenous urban form. Working draft.*

---

## 1. Motivation and core claim

The Von Thünen / Alonso–Muth–Mills tradition assumes the center. The market town, the CBD, the privileged point in space is given exogenously, and the rent gradient is merely its dual. This model removes the assumed point and asks whether a center can crystallize on its own.

The move is to replace a **positional** attractor (a special location in space) with a **relational** one (a special location in a social network). Symmetry is broken not because some patch of ground was blessed in advance, but because the social network is heterogeneous. Heavy-tailed social structure is an independently motivated fact about the world, not a fact about space. The content of the model is therefore the map

> *society has hubs ⟶ space has a center*

and that map is non-trivial. Deriving a spatial gradient from an a-spatial network is genuinely generative in the same sense that deriving a thermodynamic gradient from atoms is generative — provided the network carries **no hidden geometry**. A purely combinatorial graph (BA, Holme–Kim) has no embedding, so projecting it onto the plane via the dynamics is legitimate. If the network were ever generated with spatial preferential attachment, the center would be smuggled back in and the claim would collapse.

**Conditional claim.** The model explains spatial monocentricity (or polycentricity) *given* social heterogeneity. The falsifying control is the **homogeneous-graph test**: run identical dynamics on a random-regular graph (every node degree-k). If a center still forms, the *mechanism* breaks symmetry. If it does not, the center is imported from the degree distribution. The expectation is that the center does **not** survive a flat degree distribution — which is the correct, honest result, not a defect.

---

## 2. The network (exogenous, fixed — first pass)

- The interaction network `g` is generated **once** at initialization and held **fixed** for the entire run. Agents move and build on a spatial substrate; the graph never rewires. (Endogenous rewiring is explicitly out of scope for the first pass.)
- Generator: scale-free via preferential attachment (Barabási–Albert) is the planned default. **Caveat:** pure BA has a clustering coefficient that vanishes as N grows, so most adjacent pairs share *zero* common neighbors and the anchor rule (§4) has a degenerate, gradientless argmax. Use a generator with **tunable clustering** — Holme–Kim, or a stochastic block model with planted communities — so common-neighbor counts carry information. Community structure in the network becomes multiple nucleation sites in space (polycentricity).
- A fixed adjacency is the first pass; a generator-on-demand path is a future extension.

---

## 3. Income (clipped Pareto, copula-coupled to centrality)

### 3.1 Marginal
- Budgets are drawn from a **Pareto** distribution. Pareto is chosen deliberately: it separates **tail-heaviness** (exponent α) from **dynamic range** (cap ratio R) into two independent levers. Holding R fixed and sweeping α asks whether the *shape* of inequality or its *range* drives the spatial outcome.
- The tail is **clipped by resampling**: any draw whose value would exceed the cap is redrawn. (Capping-to-the-bound is rejected — it creates an atom of identically-maximal agents, which breaks the strict income order that displacement requires.)
- The cap is set by `R = wealthiest_budget / poorest_budget`. R is treated as a **ceiling** on the dynamic range; the realized sample ratio is `≤ R` and is reported as an *outcome*, since with a heavy tail the realized maximum is highly variable run-to-run.
- Income is a **static** attribute. It never changes during the run, so the income order is fixed for all time. This is the backbone of the convergence reasoning in §8.

### 3.2 Coupling to centrality (Gaussian copula, conditional draw)
Centrality is **not** sampled — it is fixed the moment the graph exists. Income is sampled *conditional* on the realized centrality, via a Gaussian copula:

1. Compute centrality `c_i` per node (see toggle below).
2. Rank-transform to uniforms `u_i = F̂(c_i)`.
3. Push to latent normals `z_i = Φ⁻¹(u_i)`.
4. Draw the income latent `w_i ~ Normal(ρ · z_i, 1 − ρ²)`.
5. Map back `v_i = Φ(w_i)`.
6. Invert through the clipped-Pareto CDF to get the budget.

The conditional in step 4 is itself Gaussian with that exact mean/variance, so the coupling is a one-liner and the fixed Pareto marginal is preserved for free.

- `ρ = 0` → independent baseline (income ⊥ network), the deliberate cold-start condition.
- `ρ = 1` → income a monotone function of centrality.

### 3.3 Centrality toggle — degree vs betweenness
This toggle defines two **different models**, not a parameter nuance:

- **Degree centrality** (O(V), smooth, couples across whole population). Puts the rich *inside* dense clusters — exactly where the chase rule wants to nucleate. Income reinforces the agglomeration geometry. **Expect stabilization** ("hubs are rich").
- **Betweenness centrality** (O(VE) via Brandes; heavily zero-inflated on scale-free graphs, so coupling bites only for the nonzero minority). Puts the rich on **bridges** — structural-hole crossroads whose neighbors don't connect, i.e. *low* common-neighbor overlap, the opposite of what the chase rewards. Income and the chase pull apart. **Expect persistent churn**: a gentrification frontier that never settles, because the rich keep buying access positions that aren't where social density wants to be.

These are two rival theories of what land value *is* — **embeddedness** (degree) versus **brokerage** (betweenness). See the experimental design in §9.

---

## 4. The anchor relation (precomputed, symmetric)

Each agent `i` is attracted to the neighbor with whom it shares the most common neighbors:

```
anchor[i] = argmax_{j ∈ N(i)} |N(i) ∩ N(j)|
```

- The overlap weight `w_ij = |N(i) ∩ N(j)|` is **symmetric**.
- Because the graph is fixed, `anchor[i]` is computed **once at init** and never recomputed. Only the anchor's *spatial position* changes at runtime, so "distance to anchor" is re-evaluated each tick while the anchor identity is constant.

### 4.1 Structural result — no orbits
Targets need not be reciprocal (`anchor[i] = j` while `anchor[j] = k ≠ i`), so a priori one fears chase-cycles. They cannot occur for length ≥ 3. Around any directed cycle `v₁→…→v_m→v₁`, each chased weight `w(v_t, v_{t+1})` is `v_t`'s maximum, hence `≥ w(v_t, v_{t−1})`, which by symmetry equals the weight `v_{t−1}` chased. The chased weights are therefore non-decreasing around the loop; strict argmax makes them strictly increasing around a closed loop — contradiction. **Only length-2 cycles (mutual pairs) survive.** The target relation decomposes into a forest of chase-chains draining into mutually-anchored anchor edges. The densest anchor edge (highest common-neighbor count — near the hub on a scale-free graph) is the nucleus; communities give multiple anchors and polycentricity.

(Ties are broken by a fixed arbitrary order so the argmax and the "strictly increasing" step are well-defined.)

---

## 5. Spatial substrate and distance

- The substrate is a 2D lattice; an agent's position is `(x, y, floor)`. A **column** is a fixed `(x, y)` footprint; a **cell** is a specific `(x, y, k)`.
- **Distance is as-the-crow-flies** (Euclidean in the `(x, y)` plane), with one decisive rule: **two agents in the same column are at distance 0.** Floor does not enter distance.

### 5.1 What "same column = 0" buys
This factorizes the two axes:
- The **horizontal** plane carries exactly one thing: social proximity to your anchor.
- The **vertical** axis carries exactly one thing: the cost of crowding into a desirable footprint.

A tower is no longer a capacity hack — it *is* the mechanism of agglomeration. Being in your anchor's column is being at minimum social distance; the height premium `(1+r)^k` is the price of that proximity. **Density is the gradient, priced.** Telescoping the chase-forest, the cost-free equilibrium of a connected chase-component is total collapse into a single column (everyone at mutual distance 0). The only thing opposing collapse is height cost — which spreads the component back across the plane and *is* the emergent density gradient. `r` is the analog of Von Thünen's transport cost `t`.

---

## 6. Cost and budget (gate, not flow)

- Occupying floor `k` of a column costs `(1+r)^k` (ground floor `k=0` costs 1).
- **Budget is a gate, not a flow.** Agents never *pay*. Income is a static threshold that determines what an agent is *allowed* to do. No payment accounting, no wealth depletion, income order fixed forever.
- The exponential guarantees a well-posed equilibrium: proximity benefit is bounded while cost grows without limit, so peak density is finite rather than a delta function. `r` is the master dial between **tall-and-tight** (small r) and **low-and-spread** (large r).

### 6.1 Affordability test
Affordability to occupy floor `k` is `income ≥ (1+r)^k`. (Per-floor, not cumulative — this is the convention adopted; it sets the steepness of the income–height envelope.) Because `(1+r)^k` is increasing in `k`, affording floor `k` implies affording every floor beneath it.

---

## 7. The move decision

No utility function. **Affordability filters the feasible set; the agent then minimizes distance over what survives the filter.** There is no exchange rate between distance and cost.

Per activation, agent `i`:

1. Determine its **minimal achievable distance** `d*` — the smallest anchor-distance over all cells `i` can legally occupy (affordable empty cells, plus displaceable occupied cells per §7.2).
2. Among cells at distance `d*`, **build if it can; displace only if it can't**:
   - **Build** the cheapest affordable **empty** cell at `d*` (lowest available floor in a column at that distance). Building forces agents onto progressively more expensive floors, so **cost sorts the column bottom-up by construction cost** — this is what fixes the income-height inversion that a "grab cheapest" rule produced.
   - **Displace** only if at `d*` there is no affordable empty cell but there *is* an occupied cell held by a poorer agent that `i` can both afford and out-rank.

Build-if-you-can demotes displacement from the engine to a **rare boundary event** — it fires only in a dense core where the only empty slots are unaffordable upper stories while a poorer agent sits on an affordable low floor. This pushes the system toward a potential-game regime and aids halting.

### 7.1 The build invariant — "no building above an agent you couldn't displace"
**An agent may build a new floor in a column only if it is richer than every occupant below it** (equivalently: richer than the current column income-maximum). Consequences:

- Building is **monotonicity-preserving**: a column built purely bottom-up is strictly income-increasing by induction (each new top floor's builder out-ranks all below and becomes the new column max). **Building can never create an inversion.**
- This re-introduces one income lookup into the build path (previously thought unnecessary). It is cheap: under the invariant it reduces to "richer than the current column maximum" — O(1) against a **maintained per-column income max** (do *not* trust the top floor to be the richest after a displacement has perturbed the order).

### 7.2 Displacement — clean swap, the only inversion channel
- Resolution is a **clean exchange**: the rich displacer and the poorer occupant **swap cells**. Nobody vacates to empty land in a swap, so both cells stay continuously occupied.
- The displacer must afford the floor it takes *and* strictly out-earn the occupant. The displaced agent trivially affords its new (lower, cheaper) cell — a no-op check, but stated for completeness.
- **Displacement is the sole operation that can violate the build invariant.** When `i` displaces poorer `P` at interior floor `m`, the floors *above* `m` do not move and `i`'s rank against them is unconstrained, so a richer `i` can end up below a poorer agent. Building never does this; only swaps do. Hence monotonicity holds **in the limit** (as displacements thin out), with a measurable **inversion defect rate** localized around displacement sites — an output to track, not assert.

---

## 8. The disappearing-house rule and convergence

### 8.1 Disappearing houses
- **A structure exists iff its cell is currently occupied.** When an agent makes a **voluntary move to empty land**, its old cell goes vacant and **vanishes** (only that one cell — towers are stacks of independently-existing blocks; gaps are mechanically harmless since height never enters distance and cost keys to absolute floor `k`).
- Disappearance fires **only on a move to empty land**, never on a swap (both swap cells stay occupied).
- This is what licenses the Schelling-style **random initial scatter**: the built environment always maps *current* settlement, never a palimpsest. It also hands you a free **switching cost** — any voluntary relocation forces a rebuild at the destination (≥ cost 1), so a move must clear a proximity gain strictly greater than the rebuild cost, killing micro-oscillations.

### 8.2 Building a cell requires the cell below to be occupied
"Build" means: ground floor of an empty column, **one story above the current stack**, or **fill a gap** whose immediately-lower cell is occupied. No free-floating blocks.

### 8.3 Convergence — measured, not assumed
- Under pure income dominance with static targets, an income-order induction would give clean halting (richest never displaced → settles; second-richest then never displaced → settles; …).
- **That certificate is broken here**, because build-vs-displace is endogenous and — crucially — **income ⊥ network** (at ρ=0) means a rich agent's anchor can be a poor, highly-mobile agent. The chase-order and income-order can then conflict and close a loop. The recognizable failure mode is a **persistent gentrification frontier**: a poor agent whose anchor sits in the rich core chases inward, is swapped out, rebuilds inward, is pushed out again.
- **Convergence is therefore an empirical output, not a theorem.** Log **moves-per-sweep** and watch whether it decays to zero, settles into a limit cycle, or sustains a churning frontier. **Convergence failure is a result in its own right.**
- `r` is the regime dial: high `r` → stacking is expensive → agents displace rather than build up → more churn; low `r` → agents stack on the anchor cell → less churn, more likely to freeze. A clean falsifiable prediction.

### 8.4 Activation order is substantive (not a transient detail)
The affordability *envelope* is order-robust, but the full assignment is **not**. Richest-first re-introduces the income-height inversion (richest grabs the cheap ground floor, etc.). **Use random activation** — which is also what the Schelling-style start wants: early settlers of any income hold low floors, height sorts by affordability above them. Income-height monotonicity then holds **in the limit**, suppressed-at-the-bottom (the poorest genuinely cannot be on top) rather than strictly enforced throughout.

### 8.5 Homelessness, endogenous
Periphery ground at cost 1 is the universal backstop everyone can afford — until land runs out. The tick at which the cheapest cells are exhausted is where **homelessness reappears endogenously** as a model output.

---

## 9. Experimental design

A **2 × ρ** design over the centrality toggle:

| | ρ = 0 (independent) | ρ sweep ↑ |
|---|---|---|
| **Degree** | cold-start baseline | reinforces agglomeration → expect stabilization |
| **Betweenness** | cold-start baseline | access-vs-agglomeration tension → expect churn |

**Dependent variables:** moves-per-sweep trajectory (→0 / limit cycle / sustained frontier); realized wealth ratio; income–height correlation; inversion defect rate; displacement (avalanche) sizes; emergent monocentric vs polycentric structure; the homelessness onset tick; bid-rent-like density surface read off the equilibrium.

**Controls:** homogeneous (random-regular) graph to confirm the center does not survive a flat degree distribution.

---

## 10. Architecture

Julia is the **single source of truth** for simulation state. Two visualization clients — a **Blender (bpy) 3D renderer** and an **HTML/JS dashboard** — both subscribe to the Julia server over **WebSockets**. Clients are read-only renderers of state the server pushes; control messages (start/pause/step/param-set) flow client → server.

```
                 ┌──────────────────────────┐
                 │   Julia simulation core   │
                 │  (Graphs.jl, model state) │
                 │   WebSocket server         │
                 └───────┬───────────┬───────┘
                         │ ws        │ ws
              ┌──────────▼──┐   ┌────▼─────────────┐
              │ Blender bpy  │   │ HTML/JS dashboard │
              │ 3D render    │   │ charts + controls │
              └──────────────┘   └──────────────────┘
```

### 10.1 Julia core
- **Network:** `Graphs.jl` (BA / Holme–Kim / SBM / random-regular generators).
- **Centrality:** `degree` (built-in) and `betweenness_centrality` (Brandes) behind the toggle.
- **WebSocket server:** `HTTP.WebSockets`. The core data structures:

```julia
struct World
    g::SimpleGraph                  # fixed exogenous network
    anchor::Vector{Int}             # precomputed once: max-overlap neighbor
    income::Vector{Float64}         # clipped Pareto, copula-coupled, strict order
    r::Float64                      # height-cost base; floor k costs (1+r)^k
    # spatial substrate
    pos::Vector{NTuple{3,Int}}      # agent -> (x, y, floor)
    cell::Dict{NTuple{3,Int},Int}   # cell -> occupant agent id (occupied ⇒ exists)
    colmax::Dict{NTuple{2,Int},Float64}  # (x,y) -> max income in column (build gate)
end

struct Params
    n::Int
    centrality::Symbol              # :degree | :betweenness
    rho::Float64                    # copula coupling
    alpha::Float64                  # Pareto tail exponent
    R::Float64                      # cap ratio (dynamic-range ceiling)
    r::Float64                      # height-cost base
    grid::NTuple{2,Int}
    seed::Int
end
```

- **Init pipeline:** `build_network → compute centrality (toggle) → Gaussian-copula conditional draw → invert clipped-Pareto (resample-above-cap) → precompute anchor[] → random scatter of agents → init colmax`.
- **Tick:** random-activation sweep over agents; each runs the §7 decision (find `d*` → build cheapest affordable empty at `d*` respecting the §7.1 invariant, else displace cheapest affordable poorer-held → resolve clean swap). Maintain `colmax` on every build and swap.

### 10.2 WebSocket message protocol (JSON)
Server → clients:
```jsonc
// full snapshot (on connect / on demand)
{ "type": "snapshot", "tick": 0,
  "agents": [ { "id": 0, "x": 12, "y": 7, "floor": 0, "income": 3.41 }, ... ],
  "grid": [128, 128] }

// incremental delta (per sweep)
{ "type": "delta", "tick": 41,
  "moved":   [ { "id": 5, "from": [3,9,0], "to": [12,7,1] }, ... ],
  "vanished":[ [3,9,0], ... ],            // cells that emptied and disappeared
  "swaps":   [ { "a": 5, "b": 88, "cellA": [12,7,0], "cellB": [12,7,1] }, ... ] }

// metrics for the dashboard
{ "type": "metrics", "tick": 41,
  "moves_this_sweep": 213, "inversions": 4, "homeless": 0,
  "max_floor": 9, "income_height_corr": 0.62 }
```
Clients → server:
```jsonc
{ "type": "control", "action": "start" }            // start | pause | step | reset
{ "type": "params", "rho": 0.0, "r": 0.05, "centrality": "degree" }
```
Send a `snapshot` on connect, then stream `delta` + `metrics` per sweep. Deltas keep the Blender mesh edits and chart updates cheap.

### 10.3 Blender renderer (bpy)
- Run Blender headless or interactive against a small `bpy` WebSocket client that consumes `snapshot`/`delta`.
- **Landscape:** a single flat plane, simple **forest-green** diffuse material.
- **Boxes:** one unit cube per occupied cell at `(x, y, floor)`. **Color encodes income** (e.g. a viridis/turbo ramp over the income range, or a fixed two-color rich↔poor gradient) via per-object material or a vertex-color/attribute ramp.
- **On `delta`:** add cubes for new occupancies, delete cubes for `vanished` cells, relink/transform on swaps. Avoid full-scene rebuilds — edit only what changed. Keep a `dict[(x,y,floor)] -> object` on the bpy side mirroring the server's `cell` map.
- Real-time render is **optional** (as in the prior urban model) — the dashboard is sufficient to run experiments headless.

### 10.4 HTML/JS dashboard
- Plain HTML/JS client over the same WebSocket. Panels:
  - **Top-down heatmap** of the plane (column height and/or mean income), the 2D analog of the Blender view.
  - **Moves-per-sweep** time series — the primary convergence diagnostic (decay / limit-cycle / sustained-frontier readout).
  - **Income–height correlation** and **inversion defect rate** over time.
  - **Homelessness onset** indicator and count.
  - **Controls:** start / pause / step / reset, and live `params` (ρ, r, α, R, centrality toggle).
- Charts via a lightweight lib (e.g. Chart.js or D3); the heatmap via canvas. The dashboard is the experiment-running surface; Blender is the presentation surface.

---

## 11. Open / future

- Endogenous network rewiring (currently fixed).
- Generator-on-demand scale-free networks (currently a fixed adjacency first pass).
- Cascade (avalanche) displacement instead of clean swap — same convergence behavior, richer transient; measure avalanche-size distribution.
- Non-monotone / amenity-in-height cost term to allow penthouse premia (deliberately omitted — would re-introduce a utility function).
- Bid-based displacement (willingness-to-pay = proximity benefit − height cost, income as budget cap) — the more Von Thünen variant, reserved for when utility functions are admitted.