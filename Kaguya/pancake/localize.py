"""Localize the pinned upstream Web sources before bundling. No runtime DOM rewriting."""
from pathlib import Path
import re

root = Path('web/src')
words = dict(line.split('|', 1) for line in Path(__file__).with_name('zh-CN.txt').read_text().splitlines() if line.strip())
# Translate exact human-facing phrases; never replace lowercase route keys, IDs,
# API field names, CSS classes or user-supplied values.
changed = set()
for p in root.rglob('*'):
    if p.suffix not in ('.tsx', '.ts', '.html') or p.name == 'api.generated.ts':
        continue
    s = original = p.read_text()
    for a, b in words.items():
        for q in ('"', "'"):
            s = s.replace(q+a+q, q+b+q)
        s = re.sub(r'(>\s*)'+re.escape(a)+r'(\s*<)', lambda m: m[1]+b+m[2], s)
    for a,b in [('Network Panel · ', '网络面板 · '), ('Kernel flows observed since ', '内核流量观测始于 '), ('Refresh (r) · ', '刷新 (r) · '), ('All devices (${', '所有设备（${'), ('Last updated ', '最近更新 '), ('Drag to rotate', '拖动旋转'), ('Pinch to zoom', '双指缩放')]:
        s = s.replace(a,b)
    if p.name == 'index.html':
        s = s.replace('<html lang="en">','<html lang="zh-CN">').replace('网络面板 · Overview','网络面板 · 概览').replace('Enable JavaScript to manage network settings.', '请启用 JavaScript 以管理网络设置。')
    if s != original:
        p.write_text(s)
        changed.add(p.name)
assert {'index.html','navigation.tsx','shell.tsx','status.tsx'} <= changed, changed
assert 'lang="zh-CN"' in (root/'index.html').read_text()
assert '["overview", "概览", "overview"' in (root/'navigation.tsx').read_text()
print('Localized:', ', '.join(sorted(changed)))
