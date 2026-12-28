"""Admission time model (#87): estimates how long a patient waits.

ONLY SYNTHETIC DATA. The waits below come from rules made up in this file, so
the model shows that the approach works, not how long anyone really waits.
See docs/admission-model.md.

Usage (from the project root, Python 3.10+, no packages needed):

    python tools/admission_model.py           # train, evaluate, print
    python tools/admission_model.py --write   # also save admission_model.json

The same seed always gives the same data, model and errors.
"""

import argparse
import json
import math
import random
from pathlib import Path

MODEL_FILE = Path(__file__).with_name("admission_model.json")
SEED = 87
SAMPLES = 2000
TEST_SHARE = 0.25

# Departments a patient is admitted to, as `locations` IDs (docs/schema.md).
# The others (er, radiology, laboratory) get no estimate.
# Made up: (minutes when empty, extra minutes per patient already there).
DEPARTMENTS = {
    "ward-a": (35, 7),
    "ward-b": (45, 7),
    "icu": (20, 12),
    "surgery": (60, 10),
}
MAX_PATIENTS = 12
NIGHT_EXTRA = 25  # made up: fewer staff between 22:00 and 06:00


def is_night(hour):
    return hour >= 22 or hour < 6


def make_admissions(count, rng):
    """Synthetic admissions. On purpose not exactly what the model assumes:
    waits rise faster in a full department, and a few are much longer."""
    rows = []
    for _ in range(count):
        department = rng.choice(list(DEPARTMENTS))
        patients = rng.randint(0, MAX_PATIENTS)
        hour = rng.randrange(24)
        base, per_patient = DEPARTMENTS[department]
        wait = base + per_patient * patients + 0.4 * patients**2
        if is_night(hour):
            wait += NIGHT_EXTRA
        wait *= rng.lognormvariate(0, 0.25)
        rows.append({"department": department, "patients": patients,
                     "hour": hour, "wait": wait})
    return rows


def features(row):
    """One number per coefficient: a starting point for each department,
    patients already there, and whether it is night."""
    return [float(row["department"] == d) for d in DEPARTMENTS] + [
        float(row["patients"]),
        float(is_night(row["hour"])),
    ]


def fit(rows):
    """Linear regression by least squares: solves (X'X) b = X'y."""
    xs = [features(r) for r in rows]
    size = len(xs[0])
    # Each line is one equation, with the right-hand side as last column.
    m = [[sum(x[i] * x[j] for x in xs) for j in range(size)]
         + [sum(x[i] * r["wait"] for x, r in zip(xs, rows))]
         for i in range(size)]
    for col in range(size):
        pivot = max(range(col, size), key=lambda i: abs(m[i][col]))
        if abs(m[pivot][col]) < 1e-9:
            raise ValueError("Not enough varied data to fit the model")
        m[col], m[pivot] = m[pivot], m[col]
        m[col] = [v / m[col][col] for v in m[col]]
        for i in range(size):
            if i != col:
                m[i] = [a - m[i][col] * b for a, b in zip(m[i], m[col])]
    values = [line[-1] for line in m]
    return {
        "departmentMinutes": dict(zip(DEPARTMENTS, values)),
        "minutesPerPatient": values[-2],
        "nightMinutes": values[-1],
        "maxPatients": MAX_PATIENTS,
    }


def predict(model, department, patients, hour):
    """Estimated wait in minutes, or None if the model cannot tell: for a
    department, patient count or hour it was not trained on."""
    if department not in model["departmentMinutes"]:
        return None
    if not 0 <= patients <= model["maxPatients"] or not 0 <= hour < 24:
        return None
    wait = (model["departmentMinutes"][department]
            + model["minutesPerPatient"] * patients
            + model["nightMinutes"] * is_night(hour))
    return max(0.0, wait)


def mean(values):
    values = list(values)
    return sum(values) / len(values)


def errors(estimates, rows):
    """Mean absolute error and root mean squared error, in minutes."""
    diffs = [e - r["wait"] for e, r in zip(estimates, rows)]
    return {"mae": mean(abs(d) for d in diffs),
            "rmse": math.sqrt(mean(d * d for d in diffs))}


def train_and_evaluate(seed=SEED):
    """Fits on 75% of the data and measures the error on the other 25%, next
    to two simpler guesses the model has to beat."""
    rows = make_admissions(SAMPLES, random.Random(seed))
    split = int(len(rows) * (1 - TEST_SHARE))
    train, test = rows[:split], rows[split:]
    model = fit(train)

    average = mean(r["wait"] for r in train)
    by_department = {
        d: mean(r["wait"] for r in train if r["department"] == d)
        for d in DEPARTMENTS
    }
    results = {
        "model": errors([predict(model, r["department"], r["patients"],
                                 r["hour"]) for r in test], test),
        "departmentAverage": errors(
            [by_department[r["department"]] for r in test], test),
        "overallAverage": errors([average] * len(test), test),
    }
    return model, results


def rounded(value):
    if isinstance(value, dict):
        return {k: rounded(v) for k, v in value.items()}
    return round(value, 2) if isinstance(value, float) else value


def as_json(model, results):
    return json.dumps(rounded({
        "note": "Trained on synthetic data only. Not for real decisions.",
        "seed": SEED,
        "model": model,
        "testErrorMinutes": results,
    }), indent=2) + "\n"


def main():
    parser = argparse.ArgumentParser(
        description="Train the admission time model on synthetic data.")
    parser.add_argument("--write", action="store_true",
                        help=f"save the model to {MODEL_FILE.name}")
    args = parser.parse_args()

    model, results = train_and_evaluate()
    print(as_json(model, results), end="")

    # One split can be lucky, so repeat with other data.
    maes = [train_and_evaluate(seed)[1]["model"]["mae"] for seed in range(20)]
    print(f"Model MAE over 20 other seeds: "
          f"{min(maes):.1f} to {max(maes):.1f} minutes")
    if args.write:
        MODEL_FILE.write_text(as_json(model, results), encoding="utf-8")
        print(f"Saved {MODEL_FILE}")


if __name__ == "__main__":
    main()
