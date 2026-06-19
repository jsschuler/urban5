"""
Headless runner — simulate to convergence (or max_ticks) and save CSVs.

Usage:
  julia --project=. src/run_headless.jl [options]

Options (all optional, key=value):
  n=200            agents
  centrality=degree  degree | betweenness
  rho=0.0          copula coupling
  alpha=1.5        Pareto tail exponent
  R=50.0           cap ratio
  r=0.1            height-cost base
  seed=42
  n_hubs=0
  max_ticks=2000
  converge_window=20   consecutive ticks with moves < converge_thresh to declare convergence
  converge_thresh=2
  outdir=runs/

Outputs (in outdir):
  metrics_<tag>.csv   — one row per tick: tick,moves,inversions,max_floor,income_height_corr
  state_<tag>.csv     — final agent positions: agent_id,x,y,floor,income,is_hub
"""

include("model.jl")
using .Model
using CSV, DataFrames

# ── parse CLI args ────────────────────────────────────────────────────────────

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

p = Params(
    n             = get_arg(kv, "n",             200),
    centrality    = Symbol(get(kv, "centrality", "degree")),
    rho           = get_arg(kv, "rho",           0.0),
    alpha         = get_arg(kv, "alpha",         1.5),
    R             = get_arg(kv, "R",             50.0),
    r             = get_arg(kv, "r",             0.1),
    seed          = get_arg(kv, "seed",          42),
    n_hubs        = get_arg(kv, "n_hubs",        0),
    torus         = get_arg(kv, "torus",         false),
    pa_gamma      = get_arg(kv, "pa_gamma",      1.0),
    p_tri         = get_arg(kv, "p_tri",         0.5),
    hub_anchor    = get_arg(kv, "hub_anchor",    false),
)

max_ticks       = get_arg(kv, "max_ticks",       2000)
converge_window = get_arg(kv, "converge_window", 20)
converge_thresh = get_arg(kv, "converge_thresh", 2)
outdir          = get(kv, "outdir", "runs")

mkpath(outdir)

tag = "$(p.centrality)_rho$(p.rho)_r$(p.r)_n$(p.n)_seed$(p.seed)" *
      (p.n_hubs > 0   ? "_hub$(p.n_hubs)"    : "") *
      (p.pa_gamma != 1.0 ? "_γ$(p.pa_gamma)" : "") *
      (p.p_tri       != 0.5  ? "_tri$(p.p_tri)"    : "") *
      (p.hub_anchor         ? "_anchored"           : "") *
      (p.torus         ? "_torus" : "")

println("Run: $tag")
println("Params: n=$(p.n) centrality=$(p.centrality) rho=$(p.rho) r=$(p.r) " *
        "alpha=$(p.alpha) R=$(p.R) seed=$(p.seed) n_hubs=$(p.n_hubs)")

# ── run ───────────────────────────────────────────────────────────────────────

w = build_world(p)
println("World built. Agents: $(length(w.pos))  Hubs: $(isempty(w.hub_ids) ? "none" : join(collect(w.hub_ids), ", "))")

metrics_rows = NamedTuple[]
let low_move_streak = 0
    for t in 1:max_ticks
        tick!(w)

        corr = Model.income_height_corr(w)
        push!(metrics_rows, (
            tick               = w.tick,
            moves_this_sweep   = w.moves_this_sweep,
            inversions         = w.inversions,
            max_floor          = Model.max_floor(w),
            income_height_corr = corr,
        ))

        if w.moves_this_sweep <= converge_thresh
            low_move_streak += 1
            if low_move_streak >= converge_window
                println("Converged at tick $(w.tick) (moves=$(w.moves_this_sweep) for $converge_window ticks)")
                break
            end
        else
            low_move_streak = 0
        end

        t % 100 == 0 && println("  tick $t  moves=$(w.moves_this_sweep)  corr=$(round(corr,digits=3))")
    end
end

# ── save metrics CSV ──────────────────────────────────────────────────────────

metrics_df = DataFrame(metrics_rows)
metrics_path = joinpath(outdir, "metrics_$tag.csv")
CSV.write(metrics_path, metrics_df)
println("Metrics → $metrics_path  ($(nrow(metrics_df)) rows)")

# ── save final state CSV ──────────────────────────────────────────────────────

state_rows = [(
    agent_id = i - 1,
    x        = w.pos[i][1],
    y        = w.pos[i][2],
    floor    = w.pos[i][3],
    income   = w.income[i],
    is_hub   = i in w.hub_ids,
) for i in 1:length(w.pos)]

state_df = DataFrame(state_rows)
state_path = joinpath(outdir, "state_$tag.csv")
CSV.write(state_path, state_df)
println("State   → $state_path  ($(nrow(state_df)) rows)")
