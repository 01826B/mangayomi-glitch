import re
import struct
import sys
import zipfile


def classes(data):
    strings = struct.unpack_from('<I', data, 60)[0]
    types = struct.unpack_from('<I', data, 68)[0]
    count, definitions = struct.unpack_from('<II', data, 96)
    for index in range(count):
        type_id = struct.unpack_from('<I', data, definitions + index * 32)[0]
        string_id = struct.unpack_from('<I', data, types + type_id * 4)[0]
        offset = struct.unpack_from('<I', data, strings + string_id * 4)[0]
        while data[offset] & 0x80:
            offset += 1
        offset += 1
        yield data[offset:data.index(b'\0', offset)].decode('utf-8', errors='replace')


def check(path):
    with zipfile.ZipFile(path) as apk:
        names = set()
        for name in apk.namelist():
            if re.fullmatch(r'classes\d*\.dex', name):
                names.update(classes(apk.read(name)))
    required = {'Lai/onnxruntime/' + name + ';' for name in (
        'TensorInfo', 'OnnxJavaType', 'OnnxTensor', 'OrtSession',
        'TensorInfo$OnnxTensorType',
    )}
    missing = required - names
    assert not missing, f'{path}: ONNX JNI classes removed/renamed: {sorted(missing)}'
    print(f'{path}: ONNX JNI classes preserved')


if __name__ == '__main__':
    assert len(sys.argv) > 1, 'Pass the release APK path(s)'
    for path in sys.argv[1:]:
        check(path)
