"""Run platform-neutral, fictional work and paid-leave examples against Python."""
from datetime import datetime
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from backend.domain.core import summarize

FIXTURES = ROOT / 'tests' / 'fixtures' / 'portable_calculations.json'


def timestamp(value):
    parsed = datetime.fromisoformat(value.replace('Z', '+00:00'))
    if parsed.tzinfo is None:
        raise ValueError('Fixtures must specify a timezone')
    return parsed.timestamp()


def expand_streams(streams):
    """Streams describe equally spaced observations, including both endpoints."""
    observations = []
    for stream in streams:
        start, end = timestamp(stream['start']), timestamp(stream['end'])
        step = stream['step_seconds']
        if type(step) is not int or step <= 0 or end < start or (end - start) % step:
            raise ValueError('Invalid sample stream')
        for offset in range(0, int(end - start) + 1, step):
            observations.append({'ts': start + offset, 'state': stream['state']})
    return sorted(observations, key=lambda sample: sample['ts'])


class PortableCalculationExamples(unittest.TestCase):
    def test_portable_examples(self):
        fixture = json.loads(FIXTURES.read_text(encoding='utf-8'))
        self.assertEqual(fixture['fixture_format'], 1)
        cases = fixture['cases']
        self.assertGreaterEqual(len(cases), 1)
        self.assertEqual(len(cases), len({case['id'] for case in cases}))
        for case in cases:
            with self.subTest(case=case['id']):
                settings = {**fixture['base_settings'], **case.get('settings', {})}
                result = summarize(expand_streams(case['streams']), settings,
                                   case['period'], timestamp(case['now']))
                for key, expected in case['expected'].items():
                    with self.subTest(field=key):
                        if isinstance(expected, (int, float)) and not isinstance(expected, bool):
                            self.assertIsNotNone(result[key])
                            self.assertAlmostEqual(result[key], expected, places=8)
                        else:
                            self.assertEqual(result[key], expected)
                for key, expected in case.get('expected_today', {}).items():
                    self.assertEqual(result['period_days'][-1][key], expected)


if __name__ == '__main__':
    unittest.main()
