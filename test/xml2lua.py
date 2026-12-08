#!/usr/bin/env python3
"""Convert Blizzard FrameXML files into a Lua table the headless harness can instantiate.

Usage: python3 -I xml2lua.py OUT.lua IN1.xml [IN2.xml ...]
The output file returns a list of documents; each is a list of top-level element tables:
  { tag="Frame", attrs={name="MailFrame", ...}, text="...", children={ ... } }
"""
import sys
import xml.etree.ElementTree as ET

def strip_ns(tag):
    return tag.split('}', 1)[1] if '}' in tag else tag

def lua_str(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\r', '') + '"'

def conv(el, out, indent):
    pad = '  ' * indent
    out.append(pad + '{ tag=' + lua_str(strip_ns(el.tag)) + ',')
    if el.attrib:
        out.append(pad + '  attrs={ ' + ', '.join('["%s"]=%s' % (k, lua_str(v)) for k, v in el.attrib.items()) + ' },')
    text = (el.text or '').strip()
    if text:
        out.append(pad + '  text=' + lua_str(text) + ',')
    kids = list(el)
    if kids:
        out.append(pad + '  children={')
        for k in kids:
            conv(k, out, indent + 2)
        out.append(pad + '  },')
    out.append(pad + '},')

def main():
    out_path, inputs = sys.argv[1], sys.argv[2:]
    out = ['return {']
    for path in inputs:
        root = ET.parse(path).getroot()
        out.append('  { file=' + lua_str(path.replace('\\', '/').split('/')[-1]) + ', elements={')
        for el in root:
            conv(el, out, 2)
        out.append('  } },')
    out.append('}')
    open(out_path, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
    print('wrote', out_path, 'from', len(inputs), 'files')

if __name__ == '__main__':
    main()
