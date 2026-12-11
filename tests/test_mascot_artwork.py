"""Keep the native and web mascot drawings in sync without personal data."""
from pathlib import Path
import re
from unittest import TestCase
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]


def normalized(element, *, root=False):
    tag = element.tag.rsplit('}', 1)[-1]
    attrs = dict(element.attrib)
    if root:
        attrs = {'viewBox': attrs['viewBox']}
    return (tag, attrs, (element.text or '').strip(),
            [normalized(child) for child in element])


class MascotArtworkTests(TestCase):
    def test_web_and_mac_use_the_same_shapes_and_expressions(self):
        web = (ROOT / 'static/index.html').read_text()
        native = (ROOT / 'macos/Sources/FloatingPet.swift').read_text()
        web_svg = re.search(r'<svg class="work-donkey".*?</svg>', web, re.S)
        native_svg = re.search(r'static let source = #"""\s*(<svg.*?</svg>)\s*"""#', native, re.S)
        self.assertIsNotNone(web_svg)
        self.assertIsNotNone(native_svg)
        self.assertEqual(normalized(ET.fromstring(web_svg.group(0)), root=True),
                         normalized(ET.fromstring(native_svg.group(1)), root=True))

    def test_rest_variants_and_reduced_motion_have_matching_artwork(self):
        web = (ROOT / 'static/index.html').read_text()
        css = (ROOT / 'static/style.css').read_text()
        for group in ('donkey-work-worry', 'donkey-rest-coffee', 'donkey-rest-phone',
                      'donkey-work-notes', 'donkey-rest-stretch'):
            self.assertIn('class="' + group + '"', web)
            self.assertIn('.' + group, css)
        self.assertIn('@media(prefers-reduced-motion:reduce)', css)
        reduced = css.rsplit('@media(prefers-reduced-motion:reduce)', 1)[1].split('\n', 1)[0]
        self.assertIn('animation:none!important', reduced)
        appearance = (ROOT / 'static/appearance.js').read_text()
        self.assertIn('reduceMotion.matches ? 0 : previewAction', appearance)
        self.assertIn('reduceMotion.matches ? 0 : Math.floor', appearance)
