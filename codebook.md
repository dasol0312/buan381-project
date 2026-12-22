# Codebook

## Task 1 (regression): Seoul Bike Sharing Demand

### Source

| Item | Detail |
|---|---|
| Dataset | Seoul Bike Sharing Demand |
| Repository | UCI Machine Learning Repository, dataset #560: <https://archive.ics.uci.edu/dataset/560/seoul+bike+sharing+demand> |
| License | CC BY 4.0 |
| Collected by | Seoul Metropolitan Government public bike rental records (Seoul Bike), merged with hourly weather data from the Korea Meteorological Administration |
| Period | 1 Dec 2017 – 30 Nov 2018 |
| Citation | Sathishkumar V E, Jangwoo Park, and Yongyun Cho (2020). "Using data mining techniques for bike sharing demand prediction in metropolitan city." *Computer Communications*, 153, 353–366. |
| Raw file | `data/raw/seoul+bike+sharing+demand.zip` → `data/raw/unzipped/SeoulBikeData.csv` (Latin-1 encoding; never modified) |
| Cleaned file | `data/seoul_bike_clean.csv` (UTF-8) |
| Cleaning script | `scripts/clean_seoul_bike.R` (run from the project root: `Rscript scripts/clean_seoul_bike.R`) |
| Sample size | **8,448 rows × 11 columns** (cleaned; raw file has 8,760 rows × 14 columns) |
| One row | One hour of one day in Seoul, during operating hours of the rental system |

### Variables in the cleaned file

| Variable | Role | Type | Units | Definition | Raw name |
|---|---|---|---|---|---|
| `rented_bike_count` | Output | Numeric (integer) | bikes per hour | Number of bikes rented in that hour | `Rented Bike Count` |
| `temperature` | Input | Numeric | °C | Air temperature | `Temperature(°C)` |
| `humidity` | Input | Numeric | % | Relative humidity (10–98 after cleaning) | `Humidity(%)` |
| `wind_speed` | Input | Numeric | m/s | Wind speed | `Wind speed (m/s)` |
| `visibility` | Input | Numeric | 10 m | Visibility distance in units of 10 m (2000 = 20 km, the maximum recorded) | `Visibility (10m)` |
| `solar_radiation` | Input | Numeric | MJ/m² | Solar radiation | `Solar Radiation (MJ/m2)` |
| `rainfall` | Input | Numeric | mm | Rainfall in that hour | `Rainfall(mm)` |
| `snowfall` | Input | Numeric | cm | Snowfall in that hour | `Snowfall (cm)` |
| `hour` | Input | Numeric (integer) | hour of day | Hour of the day, 0–23 | `Hour` |
| `seasons` | Input | Categorical | — | Winter, Spring, Summer, Autumn | `Seasons` |
| `holiday` | Input | Categorical | — | Holiday, No Holiday | `Holiday` |

### Cleaning steps and row counts

| Step | Action | Rows | Columns |
|---|---|---|---|
| 0 | Read raw `SeoulBikeData.csv` | 8,760 | 14 |
| 1 | Renamed all 14 columns to snake_case, dropping unit symbols (see "Raw name" above; also `Date` → `date`, `Dew point temperature(°C)` → `dew_point_temperature`, `Functioning Day` → `functioning_day`). Units are recorded in the variable table instead. | 8,760 | 14 |
| 2 | Counted missing values and duplicates: 0 missing (NA or blank) cells in every column; 0 fully duplicated rows; 0 duplicated date + hour pairs. Nothing was removed or imputed. | 8,760 | 14 |
| 3 | Removed the 295 rows with `functioning_day` = "No" (hours when the rental system was not operating; every one of them has 0 rentals, so they reflect closure, not demand). | 8,465 | 14 |
| 4 | Kept only the output and the inputs listed in the approved proposal. Dropped `date`, `dew_point_temperature` (not in the proposal), and `functioning_day` (constant "Yes" after Step 3). | 8,465 | 11 |
| 5 | Removed the 17 rows with `humidity` = 0 % (sensor error; see "Humidity = 0 %" below). | 8,448 | 11 |

### Modeling decisions

- `hour` enters every model as one numeric input (0–23), not as 24 categories. Limitation: rentals peak twice a day (morning and evening commutes), so a linear model with a single `hour` slope cannot capture this pattern; flexible models such as k-nearest neighbors can. The activity states this limitation.
- `seasons` and `holiday` enter as indicator variables.

### Leakage check

None of the kept inputs is recorded after the rental count it would predict: the weather variables are measured in the same hour, and `hour`, `seasons`, and `holiday` are known in advance.

### Outlier report

Screened on the final cleaned data (after Step 5) with the 1.5 × IQR rule and |z| > 3. Apart from the humidity errors removed in Step 5, no rows were changed or removed for being outliers.

