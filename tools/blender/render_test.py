import bpy, sys, math, json, mathutils, os
from mathutils import Matrix, Euler, Vector
args = json.loads(sys.argv[-1])
G = '/home/claude/mixamo-library/_packs/quaternius_guns/Ultimate Gun Pack - July 2019/FBX/'
L = '/home/claude/mixamo-library/ironstorm/'
OUT = args.get('out', '/home/claude/work/out')
os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene

def imp(p):
    before = set(sc.objects)
    bpy.ops.import_scene.fbx(filepath=p)
    return list(set(sc.objects) - before)

char = imp(L + 'character/Swat.fbx')
arm = [o for o in char if o.type == 'ARMATURE'][0]
if args.get('anim'):
    a = imp(L + args['anim'])
    aa = [o for o in a if o.type == 'ARMATURE'][0]
    act = aa.animation_data.action
    arm.animation_data_create()
    arm.animation_data.action = act
    try:
        arm.animation_data.action_slot = act.slots[0]
    except Exception:
        pass
    for o in a:
        bpy.data.objects.remove(o, do_unlink=True)
    sc.frame_start, sc.frame_end = int(act.frame_range[0]), int(act.frame_range[1])

gun = [o for o in imp(G + args.get('gun', 'AssaultRifle_1.fbx')) if o.type == 'MESH'][0]
sc.frame_set(sc.frame_start)
bpy.context.view_layer.update()
pb = arm.pose.bones['mixamorig:RightHand']
hand = arm.matrix_world @ pb.matrix
loc, rot, _ = hand.decompose()
hand_n = Matrix.Translation(loc) @ rot.to_matrix().to_4x4()
o = args.get('off', [0, 0, 0]); r = args.get('rot', [0, 0, 0]); s = args.get('scale', 0.24)
off = Matrix.Translation(Vector(o)) @ Euler([math.radians(x) for x in r]).to_matrix().to_4x4() @ Matrix.Scale(s, 4)
gun.parent = arm; gun.parent_type = 'BONE'; gun.parent_bone = 'mixamorig:RightHand'
bpy.context.view_layer.update()
if args.get('calib', True):
    P = lambda n: arm.matrix_world @ arm.pose.bones[n].head
    palm = (P('mixamorig:RightHand') + P('mixamorig:RightHandMiddle1')) / 2
    lpalm = (P('mixamorig:LeftHand') + P('mixamorig:LeftHandMiddle1')) / 2
    x = (lpalm - palm).normalized()
    z = (Vector((0, 0, 1)) - x * x.z).normalized()
    y = z.cross(x)
    R = Matrix((x, y, z)).transposed().to_4x4()
    gw = Matrix.Translation(palm + z * args.get('drop', -0.06)) @ R @ Matrix.Scale(s, 4)
    off = hand_n.inverted() @ gw
    print('OFFSET', [list(r) for r in off])
gun.matrix_world = hand_n @ off
bpy.context.view_layer.update()

# scene
sc.render.engine = 'BLENDER_WORKBENCH'
sc.display.shading.light = 'STUDIO'
sc.display.shading.color_type = 'TEXTURE'
sc.render.resolution_x = sc.render.resolution_y = args.get('res', 420)
w = bpy.data.worlds.new('w'); sc.world = w
bpy.ops.mesh.primitive_plane_add(size=20)
cam_d = bpy.data.cameras.new('c'); cam = bpy.data.objects.new('c', cam_d); sc.collection.objects.link(cam); sc.camera = cam
cam_d.lens = 50
views = args.get('views', {'front': (0, -4.2, 1.2), 'side': (4.2, 0, 1.2), 'q34': (3, -3, 2.2)})
target = Vector((0, 0, 1.0))
nf = args.get('frames', 3)
frames = [int(sc.frame_start + (sc.frame_end - sc.frame_start) * i / max(1, nf - 1)) for i in range(nf)] if args.get('anim') else [sc.frame_start]
for f in frames:
    sc.frame_set(f)
    root = arm.matrix_world @ arm.pose.bones['mixamorig:Hips'].head
    t = Vector((root.x, root.y, 1.0))
    for vn, p in views.items():
        cam.location = t + Vector(p) - Vector((0, 0, 1.0))
        cam.rotation_euler = (t - cam.location).to_track_quat('-Z', 'Y').to_euler()
        sc.render.filepath = f'{OUT}/{f:03d}_{vn}.png'
        bpy.ops.render.render(write_still=True)
print('DONE', frames)
