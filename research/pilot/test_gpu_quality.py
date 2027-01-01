import unittest

from gpu_quality import classify


class TemperatureQuality(unittest.TestCase):
    def test_paired_low_requires_both_eligible_sensors(self):
        temperatures = {'mapping': 'base-m2-v1', 'gpu': {'sensorsC': {'Tg0f': 4.6079998}}}
        self.assertEqual(classify(temperatures), 'incomplete')
        sensors = temperatures['gpu']['sensorsC']
        sensors['Tg0n'] = 4.608
        self.assertEqual(classify(temperatures), 'paired 4.608')
        sensors['Tg0n'] = 42
        self.assertEqual(classify(temperatures), 'other low')
        sensors['Tg0f'] = 39
        self.assertEqual(classify(temperatures), 'ordinary')
        temperatures['mapping'] = 'unknown'
        self.assertEqual(classify(temperatures), 'unmapped')
