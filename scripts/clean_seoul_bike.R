# Clean the Seoul Bike Sharing Demand data (Task 1: regression)
# Input : data/raw/unzipped/SeoulBikeData.csv  (read only, never modified)
# Output: data/seoul_bike_clean.csv
# Run from the project root:  Rscript scripts/clean_seoul_bike.R

raw_path   <- "data/raw/unzipped/SeoulBikeData.csv"
clean_path <- "data/seoul_bike_clean.csv"

# The raw header is Latin-1 encoded (the degree sign in "Temperature(°C)")
bike <- read.csv(raw_path, fileEncoding = "latin1", check.names = FALSE,
                 stringsAsFactors = FALSE)
cat("Step 0  raw data:", nrow(bike), "rows x", ncol(bike), "columns\n")

# ---- Step 1: rename every column to snake_case (drops unit symbols) --------
new_names <- c(
  "Date"                           = "date",
  "Rented Bike Count"              = "rented_bike_count",
  "Hour"                           = "hour",
  "Temperature(°C)"           = "temperature",
  "Humidity(%)"                    = "humidity",
  "Wind speed (m/s)"               = "wind_speed",
  "Visibility (10m)"               = "visibility",
  "Dew point temperature(°C)" = "dew_point_temperature",
  "Solar Radiation (MJ/m2)"        = "solar_radiation",
  "Rainfall(mm)"                   = "rainfall",
  "Snowfall (cm)"                  = "snowfall",
  "Seasons"                        = "seasons",
  "Holiday"                        = "holiday",
  "Functioning Day"                = "functioning_day"
)
stopifnot(setequal(names(new_names), names(bike)))
names(bike) <- new_names[names(bike)]
cat("Step 1  renamed", length(new_names), "columns:", nrow(bike), "rows x",
    ncol(bike), "columns\n")

# ---- Step 2: count missing values and duplicate rows -----------------------
na_by_col <- colSums(is.na(bike) | trimws(as.matrix(bike)) == "")
cat("Step 2  missing values per column:\n"); print(na_by_col)
cat("        total missing cells:", sum(na_by_col), "\n")
cat("        fully duplicated rows:", sum(duplicated(bike)), "\n")
cat("        duplicated date + hour:", sum(duplicated(bike[, c("date", "hour")])), "\n")

# ---- Step 3: drop hours when the system was not operating ------------------
cat("        Functioning Day counts:\n"); print(table(bike$functioning_day))
bike <- bike[bike$functioning_day == "Yes", ]
cat("Step 3  kept functioning_day == 'Yes':", nrow(bike), "rows x",
    ncol(bike), "columns\n")

# ---- Step 4: keep only the output and inputs listed in the proposal --------
keep <- c("rented_bike_count",                        # output
          "temperature", "humidity", "wind_speed", "visibility",
          "solar_radiation", "rainfall", "snowfall", "hour",
          "seasons", "holiday")                       # inputs
bike <- bike[, keep]
cat("Step 4  kept proposal variables:", nrow(bike), "rows x",
    ncol(bike), "columns\n")

# ---- Step 5: drop rows with humidity == 0 (sensor error) -------------------
# Relative humidity of 0 % is physically impossible; the surrounding hours read
# 30-74 % and the dew point stays normal, so these readings are errors.
cat("        humidity == 0 rows:", sum(bike$humidity == 0), "\n")
bike <- bike[bike$humidity != 0, ]
cat("Step 5  dropped humidity == 0:", nrow(bike), "rows x",
    ncol(bike), "columns\n")

# ---- Outlier report on the final data (printed only; nothing removed) ------
num_vars <- c("rented_bike_count", "temperature", "humidity", "wind_speed",
              "visibility", "solar_radiation", "rainfall", "snowfall")
cat("Outlier report (1.5 x IQR rule and |z| > 3):\n")
for (v in num_vars) {
  x  <- bike[[v]]
  q  <- quantile(x, c(0.25, 0.75))
  lo <- q[1] - 1.5 * diff(q); hi <- q[2] + 1.5 * diff(q)
  cat(sprintf("  %-18s IQR fence [%g, %g]  outside: %4d  |z|>3: %4d  max: %g\n",
              v, lo, hi, sum(x < lo | x > hi),
              sum(abs(x - mean(x)) > 3 * sd(x)), max(x)))
}

write.csv(bike, clean_path, row.names = FALSE, fileEncoding = "UTF-8")
cat("Wrote", clean_path, "\n")
