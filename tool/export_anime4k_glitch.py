import hashlib
import re
from pathlib import Path
from urllib.request import urlopen
import numpy as np
import onnx
from onnx import helper as h, numpy_helper as nh, TensorProto as T
root=Path(__file__).resolve().parents[1]
url='https://raw.githubusercontent.com/bloc97/Anime4K/4029bf701ecaa15f163cdc49cffe5501c1acf410/glsl/Upscale/Anime4K_Upscale_CNN_x2_S.glsl'
source=urlopen(url).read()
blocks=source.decode().split('//!DESC ')[1:5]
nodes=[];weights=[];previous='input'
def constant(name, values, dtype=np.int64):
 weights.append(nh.from_array(np.asarray(values,dtype=dtype),name));return name
def crop(name,src,start,end):
 nodes.append(h.make_node('Slice',[src,constant(name+'s',[start,start]),constant(name+'e',[end,end]),constant(name+'a',[2,3])],[name]));return name
for i,block in enumerate(blocks):
 channels=3 if i==0 else 8
 w=np.zeros((4,channels,3,3),np.float32)
 matches=re.findall(r'mat4\(([^)]+)\) \* go_(\d)\(([-\d.]+), ([-\d.]+)\)',block)
 assert len(matches)==(9 if i==0 else 18)
 for values,part,x,y in matches:
  matrix=np.array([float(v) for v in values.split(',')],np.float32).reshape(4,4).T
  for c in range(3 if i==0 else 4): w[:,int(part)*4+c,int(float(y))+1,int(float(x))+1]=matrix[:,c]
 b=np.array([float(v) for v in re.search(r'result \+= vec4\(([^)]+)\)',block)[1].split(',')],np.float32)
 if i:
  nodes += [h.make_node('Relu',[previous],[f'p{i}']),h.make_node('Neg',[previous],[f'n{i}']),h.make_node('Relu',[f'n{i}'],[f'nr{i}']),h.make_node('Concat',[f'p{i}',f'nr{i}'],[f'features{i}'],axis=1)]
  previous=f'features{i}'
 weights += [nh.from_array(w,f'w{i}'),nh.from_array(b,f'b{i}')]
 nodes.append(h.make_node('Conv',[previous,f'w{i}',f'b{i}'],[f'conv{i}']))
 previous=f'conv{i}'
crop('residual',previous,3,67)
nodes.append(h.make_node('DepthToSpace',['residual'],['detail'],blocksize=2,mode='DCR'))
crop('base','input',6,72)
constant('roi',[],np.float32);constant('scales',[1,1,2,2],np.float32)
nodes.append(h.make_node('Resize',['base','roi','scales'],['base2'],mode='linear',coordinate_transformation_mode='half_pixel'))
crop('bilinear','base2',2,130)
nodes.append(h.make_node('Add',['bilinear','detail'],['output']))
model=h.make_model(h.make_graph(nodes,'Anime4K-v4.0.1-CNN-x2-S',[h.make_tensor_value_info('input',T.FLOAT,[1,3,78,78])],[h.make_tensor_value_info('output',T.FLOAT,[1,3,128,128])],weights),opset_imports=[h.make_opsetid('',13)],ir_version=8)
onnx.checker.check_model(model)
onnx.save(model,root/'rust/models_glitch/anime4k-x2-s.onnx')
(root/'assets/anime4k_license_glitch.txt').write_text('\n'.join(line.removeprefix('// ') for line in source.decode().split('//!DESC')[0].splitlines()).strip()+'\n')
print('GLSL sha256:',hashlib.sha256(source).hexdigest())
print('ONNX bytes:',len(model.SerializeToString()))
