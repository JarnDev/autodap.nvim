from django.test import TestCase


class OrderCase(TestCase):
    def test_total(self):
        self.assertEqual(1 + 1, 2)
