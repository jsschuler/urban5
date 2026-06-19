"""
Large-scale run for city-size distribution analysis.

Usage:
  julia --project=. src/run_large.jl [options]

All options are key=value. Defaults target n=100_000 on a 512×512 grid.

Options:
  n=100000
  grid_x=512  grid_y=512
  r=0.05          (low height cost → taller/denser agglomerations)
  alpha=1.5  R=50.0  rho=0.0  pa_gamma=1.0  p_tri=0.5
  seed=42
  max_ticks=5000
  snapshot_every=500    (write colheight CSV every N ticks)
  outdir=runs/large

Notes:
  - Only degree centrality is supported at large n (betweenness is O(n²)).
  - Three optimizations make 100 000 agents feasible at ~0.1 s/tick:
      1. Fenwick-tree PA generator: O(n m log n) vs O(n² m)
      2. Distance-sorted spatial search with early exit: O(1) per agent when near anchor
      3. col_agents index: O(column_height) colmax recompute vs O(n)
  - 5 000 ticks at n=100 000 takes ~8 minutes (not overnight-scale by wall time,
    but produces rich city-size data across ~10 snapshots).
"""

include("model.jl")
using .Model
using CSV, DataFrames, Dates

# ── parse args ────────────────────────────────────────────────────────────────

function parse_args(args)
    kv = Dict{String,String}()
    for a in args
        k, v = split(a, '='; limit=2)
        kv[String(k)] = String(v)
    end
    kv
end
function get_arg(kv, key, default)
    haskey(kv, key) ? parse(typeof(default), kv[key]) : default
end

kv = parse_args(ARGS)

n          = get_arg(kv, "n",          100_000)
grid_x     = get_arg(kv, "grid_x",    512)
grid_y     = get_arg(kv, "grid_y",    512)
r          = get_arg(kv, "r",         0.05)
alpha      = get_arg(kv, "alpha",     1.5)
R          = get_arg(kv, "R",         50.0)
rho        = get_arg(kv, "rho",       0.0)
pa_gamma   = get_arg(kv, "pa_gamma",  1.0)
p_tri      = get_arg(kv, "p_tri",     0.5)
seed       = get_arg(kv, "seed",      42)
max_ticks  = get_arg(kv, "max_ticks", 5000)
snap_every = get_arg(kv, "snapshot_every", 500)
outdir     = get(kv, "outdir", "runs/large")

mkpath(outdir)

# ── build world ───────────────────────────────────────────────────────────────

println("$(now())  Building world: n=$n  grid=$(grid_x)×$(grid_y)  r=$r  seed=$seed")
flush(stdout)

p = Params(
    n          = n,
    centrality = :degree,   # betweenness is O(n²), not feasible at large n
    rho        = rho,
    alpha      = alpha,
    R          = R,
    r          = r,
    grid       = (grid_x, grid_y),
    seed       = seed,
    n_hubs     = 0,
    torus      = false,
    pa_gamma   = pa_gamma,
    p_tri      = p_tri,
    hub_anchor = false,
)

t_build = @elapsed w = build_world(p)
println("$(now())  World built in $(round(t_build, digits=1))s")
println("  agents=$(length(w.pos))  grid=$(grid_x)×$(grid_y)  offsets=$(length(w.col_offsets))")
flush(stdout)

# ── city cluster identification ───────────────────────────────────────────────
# Connected component BFS on occupied columns (8-connectivity).

