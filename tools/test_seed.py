"""Tests for the totals in seed.py (#92). Run from the project root:

    python -m unittest discover tools
"""

import unittest

import seed


def patient(location, status):
    return {"currentLocation": location, "status": status}


class CountTotalsTest(unittest.TestCase):
    def test_counts_per_department_and_per_status(self):
        totals = seed.count_totals([
            patient("er", "Admitted"),
            patient("er", "In Treatment"),
            patient("icu", "In Treatment"),
        ])
        self.assertEqual(totals["byLocation"], {"er": 2, "icu": 1})
        self.assertEqual(totals["byStatus"], {"Admitted": 1, "In Treatment": 2})

    def test_discharged_patients_are_not_counted(self):
        totals = seed.count_totals([
            patient("er", "Admitted"),
            patient("ward-a", "Discharged"),
        ])
        self.assertEqual(totals["byLocation"], {"er": 1})
        self.assertEqual(totals["byStatus"], {"Admitted": 1})

    def test_no_patients_means_empty_totals(self):
        self.assertEqual(seed.count_totals([]), {"byLocation": {}, "byStatus": {}})

    def test_the_seed_patients(self):
        totals = seed.count_totals([
            patient(location, status)
            for _, _, _, _, location, status, _ in seed.PATIENTS
        ])
        # 15 patients, one of them discharged.
        self.assertEqual(sum(totals["byLocation"].values()), 14)
        self.assertEqual(sum(totals["byStatus"].values()), 14)
        self.assertNotIn("Discharged", totals["byStatus"])
        self.assertEqual(totals["byLocation"]["ward-b"], 3)


class AccountsTest(unittest.TestCase):
    def test_there_is_a_receptionist_test_account(self):
        roles = {account["email"]: account["role"] for account in seed.ACCOUNTS}
        self.assertEqual(roles["receptionist1@test.local"], "receptionist")


if __name__ == "__main__":
    unittest.main()
