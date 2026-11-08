#!/usr/bin/env python3
"""Inline simple CSS (<style> with tag/.class rules) into SVG presentation attributes.

Usage: svg_inline_style.py file.svg [...]   (rewrites files in place)

Supported CSS: rules whose selector is a tag name (e.g. `svg`, `text`) or a single
class (`.name`); custom properties declared on `svg` are resolved through var();
@media blocks are dropped (light theme is kept). Inline style="" is folded into
attributes too. Cascade order: tag rule < class rules (in class attr order) < style="".
"""
import re
import sys

TAG_RE = re.compile(r'<([A-Za-z][\w:-]*)(\s[^<>]*?)?(/?)>')
ATTR_RE = re.compile(r'([\w:-]+)\s*=\s*("([^"]*)"|\'([^\']*)\')')


def _strip_media(css):
    out, i = [], 0
    while True:
        j = css.find('@media', i)
        if j < 0:
            out.append(css[i:])
            return ''.join(out)
        out.append(css[i:j])
        k = css.index('{', j)
        depth, k = 1, k + 1
        while depth:
            depth += {'{': 1, '}': -1}.get(css[k], 0)
            k += 1
        i = k


def _decls(body):
    props = {}
    for d in body.split(';'):
        if ':' in d:
            k, v = d.split(':', 1)
            props[k.strip()] = v.strip()
    return props


def _expand(props, vars_):
    out = {}
    for k, v in props.items():
        v = re.sub(r'var\((--[\w-]+)\)', lambda m: vars_[m.group(1)], v)
        if k == 'font':
            m = re.match(r'(?:(\d{3}|bold|normal)\s+)?([\d.]+px)\s+(.+)', v)
            if m.group(1):
                out['font-weight'] = m.group(1)
            out['font-size'] = m.group(2)
            out['font-family'] = m.group(3)
        else:
            out[k] = v
    return out


def inline(svg):
    m = re.search(r'\s*<style>(.*?)</style>', svg, re.S)
    if not m:
        rules, vars_ = {}, {}
    else:
        css = _strip_media(m.group(1))
        svg = svg[:m.start()] + svg[m.end():]
        rules = {}
        for sel, body in re.findall(r'([^{}]+)\{([^{}]*)\}', css):
            rules[sel.strip()] = _decls(body)
        vars_ = {k: v for k, v in rules.get('svg', {}).items() if k.startswith('--')}

    def fix(tm):
        tag, rest, close = tm.group(1), tm.group(2) or '', tm.group(3)
        attrs = [(a.group(1), a.group(3) if a.group(3) is not None else a.group(4))
                 for a in ATTR_RE.finditer(rest)]
        d = dict(attrs)
        if 'class' not in d and 'style' not in d and tag not in rules:
            return tm.group(0)
        props = {}
        props.update({k: v for k, v in rules.get(tag, {}).items() if not k.startswith('--')})
        for c in d.get('class', '').split():
            props.update(rules.get('.' + c, {}))
        props.update(_decls(d.get('style', '')))
        props = _expand(props, vars_)
        order = [k for k, _ in attrs if k not in ('class', 'style')]
        for k, v in props.items():
            d[k] = v
            if k not in order:
                order.append(k)
        parts = []
        for k in order:
            v = d[k]
            q = "'" if '"' in v else '"'
            parts.append(f'{k}={q}{v}{q}')
        return f'<{tag} ' + ' '.join(parts) + (f'{close}>' if not close else '/>')

    return TAG_RE.sub(fix, svg)


if __name__ == '__main__':
    for path in sys.argv[1:]:
        with open(path, encoding='utf-8') as f:
            s = f.read()
        with open(path, 'w', encoding='utf-8') as f:
            f.write(inline(s))
        print('inlined', path)
