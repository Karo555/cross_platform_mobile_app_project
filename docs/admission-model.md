# Admission time model (#87)

A simple model that estimates how long a patient waits, in minutes, from arriving until they are admitted to a department. First version, not connected to the app yet.

**It is trained on made-up data only.** The waits come from rules we invented in `tools/admission_model.py`. The errors below show that the method works on that data. They say nothing about waits in a real hospital, and the estimate must not be used for real decisions.

## Inputs

| Input | Meaning | In the app today? |
|---|---|---|
| Department | Where the patient will be admitted: `ward-a`, `ward-b`, `icu` or `surgery` | No. We store where a patient is, not where they are waiting to go |
| Patients in that department | How many are there on arrival, 0 to 12, without discharged patients | Yes, can be counted from the patient list (#86) |
| Hour of arrival | Only used as night (22:00 to 06:00) or day | No. The schema has `admissionDate` but no arrival time |

Age and condition are left out on purpose: the model does not need health information to show the idea.

## How it works

Linear regression, so the estimate is a sum that can be explained:

> starting minutes of the department + 14.2 × patients already there + 25.1 if it is night

| Department | Starting minutes |
|---|---|
| `ward-a` | 14.1 |
| `ward-b` | 25.5 |
| `icu` | 31.4 |
| `surgery` | 57.9 |

Example: Ward A with 5 patients, arriving at 14:00, gives 14.1 + 14.2 × 5 = about 85 minutes.

There is **no estimate** for any other department, for more than 12 patients, or for an invalid hour. The app has to show its fallback then.

## Error

2000 synthetic admissions: 1500 to train, 500 to test. The average wait in the test data is 126 minutes.

| Estimate | Average error (MAE) | RMSE |
|---|---|---|
| **The model** | **26.7 min** | **34.7 min** |
| Always the department's average wait | 52.1 min | 63.4 min |
| Always the overall average wait | 52.0 min | 64.4 min |

With 20 other random data sets, the model's average error is between 24.3 and 28.3 minutes.

## Known limits

- The data is invented, see above. Real use would need real waits, and new training and testing.
- One "minutes per patient" value is shared by all departments, although the invented rules differ per department.
- Waits rise faster in a full department, which a straight line cannot follow. The average error is 18 minutes with 0 to 3 patients and 35 minutes with 9 to 12.

## Run it

Python 3.10+, no packages needed:

```sh
python tools/admission_model.py           # train and print the errors
python tools/admission_model.py --write   # also save tools/admission_model.json
python -m unittest discover tools         # tests, not part of CI yet
```

`tools/admission_model.json` holds the numbers above, so the app or the backend can use the model without Python. After changing the script, run it with `--write` and update this page.

## To decide (#87)

1. **Arrival time:** add a field such as `arrivedAt` to `patients`, and decide who sets it.
2. **Department the patient is waiting for:** add a field, or let staff pick it when they ask for an estimate.
3. **Where it runs:** proposal is in the app. It is one short sum, and Cloud Functions are not available on our Spark plan (#22).
