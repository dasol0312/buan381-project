# Clean the OULAD data (Task 2: classification)
# Input : data/raw/unzipped/studentInfo.csv, studentRegistration.csv,
#         assessments.csv, studentAssessment.csv, studentVle.csv (read only)
# Output: data/oulad_bbb2014j_clean.csv
# Run from the project root:  Rscript scripts/clean_oulad.R
# Requires the data.table package (only to read the 450 MB studentVle.csv fast)

raw_dir    <- "data/raw/unzipped"
clean_path <- "data/oulad_bbb2014j_clean.csv"

# OULAD codes missing values as "?"
info <- read.csv(file.path(raw_dir, "studentInfo.csv"), na.strings = "?",
                 stringsAsFactors = FALSE)
reg  <- read.csv(file.path(raw_dir, "studentRegistration.csv"), na.strings = "?",
                 stringsAsFactors = FALSE)
cat("Step 0  raw studentInfo:", nrow(info), "rows x", ncol(info), "columns",
    "| raw studentRegistration:", nrow(reg), "rows x", ncol(reg), "columns\n")

# ---- Step 1: keep course BBB, presentation 2014J ---------------------------
info <- info[info$code_module == "BBB" & info$code_presentation == "2014J", ]
reg  <- reg[reg$code_module == "BBB" & reg$code_presentation == "2014J", ]
stopifnot(!anyDuplicated(info$id_student), !anyDuplicated(reg$id_student))

students <- merge(info, reg, by = c("code_module", "code_presentation", "id_student"))
stopifnot(nrow(students) == nrow(info))
cat("Step 1  kept BBB 2014J:", nrow(students), "students x", ncol(students),
    "columns\n")
cat("        final_result:\n"); print(table(students$final_result))

# ---- Step 2: keep students still registered at the end of Week 12 ----------
# Dates are days since the module start (day 0). Week 1 = days 0-6, so Week 12
# ends on day 83. A student is still registered at the end of Week 12 if they
# never unregistered (NA) or unregistered on day 84 or later.
end_week12 <- 12 * 7 - 1   # day 83
u <- students$date_unregistration
cat("        unregistered on or before day 0:", sum(u <= 0, na.rm = TRUE),
    "| days 1-83:", sum(u >= 1 & u <= end_week12, na.rm = TRUE),
    "| day 84+:", sum(u > end_week12, na.rm = TRUE),
    "| never (NA):", sum(is.na(u)), "\n")
students <- students[is.na(u) | u > end_week12, ]
cat("Step 2  kept registered through Week 12:", nrow(students), "students x",
    ncol(students), "columns\n")
cat("        final_result:\n"); print(table(students$final_result))

# ---- Assessments due in Weeks 1-11 (due date <= day 76) --------------------
# Week 11 ends on day 76. BBB 2014J has two such assessments:
#   TMA 1 = id 15020 (due day 19, weight 0%), TMA 2 = id 15021 (due day 54, weight 10%)
end_week11 <- 11 * 7 - 1   # day 76
assess <- read.csv(file.path(raw_dir, "assessments.csv"), na.strings = "?",
                   stringsAsFactors = FALSE)
sub    <- read.csv(file.path(raw_dir, "studentAssessment.csv"), na.strings = "?",
                   stringsAsFactors = FALSE)
early <- assess[assess$code_module == "BBB" & assess$code_presentation == "2014J" &
                !is.na(assess$date) & assess$date <= end_week11, ]
early <- early[order(early$date), ]
early$label <- paste0("tma", seq_len(nrow(early)))
stopifnot(identical(early$id_assessment, c(15020L, 15021L)))
sub <- sub[sub$id_assessment %in% early$id_assessment &
           sub$id_student %in% students$id_student, ]
stopifnot(!anyDuplicated(sub[, c("id_assessment", "id_student")]),
          all(sub$is_banked == 0))

# ---- Step 3: drop students with a submission by day 76 but no score --------
no_score <- sub$id_student[sub$date_submitted <= end_week11 & is.na(sub$score)]
cat("        submitted by day 76 with missing score:", length(unique(no_score)),
    "students\n")
students <- students[!students$id_student %in% no_score, ]
cat("Step 3  dropped submissions without a score:", nrow(students),
    "students x", ncol(students), "columns\n")

