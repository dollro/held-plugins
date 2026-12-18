# blender -b output/office/office.blend -P scripts/corners.py -- display 97 192 corners.json
import bpy, json, sys
from bpy_extras.object_utils import world_to_camera_view
name, f0, f1, out = sys.argv[sys.argv.index("--") + 1:][:4]
sc = bpy.context.scene
ob = next(o for o in sc.objects if o.type == "MESH" and o.name.lower().startswith(name))
W, H = 1920, 1080
res = {}
for f in range(int(f0), int(f1) + 1):
    sc.frame_set(f)
    cam = next((m.camera for m in sorted(sc.timeline_markers, key=lambda m: -m.frame)
                if m.camera and m.frame <= f), sc.camera)
    dg = bpy.context.evaluated_depsgraph_get()
    me = ob.evaluated_get(dg)
    pts = [me.matrix_world @ v.co for v in me.data.vertices]
    ymin = min(p.y for p in pts)                      # front face of the display
    front = [p for p in pts if abs(p.y - ymin) < 1e-3]
    x0, x1 = min(p.x for p in front), max(p.x for p in front)
    z0, z1 = min(p.z for p in front), max(p.z for p in front)
    row = []
    for x, z in ((x0, z1), (x1, z1), (x1, z0), (x0, z0)):   # top left, top right, bottom right, bottom left
        c = world_to_camera_view(sc, cam, type(pts[0])((x, ymin, z)))
        row.append([round(c.x * W, 2), round((1 - c.y) * H, 2)])
    res[f] = row
json.dump(res, open(out, "w"))
print(f0, res[int(f0)], f1, res[int(f1)])
