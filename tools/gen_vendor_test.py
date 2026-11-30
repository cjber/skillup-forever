import unittest

import gen_vendor


class SoldItemsTest(unittest.TestCase):
    def test_an_item_needs_a_vendor_row(self):
        sold = gen_vendor.sold_items([{"item": "2318"}], [{"item": "4400"}])
        self.assertEqual(sold, {2318, 4400})
        self.assertNotIn(15409, sold)


if __name__ == "__main__":
    unittest.main()
