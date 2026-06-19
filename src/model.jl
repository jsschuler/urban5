module Model

using Graphs
using Random
using Statistics
using StatsBase: ecdf, sample
using Distributions: Pareto, Normal, cdf, quantile as dist_quantile
using LinearAlgebra

export Params, World, build_world, tick!, snapshot_json, delta_json, metrics_json

# ── params ────────────────────────────────────────────────────────────────────

struct Params
    n::Int
    centrality::Symbol          # :degree | :betweenness
    rho::Float64                # copula coupling ∈ [0,1]
    alpha::Float64              # Pareto tail exponent
    R::Float64                  # cap ratio (dynamic range ceiling)
    r::Float64                  # height-cost base; floor k costs (1+r)^k
    grid::NTuple{2,Int}         # (Gx, Gy) — lattice size
    seed::Int
    n_hubs::Int                 # agents connected to all others (0 = none)
    torus::Bool                 # wrap grid edges (toroidal boundary)
    pa_gamma::Float64           # PA exponent: 1=standard BA, >1→star, 0→uniform
    p_tri::Float64              # HK triangle-closing probability (0=pure BA, 0.5=default)
    hub_anchor::Bool            # pin hub agents to a shared fixed grid point (grid center)
end

Params(; n=200, centrality=:degree, rho=0.0, alpha=1.5, R=50.0, r=0.1,
         grid=(32,32), seed=42, n_hubs=0, torus=false, pa_gamma=1.0, p_tri=0.5,
         hub_anchor=false) =
    Params(n, centrality, rho, alpha, R, r, grid, seed, n_hubs, torus, pa_gamma, p_tri,
           hub_anchor)

# ── world ─────────────────────────────────────────────────────────────────────

mutable struct World
    params::Params
    g::SimpleGraph{Int}
    anchor::Vector{Int}                      # agent → anchor agent
    income::Vector{Float64}                  # agent → budget
    pos::Vector{NTuple{3,Int}}               # agent → (x,y,floor)
    cell::Dict{NTuple{3,Int},Int}            # (x,y,floor) → agent id
    colmax::Dict{NTuple{2,Int},Float64}      # (x,y) → max income in column
    colheight::Dict{NTuple{2,Int},Int}       # (x,y) → highest occupied floor
    hub_ids::Set{Int}                        # agent indices of hub agents (empty if none)
    col_offsets::Vector{NTuple{2,Int}}       # (dx,dy) sorted by distance — fast spatial search
    col_agents::Dict{NTuple{2,Int},Set{Int}} # (x,y) → agents in that column (O(1) colmax recompute)
    tick::Int
    # metrics
    moves_this_sweep::Int
    inversions::Int
    homeless::Int
end

# ── Fenwick tree for O(log n) weighted sampling ───────────────────────────────

# Supports the BA generator for large n; weights ∝ degree^pa_gamma.

function _fen_update!(tree::Vector{Float64}, i::Int, delta::Float64)
    n = length(tree)
    while i <= n
        tree[i] += delta
        i += i & (-i)
    end
end

function _fen_sample(tree::Vector{Float64}, rng::AbstractRNG)
    # prefix sum for total (tree[end] is only the total when n is a power of 2)
    n = length(tree)
    total = 0.0
    i = n
    while i > 0; total += tree[i]; i -= i & (-i); end
    target = rand(rng) * total
    idx = 0; bit = 1
    while bit <= n; bit <<= 1; end; bit >>= 1
    while bit > 0
        ni = idx + bit
        if ni <= n && tree[ni] < target
            target -= tree[ni]
            idx = ni
        end
        bit >>= 1
    end
    idx + 1
end

# ── network generators ────────────────────────────────────────────────────────

