import unittest

import machines

LINUX = """cores 4
load 5.50 {five} 3.40 2/1131 577194
MemTotal:        8000000 kB
MemAvailable:    2000000 kB
SwapTotal:       4194304 kB
SwapFree:        2097152 kB
disk 202996 202996 0
disk 122944860 70000000 30000000
up 14283016.17 47439499.39
temperature 57300
cpu  1000 0 500 8000 200 0 0 0 0 0
cpu  1050 0 500 8040 210 0 0 0 0 0
"""
MAC = """cores 15
load {{ 2.28 3.54 3.72 }}
memory 25769803776
page 16384
swap total = 15360.00M  used = 2048.00M  free = 1309.75M  (encrypted)
Mach Virtual Memory Statistics: (page size of 16384 bytes)
"Translation faults":                     9755040282.
Pages wired down:                             300000.
Pages purgeable:                               50000.
Anonymous pages:                              650000.
Pages occupied by compressor:                 100000.
disk 971298980 732294580 106431724
up 518400
idle  94
""".replace("{{", "{").replace("}}", "}")


class Machines(unittest.TestCase):
    def test_linux(self):
        f = machines.parse(LINUX.format(five="4.60"))
        self.assertAlmostEqual(f["cpu"], 0.5, msg="Waiting for a disk is idle time")
        self.assertAlmostEqual(f["disk"], 0.7, msg="The largest volume counts")
        self.assertAlmostEqual(f["memory"], 0.75)
        self.assertEqual(f["swap"], 2 * machines.GIB)
        self.assertEqual(f["temperature"], 57.3)
        self.assertTrue(f["overloaded"])
        self.assertFalse(machines.parse(LINUX.format(five="3.90"))["overloaded"], "A short spike is no warning")

    def test_mac(self):
        f = machines.parse(MAC)
        self.assertEqual(f["load"], [2.28, 3.54, 3.72])
        self.assertAlmostEqual(f["cpu"], 0.06)
        self.assertEqual(f["memory_used"], 1_000_000 * 16384)
        self.assertEqual(f["swap"], 2 * machines.GIB)
        self.assertTrue(f["disk_low"])

    def test_page_and_summary(self):
        found = [
            {"name": "pi", "online": True, "figures": machines.parse(LINUX.format(five="4.60"))},
            {"name": "mac", "online": True, "figures": machines.parse(MAC)},
            {"name": "locked", "online": True, "problem": "Permission <denied>."},
            {"name": "away", "online": False, "seen": "0001-01-01T00:00:00Z"},
        ]
        page = machines.page(found, None)
        self.assertIn("138%", page)
        self.assertIn("Permission &lt;denied&gt;.", page)
        self.assertIn(">Offline<", page)
        self.assertEqual(
            machines.summary(found, None),
            "pi has more work than cores, with a load of 5.5 on 4. mac has 102 GiB of storage left. "
            "locked gave no figures: Permission <denied>. away is offline.")


if __name__ == "__main__":
    unittest.main()
