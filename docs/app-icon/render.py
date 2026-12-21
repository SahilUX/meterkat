#!/usr/bin/env python3
"""Check shipped icon geometry. Needs Python 3, Pillow, CairoSVG and libcairo.

Run from any directory. Optional --output writes masked previews (never commit
these PNGs). Apple positions are read from icon.json; Android paths and group
transforms are read from the shipped vectors, including monochrome variants.
Clearance uses square-pixel erosion, matching the conservative reference method.
"""
import argparse
import io
import json
from pathlib import Path
import xml.etree.ElementTree as ET

import cairosvg
from PIL import Image, ImageChops, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
SIZE = 1024
ANDROID = '{http://schemas.android.com/apk/res/android}'
# The signature's outline is never redrawn: every shipped copy must equal the canonical one.
SIGNATURE = next(p.get('d') for p in ET.parse(ROOT/'Icon/meterkat.svg').getroot().iter()
                 if (p.get('d') or '').startswith('M73.04'))


def raster(svg):
    return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=svg.encode(),
                       output_width=SIZE, output_height=SIZE))).convert('RGBA')


def svg(content, grid=88):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {grid} {grid}">{content}</svg>'


def clearance(sdot_alpha, mask):
    ink = sdot_alpha.point(lambda a: 255 if a > 8 else 0)
    edge = mask.point(lambda a: 255 if a > 127 else 0)
    if ImageChops.subtract(ink, edge).getbbox():
        outside, grown = 0, edge
        while ImageChops.subtract(ink, grown).getbbox():
            grown = grown.filter(ImageFilter.MaxFilter(3))
            outside += 1
        return -outside
    margin, shrunk = 0, edge
    while True:
        shrunk = shrunk.filter(ImageFilter.MinFilter(3))
        if ImageChops.subtract(ink, shrunk).getbbox():
            return margin
        margin += 1


def mask(platform):
    if platform == 'iOS':
        path = (Path(__file__).parent / 'ios-mask-1024.path').read_text().strip()
        return raster(svg(f'<path fill="white" d="{path}"/>', 1024)).getchannel('A')
    if platform == 'macOS':
        # Pad outside the canvas so erosion also measures its straight edges.
        return Image.new('L', (SIZE, SIZE), 255)
    radius = 33 / 108 if platform in ('Android', 'Wear') else .5
    return raster(svg(f'<circle cx="54" cy="54" r="{108*radius}" fill="white"/>', 108)).getchannel('A')


def android(path, only_mark=False):
    root = ET.parse(path).getroot()
    def convert(node):
        a = {k.removeprefix(ANDROID): v for k, v in node.attrib.items()}
        if node.tag == 'group':
            return (f'<g transform="translate({a.get("translateX",0)} {a.get("translateY",0)}) '
                    f'scale({a.get("scaleX",1)} {a.get("scaleY",1)})">'
                    + ''.join(convert(c) for c in node) + '</g>')
        if node.tag != 'path' or (only_mark and a['pathData'] != SIGNATURE):
            return ''
        fill = a.get('fillColor', 'none')
        if fill.startswith('@'): fill = 'none'
        return (f'<path d="{a["pathData"]}" fill="{fill}" '
                f'stroke="{a.get("strokeColor","none")}" stroke-width="{a.get("strokeWidth",0)}" stroke-linecap="round"/>')
    result = raster(svg(''.join(convert(c) for c in root), 108))
    if only_mark and not result.getbbox():
        raise ValueError(f'Canonical signature missing or altered in {path}')
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()

    rows = []
    for platform in ('iOS', 'watchOS', 'macOS'):
        bundle = ROOT / ('Icon/AppIcon.icon' if platform == 'macOS' else f'Icon/{platform}/AppIcon.icon')
        config = json.loads((bundle/'icon.json').read_text())
        art, mark = '', ''
        for layer in config['groups'][0]['layers']:
            position = layer.get('position', {'scale': 1, 'translation-in-points': [0, 0]})
            for specialization in layer.get('position-specializations', []):
                if specialization.get('platform') == platform:
                    position = specialization['value']
            x, y = position['translation-in-points']
            image_name = layer['image-name']
            for specialization in layer.get('image-name-specializations', []):
                if specialization.get('platform') == platform:
                    image_name = specialization['value']
            content = ET.parse(bundle/'Assets'/image_name).getroot()
            if layer['name'] == 'mark' and [c.get('d') for c in content] != [SIGNATURE]:
                raise ValueError(f'Signature in {bundle.name}/{image_name} for {platform} is not canonical')
            body = ''.join(ET.tostring(c, encoding='unicode') for c in content)
            body = f'<g transform="translate({44+x*88/1024} {44+y*88/1024}) scale({position["scale"]}) translate(-44 -44)">{body}</g>'
            art += body
            if layer['name'] == 'mark': mark += body
        rows.append((platform, platform, raster(svg(art)), raster(svg(mark))))
    for module, platform in (('app', 'Android'), ('wear', 'Wear')):
        for variant in ('ic_meterkat', 'ic_meterkat_monochrome'):
            path = ROOT/f'Android/{module}/src/main/res/drawable/{variant}.xml'
            rows.append((f'{platform}/{variant}', platform, android(path), android(path, True)))
    failed = False
    print('| Platform / appearance | S. clearance |\n|---|---:|')
    for label, platform, art, mark in rows:
        m = mask(platform)
        # Black border ensures the full-canvas Mac mask has an erodible edge.
        from PIL import ImageOps
        gap = clearance(ImageOps.expand(mark.getchannel('A'), 1), ImageOps.expand(m, 1)) / SIZE
        print(f'| {label} | {gap:+.1%} |')
        failed |= gap < .03
        if args.output:
            args.output.mkdir(parents=True, exist_ok=True)
            background = Image.new('RGBA', art.size, '#ffb000')
            background.alpha_composite(art)
            background.putalpha(m)
            for size in (1024, 60):
                background.resize((size,size), Image.Resampling.LANCZOS).save(args.output/f'{label.replace("/","-")}-{size}.png')
    raise SystemExit(1 if failed else 0)


if __name__ == '__main__':
    main()