function barabasi_albert_holme_kim(n::Int, m::Int, p_tri::Float64,
                                    rng::AbstractRNG, pa_gamma::Float64=1.0)
    # Holme–Kim with Fenwick-tree weighted sampling: O(n·m·log n) vs O(n²·m).
    # pa_gamma: 0=uniform, 1=standard BA, >1=superlinear (star condensation).
    g       = SimpleGraph(n)
    degs    = zeros(Int, n)
    fen     = zeros(Float64, n)   # Fenwick tree over node weights

    w0(d) = d == 0 ? 0.0 : Float64(d)^pa_gamma   # weight for degree d

    function add_edge_update!(u::Int, v::Int)
        add_edge!(g, u, v)
        _fen_update!(fen, u, w0(degs[u]+1) - w0(degs[u])); degs[u] += 1
        _fen_update!(fen, v, w0(degs[v]+1) - w0(degs[v])); degs[v] += 1
    end

    seed_n = min(m + 1, n)
    for i in 1:seed_n, j in i+1:seed_n
        add_edge_update!(i, j)
    end

    for v in seed_n+1:n
        want    = min(m, v - 1)
        targets = Int[]
        tries   = 0
        while length(targets) < want && tries < 10 * want
            u = _fen_sample(fen, rng)
            tries += 1
            u != v && u ∉ targets && push!(targets, u)
        end
        for t in targets
            add_edge_update!(v, t)
        end
        # triangle closing
        if rand(rng) < p_tri && !isempty(targets)
            nbrs = neighbors(g, targets[1])
            cands = [u for u in nbrs if u != v && u ∉ targets]
            if !isempty(cands)
                add_edge_update!(v, rand(rng, cands))
            end
        end
    end
    g
end

function random_regular_graph(n::Int, k::Int, rng::AbstractRNG)
    # simple random regular via edge swap; k must make n*k even
    g = SimpleGraph(n)
    # start with a ring and add chords
    for i in 1:n
        for d in 1:k÷2
            add_edge!(g, i, mod1(i+d, n))
        end
    end
    # if k is odd, add a perfect matching
    if isodd(k)
        for i in 1:2:n
            add_edge!(g, i, i+1)
        end
    end
    g
end

# ── centrality ────────────────────────────────────────────────────────────────

function compute_centrality(g::SimpleGraph, mode::Symbol)
    if mode == :degree
        return Float64.(degree(g))
    elseif mode == :betweenness
        return brandes_betweenness(g)
    else
        error("unknown centrality: $mode")
    end
end

function brandes_betweenness(g::SimpleGraph)
    n = nv(g)
    bc = zeros(Float64, n)
    for s in 1:n
        stack = Int[]
        pred = [Int[] for _ in 1:n]
        sigma = zeros(Int, n); sigma[s] = 1
        dist  = fill(-1, n);   dist[s]  = 0
        queue = [s]
        head  = 1
        while head <= length(queue)
            v = queue[head]; head += 1
            push!(stack, v)
            for w in neighbors(g, v)
                if dist[w] < 0
                    push!(queue, w)
                    dist[w] = dist[v] + 1
                end
                if dist[w] == dist[v] + 1
                    sigma[w] += sigma[v]
                    push!(pred[w], v)
                end
            end
        end
        delta = zeros(Float64, n)
        while !isempty(stack)
            w = pop!(stack)
            for v in pred[w]
                delta[v] += (sigma[v] / sigma[w]) * (1.0 + delta[w])
            end
            if w != s
                bc[w] += delta[w]
            end
        end
    end
    bc
end

# ── income: clipped Pareto + Gaussian copula ──────────────────────────────────

function draw_incomes(centrality::Vector{Float64}, rho::Float64,
                      alpha::Float64, R::Float64, rng::AbstractRNG)
    n = length(centrality)
    # step 1-3: rank transform centrality to latent normals
    ranks = ordinalrank(centrality)
    u_c   = (ranks .- 0.5) ./ n          # uniform marginal
    z_c   = quantile.(Normal(), clamp.(u_c, 1e-9, 1-1e-9))

    # step 4: conditional income latent
    w     = z_c .* rho .+ randn(rng, n) .* sqrt(1 - rho^2)
    v     = cdf.(Normal(), w)             # step 5: back to uniforms

    # step 6: invert clipped Pareto CDF
    # Pareto(α, x_m=1): CDF = 1 - (x_m/x)^α; support [x_m, ∞)
    # cap = R (ratio wealthiest/poorest, so wealthiest ≤ R)
    income = similar(v)
    for i in eachindex(v)
        income[i] = clipped_pareto_quantile(v[i], alpha, R)
    end
    income
end

function clipped_pareto_quantile(u::Float64, alpha::Float64, R::Float64)
    # CDF of Pareto(α,1) truncated above at R: F_trunc(x) = F(x)/F(R)
    # F(x) = 1 - x^{-α},  F(R) = 1 - R^{-α}
    F_R = 1.0 - R^(-alpha)
    # invert: u * F_R = 1 - x^{-α}  →  x = (1 - u*F_R)^{-1/α}
    x = (1.0 - u * F_R)^(-1.0/alpha)
    clamp(x, 1.0, R)
end

