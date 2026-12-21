#!/usr/bin/env python3
"""Regenerate messages.txt, the reference vectors for tests/tmessage_vectors.nim.

USAGE: gen_messages.py MumbleTCP.proto MumbleUDP.proto > messages.txt

Encoding is done by Google's protobuf (pip package `protobuf`), not by this
project. Each line is `<package>.<message> <hex payload> <field dump>`.
"""
import re, sys
from google.protobuf import descriptor_pb2, descriptor_pool, message_factory

FT = descriptor_pb2.FieldDescriptorProto
SCALARS = {"uint32": FT.TYPE_UINT32, "uint64": FT.TYPE_UINT64, "int32": FT.TYPE_INT32,
           "bool": FT.TYPE_BOOL, "float": FT.TYPE_FLOAT, "string": FT.TYPE_STRING,
           "bytes": FT.TYPE_BYTES}

def parse(path):
    """Just enough of a .proto parser for the two Mumble files."""
    src = re.sub(r"//[^\n]*|/\*.*?\*/", "", open(path).read(), flags=re.S)
    f = descriptor_pb2.FileDescriptorProto(name=path.split("/")[-1])
    f.syntax = re.search(r'syntax = "(\w+)"', src).group(1)
    f.package = re.search(r"package (\w+)", src).group(1)
    toks = re.findall(r"message \w+ \{|enum \w+ \{|oneof \w+ \{|\}|[^;{}]+;", src)
    stack = [("file", f)]
    for t in (t.strip() for t in toks):
        kind, top = stack[-1]
        if m := re.match(r"message (\w+)", t):
            c = (top.message_type if kind == "file" else top.nested_type).add(name=m[1])
            stack.append(("message", c))
        elif m := re.match(r"enum (\w+)", t):
            stack.append(("enum", top.enum_type.add(name=m[1])))
        elif m := re.match(r"oneof (\w+)", t):
            top.oneof_decl.add(name=m[1])
            stack.append(("oneof", top))
        elif t == "}":
            stack.pop()
        elif kind == "enum":
            m = re.match(r"(\w+) = (\w+)", t)
            top.value.add(name=m[1], number=int(m[2], 0))
        elif kind in ("message", "oneof"):
            m = re.match(r"(?:(optional|required|repeated) )?(\w+) (\w+)\s*= (\d+)(.*);", t)
            fd = top.field.add(name=m[3], number=int(m[4]))
            fd.label = {"required": FT.LABEL_REQUIRED, "repeated": FT.LABEL_REPEATED}.get(m[1], FT.LABEL_OPTIONAL)
            if m[2] in SCALARS: fd.type = SCALARS[m[2]]
            else: fd.type_name = m[2]
            if "packed = true" in m[5]: fd.options.packed = True
            if d := re.search(r"default = (\w+)", m[5]): fd.default_value = d[1]
            if kind == "oneof": fd.oneof_index = 0
    return f

counter = 0
def fill(msg):
    """Give every field a distinct value, so swapped fields cannot go unnoticed."""
    global counter
    for f in msg.DESCRIPTOR.fields:
        if f.name in ("version_v1", "version_v2"): continue
        if f.containing_oneof and f.name != "context": continue
        rep = f.is_repeated
        n = 2 if rep else 1
        for _ in range(n):
            counter += 1
            if f.type == f.TYPE_MESSAGE:
                fill(getattr(msg, f.name).add() if rep else getattr(msg, f.name)); continue
            v = {f.CPPTYPE_UINT32: 0xF0000000 + counter, f.CPPTYPE_UINT64: 2**63 + counter,
                 f.CPPTYPE_INT32: -counter, f.CPPTYPE_FLOAT: counter + 0.5,
                 f.CPPTYPE_BOOL: not (f.has_default_value and f.default_value),
                 f.CPPTYPE_STRING: f"s{counter}é"}.get(f.cpp_type)
            if f.type == f.TYPE_BYTES:
                v = bytes([0x20, 0x01] + [counter & 255] * 14)
            if f.type == f.TYPE_ENUM: v = f.enum_type.values[-1].number
            if f.name == "server_version_v2": v = 0x0001000502DF0007
            if rep: getattr(msg, f.name).append(v)
            else: setattr(msg, f.name, v)
    names = {f.name for f in msg.DESCRIPTOR.fields}
    if "version_v1" in names:
        major, minor, patch, extra = 1, 5, 700 + counter % 50, counter % 100
        msg.version_v1 = major << 16 | minor << 8 | min(patch, 255)
        msg.version_v2 = major << 48 | minor << 32 | patch << 16 | extra

def show(f, v):
    if f.type == f.TYPE_MESSAGE: return "{" + dump(v) + "}"
    if f.type == f.TYPE_BYTES: return v.hex()
    if f.type == f.TYPE_BOOL: return str(int(v))
    return str(v)

def dump(msg):
    out = []
    for f in msg.DESCRIPTOR.fields:
        if f.name == "version_v1" or (f.containing_oneof and not msg.HasField(f.name)): continue
        v = getattr(msg, f.name)
        s = "[" + ",".join(show(f, x) for x in v) + "]" if f.is_repeated else show(f, v)
        name = "version" if f.name == "version_v2" else f.name
        out.append(name.replace("_", "").lower() + "=" + s)
    return ";".join(sorted(out))

pool = descriptor_pool.DescriptorPool()
for path in sys.argv[1:]:
    fd = parse(path)
    pool.Add(fd)
    for m in fd.message_type:
        d = pool.FindMessageTypeByName(f"{fd.package}.{m.name}")
        msg = message_factory.GetMessageClass(d)()
        fill(msg)
        print(f"{fd.package}.{m.name}", msg.SerializeToString().hex(), dump(msg))
