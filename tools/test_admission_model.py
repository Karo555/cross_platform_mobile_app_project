"""Tests for admission_model.py. Run from the project root:

    python -m unittest discover tools
"""

import unittest

import admission_model as am


class AdmissionModelTest(unittest.TestCase):
    def test_fit_finds_a_known_linear_rule(self):
        starts = dict(zip(am.DEPARTMENTS, (10, 20, 30, 40)))
        rows = [
            {"department": d, "patients": p, "hour": h,
             "wait": starts[d] + 5 * p + 15 * am.is_night(h)}
            for d in starts for p in range(4) for h in (3, 12)
        ]
        model = am.fit(rows)
        for department, minutes in starts.items():
            self.assertAlmostEqual(
                model["departmentMinutes"][department], minutes)
        self.assertAlmostEqual(model["minutesPerPatient"], 5)
        self.assertAlmostEqual(model["nightMinutes"], 15)

    def test_fit_rejects_data_without_every_department(self):
        with self.assertRaises(ValueError):
            am.fit([{"department": "icu", "patients": 1, "hour": 1, "wait": 9}])

    def test_beats_both_averages_on_every_seed(self):
        for seed in range(10):
            with self.subTest(seed=seed):
                _, results = am.train_and_evaluate(seed)
                for guess in ("departmentAverage", "overallAverage"):
                    for metric in ("mae", "rmse"):
                        self.assertLess(results["model"][metric],
                                        results[guess][metric])

    def test_no_estimate_outside_the_training_data(self):
        model, _ = am.train_and_evaluate()
        self.assertIsNotNone(am.predict(model, "icu", 0, 0))
        self.assertIsNotNone(am.predict(model, "icu", am.MAX_PATIENTS, 23))
        self.assertIsNone(am.predict(model, "radiology", 3, 12))
        self.assertIsNone(am.predict(model, "icu", am.MAX_PATIENTS + 1, 12))
        self.assertIsNone(am.predict(model, "icu", -1, 12))
        self.assertIsNone(am.predict(model, "icu", 3, 24))

    def test_night_is_22_to_6(self):
        self.assertEqual([h for h in range(24) if am.is_night(h)],
                         [0, 1, 2, 3, 4, 5, 22, 23])

    def test_saved_model_is_up_to_date(self):
        self.assertEqual(am.MODEL_FILE.read_text(encoding="utf-8"),
                         am.as_json(*am.train_and_evaluate()))


if __name__ == "__main__":
    unittest.main()
