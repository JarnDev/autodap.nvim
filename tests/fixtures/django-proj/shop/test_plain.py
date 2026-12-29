from django.test import SimpleTestCase


def test_plain():
    assert 1 + 1 == 2


class PlainCase(SimpleTestCase):
    def test_method(self):
        self.assertEqual(1 + 1, 2)
