import bpy, sys, json, math
from mathutils import Vector
exec(open('/home/claude/work/render_test.py').read().split('# scene')[0])
P='/home/claude/mixamo-library/_packs/'
BS=args.get('bscale',7.0); BY=args.get('by',11)
for sl in gun.material_slots:
    b=sl.material.node_tree.nodes.get('Principled BSDF')
    if b: b.inputs['Alpha'].default_value=1.0
sc.render.engine='BLENDER_EEVEE' if 'BLENDER_EEVEE' in [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties['engine'].enum_items] else 'BLENDER_EEVEE_NEXT'
sc.render.resolution_x=1000; sc.render.resolution_y=640
w=bpy.data.worlds.new('w'); sc.world=w; w.use_nodes=True; nt=w.node_tree
env=nt.nodes.new('ShaderNodeTexEnvironment'); env.image=bpy.data.images.load(P+'sky/kloofendal_48d_partly_cloudy_puresky.hdr')
nt.links.new(env.outputs[0], nt.nodes['Background'].inputs[0]); nt.nodes['Background'].inputs[1].default_value=1.0
# ground
bpy.ops.mesh.primitive_plane_add(size=60); g=bpy.context.object
m=bpy.data.materials.new('asph'); m.use_nodes=True; n=m.node_tree
t=n.nodes.new('ShaderNodeTexImage'); t.image=bpy.data.images.load(P+'textures/Asphalt026C/Asphalt026C_1K-JPG_Color.jpg')
mp=n.nodes.new('ShaderNodeMapping'); mp.inputs['Scale'].default_value=(20,20,1); tc=n.nodes.new('ShaderNodeTexCoord')
n.links.new(tc.outputs['UV'],mp.inputs[0]); n.links.new(mp.outputs[0],t.inputs[0]); n.links.new(t.outputs[0],n.nodes['Principled BSDF'].inputs[0])
g.data.materials.append(m)
# buildings
for i,(f,x,y,r) in enumerate([('building-a.glb',-8,BY+1,0),('building-c.glb',-1,BY,0),('building-e.glb',8,BY,0)]):
    import glob
    fp=glob.glob(P+'kenney_city_commercial/**/'+f,recursive=True)
    if not fp: continue
    before=set(sc.objects); bpy.ops.import_scene.gltf(filepath=fp[0])
    for o in set(sc.objects)-before:
        if o.parent is None: o.location=(x,y,0); o.scale=(BS,BS,BS); o.rotation_euler[2]=math.radians(180)
sun=bpy.data.objects.new('sun',bpy.data.lights.new('sun','SUN')); sc.collection.objects.link(sun); sun.data.energy=3; sun.rotation_euler=(math.radians(50),0,math.radians(30))
cam_d=bpy.data.cameras.new('c'); cam=bpy.data.objects.new('c',cam_d); sc.collection.objects.link(cam); sc.camera=cam; cam_d.lens=40
sc.frame_set(17)
for nm,cl,tz in [('wide',(-4.5,-7.5,2.0),2.5),('close',(-1.6,-2.2,1.5),1.15)]:
    cam.location=Vector(cl); t=Vector((0,0,tz)); cam.rotation_euler=(t-cam.location).to_track_quat('-Z','Y').to_euler()
    sc.render.filepath=f'/home/claude/work/beauty_{nm}.png'; bpy.ops.render.render(write_still=True)
print('DONE')