function identify_cities(w::World)
    Gx, Gy = w.params.grid
    # columns with at least one occupant
    occ_cols = Set{NTuple{2,Int}}(c[1:2] for c in keys(w.cell))
    visited  = Set{NTuple{2,Int}}()
    cities   = NamedTuple[]

    for seed_col in occ_cols
        seed_col in visited && continue
        # BFS
        queue    = NTuple{2,Int}[seed_col]
        members  = NTuple{2,Int}[]
        pop_count = 0
        while !isempty(queue)
            col = popfirst!(queue)
            col in visited && continue
            push!(visited, col)
            push!(members, col)
            # agents in this column: floor 0 up to colheight
            h = get(w.colheight, col, -1)
            for k in 0:h
                haskey(w.cell, (col[1], col[2], k)) && (pop_count += 1)
            end
            # 8-connected neighbours
            for dx in -1:1, dy in -1:1
                (dx == 0 && dy == 0) && continue
                nb = (col[1]+dx, col[2]+dy)
                (nb[1] < 1 || nb[1] > Gx || nb[2] < 1 || nb[2] > Gy) && continue
                nb in occ_cols && nb ∉ visited && push!(queue, nb)
            end
        end
        max_h = maximum(get(w.colheight, c, -1) for c in members; init=-1) + 1
        incomes = [w.income[w.cell[(c[1], c[2], k)]]
                   for c in members
                   for k in 0:get(w.colheight, c, -1)
                   if haskey(w.cell, (c[1], c[2], k))]
        push!(cities, (
            area       = length(members),
            population = pop_count,
            max_height = max_h,
            mean_income = isempty(incomes) ? 0.0 : sum(incomes)/length(incomes),
        ))
    end
    sort!(cities, by = c -> c.population, rev = true)
    cities
end

# ── column height snapshot ─────────────────────────────────────────────────────

function write_colheight(w::World, tick::Int, outdir::String)
    rows = [(x=c[1], y=c[2], height=h+1, n_agents=count(k -> haskey(w.cell,(c[1],c[2],k)), 0:h))
            for (c,h) in w.colheight if h >= 0]
    isempty(rows) && return
    CSV.write(joinpath(outdir, "colheight_tick$(tick).csv"), DataFrame(rows))
end

# ── run ───────────────────────────────────────────────────────────────────────

metrics_rows = NamedTuple[]

println("$(now())  Starting simulation: max_ticks=$max_ticks  snapshot_every=$snap_every")
flush(stdout)

for t in 1:max_ticks
    t_tick = @elapsed tick!(w)
    corr   = Model.income_height_corr(w)
    mf     = Model.max_floor(w)
    nc     = Model.count_centers(w)

    push!(metrics_rows, (
        tick               = w.tick,
        moves_this_sweep   = w.moves_this_sweep,
        inversions         = w.inversions,
        max_floor          = mf,
        income_height_corr = corr,
        n_centers          = nc,
        tick_seconds       = round(t_tick, digits=2),
    ))

    println("$(now())  tick=$t  moves=$(w.moves_this_sweep)  mf=$mf  nc=$nc  " *
            "corr=$(round(corr,digits=3))  $(round(t_tick,digits=1))s")
    flush(stdout)

    if t % snap_every == 0
        write_colheight(w, t, outdir)
        println("  → colheight snapshot at tick=$t  ($(length(w.colheight)) occupied columns)")
        flush(stdout)
    end
end

# ── write final outputs ───────────────────────────────────────────────────────

println("\n$(now())  Writing outputs …")

# metrics
metrics_df = DataFrame(metrics_rows)
metrics_path = joinpath(outdir, "metrics_large_n$(n)_seed$(seed).csv")
CSV.write(metrics_path, metrics_df)
println("  Metrics → $metrics_path")

# final colheight snapshot
write_colheight(w, max_ticks, outdir)
println("  ColHeight → colheight_tick$(max_ticks).csv")

# city size distribution
println("  Identifying city clusters …")
t_cities = @elapsed cities = identify_cities(w)
println("  Found $(length(cities)) cities in $(round(t_cities,digits=1))s")

cities_df = DataFrame(cities)
cities_path = joinpath(outdir, "city_sizes_n$(n)_seed$(seed).csv")
CSV.write(cities_path, cities_df)
println("  Cities → $cities_path")

# per-agent state
state_rows = [(agent_id=i-1, x=w.pos[i][1], y=w.pos[i][2],
               floor=w.pos[i][3], income=w.income[i])
              for i in 1:length(w.pos)]
state_path = joinpath(outdir, "state_large_n$(n)_seed$(seed).csv")
CSV.write(state_path, DataFrame(state_rows))
println("  State → $state_path")

println("\nDone. Next: Rscript analysis/city_sizes.R $outdir")
