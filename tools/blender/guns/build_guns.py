"""Fronte Berico weapons: four original guns modelled from code, exported as glTF binaries.

    blender -b --python tools/blender/guns/build_guns.py -- assets/guns

Coordinates are written in Godot's frame (x right, y up, -z toward the muzzle, origin on the
pistol grip under the receiver) and converted to Blender's on the fly, so the exported .glb
lands in Godot unchanged. Each gun: one "Body" mesh (gunmetal / polymer / coated furniture,
bevelled edges, smooth-by-angle shading), a separate "Mag" mesh (animated by the game), and
empties Muzzle, Sight (eye point for aiming), GripR / GripL (IK hand targets), Butt.
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

OUT = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "assets/guns"
G2B = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))   # Godot -> Blender


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


MATS = {}


def mat(name):
    if name in MATS:
        return MATS[name]
    spec = {
        "metal": ((0.035, 0.037, 0.04), 0.85, 0.36),
        "steel": ((0.16, 0.16, 0.17), 0.95, 0.24),
        "polymer": ((0.03, 0.03, 0.03), 0.0, 0.62),
        "fde": ((0.42, 0.33, 0.2), 0.0, 0.7),
        "olive": ((0.16, 0.18, 0.1), 0.0, 0.72),
        "rubber": ((0.02, 0.02, 0.02), 0.0, 0.9),
        "dark": ((0.005, 0.005, 0.005), 0.2, 0.8),
        "glass": ((0.08, 0.16, 0.2), 0.3, 0.05),
        "dot": ((1.0, 0.05, 0.02), 0.0, 0.4),
    }[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*spec[0], 1.0)
    b.inputs["Metallic"].default_value = spec[1]
    b.inputs["Roughness"].default_value = spec[2]
    if name == "glass":
        b.inputs["Alpha"].default_value = 0.35
        m.blend_method = "BLEND" if hasattr(m, "blend_method") else None
    if name == "dot":
        b.inputs["Emission Color"].default_value = (1.0, 0.05, 0.02, 1.0)
        b.inputs["Emission Strength"].default_value = 30.0
    MATS[name] = m
    return m


class Gun:
    def __init__(self, name):
        self.name = name
        self.parts = []      # body objects
        self.mag = []        # magazine objects

    def _finish(self, bm, m, pos, rot, mag):
        xf = Matrix.Translation(Vector(pos)) @ Euler([math.radians(a) for a in rot], "YXZ").to_matrix().to_4x4()
        bmesh.ops.transform(bm, matrix=G2B @ xf, verts=bm.verts)
        me = bpy.data.meshes.new("p")
        bm.to_mesh(me)
        bm.free()
        me.materials.append(mat(m))
        for p in me.polygons:
            p.use_smooth = True
        ob = bpy.data.objects.new("p", me)
        bpy.context.scene.collection.objects.link(ob)
        (self.mag if mag else self.parts).append(ob)
        return ob

    def box(self, size, pos, m, rot=(0, 0, 0), bevel=0.0025, mag=False):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0)
        bmesh.ops.scale(bm, vec=Vector(size), verts=bm.verts)
        if bevel > 0:
            b = min(bevel, min(size) * 0.45)
            bmesh.ops.bevel(bm, geom=list(bm.edges), offset=b, segments=2, profile=0.5,
                            affect="EDGES", clamp_overlap=True)
        return self._finish(bm, m, pos, rot, mag)

    def cyl(self, r, length, pos, m, axis="z", r2=None, segs=24, rot=(0, 0, 0), mag=False, bevel=0.0015):
        bm = bmesh.new()
        bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs, radius1=r,
                              radius2=r if r2 is None else r2, depth=length)
        # cone axis = local z (Godot frame z here)
        if axis == "y":
            bmesh.ops.rotate(bm, matrix=Matrix.Rotation(math.radians(90), 4, "X"), verts=bm.verts)
        elif axis == "x":
            bmesh.ops.rotate(bm, matrix=Matrix.Rotation(math.radians(90), 4, "Y"), verts=bm.verts)
        if bevel > 0:
            rim = [e for e in bm.edges if not e.is_manifold or e.calc_face_angle(0) > 0.9]
            bmesh.ops.bevel(bm, geom=rim, offset=min(bevel, r * 0.3), segments=2, profile=0.5,
                            affect="EDGES", clamp_overlap=True)
        return self._finish(bm, m, pos, rot, mag)

    def tube(self, r_out, r_in, length, pos, m, segs=28):
        """Open tube along z (optics: you look through it)."""
        bm = bmesh.new()
        rings = []
        for z in (-length / 2, length / 2):
            for r in (r_out, r_in):
                rings.append([bm.verts.new((math.cos(a) * r, math.sin(a) * r, z))
                              for a in [i * math.tau / segs for i in range(segs)]])
        o0, i0, o1, i1 = rings
        for i in range(segs):
            j = (i + 1) % segs
            bm.faces.new((o0[i], o0[j], o1[j], o1[i]))       # outside
            bm.faces.new((i0[j], i0[i], i1[i], i1[j]))       # inside
            bm.faces.new((o0[j], o0[i], i0[i], i0[j]))       # back rim
            bm.faces.new((o1[i], o1[j], i1[j], i1[i]))       # front rim
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        return self._finish(bm, m, pos, (0, 0, 0), False)

    def rail(self, z0, z1, y, width=0.022, m="metal"):
        """Picatinny rail along z at height y (top of the rail base)."""
        length = z1 - z0
        self.box((width, 0.007, length), (0, y - 0.0035, (z0 + z1) / 2), m, bevel=0.001)
        n = int(length / 0.01)
        for i in range(n):
            z = z0 + 0.005 + i * 0.01
            if i % 2 == 0:
                self.box((width + 0.004, 0.005, 0.005), (0, y + 0.0025, z), m, bevel=0.0008)

    def empty(self, name, pos):
        e = bpy.data.objects.new(name, None)
        e.empty_display_size = 0.02
        e.location = G2B @ Vector(pos)
        bpy.context.scene.collection.objects.link(e)
        return e

    def export(self, extra=None):
        bpy.ops.object.select_all(action="DESELECT")
        for group, name in ((self.parts, "Body"), (self.mag, "Mag")):
            if not group:
                continue
            for o in group:
                o.select_set(True)
            bpy.context.view_layer.objects.active = group[0]
            bpy.ops.object.join()
            ob = bpy.context.view_layer.objects.active
            ob.name = name
            ob.data.name = name
            bpy.ops.object.shade_smooth_by_angle(angle=math.radians(35))
            bpy.ops.object.select_all(action="DESELECT")
        os.makedirs(OUT, exist_ok=True)
        path = os.path.join(OUT, self.name + ".glb")
        bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_apply=True,
                                  export_yup=True, export_extras=True)
        print("gun:", path)


# --------------------------------------------------------------------------------------
# ARIETE AR-9: 5.56 carbine, FDE furniture, free-float handguard, red dot
# --------------------------------------------------------------------------------------
def ariete():
    reset()
    g = Gun("ariete")
    g.box((0.05, 0.058, 0.3), (0, 0.035, -0.1), "metal")                    # upper receiver
    g.box((0.046, 0.048, 0.2), (0, -0.016, -0.065), "metal")                # lower receiver
    g.box((0.044, 0.05, 0.075), (0, -0.046, -0.152), "metal")               # mag well
    g.box((0.003, 0.02, 0.05), (0.0255, 0.038, -0.07), "dark", bevel=0.0005)  # ejection port
    g.box((0.006, 0.014, 0.022), (0.03, 0.04, -0.02), "metal")              # forward assist
    g.box((0.036, 0.008, 0.024), (0, 0.06, 0.045), "metal")                 # charging handle
    g.rail(-0.24, 0.04, 0.071)                                              # receiver rail
    # handguard (octagonal, FDE) with M-LOK slots
    g.cyl(0.031, 0.34, (0, 0.034, -0.42), "fde", segs=8, rot=(0, 0, 22.5))
    g.rail(-0.59, -0.25, 0.071)
    for z in (-0.32, -0.39, -0.46, -0.53):
        for x in (-0.031, 0.031):
            g.box((0.004, 0.009, 0.035), (x, 0.03, z), "dark", bevel=0.001)
        g.box((0.009, 0.004, 0.035), (0, 0.002, z), "dark", bevel=0.001)
    g.cyl(0.0105, 0.2, (0, 0.034, -0.68), "metal")                          # barrel
    g.box((0.026, 0.022, 0.024), (0, 0.034, -0.6), "metal")                 # gas block
    g.cyl(0.016, 0.065, (0, 0.034, -0.812), "steel", segs=16)               # muzzle brake
    for z in (-0.8, -0.815, -0.83):
        for x in (-0.0165, 0.0165):
            g.box((0.004, 0.012, 0.006), (x, 0.034, z), "dark", bevel=0.0005)
    # grip, trigger, guard
    g.box((0.034, 0.105, 0.048), (0, -0.075, 0.018), "polymer", rot=(-20, 0, 0), bevel=0.006)
    g.box((0.006, 0.006, 0.07), (0, -0.05, -0.045), "metal", bevel=0.002)   # trigger guard
    g.box((0.005, 0.022, 0.006), (0, -0.034, -0.035), "steel", rot=(12, 0, 0), bevel=0.001)
    # buffer tube + stock
    g.cyl(0.015, 0.18, (0, 0.028, 0.12), "metal", segs=16)
    g.box((0.042, 0.062, 0.15), (0, 0.012, 0.2), "fde", bevel=0.008)
    g.box((0.036, 0.02, 0.1), (0, 0.052, 0.2), "fde", bevel=0.006)          # cheek riser
    g.box((0.044, 0.115, 0.022), (0, -0.002, 0.283), "rubber", bevel=0.006)  # butt pad
    # red dot: mount, open tube, lens, dot
    g.box((0.026, 0.016, 0.045), (0, 0.083, -0.1), "metal")
    g.box((0.016, 0.016, 0.03), (0, 0.096, -0.1), "metal")
    g.tube(0.021, 0.0175, 0.055, (0, 0.118, -0.11), "metal")
    g.cyl(0.0175, 0.001, (0, 0.118, -0.135), "glass", bevel=0)
    g.cyl(0.0007, 0.0005, (0, 0.118, -0.1342), "dot", segs=8, bevel=0)
    g.box((0.01, 0.012, 0.012), (0.024, 0.118, -0.11), "metal", bevel=0.002)  # brightness knob
    # curved 30-round magazine
    for i in range(5):
        a = -8 - i * 4.0
        y = -0.068 - i * 0.034
        z = -0.152 - i * 0.004 - i * i * 0.0022
        g.box((0.03, 0.038, 0.07), (0, y, z), "metal", rot=(a, 0, 0), bevel=0.003, mag=True)
    g.box((0.034, 0.012, 0.078), (0, -0.24, -0.19), "polymer", rot=(-26, 0, 0), bevel=0.004, mag=True)
    g.empty("Muzzle", (0, 0.034, -0.85))
    g.empty("Sight", (0, 0.118, -0.04))
    g.empty("GripR", (0, -0.05, 0.02))
    g.empty("GripL", (0, -0.002, -0.43))
    g.empty("Butt", (0, 0.0, 0.29))
    g.export()


# --------------------------------------------------------------------------------------
# LINCE SMG-5: compact 9 mm, polymer, suppressor, vertical grip, holographic sight
# --------------------------------------------------------------------------------------
def lince():
    reset()
    g = Gun("lince")
    g.box((0.05, 0.07, 0.29), (0, 0.022, -0.1), "polymer", bevel=0.006)
    g.box((0.052, 0.03, 0.1), (0, 0.045, -0.02), "metal")                   # bolt housing
    g.box((0.003, 0.016, 0.04), (0.026, 0.045, -0.04), "dark", bevel=0.0005)
    g.rail(-0.22, 0.04, 0.071)
    g.cyl(0.021, 0.11, (0, 0.034, -0.3), "polymer", segs=10)                # barrel shroud
    for z in (-0.27, -0.3, -0.33):
        g.box((0.044, 0.006, 0.012), (0, 0.034, z), "dark", bevel=0.001)
    g.cyl(0.0225, 0.17, (0, 0.034, -0.44), "metal", segs=28)                # suppressor
    g.cyl(0.0225, 0.006, (0, 0.034, -0.36), "steel", segs=28)
    g.cyl(0.0225, 0.006, (0, 0.034, -0.52), "steel", segs=28)
    g.box((0.034, 0.1, 0.046), (0, -0.065, 0.005), "polymer", rot=(-12, 0, 0), bevel=0.006)
    g.box((0.006, 0.006, 0.06), (0, -0.04, -0.05), "polymer", bevel=0.002)
    g.box((0.005, 0.02, 0.006), (0, -0.026, -0.04), "steel", rot=(12, 0, 0), bevel=0.001)
    g.cyl(0.014, 0.08, (0, -0.03, -0.27), "polymer", axis="y", segs=12)     # vertical grip
    g.box((0.04, 0.012, 0.03), (0, 0.0, -0.27), "polymer")
    # folding stock: two rods + plate
    for x in (-0.015, 0.015):
        g.cyl(0.0055, 0.2, (x, 0.03, 0.13), "steel", segs=10)
    g.box((0.044, 0.085, 0.014), (0, 0.0, 0.235), "rubber", bevel=0.004)
    # holo sight: base + hollow window frame
    g.box((0.034, 0.012, 0.06), (0, 0.08, -0.06), "metal")
    for x in (-0.021, 0.021):
        g.box((0.006, 0.036, 0.05), (x, 0.104, -0.06), "metal", bevel=0.0015)
    g.box((0.048, 0.006, 0.05), (0, 0.124, -0.06), "metal", bevel=0.0015)
    g.box((0.036, 0.028, 0.001), (0, 0.104, -0.08), "glass", bevel=0)
    g.cyl(0.001, 0.0005, (0, 0.104, -0.0795), "dot", segs=8, bevel=0)
    # straight 30-round stick magazine
    g.box((0.026, 0.17, 0.042), (0, -0.115, -0.14), "metal", rot=(6, 0, 0), bevel=0.003, mag=True)
    g.box((0.03, 0.01, 0.048), (0, -0.2, -0.13), "polymer", rot=(6, 0, 0), bevel=0.003, mag=True)
    g.empty("Muzzle", (0, 0.034, -0.53))
    g.empty("Sight", (0, 0.104, 0.02))
    g.empty("GripR", (0, -0.05, 0.005))
    g.empty("GripL", (0, -0.055, -0.27))
    g.empty("Butt", (0, 0, 0.24))
    g.export()


# --------------------------------------------------------------------------------------
# FALCO .338: bolt-action precision rifle, olive chassis, fluted barrel, long scope
# --------------------------------------------------------------------------------------
def falco():
    reset()
    g = Gun("falco")
    g.box((0.058, 0.07, 0.4), (0, 0.004, -0.12), "olive", bevel=0.006)        # chassis
    g.box((0.054, 0.058, 0.32), (0, 0.016, -0.47), "olive", bevel=0.006)      # forend
    for z in (-0.38, -0.44, -0.5, -0.56):
        for x in (-0.0272, 0.0272):
            g.box((0.003, 0.02, 0.04), (x, 0.016, z), "dark", bevel=0.0008)
    g.cyl(0.02, 0.22, (0, 0.04, -0.07), "metal", segs=24)                    # receiver
    g.box((0.003, 0.016, 0.06), (0.02, 0.046, -0.05), "dark", bevel=0.0005)
    g.cyl(0.0145, 0.6, (0, 0.04, -0.82), "metal", r2=0.012, segs=24)         # barrel
    for i in range(6):
        a = i * 60
        x = math.cos(math.radians(a)) * 0.0128
        y = math.sin(math.radians(a)) * 0.0128
        g.box((0.003, 0.003, 0.4), (x, 0.04 + y, -0.82), "dark", bevel=0)       # flutes
    g.box((0.036, 0.03, 0.075), (0, 0.04, -1.15), "steel", bevel=0.004)       # brake
    for z in (-1.13, -1.15, -1.17):
        for x in (-0.018, 0.018):
            g.box((0.003, 0.02, 0.008), (x, 0.04, z), "dark", bevel=0.0005)
    # bolt
    g.cyl(0.005, 0.06, (0.045, 0.04, 0.0), "steel", axis="x", segs=10)
    g.cyl(0.011, 0.02, (0.078, 0.036, 0.0), "polymer", axis="x", segs=12)
    # grip, guard, trigger
    g.box((0.034, 0.11, 0.05), (0, -0.075, 0.03), "polymer", rot=(-16, 0, 0), bevel=0.007)
    g.box((0.006, 0.006, 0.075), (0, -0.045, -0.035), "metal", bevel=0.002)
    g.box((0.005, 0.02, 0.006), (0, -0.03, -0.025), "steel", rot=(12, 0, 0), bevel=0.001)
    # stock: skeleton with cheek riser, butt pad, monopod
    g.box((0.05, 0.03, 0.26), (0, 0.025, 0.2), "olive", bevel=0.006)
    g.box((0.05, 0.03, 0.18), (0, -0.04, 0.24), "olive", rot=(8, 0, 0), bevel=0.006)
    g.box((0.044, 0.024, 0.13), (0, 0.055, 0.2), "olive", bevel=0.006)
    g.box((0.052, 0.13, 0.024), (0, 0.0, 0.345), "rubber", bevel=0.007)
    g.cyl(0.006, 0.06, (0, -0.06, 0.3), "steel", axis="y", segs=10)
    # scope + rings
    g.cyl(0.0165, 0.34, (0, 0.11, -0.11), "metal", segs=28)
    g.cyl(0.0265, 0.085, (0, 0.11, -0.32), "metal", r2=0.0165, segs=28)
    g.tube(0.0265, 0.023, 0.01, (0, 0.11, -0.367), "metal")
    g.cyl(0.023, 0.002, (0, 0.11, -0.36), "glass", bevel=0)
    g.cyl(0.021, 0.075, (0, 0.11, 0.08), "metal", r2=0.017, segs=28)
    g.cyl(0.012, 0.03, (0, 0.136, -0.1), "steel", axis="y", segs=16)          # elevation turret
    g.cyl(0.012, 0.03, (0.027, 0.11, -0.1), "steel", axis="x", segs=16)       # windage
    g.cyl(0.0095, 0.02, (-0.024, 0.11, -0.1), "steel", axis="x", segs=16)     # parallax
    for z in (-0.19, -0.02):
        g.box((0.03, 0.04, 0.02), (0, 0.075, z), "metal", bevel=0.002)
        g.cyl(0.0195, 0.02, (0, 0.11, z), "metal", segs=28)
    g.rail(-0.24, 0.04, 0.062)
    # 5-round box mag
    g.box((0.036, 0.07, 0.085), (0, -0.05, -0.16), "metal", bevel=0.003, mag=True)
    g.box((0.04, 0.012, 0.09), (0, -0.088, -0.16), "polymer", bevel=0.003, mag=True)
    g.empty("Muzzle", (0, 0.04, -1.19))
    g.empty("Sight", (0, 0.11, 0.14))
    g.empty("GripR", (0, -0.055, 0.035))
    g.empty("GripL", (0, -0.018, -0.45))
    g.empty("Butt", (0, 0, 0.355))
    g.export()


# --------------------------------------------------------------------------------------
# VIPERA P-17: striker 9 mm pistol
# --------------------------------------------------------------------------------------
def vipera():
    reset()
    g = Gun("vipera")
    g.box((0.029, 0.033, 0.19), (0, 0.031, -0.07), "metal", bevel=0.004)      # slide
    for i in range(7):
        for x in (-0.0148, 0.0148):
            g.box((0.002, 0.024, 0.0025), (x, 0.031, 0.006 - i * 0.006), "dark", bevel=0)
    g.box((0.002, 0.012, 0.035), (0.0148, 0.04, -0.06), "dark", bevel=0)      # ejection port
    g.cyl(0.0065, 0.004, (0, 0.03, -0.165), "steel", segs=14, bevel=0)
    g.box((0.027, 0.024, 0.17), (0, 0.003, -0.065), "polymer", bevel=0.004)   # frame
    g.box((0.02, 0.008, 0.05), (0, -0.012, -0.12), "polymer", bevel=0.002)    # accessory rail
    g.box((0.03, 0.112, 0.05), (0, -0.056, 0.0), "polymer", rot=(-15, 0, 0), bevel=0.008)
    g.box((0.006, 0.006, 0.05), (0, -0.022, -0.05), "polymer", bevel=0.002)
    g.box((0.005, 0.018, 0.005), (0, -0.01, -0.04), "steel", rot=(12, 0, 0), bevel=0.001)
    g.box((0.005, 0.007, 0.006), (0, 0.051, -0.155), "steel", bevel=0.001)    # front sight
    for x in (-0.0055, 0.0055):
        g.box((0.004, 0.007, 0.008), (x, 0.051, 0.01), "steel", bevel=0.001)  # rear sight
    g.box((0.026, 0.012, 0.045), (0, -0.115, 0.016), "polymer", rot=(-15, 0, 0), bevel=0.003, mag=True)
    g.empty("Muzzle", (0, 0.03, -0.17))
    g.empty("Sight", (0, 0.054, 0.06))
    g.empty("GripR", (0, -0.055, 0.005))
    g.empty("GripL", (-0.012, -0.075, 0.02))
    g.empty("Butt", (0, 0, 0))
    g.export()


for build in (ariete, lince, falco, vipera):
    MATS.clear()
    build()