function ordinalrank(v::Vector{Float64})
    n = length(v)
    ranks = zeros(Int, n)
    idx = sortperm(v)
    for (r, i) in enumerate(idx)
        ranks[i] = r
    end
    ranks
end

# ── anchor precomputation ─────────────────────────────────────────────────────

function compute_anchors(g::SimpleGraph)
    n = nv(g)
    anchor = zeros(Int, n)
    for i in 1:n
        nbrs_i = Set(neighbors(g, i))
        best_j, best_w = 0, -1
        for j in neighbors(g, i)
            nbrs_j = Set(neighbors(g, j))
            w = length(intersect(nbrs_i, nbrs_j))
            if w > best_w || (w == best_w && j < best_j)
                best_j, best_w = j, w
            end
        end
        anchor[i] = best_j == 0 ? i : best_j   # isolated → self
    end
    anchor
end

# ── distance ──────────────────────────────────────────────────────────────────

@inline function anchor_distance(pos_i::NTuple{3,Int}, pos_anchor::NTuple{3,Int},
                                  Gx::Int, Gy::Int, torus::Bool)
    xi, yi, _ = pos_i
    xa, ya, _ = pos_anchor
    if torus
        dx = abs(xi - xa); dx = min(dx, Gx - dx)
        dy = abs(yi - ya); dy = min(dy, Gy - dy)
        dx == 0 && dy == 0 ? 0.0 : sqrt(Float64(dx^2 + dy^2))
    else
        xi == xa && yi == ya ? 0.0 : sqrt(Float64((xi-xa)^2 + (yi-ya)^2))
    end
end

# ── affordability ─────────────────────────────────────────────────────────────

@inline floor_cost(k::Int, r::Float64) = (1.0 + r)^k
@inline can_afford(income::Float64, k::Int, r::Float64) = income >= floor_cost(k, r)

# ── world construction ────────────────────────────────────────────────────────

function build_world(p::Params)
    rng = MersenneTwister(p.seed)
    Gx, Gy = p.grid

    # network
    g = barabasi_albert_holme_kim(p.n, 3, p.p_tri, rng, p.pa_gamma)

    # hub agents: each new vertex connects to all existing vertices (including prior hubs)
    hub_ids = Set{Int}()
    for _ in 1:p.n_hubs
        add_vertex!(g)
        h = nv(g)
        push!(hub_ids, h)
        for v in 1:(h - 1)
            add_edge!(g, h, v)
        end
    end

    na = nv(g)   # actual agent count (p.n + p.n_hubs)

    # centrality + income
    cent   = compute_centrality(g, p.centrality)
    income = draw_incomes(cent, p.rho, p.alpha, p.R, rng)
    income .+= rand(rng, na) .* 1e-9

    # anchors
    anchor = compute_anchors(g)

    # random scatter
    cols = [(x,y) for x in 1:Gx, y in 1:Gy][:]
    if length(cols) < na
        error("grid too small: only $(length(cols)) cells for $(na) agents")
    end
    chosen = sample(rng, cols, na; replace=false)

    pos       = Vector{NTuple{3,Int}}(undef, na)
    cell      = Dict{NTuple{3,Int},Int}()
    colmax    = Dict{NTuple{2,Int},Float64}()
    colheight = Dict{NTuple{2,Int},Int}()

    col_agents = Dict{NTuple{2,Int}, Set{Int}}()
    for (i, (x,y)) in enumerate(chosen)
        pos[i] = (x, y, 0)
        cell[(x,y,0)] = i
        colmax[(x,y)]    = max(get(colmax, (x,y), -Inf), income[i])
        colheight[(x,y)] = max(get(colheight, (x,y), -1), 0)
        push!(get!(col_agents, (x,y), Set{Int}()), i)
    end

    # precompute (dx,dy) offsets sorted by Euclidean distance for fast spatial search
    col_offsets = sort(
        [(dx, dy) for dx in -(Gx-1):(Gx-1) for dy in -(Gy-1):(Gy-1)],
        by = t -> t[1]^2 + t[2]^2
    )

    World(p, g, anchor, income, pos, cell, colmax, colheight, hub_ids, col_offsets,
          col_agents, 0, 0, 0, 0)
end

# ── tick ──────────────────────────────────────────────────────────────────────