| Variable | Range | Outside 1.5 × IQR | \|z\| > 3 | Assessment |
|---|---|---|---|---|
| `rented_bike_count` | 2 – 3,556 | 152 (1.8%), all above 2,389 | 63 | Plausible. The highest counts are summer evening rush hours (hour 18, no rain). Right-skewed demand, not errors. |
| `temperature` | −17.8 – 39.4 °C | 0 | 0 | Plausible for Seoul. |
| `humidity` | 10 – 98 % | 0 | 0 | Plausible after removing the 17 rows at 0 % in Step 5 (see below). |
| `wind_speed` | 0 – 7.4 m/s | 154 (1.8%), all above 4.4 | 62 | Plausible windy hours (maximum 7.4 m/s is a moderate breeze). |
| `visibility` | 27 – 2,000 (×10 m) | 0 | 0 | Capped at 2,000 (20 km); 25% of rows sit exactly at the cap, so the distribution is left-skewed with a ceiling. |
| `solar_radiation` | 0 – 3.52 MJ/m² | 620 (7.3%) | 82 | Plausible: 49% of rows are 0 (night hours), so midday values look extreme. |
| `rainfall` | 0 – 35 mm | 516 (6.1%) | 91 | Plausible: 94% of hours are dry, so every rainy hour falls outside the fence. Maximum 35 mm/h is heavy rain. |
| `snowfall` | 0 – 8.8 cm | 443 (5.2%) | 171 | Plausible: 95% of hours have none, so every snowy hour falls outside the fence. |

**Humidity = 0 % (sensor error, removed in Step 5).** 17 rows, in short runs on 19, 21, 22, 27, and 28 May 2018 (hours 2–7). Relative humidity of 0 % is physically impossible at ground level. The next lowest value in the data is 10 %. The hours around each run read 30–74 %, and the dew point stays normal throughout. The rows were deleted rather than imputed.

### Other notes

- Each hour value 0–23 appears on 348–353 days.
- Season counts: 1,937 Autumn, 2,143 Spring, 2,208 Summer, 2,160 Winter. Holiday counts: 404 Holiday, 8,044 No Holiday.
- The approved proposal lists 8,760 hourly rows. That is the raw count before cleaning; the cleaned sample is 8,448 rows (295 closed hours and 17 humidity errors removed).

## Task 2 (classification): Open University Learning Analytics Dataset (OULAD)

### Source

| Item | Detail |
|---|---|
| Dataset | Open University Learning Analytics Dataset (OULAD) |
| Repository | UCI Machine Learning Repository, dataset #349: <https://archive.ics.uci.edu/dataset/349/open+university+learning+analytics+dataset> |
| License | CC BY 4.0 |
| Collected by | The Open University (UK): student demographics, registrations, assessment results, and Virtual Learning Environment (VLE) click logs for 7 modules, 2013–2014 |
| Citation | Kuzilek, J., Hlosta, M., and Zdrahal, Z. (2017). "Open University Learning Analytics dataset." *Scientific Data*, 4, 170171. |
| Raw files | `data/raw/open+university+learning+analytics+dataset.zip` → `data/raw/unzipped/*.csv` (missing values coded `?`; never modified). Used: `studentInfo.csv`, `studentRegistration.csv`, `assessments.csv`, `studentAssessment.csv`, `studentVle.csv` |
| Cleaned file | `data/oulad_bbb2014j_clean.csv` |
| Cleaning script | `scripts/clean_oulad.R` (run from the project root: `Rscript scripts/clean_oulad.R`; needs the `data.table` package) |
| Sample size | **1,720 students × 11 columns** (cleaned; BBB 2014J has 2,292 students before cleaning) |
| One row | One student in module BBB, presentation 2014J (starts October 2014, 262 days long), still registered at the end of Week 12 |
| Prediction time | End of Week 12 (day 83). Every input uses only information recorded through day 76 (end of Week 11). |

Dates in OULAD count days from the module start (day 0). Week 1 = days 0–6, so Week 11 ends on day 76 and Week 12 ends on day 83.

### Variables in the cleaned file

| Variable | Role | Type | Units | Definition | Built from |
|---|---|---|---|---|---|
| `completed` | Output | Binary (0/1) | — | 1 = Pass or Distinction, 0 = Fail or Withdrawn | `studentInfo.final_result` |
| `total_clicks` | Input | Numeric (integer) | clicks | Total VLE clicks from before the module start through day 76; 0 if no activity | `studentVle.sum_click` |
| `active_days` | Input | Numeric (integer) | days | Number of distinct days with at least one VLE click through day 76 (maximum possible 86, days −9 to 76); 0 if no activity | `studentVle.date` |
| `tma1_score` | Input | Numeric | points (0–100) | Score on TMA 1 (id 15020, due day 19, weight 0%) if submitted by day 76; otherwise 0 | `studentAssessment.score` |
| `tma2_score` | Input | Numeric | points (0–100) | Score on TMA 2 (id 15021, due day 54, weight 10%) if submitted by day 76; otherwise 0 | `studentAssessment.score` |
| `tma1_days_late` | Input | Numeric (integer) | days | `date_submitted` − 19 (negative = early) if submitted by day 76; otherwise 57 | `studentAssessment.date_submitted` |
| `tma2_days_late` | Input | Numeric (integer) | days | `date_submitted` − 54 (negative = early) if submitted by day 76; otherwise 22 | `studentAssessment.date_submitted` |
| `date_registration` | Input | Numeric (integer) | days | Day the student registered, relative to the module start (negative = before the start) | `studentRegistration.date_registration` |
| `studied_credits` | Input | Numeric (integer) | credits | Total credits of all modules the student was taking | `studentInfo.studied_credits` |
| `num_of_prev_attempts` | Input | Numeric (integer) | attempts | Number of previous attempts at this module | `studentInfo.num_of_prev_attempts` |
| `highest_education` | Input | Categorical | — | Highest education on entry, in 3 groups: Below A Level (749), A Level (729), HE or higher (242). See Step 7. | `studentInfo.highest_education` |