# ---- Step 4: add score and days late for each Weeks 1-11 assessment --------
# days_late = date_submitted - due date (negative = submitted early).
# Only submissions made by day 76 count. A student with no submission by day 76
# gets score 0 and days_late = 76 - due date (the lateness of a day-76 submission).
for (k in seq_len(nrow(early))) {
  id  <- early$id_assessment[k]
  due <- early$date[k]
  s   <- sub[sub$id_assessment == id & sub$date_submitted <= end_week11, ]
  m   <- match(students$id_student, s$id_student)
  score     <- s$score[m]
  days_late <- s$date_submitted[m] - due
  missing   <- is.na(m)
  score[missing]     <- 0
  days_late[missing] <- end_week11 - due
  students[[paste0(early$label[k], "_score")]]     <- score
  students[[paste0(early$label[k], "_days_late")]] <- days_late
  cat(sprintf("        %s (id %d, due day %d): submitted by day 76 = %d, filled = %d (score 0, days_late %d)\n",
              early$label[k], id, due, sum(!missing), sum(missing), end_week11 - due))
}
cat("Step 4  added Weeks 1-11 assessment variables:", nrow(students),
    "students x", ncol(students), "columns\n")

# ---- Step 5: add VLE clicks and active days up to day 76 -------------------
# studentVle has one row per student, VLE page, and day. Days before the module
# start (negative) are known by day 76, so they are included.
vle <- data.table::fread(file.path(raw_dir, "studentVle.csv"),
                         select = c("code_module", "code_presentation",
                                    "id_student", "date", "sum_click"),
                         data.table = FALSE)
vle <- vle[vle$code_module == "BBB" & vle$code_presentation == "2014J" &
           vle$id_student %in% students$id_student, ]
cat("        BBB 2014J VLE rows for kept students:", nrow(vle),
    "| on or before day 76:", sum(vle$date <= end_week11),
    "| date range:", min(vle$date), "to", max(vle$date), "\n")
vle <- vle[vle$date <= end_week11, ]
clicks <- tapply(vle$sum_click, vle$id_student, sum)
days   <- tapply(vle$date, vle$id_student, function(d) length(unique(d)))
m <- match(students$id_student, as.integer(names(clicks)))
students$total_clicks <- ifelse(is.na(m), 0, as.vector(clicks)[m])
students$active_days  <- ifelse(is.na(m), 0, as.vector(days)[m])
cat("        students with no VLE activity by day 76 (set to 0):", sum(is.na(m)), "\n")
cat("Step 5  added VLE variables:", nrow(students), "students x",
    ncol(students), "columns\n")

# ---- Step 6: build the 0/1 output ------------------------------------------
students$completed <- as.integer(students$final_result %in% c("Pass", "Distinction"))
stopifnot(all(students$final_result %in% c("Pass", "Distinction", "Fail", "Withdrawn")))
cat("Step 6  completed (1 = Pass/Distinction, 0 = Fail/Withdrawn):\n")
print(table(students$final_result, students$completed))

# ---- Step 7: merge highest_education into 3 groups -------------------------
# "Post Graduate Qualification" (5 students) and "No Formal quals" (14) are too
# small: a training partition or fold can miss them entirely, which leaves an
# all-zero indicator column and a singular design matrix.
edu_map <- c("No Formal quals"             = "Below A Level",
             "Lower Than A Level"          = "Below A Level",
             "A Level or Equivalent"       = "A Level",
             "HE Qualification"            = "HE or higher",
             "Post Graduate Qualification" = "HE or higher")
stopifnot(all(students$highest_education %in% names(edu_map)))
cat("        highest_education before:\n"); print(table(students$highest_education))
students$highest_education <- unname(edu_map[students$highest_education])
cat("Step 7  merged highest_education into 3 groups:\n")
print(table(students$highest_education))

# ---- Step 8: keep only the output and the proposal inputs ------------------
keep <- c("completed",                                  # output
          "total_clicks", "active_days",                # VLE activity
          "tma1_score", "tma2_score",                   # early assessment scores
          "tma1_days_late", "tma2_days_late",           # submission timing
          "date_registration",                          # registration timing
          "studied_credits", "num_of_prev_attempts",    # credits, prior attempts
          "highest_education")                          # prior education
students <- students[order(students$id_student), keep]
stopifnot(!anyNA(students))
cat("Step 8  kept output and proposal inputs:", nrow(students), "students x",
    ncol(students), "columns\n")

write.csv(students, clean_path, row.names = FALSE)
cat("Wrote", clean_path, "\n")