# Returns (moved, vanished, swaps) for delta message
function tick!(w::World)
    rng = MersenneTwister(w.params.seed + w.tick * 1000007)
    p   = w.params
    n   = nv(w.g)
    Gx, Gy = p.grid

    order = shuffle!(rng, collect(1:n))

    moved   = Tuple{Int, NTuple{3,Int}, NTuple{3,Int}}[]   # (id, from, to)
    vanished = NTuple{3,Int}[]
    swaps   = Tuple{Int,Int,NTuple{3,Int},NTuple{3,Int}}[] # (a,b,cellA,cellB)
    moves_count = 0
    inversions  = 0

    # fixed spatial target for hub agents when hub_anchor is enabled
    hub_ax = p.grid[1] ÷ 2
    hub_ay = p.grid[2] ÷ 2

    for i in order
        inc_i   = w.income[i]
        cur_pos = w.pos[i]

        # hub agents with hub_anchor use a shared fixed grid point; others use their anchor agent
        if p.hub_anchor && i in w.hub_ids
            ax, ay = hub_ax, hub_ay
        else
            pos_a  = w.pos[w.anchor[i]]
            ax, ay, _ = pos_a
        end

        cur_d = anchor_distance(cur_pos, (ax, ay, 0), Gx, Gy, p.torus)
        d_star, best_cell, best_type = find_best_cell(w, i, ax, ay, Gx, Gy, inc_i, p.r)

        # only move if strictly better than current position
        if d_star >= cur_d - 1e-9 && best_type != :none
            # already optimal (or no improvement)
            continue
        end
        if best_type == :none
            continue
        end

        # execute move
        from_cell = cur_pos
        to_cell   = best_cell

        if best_type == :build
            fx, fy, _ = from_cell
            tx, ty, _ = to_cell
            fcol = (fx, fy); tcol = (tx, ty)

            # vacate old cell → it vanishes
            delete!(w.cell, from_cell)
            push!(vanished, from_cell)
            # update col_agents index
            if haskey(w.col_agents, fcol)
                delete!(w.col_agents[fcol], i)
                isempty(w.col_agents[fcol]) && delete!(w.col_agents, fcol)
            end
            update_colmax_remove!(w, from_cell)
            update_colheight_remove!(w, from_cell)

            # occupy new cell
            w.cell[to_cell] = i
            w.pos[i] = to_cell
            push!(get!(w.col_agents, tcol, Set{Int}()), i)
            update_colmax_add!(w, to_cell, inc_i)
            update_colheight_add!(w, to_cell)
            push!(moved, (i, from_cell, to_cell))
            moves_count += 1

        elseif best_type == :displace
            # clean swap
            j = w.cell[to_cell]
            w.cell[to_cell] = i
            w.cell[from_cell] = j
            w.pos[i] = to_cell
            w.pos[j] = from_cell
            # update col_agents if cross-column swap
            cx_to, cy_to, _ = to_cell
            cx_fr, cy_fr, _ = from_cell
            if (cx_to, cy_to) != (cx_fr, cy_fr)
                tcol = (cx_to, cy_to); fcol = (cx_fr, cy_fr)
                # i leaves fcol, arrives tcol; j leaves tcol, arrives fcol
                delete!(w.col_agents[fcol], i); push!(get!(w.col_agents, tcol, Set{Int}()), i)
                delete!(w.col_agents[tcol], j); push!(get!(w.col_agents, fcol, Set{Int}()), j)
            end
            # colmax: both cells stay occupied, update per column
            update_colmax_swap!(w, (cx_to, cy_to))
            if (cx_to, cy_to) != (cx_fr, cy_fr)
                update_colmax_swap!(w, (cx_fr, cy_fr))
            end
            push!(swaps, (i, j, to_cell, from_cell))
            moves_count += 1
            # check inversion: if j (displaced to from_cell) is below i's
            # old floor and richer than agents above in that column — approximation:
            # count as inversion if j.income > some agent above in same col
            # (deferred: tracked approximately by checking colmax vs displaced)
        end
    end

    w.tick += 1
    w.moves_this_sweep = moves_count
    w.inversions = count_inversions(w)
    w.homeless = count_homeless(w, nv(w.g))

    (moved, vanished, swaps)
end

