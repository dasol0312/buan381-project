# How the best model is selected: an interactive activity

A single-page interactive activity for BUAN / ECON 381 (Predictive Analytics). It teaches model selection on two prediction problems:

- **Regression.** Predict hourly bike rentals in Seoul from weather and time conditions, to plan bike redistribution and staffing. Data: Seoul Bike Sharing Demand (UCI Machine Learning Repository #560).
- **Classification.** Predict whether a student completes the course, from early learning activity and background at the end of Week 12, to target academic support. Data: Open University Learning Analytics Dataset, module BBB 2014J (UCI #349).

For each task, the page explores the data, compares model candidates with a training / holdout partition and K-fold cross-validation, and then tunes or regularizes each model. Every model is estimated live in the browser.

**Live page:** https://dasol0312.github.io/buan381-project/

## Open the activity

Open `index.html` in a current browser, either by double-clicking it or from the live page. It needs no server and no internet connection, because the data are embedded in the page. The default settings are seed 10, 70% training, and K = 5 folds.

## Repository contents

```
index.html          the interactive activity (HTML, CSS, JavaScript, and data in one file)
codebook.md         data sources, variable definitions, and every cleaning step
prompt-log.md       the AI prompts that produced the page
data/
  raw/                              original downloads from UCI, as zip files (not modified)
  seoul_bike_clean.csv              cleaned regression data (8,448 rows)
  oulad_bbb2014j_clean.csv          cleaned classification data (1,720 rows)
  partition_seed10_train70_k5.csv   training rows and fold numbers exported from the page
  page_values_default.csv           the 308 values the page computes at the default settings
  replication_results_R.csv         values produced by replication.R
  replication_results_py.csv        values produced by replication.py
scripts/
  replication.R       reproduces the page's numbers in R
  replication.py      reproduces the page's numbers in Python
  clean_seoul_bike.R  raw bike data to cleaned CSV
  clean_oulad.R       raw OULAD files to cleaned CSV
  embed_data.py       copies the cleaned CSV files into index.html
```

## Run the replication scripts

Both scripts reproduce every coefficient and every error in the page's two benchmark tables (Parts 3 and 7) and two tuning tables (Parts 4 and 8) at the default settings. They use the same training rows and folds as the page, read from `data/partition_seed10_train70_k5.csv`.

**R** (base R only, no packages to install):

```
Rscript scripts/replication.R
```

**Python** (needs numpy, pandas, scipy, and statsmodels):

```
pip install numpy pandas scipy statsmodels
python3 scripts/replication.py
```

Run them from the repository folder. Each script prints a table of its value, the page's value, and the difference, and flags any difference beyond three significant digits. It also saves its values to `data/replication_results_R.csv` or `data/replication_results_py.csv`. If the other script's results file is present, it also compares R with Python. With the files in this repository, both scripts report 308 values compared and 0 flagged.

## Rebuild the cleaned data (optional)

The cleaned CSV files are already in `data/`. To rebuild them from the original downloads, unzip both files in `data/raw/` into `data/raw/unzipped/`, then run these commands from the repository folder:

```
Rscript scripts/clean_seoul_bike.R
Rscript scripts/clean_oulad.R          # needs the data.table package
python3 scripts/embed_data.py          # copies the cleaned data into index.html
```

`data/raw/unzipped/` is not in the repository, because one OULAD file (`studentVle.csv`, 433 MB) is larger than GitHub's file size limit.

## Data sources and licenses

- Seoul Bike Sharing Demand, UCI Machine Learning Repository #560, https://archive.ics.uci.edu/dataset/560/seoul+bike+sharing+demand. Sathishkumar V E, Park, J., and Cho, Y. (2020). Using data mining techniques for bike sharing demand prediction in metropolitan city. *Computer Communications*, 153, 353–366. License: CC BY 4.0.
- Open University Learning Analytics Dataset, UCI Machine Learning Repository #349, https://archive.ics.uci.edu/dataset/349/open+university+learning+analytics+dataset. Kuzilek, J., Hlosta, M., and Zdrahal, Z. (2017). Open University Learning Analytics dataset. *Scientific Data*, 4, 170171. License: CC BY 4.0.