### Cleaning steps and row counts

| Step | Action | Rows | Columns |
|---|---|---|---|
| 0 | Read raw `studentInfo.csv` (32,593 × 12) and `studentRegistration.csv` (32,593 × 5); later steps also read `assessments.csv`, `studentAssessment.csv`, and `studentVle.csv` | 32,593 | — |
| 1 | Kept `code_module` = "BBB" and `code_presentation` = "2014J" in both tables, then joined them on `id_student` (one row per student, no duplicates). | 2,292 | 14 |
| 2 | Kept students still registered at the end of Week 12: no `date_unregistration` (1,556) or one on day 84 or later (167). Removed 569: 240 who unregistered on or before day 0 and 329 who unregistered on days 1–83. | 1,723 | 14 |
| 3 | Removed 3 students who submitted TMA 1 (id 15020) by day 76 but have no recorded score (`score` = `?`). | 1,720 | 14 |
| 4 | Added a score and a days-late column for each assessment due by day 76: TMA 1 (id 15020, due day 19) and TMA 2 (id 15021, due day 54). Only submissions made by day 76 count. Students with no submission by day 76 get score 0 and days late = 76 − due date: TMA 1 filled for 85 students (`tma1_days_late` = 57), TMA 2 filled for 173 students, 13 of whom submitted after day 76 (`tma2_days_late` = 22). | 1,720 | 18 |
| 5 | Added `total_clicks` and `active_days` from `studentVle.csv`, using only rows with `date` ≤ 76 (187,070 of the 430,025 BBB 2014J rows for these students; the earliest is day −9). 35 students have no VLE activity by day 76 and get 0 for both. | 1,720 | 20 |
| 6 | Built `completed`: 1 for Pass (972) or Distinction (180), 0 for Fail (389) or Withdrawn (179). | 1,720 | 21 |
| 7 | Merged `highest_education` from 5 categories into 3: "No Formal quals" (14) + "Lower Than A Level" (735) → "Below A Level" (749); "A Level or Equivalent" (729) → "A Level"; "HE Qualification" (237) + "Post Graduate Qualification" (5) → "HE or higher" (242). The two small categories could be missing from a training partition or fold entirely, which would leave an all-zero indicator column and make the LPM, logit, and probit impossible to estimate. Each merge joins a category to its nearest education level. | 1,720 | 21 |
| 8 | Kept only the output and the inputs listed in the approved proposal. Dropped identifiers (`code_module`, `code_presentation`, `id_student`), `final_result` (replaced by `completed`), `date_unregistration` (leakage, see below), and the inputs not in the proposal (`gender`, `region`, `imd_band`, `age_band`, `disability`). | 1,720 | 11 |

Class balance: 1,152 students with `completed` = 1 (67.0%) and 568 with `completed` = 0 (33.0%). Predicting 1 for everyone gives 67.0% accuracy, the benchmark every model must beat.

### Leakage check

- `final_result` defines the output and is not an input.
- `date_unregistration` is dropped: every kept student who unregistered did so on day 84 or later, so it records an event that happens after the prediction time (day 83).
- Assessment scores, submission dates, and VLE clicks after day 76 are excluded (Steps 4 and 5). The exam and TMAs 3–5 are due after day 76 and are not used.
- `date_registration` (latest day 44), `studied_credits`, `num_of_prev_attempts`, and `highest_education` are known at registration.

### Notes (no change made)

- 13 kept students have `final_result` = "Withdrawn" but no `date_unregistration`. They are kept on purpose: at the end of Week 12 they were still registered as far as the records show, and their later withdrawal is an outcome that is not known at that point.
- No BBB 2014J submission has `is_banked` = 1, so every score comes from this presentation.
- TMA 1 scores are almost all 100 (pass) or 1 (not passed); only 17 of the raw scores for these students fall between 2 and 99. With weight 0%, it appears to be a practice assignment marked pass/fail.
- The approved proposal lists BBB 2014J as 2,292 students. That is the count before cleaning; the cleaned sample is 1,720.