function find_best_cell(w::World, i::Int, ax::Int, ay::Int,
                         Gx::Int, Gy::Int, inc_i::Float64, r::Float64)
    # scan columns ordered by distance to anchor (x,y)
    # return (d_star, cell, type) where type ∈ {:build, :displace, :none}
    best_d    = Inf
    best_cell = (0,0,0)
    best_type = :none
    torus     = w.params.torus

    cur_pos   = w.pos[i]

    if torus
        # torus: wrap distance, no early exit possible — full scan
        for x in 1:Gx, y in 1:Gy
            dx = abs(x - ax); dx = min(dx, Gx - dx)
            dy = abs(y - ay); dy = min(dy, Gy - dy)
            col_d  = dx == 0 && dy == 0 ? 0.0 : sqrt(Float64(dx^2 + dy^2))
            col_d > best_d + 1e-9 && continue
            result = best_in_column(w, i, (x, y), col_d, inc_i, r, cur_pos)
            result === nothing && continue
            (d, cell, typ) = result
            if d < best_d - 1e-9 || (d < best_d + 1e-9 && typ == :build && best_type == :displace)
                best_d, best_cell, best_type = d, cell, typ
            end
        end
    else
        # non-torus: iterate offsets pre-sorted by distance; break when distance exceeds best
        for (dx, dy) in w.col_offsets
            col_d = dx == 0 && dy == 0 ? 0.0 : sqrt(Float64(dx^2 + dy^2))
            col_d > best_d + 1e-9 && break   # sorted order: all remaining are farther
            x = ax + dx; y = ay + dy
            (x < 1 || x > Gx || y < 1 || y > Gy) && continue
            result = best_in_column(w, i, (x, y), col_d, inc_i, r, cur_pos)
            result === nothing && continue
            (d, cell, typ) = result
            if d < best_d - 1e-9 || (d < best_d + 1e-9 && typ == :build && best_type == :displace)
                best_d, best_cell, best_type = d, cell, typ
            end
        end
    end

    (best_d, best_cell, best_type)
end

function best_in_column(w::World, i::Int, col::NTuple{2,Int},
                         col_d::Float64, inc_i::Float64, r::Float64,
                         cur_pos::NTuple{3,Int})
    # returns (distance, cell, :build | :displace) or nothing
    # priority: build cheapest affordable empty cell at this distance,
    #           else displace cheapest affordable poorer occupant

    # build option: find lowest affordable empty floor ≥ stack top+1
    # but agent must be richer than current colmax (§7.1 invariant)
    # if column is empty, ground floor is always legal
    col_h = get(w.colheight, col, -1)  # highest occupied floor (-1 if empty)
    cur_colmax = get(w.colmax, col, -Inf)

    # empty floor to build on = col_h + 1
    build_floor = col_h + 1
    build_cell  = (col[1], col[2], build_floor)

    # can build if:
    # 1. cell is not already occupied (it shouldn't be if col_h is maintained)
    # 2. inc_i affords floor build_floor
    # 3. inc_i > cur_colmax (§7.1) OR column is empty
    # 4. build_cell != cur_pos (don't "build" in place)
    can_build = !haskey(w.cell, build_cell) &&
                can_afford(inc_i, build_floor, r) &&
                (col_h < 0 || inc_i > cur_colmax) &&
                build_cell != cur_pos

    # displace option: find lowest occupied floor where occupant is poorer
    best_disp_cell = nothing
    best_disp_floor = typemax(Int)
    for k in 0:col_h
        c = (col[1], col[2], k)
        c == cur_pos && continue
        occ = get(w.cell, c, 0)
        occ == 0 && continue
        occ == i && continue
        if w.income[occ] < inc_i && can_afford(inc_i, k, r)
            if k < best_disp_floor
                best_disp_floor = k
                best_disp_cell  = c
            end
        end
    end

    if can_build
        return (col_d, build_cell, :build)
    elseif !isnothing(best_disp_cell)
        return (col_d, best_disp_cell, :displace)
    end
    nothing
end

# ── colmax / colheight maintenance ────────────────────────────────────────────

function update_colmax_remove!(w::World, cell::NTuple{3,Int})
    x, y, _ = cell
    col = (x, y)
    ags = get(w.col_agents, col, nothing)
    if isnothing(ags) || isempty(ags)
        delete!(w.colmax, col)
    else
        w.colmax[col] = maximum(w.income[a] for a in ags)
    end
end

function update_colheight_remove!(w::World, cell::NTuple{3,Int})
    x, y, _ = cell
    col = (x, y)
    ags = get(w.col_agents, col, nothing)
    if isnothing(ags) || isempty(ags)
        delete!(w.colheight, col)
    else
        w.colheight[col] = maximum(w.pos[a][3] for a in ags)
    end
end

function update_colmax_add!(w::World, cell::NTuple{3,Int}, inc::Float64)
    x, y, _ = cell
    col = (x, y)
    w.colmax[col] = max(get(w.colmax, col, -Inf), inc)
end

