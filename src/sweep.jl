"""
Parameter sweep — runs all combinations in parallel across available threads.

Usage:
  julia --project=. --threads=16 src/sweep.jl [outdir=runs]

Design:
  pa_gamma  × p_tri  — the monocentricity/clustering transition
  centrality (degree vs betweenness) — two rival theories of land value
  rho        — copula coupling of income to centrality

Fixed: n=200, r=0.1, alpha=1.5, R=50, grid=32×32
"""

include("model.jl")
using .Model
using CSV, DataFrames, Dates, Base.Threads

outdir = length(ARGS) > 0 ? ARGS[1] : "runs"
mkpath(outdir)

# ── parameter grid ────────────────────────────────────────────────────────────

pa_gammas    = [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
p_tris       = [0.0, 0.25, 0.5]
centralities = [:degree, :betweenness]
rhos         = [0.0, 0.5, 1.0]
n_hubss      = [0, 1]          # 0 = no hubs; 1 = one universally-connected agent
seeds        = 1:5

const FIXED = (n=200, r=0.1, alpha=1.5, R=50.0, grid=(32,32))
const MAX_TICKS       = 1000
const CONVERGE_WINDOW = 20
const CONVERGE_THRESH = 2

# hub_anchor=true is only meaningful when n_hubs > 0; skip the redundant (0, true) case
runs = [(pa_gamma=γ, p_tri=pt, centrality=c, rho=ρ, n_hubs=nh, hub_anchor=ha, seed=s)
        for γ  in pa_gammas
        for pt in p_tris
        for c  in centralities
        for ρ  in rhos
        for nh in n_hubss
        for ha in (nh > 0 ? [false, true] : [false])
        for s  in seeds]

n_runs   = length(runs)
n_threads = nthreads()
println("$(now())  Sweep: $n_runs runs on $n_threads threads")
println("Grid: γ=$(pa_gammas)  p_tri=$(p_tris)  centrality=$(centralities)  ρ=$(rhos)  seeds=$(seeds)")
flush(stdout)

# ── shared state ──────────────────────────────────────────────────────────────

summary_rows = Vector{NamedTuple}(undef, n_runs)
progress     = Atomic{Int}(0)

# ── worker ───────────────────────────────────────────────────────────────────

function run_one(idx, cfg)
    p = Params(
        n           = FIXED.n,
        centrality  = cfg.centrality,
        rho         = cfg.rho,
        alpha       = FIXED.alpha,
        R           = FIXED.R,
        r           = FIXED.r,
        grid        = FIXED.grid,
        seed        = cfg.seed,
        pa_gamma    = cfg.pa_gamma,
        p_tri       = cfg.p_tri,
        n_hubs      = cfg.n_hubs,
        hub_anchor  = cfg.hub_anchor,
    )

    w = build_world(p)

    # convergence loop
    converged    = false
    low_streak   = 0
    final_moves  = 0
    for _ in 1:MAX_TICKS
        tick!(w)
        final_moves = w.moves_this_sweep
        if final_moves <= CONVERGE_THRESH
            low_streak += 1
            converged = low_streak >= CONVERGE_WINDOW && true
            converged && break
        else
            low_streak = 0
        end
    end

    corr     = Model.income_height_corr(w)
    mf       = Model.max_floor(w)
    nc       = Model.count_centers(w)

    # write state CSV (seed 1 only — sufficient for spatial plots, keeps disk use sane)
    if cfg.seed == 1
        tag = "sweep_$(cfg.centrality)_rho$(cfg.rho)_γ$(cfg.pa_gamma)_tri$(cfg.p_tri)_nh$(cfg.n_hubs)_ha$(cfg.hub_anchor)_s$(cfg.seed)"
        state_df = DataFrame([
            (agent_id=i-1, x=w.pos[i][1], y=w.pos[i][2],
             floor=w.pos[i][3], income=w.income[i], is_hub=i in w.hub_ids)
            for i in 1:length(w.pos)
        ])
        CSV.write(joinpath(outdir, "state_$tag.csv"), state_df)
    end

    done = atomic_add!(progress, 1) + 1
    done % 10 == 0 && println("$(now())  [$done/$n_runs]  γ=$(cfg.pa_gamma) p_tri=$(cfg.p_tri) $(cfg.centrality) ρ=$(cfg.rho) nh=$(cfg.n_hubs) ha=$(cfg.hub_anchor) s=$(cfg.seed)  centers=$nc  converged=$converged  tick=$(w.tick)")
    flush(stdout)

    (
        pa_gamma           = cfg.pa_gamma,
        p_tri              = cfg.p_tri,
        centrality         = string(cfg.centrality),
        rho                = cfg.rho,
        n_hubs             = cfg.n_hubs,
        hub_anchor         = cfg.hub_anchor,
        seed               = cfg.seed,
        converged          = converged,
        convergence_tick   = w.tick,
        final_moves        = final_moves,
        max_floor          = mf,
        income_height_corr = corr,
        n_centers          = nc,
    )
end

# ── parallel execution ────────────────────────────────────────────────────────

@threads for idx in 1:n_runs
    summary_rows[idx] = run_one(idx, runs[idx])
end

# ── write summary ─────────────────────────────────────────────────────────────

summary_df = DataFrame(summary_rows)
summary_path = joinpath(outdir, "sweep_summary.csv")
CSV.write(summary_path, summary_df)
println("\n$(now())  Done. Summary → $summary_path  ($(nrow(summary_df)) rows)")
println("Next: Rscript analysis/report.R $summary_path $outdir")
