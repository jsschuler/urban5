# Urban5 — Relational Cold-Start Urban Model

An agent-based model of endogenous urban form. Centers emerge from social network heterogeneity; no location is privileged in advance.

## Core claim

The Von Thünen / AMM tradition assumes the center. This model removes it and asks whether one can crystallize on its own. The mechanism is:

> *society has hubs → space has a center*

Symmetry is broken not by geography but by the degree distribution of a social network. A scale-free graph has hubs; agents want to be near their most-mutually-embedded neighbor; the hub of the hub-chain becomes the nucleus of a city. Community structure in the network produces polycentricity. A flat degree distribution (the falsifying control) produces no center.

## Requirements

- **Julia 1.11+** with packages: `Graphs`, `HTTP`, `JSON3`, `StatsBase`, `Distributions`, `CSV`, `DataFrames`
- **R 4.x** with packages: `ggplot2`, `dplyr`, `tidyr`, `patchwork`, `scales`, `forcats`
- **Blender 4.x** (optional, for 3D rendering)

Install Julia packages:
```bash
julia --project=. -e 'using Pkg; Pkg.instantiate()'
```

## Quick start

```bash
# start the WebSocket server
julia --project=. src/server.jl

# open the dashboard in a browser
open dashboard/index.html
```

Hit **Start** in the dashboard. Watch agents settle. The heatmap shows column height (tower density). The bid-rent chart and center count update live.

## Headless single run

```bash
julia --project=. src/run_headless.jl n=200 seed=42 pa_gamma=1.0 p_tri=0.5 rho=0.0
```

Outputs `runs/metrics_*.csv` (tick-level) and `runs/state_*.csv` (final positions). Produce plots:

```bash
Rscript analysis/plot.R runs/metrics_*.csv runs/state_*.csv
```

## Parameter sweep

```bash
julia --project=. --threads=16 src/sweep.jl runs
Rscript analysis/report.R runs/sweep_summary.csv runs
```

1890 runs (~40 s on 16 threads). Report at `analysis/output/sweep_report.pdf`.

## Large-scale run (city size distribution)

```bash
julia --project=. src/run_large.jl
Rscript analysis/city_sizes.R
```

100 000 agents on a 512×512 grid. Three optimizations make this feasible at ~0.1 s/tick:
- Fenwick-tree PA generator: O(n m log n) vs O(n²m)
- Distance-sorted spatial search with early exit: O(1) per agent when near anchor
- `col_agents` index: O(column\_height) colmax recompute vs O(n)

Default: 5 000 ticks (~8 minutes). Output: `analysis/output/city_sizes.pdf` — rank-size plot, exponential vs power-law fit, income gradient by city rank.

## Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `n` | 200 | Number of agents (base network nodes) |
| `centrality` | `degree` | `degree` or `betweenness` — how income couples to network position |
| `rho` | 0.0 | Copula coupling of income to centrality (0 = independent, 1 = monotone) |
| `alpha` | 1.5 | Pareto tail exponent for income distribution |
| `R` | 50.0 | Income cap ratio (dynamic range ceiling) |
| `r` | 0.1 | Height-cost base: floor k costs (1+r)^k |
| `pa_gamma` | 1.0 | PA exponent: 0 = uniform, 1 = standard BA, >1 = superlinear (→ star) |
| `p_tri` | 0.5 | HK triangle-closing probability: 0 = pure BA, 0.5 = default clustering |
| `n_hubs` | 0 | Extra agents each connected to all others |
| `hub_anchor` | false | Pin hub agents to grid center (shared fixed spatial target) |
| `torus` | false | Wrap grid edges (toroidal boundary conditions) |
| `seed` | 42 | RNG seed |

### Key dials

**`pa_gamma × p_tri`** — the monocentricity/polycentricity dial. High `pa_gamma` concentrates the degree distribution; low `p_tri` reduces local clustering that otherwise resists global-hub dominance. Neither alone is sufficient; both together at extreme values approach a single center.

**`rho`** — the strongest empirical lever. Coupling income to centrality (ρ→1) roughly halves the center count and lifts convergence rates from ~14% to ~90%. Spatial sorting collapses when income already aligns with network position.

**`r`** — transport/height cost. Low r → tall tight towers; high r → flat spread. The analog of Von Thünen's transport cost.

## Architecture

```
Julia simulation core (src/model.jl)
  ↕ WebSocket (port 8765)
  ├── HTML/JS dashboard (dashboard/index.html)   ← controls + live charts
  └── Blender bpy client (blender_client.py)     ← 3D render (optional)
```

- `src/model.jl` — simulation state, tick logic, JSON serialization
- `src/server.jl` — WebSocket server; streams `snapshot` / `delta` / `metrics`
- `src/run_headless.jl` — single-run CLI with CSV output
- `src/sweep.jl` — parallel parameter sweep (uses `--threads`)
- `src/run_large.jl` — large-scale run (n=100 000) with city-cluster output
- `analysis/plot.R` — per-run plots (time series + bid-rent + heatmap)
- `analysis/report.R` — multi-page sweep report PDF
- `analysis/city_sizes.R` — city size distribution analysis

## Theoretical structure

### Network (§2)
Generated once at init via Holme–Kim (BA + triangle closing). Fixed for the entire run. Degree distribution is heavy-tailed; community structure gives multiple nucleation sites.

### Income (§3)
Clipped Pareto, coupled to centrality via a Gaussian copula with parameter ρ. At ρ=0 income is independent of network position (cold start). At ρ=1 income is a monotone function of centrality.

### Anchor (§4)
Each agent chases the neighbor with whom it shares the most common neighbors:
```
anchor[i] = argmax_{j ∈ N(i)} |N(i) ∩ N(j)|
```
Precomputed once; never recomputed (only the anchor's spatial position changes). No cycles of length ≥ 3 are possible; the target relation forms a forest of chase-chains draining into mutually-anchored pairs. The mutual pair with the highest common-neighbor count is the nucleus.

### Movement (§7)
No utility function. Affordability filters the feasible set; the agent then minimizes distance over what survives. Distance is Euclidean in (x,y); agents in the same column are at distance 0. Build if possible (respecting the income-monotonicity invariant); displace only if no affordable empty cell exists at the optimal distance.

### Convergence (§8)
Not guaranteed. Measured empirically as moves-per-sweep → 0. Persistent churn (the gentrification frontier) is a result in its own right, predicted when income ⊥ network (ρ=0) and anchors are unstable.

## Key empirical findings (sweep, n=200, 1890 runs)

- **Persistent polycentricity**: no combination of γ and p_tri alone produces consistent monocentricity. The anchor rule is a local measure (common neighbors); concentrating global degree does not break local community structure.
- **ρ dominates**: coupling income to centrality halves center count (12→7) and lifts convergence from 14% to 90%. Degree and betweenness are indistinguishable at ρ=0; they diverge only when ρ>0.
- **Best mono-centric regime**: γ≈2, p_tri=0.25, betweenness, ρ=1 → mean 2.2 centers, 100% convergence.
- **Hub anchor**: a single universally-connected agent pinned to the grid center reduces mean centers by ~1 at ρ=0 and ~0.9 at ρ=0.5. Does not reliably enforce monocentricity alone.