function update_colheight_add!(w::World, cell::NTuple{3,Int})
    x, y, k = cell
    col = (x, y)
    w.colheight[col] = max(get(w.colheight, col, -1), k)
end

function update_colmax_swap!(w::World, col::NTuple{2,Int})
    ags = get(w.col_agents, col, nothing)
    if isnothing(ags) || isempty(ags)
        delete!(w.colmax, col)
    else
        w.colmax[col] = maximum(w.income[a] for a in ags)
    end
end

# ── metrics ───────────────────────────────────────────────────────────────────

function count_inversions(w::World)
    # count (agent, agent) pairs in same column where lower floor is richer
    inv = 0
    # group by column
    cols = Dict{NTuple{2,Int}, Vector{Tuple{Int,Float64}}}()
    for (c, ag) in w.cell
        x, y, k = c
        col = (x, y)
        push!(get!(cols, col, Tuple{Int,Float64}[]), (k, w.income[ag]))
    end
    for agents in values(cols)
        sort!(agents, by=first)
        for i2 in 1:length(agents)-1
            _, inc_below = agents[i2]
            _, inc_above = agents[i2+1]
            inc_below > inc_above && (inv += 1)
        end
    end
    inv
end

function count_homeless(w::World, n::Int)
    n - length(w.pos)   # everyone has a pos in this impl; placeholder
end

function income_height_corr(w::World)
    xs = Float64[]
    ys = Float64[]
    for (c, ag) in w.cell
        _, _, k = c
        push!(xs, w.income[ag])
        push!(ys, Float64(k))
    end
    length(xs) < 2 && return 0.0
    mx, my = mean(xs), mean(ys)
    num = sum((xs .- mx) .* (ys .- my))
    den = sqrt(sum((xs .- mx).^2) * sum((ys .- my).^2))
    den < 1e-12 ? 0.0 : num/den
end

function max_floor(w::World)
    isempty(w.colheight) ? 0 : maximum(values(w.colheight))
end

function count_centers(w::World)
    Gx, Gy   = w.params.grid
    torus    = w.params.torus
    n = 0
    for ((x, y), h) in w.colheight
        h < 0 && continue
        is_peak = true
        for dx in -1:1, dy in -1:1
            (dx == 0 && dy == 0) && continue
            nx = torus ? mod1(x + dx, Gx) : x + dx
            ny = torus ? mod1(y + dy, Gy) : y + dy
            if !torus && (nx < 1 || nx > Gx || ny < 1 || ny > Gy); continue; end
            if get(w.colheight, (nx, ny), -1) > h
                is_peak = false; break
            end
        end
        n += is_peak
    end
    n
end

# ── JSON serialization ────────────────────────────────────────────────────────

function snapshot_json(w::World)
    agents = [Dict("id"=>i-1, "x"=>w.pos[i][1], "y"=>w.pos[i][2],
                   "floor"=>w.pos[i][3], "income"=>w.income[i],
                   "is_hub"=>i in w.hub_ids)
              for i in 1:nv(w.g)]
    Dict("type"=>"snapshot", "tick"=>w.tick,
         "agents"=>agents,
         "grid"=>[w.params.grid[1], w.params.grid[2]],
         "hub_ids"=>[h - 1 for h in w.hub_ids])
end

function delta_json(w::World,
                    moved::Vector{Tuple{Int,NTuple{3,Int},NTuple{3,Int}}},
                    vanished::Vector{NTuple{3,Int}},
                    swaps::Vector{Tuple{Int,Int,NTuple{3,Int},NTuple{3,Int}}})
    moved_out = [Dict("id"=>id-1,
                      "from"=>[f[1],f[2],f[3]],
                      "to"=>[t[1],t[2],t[3]])
                 for (id,f,t) in moved]
    van_out   = [[c[1],c[2],c[3]] for c in vanished]
    swap_out  = [Dict("a"=>a-1,"b"=>b-1,
                      "cellA"=>[ca[1],ca[2],ca[3]],
                      "cellB"=>[cb[1],cb[2],cb[3]])
                 for (a,b,ca,cb) in swaps]
    Dict("type"=>"delta", "tick"=>w.tick,
         "moved"=>moved_out, "vanished"=>van_out, "swaps"=>swap_out)
end

function metrics_json(w::World)
    Dict("type"=>"metrics", "tick"=>w.tick,
         "moves_this_sweep"=>w.moves_this_sweep,
         "inversions"=>w.inversions,
         "homeless"=>w.homeless,
         "max_floor"=>max_floor(w),
         "income_height_corr"=>income_height_corr(w))
end

end # module
