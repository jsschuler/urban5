"""
Blender bpy WebSocket client for Urban5.
Run inside Blender: open a Text editor, load this script, press Run Script.
Or headless: blender --python blender_client.py

Requires websocket-client: pip install websocket-client
"""

import bpy
import threading
import json
import math

try:
    import websocket
except ImportError:
    raise RuntimeError("Install websocket-client: pip install websocket-client")

WS_URL = "ws://localhost:8765"

# ── scene setup ───────────────────────────────────────────────────────────────

def clear_scene():
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()

def make_ground(gx, gy):
    bpy.ops.mesh.primitive_plane_add(size=1)
    plane = bpy.context.active_object
    plane.name = "Ground"
    plane.scale = (gx / 2, gy / 2, 1)
    plane.location = (gx / 2, gy / 2, -0.01)
    mat = bpy.data.materials.new("GroundMat")
    mat.diffuse_color = (0.13, 0.35, 0.13, 1.0)  # forest green
    plane.data.materials.append(mat)
    bpy.ops.object.transform_apply(scale=True)

# income → color via turbo approximation (low=blue, high=red)
def income_color(income, inc_min, inc_max):
    t = (income - inc_min) / max(inc_max - inc_min, 1e-9)
    t = max(0.0, min(1.0, t))
    # turbo-ish: blue → cyan → green → yellow → red
    if t < 0.25:
        s = t / 0.25
        return (0.0, s, 1.0, 1.0)
    elif t < 0.5:
        s = (t - 0.25) / 0.25
        return (0.0, 1.0, 1.0 - s, 1.0)
    elif t < 0.75:
        s = (t - 0.5) / 0.25
        return (s, 1.0, 0.0, 1.0)
    else:
        s = (t - 0.75) / 0.25
        return (1.0, 1.0 - s, 0.0, 1.0)

def make_material(name, color):
    mat = bpy.data.materials.get(name)
    if mat is None:
        mat = bpy.data.materials.new(name)
    mat.diffuse_color = color
    return mat

def add_cube(x, y, floor, income, inc_min, inc_max):
    key = (x, y, floor)
    name = f"cell_{x}_{y}_{floor}"
    bpy.ops.mesh.primitive_cube_add(size=0.9)
    obj = bpy.context.active_object
    obj.name = name
    obj.location = (x - 0.5, y - 0.5, floor + 0.5)
    col = income_color(income, inc_min, inc_max)
    mat_name = f"inc_{int(col[0]*255)}_{int(col[1]*255)}_{int(col[2]*255)}"
    mat = make_material(mat_name, col)
    if obj.data.materials:
        obj.data.materials[0] = mat
    else:
        obj.data.materials.append(mat)
    return obj

# ── state ─────────────────────────────────────────────────────────────────────

cell_objects = {}   # (x,y,floor) -> blender object name
agent_data   = {}   # agent_id -> {x,y,floor,income}
grid = [32, 32]
inc_min, inc_max = 1.0, 50.0

def rebuild_income_range():
    global inc_min, inc_max
    incomes = [a['income'] for a in agent_data.values()]
    if incomes:
        inc_min = min(incomes)
        inc_max = max(incomes)

def apply_snapshot(msg):
    global grid
    grid = msg['grid']

    # clear existing cubes
    for name in list(cell_objects.values()):
        obj = bpy.data.objects.get(name)
        if obj:
            bpy.data.objects.remove(obj, do_unlink=True)
    cell_objects.clear()
    agent_data.clear()

    for a in msg['agents']:
        agent_data[a['id']] = dict(a)

    rebuild_income_range()
    make_ground(grid[0], grid[1])

    for a in agent_data.values():
        key = (a['x'], a['y'], a['floor'])
        obj = add_cube(a['x'], a['y'], a['floor'], a['income'], inc_min, inc_max)
        cell_objects[key] = obj.name

def apply_delta(msg):
    for m in msg.get('moved', []):
        aid = m['id']
        f   = tuple(m['from'])
        t   = tuple(m['to'])
        # remove old cube
        if f in cell_objects:
            obj = bpy.data.objects.get(cell_objects.pop(f))
            if obj: bpy.data.objects.remove(obj, do_unlink=True)
        # vanished handled separately; add new cube
        a = agent_data.get(aid)
        if a:
            a['x'], a['y'], a['floor'] = t
            obj = add_cube(t[0], t[1], t[2], a['income'], inc_min, inc_max)
            cell_objects[t] = obj.name

    for v in msg.get('vanished', []):
        key = tuple(v)
        if key in cell_objects:
            obj = bpy.data.objects.get(cell_objects.pop(key))
            if obj: bpy.data.objects.remove(obj, do_unlink=True)

    for s in msg.get('swaps', []):
        a_id, b_id = s['a'], s['b']
        ca, cb = tuple(s['cellA']), tuple(s['cellB'])
        a = agent_data.get(a_id)
        b = agent_data.get(b_id)
        if a and b:
            # swap positions
            a['x'],a['y'],a['floor'] = ca
            b['x'],b['y'],b['floor'] = cb
            # update cube colors (positions unchanged, just re-tint)
            for key, aid, ag in [(ca, a_id, a), (cb, b_id, b)]:
                name = cell_objects.get(key)
                obj = bpy.data.objects.get(name) if name else None
                if obj:
                    col = income_color(ag['income'], inc_min, inc_max)
                    mn  = f"inc_{int(col[0]*255)}_{int(col[1]*255)}_{int(col[2]*255)}"
                    mat = make_material(mn, col)
                    obj.data.materials[0] = mat

# ── WebSocket thread ──────────────────────────────────────────────────────────

pending_msgs = []
pending_lock = threading.Lock()

def on_message(ws_app, message):
    msg = json.loads(message)
    with pending_lock:
        pending_msgs.append(msg)

def on_error(ws_app, error):
    print(f"[urban5] WS error: {error}")

def on_close(ws_app, *args):
    print("[urban5] WS closed")

def ws_thread():
    ws_app = websocket.WebSocketApp(
        WS_URL,
        on_message=on_message,
        on_error=on_error,
        on_close=on_close,
    )
    ws_app.run_forever(reconnect=3)

# ── Blender timer: drain pending_msgs on main thread ──────────────────────────

def blender_tick():
    with pending_lock:
        msgs = list(pending_msgs)
        pending_msgs.clear()
    for msg in msgs:
        if msg['type'] == 'snapshot':
            apply_snapshot(msg)
        elif msg['type'] == 'delta':
            apply_delta(msg)
        # metrics: could update a custom panel, skipped for now
    return 0.05  # re-schedule every 50ms

# ── entry ─────────────────────────────────────────────────────────────────────

clear_scene()
t = threading.Thread(target=ws_thread, daemon=True)
t.start()
bpy.app.timers.register(blender_tick)
print(f"[urban5] Connecting to {WS_URL} …")
