include("model.jl")
using .Model
using HTTP
using HTTP.WebSockets
using JSON3

const WS = HTTP.WebSockets
const PORT = 8765

mutable struct SimState
    world::Union{World, Nothing}
    params::Params
    running::Bool
    lock::ReentrantLock
end

const SIM = SimState(nothing, Params(), false, ReentrantLock())
const CLIENTS = Set{WS.WebSocket}()
const CLIENTS_LOCK = ReentrantLock()

# always call WS.send outside any SIM.lock to avoid deadlocks

function broadcast_str(data::String)
    dead = WS.WebSocket[]
    lock(CLIENTS_LOCK) do
        for ws in CLIENTS
            try; WS.send(ws, data); catch; push!(dead, ws); end
        end
        for ws in dead; delete!(CLIENTS, ws); end
    end
end

function sim_loop()
    while true
        sleep(0.05)
        msgs = lock(SIM.lock) do
            (SIM.running && !isnothing(SIM.world)) || return nothing
            moved, vanished, swaps = tick!(SIM.world)
            (JSON3.write(delta_json(SIM.world, moved, vanished, swaps)),
             JSON3.write(metrics_json(SIM.world)))
        end
        msgs === nothing && continue
        broadcast_str(msgs[1])
        broadcast_str(msgs[2])
    end
end

function handle_control(msg, ws)
    action = get(msg, "action", "")
    if action == "start"
        snap = lock(SIM.lock) do
            if isnothing(SIM.world)
                SIM.world = build_world(SIM.params)
                JSON3.write(snapshot_json(SIM.world))
            else
                nothing
            end
        end
        snap !== nothing && WS.send(ws, snap)
        lock(SIM.lock) do; SIM.running = true; end

    elseif action == "pause"
        lock(SIM.lock) do; SIM.running = false; end

    elseif action == "step"
        out = lock(SIM.lock) do
            if isnothing(SIM.world)
                SIM.world = build_world(SIM.params)
                return (:snap, JSON3.write(snapshot_json(SIM.world)))
            end
            moved, vanished, swaps = tick!(SIM.world)
            (:step,
             JSON3.write(delta_json(SIM.world, moved, vanished, swaps)),
             JSON3.write(metrics_json(SIM.world)))
        end
        if out[1] == :snap
            WS.send(ws, out[2])
        else
            WS.send(ws, out[2])
            WS.send(ws, out[3])
        end

    elseif action == "reset"
        snap = lock(SIM.lock) do
            SIM.running = false
            SIM.world = build_world(SIM.params)
            JSON3.write(snapshot_json(SIM.world))
        end
        broadcast_str(snap)
    end
end

function handle_params(msg)
    lock(SIM.lock) do
        p = SIM.params
        SIM.params = Params(
            n             = get(msg, "n", p.n),
            centrality    = Symbol(get(msg, "centrality", string(p.centrality))),
            rho           = get(msg, "rho", p.rho),
            alpha         = get(msg, "alpha", p.alpha),
            R             = get(msg, "R", p.R),
            r             = get(msg, "r", p.r),
            grid          = p.grid,
            seed          = get(msg, "seed", p.seed),
            n_hubs        = get(msg, "n_hubs", p.n_hubs),
            torus         = get(msg, "torus", p.torus),
            pa_gamma      = get(msg, "pa_gamma", p.pa_gamma),
            p_tri         = get(msg, "p_tri", p.p_tri),
            hub_anchor    = get(msg, "hub_anchor", p.hub_anchor),
        )
        SIM.running = false
        SIM.world   = nothing
    end
end

function ws_handler(ws)
    try
        lock(CLIENTS_LOCK) do; push!(CLIENTS, ws); end
        snap = lock(SIM.lock) do
            isnothing(SIM.world) ? nothing : JSON3.write(snapshot_json(SIM.world))
        end
        snap !== nothing && WS.send(ws, snap)
        for msg_raw in ws
            msg_str = msg_raw isa Vector{UInt8} ? String(msg_raw) : msg_raw
            msg = JSON3.read(msg_str, Dict{String,Any})
            typ = get(msg, "type", "")
            if typ == "control";    handle_control(msg, ws)
            elseif typ == "params"; handle_params(msg)
            end
        end
    catch e
        e isa WS.WebSocketError || rethrow()
    finally
        lock(CLIENTS_LOCK) do; delete!(CLIENTS, ws); end
    end
end

function main()
    lock(SIM.lock) do
        SIM.world = build_world(SIM.params)
    end
    Threads.@spawn sim_loop()
    println("WebSocket server: ws://localhost:$PORT")
    println("Open: dashboard/index.html")
    WS.listen("0.0.0.0", PORT; check_origin = _ -> true) do ws
        ws_handler(ws)
    end
end

main()
