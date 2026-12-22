# =============================================================================
# replication.R
# Reproduces every coefficient and every error in the page's two benchmark
# tables (Part 3 regression, Part 7 classification) and two regularization
# tables (Part 4 regression, Part 8 classification) at the default settings:
#   seed 10, 70% training, K = 5 folds, 3 interior knots,
#   k = 10 (regression KNN), k = 15 (classification KNN).
#
# Inputs (all in data/):
#   seoul_bike_clean.csv, oulad_bbb2014j_clean.csv   cleaned data
#   partition_seed10_train70_k5.csv                  training rows and folds exported by the page
#   page_values_default.csv                          the values the page prints to its console
# Output:
#   a comparison table (script value, page value, difference, flag) printed to the console
#   data/replication_results_R.csv                   this script's values
#   If data/replication_results_py.csv exists, an R-versus-Python comparison is printed too.
#
# Packages: base R only (stats, utils). Run from the project folder:
#   Rscript scripts/replication.R
# =============================================================================

# ---- 0. Locate the project folder (the parent of scripts/) -------------------
args_all <- commandArgs(trailingOnly = FALSE)
script_path <- sub("^--file=", "", args_all[grep("^--file=", args_all)])
root <- if (length(script_path)) normalizePath(file.path(dirname(script_path), "..")) else getwd()
data_dir <- file.path(root, "data")

# ---- 1. Load the data, the page's partition, and the page's values -----------
bike  <- read.csv(file.path(data_dir, "seoul_bike_clean.csv"))
oulad <- read.csv(file.path(data_dir, "oulad_bbb2014j_clean.csv"))
parts <- read.csv(file.path(data_dir, "partition_seed10_train70_k5.csv"))
page  <- read.csv(file.path(data_dir, "page_values_default.csv"), stringsAsFactors = FALSE)

# Training rows (1-based row numbers of the cleaned CSV) and their fold numbers.
# Rows not listed are the holdout partition. The page lists training rows in increasing order.
split_of <- function(key, n) {
  p <- parts[parts$dataset == key, ]
  p <- p[order(p$row), ]
  list(train = p$row, fold = p$fold, holdout = setdiff(seq_len(n), p$row), K = max(p$fold))
}

# ---- 2. Shared helpers -------------------------------------------------------
results <- list()                                     # id -> value, filled as we go
add <- function(id, value) results[[id]] <<- as.numeric(value)
rmse <- function(y, yhat) sqrt(mean((y - yhat)^2))
accuracy <- function(y, score, t = 0.5) mean((score >= t) == (y == 1))
# AUC: probability a random 1 outranks a random 0, ties count one half (mid-ranks)
auc <- function(y, score) {
  r <- rank(score); n1 <- sum(y == 1); n0 <- sum(y == 0)
  (sum(r[y == 1]) - n1 * (n1 + 1) / 2) / (n1 * n0)
}
# Standardize columns with the fitting rows' means and sample standard deviations (n - 1)
standardizer <- function(A) {
  mu <- colMeans(A); s <- apply(A, 2, sd); s[!(s > 0)] <- 1
  list(mu = mu, sd = s, apply = function(B) sweep(sweep(B, 2, mu), 2, s, "/"))
}
soft <- function(x, t) sign(x) * pmax(0, abs(x) - t)

# k-nearest neighbors for every k = 1..kmax at once.
# Inputs are standardized with the fitting rows' statistics; Euclidean distance;
# ties in distance go to the lower row number (order() with the row index as tie-breaker).
# Returns a matrix: one row per query, column k = mean output of the k nearest fitting rows.
knn_all_k <- function(Xfit, yfit, Xq, kmax) {
  st <- standardizer(Xfit)
  Zt <- t(st$apply(Xfit)); Zq <- st$apply(Xq)
  out <- matrix(0, nrow(Zq), kmax)
  for (i in seq_len(nrow(Zq))) {
    d2 <- colSums((Zt - Zq[i, ])^2)
    o <- order(d2, seq_along(d2))[1:kmax]
    out[i, ] <- cumsum(yfit[o]) / seq_len(kmax)
  }
  out
}

# =============================================================================
# REGRESSION: Seoul bike rentals (Parts 3 and 4)
# =============================================================================
y_b <- bike$rented_bike_count
temp <- bike$temperature
# Multivariate inputs: 8 numeric + Spring, Summer, Autumn (baseline Winter) + Holiday (baseline No Holiday)
Xb <- cbind(as.matrix(bike[, c("temperature", "humidity", "wind_speed", "visibility",
                               "solar_radiation", "rainfall", "snowfall", "hour")]),
            season_spring = as.numeric(bike$seasons == "Spring"),
            season_summer = as.numeric(bike$seasons == "Summer"),
            season_autumn = as.numeric(bike$seasons == "Autumn"),
            holiday_yes   = as.numeric(bike$holiday == "Holiday"))
sb <- split_of("bike", nrow(bike)); tr <- sb$train; ho <- sb$holdout; fold <- sb$fold; K <- sb$K

# ---- 3.1 Candidate fits; each returns predictions for any rows ---------------
# Polynomial of degree d in z = (temperature - mean) / sd of the fitting rows
fit_poly <- function(rows, d) {
  mu <- mean(temp[rows]); s <- sd(temp[rows])
  D <- function(i) outer((temp[i] - mu) / s, 0:d, "^")
  b <- qr.solve(D(rows), y_b[rows])
  list(beta = b, mu = mu, sd = s, predict = function(i) drop(D(i) %*% b))
}
# Natural cubic spline basis (truncated power form, ESL eq. 5.4-5.5), linear beyond the boundary knots
ns_basis <- function(x, kn) {
  K <- length(kn)
  dk <- function(k) (pmax(x - kn[k], 0)^3 - pmax(x - kn[K], 0)^3) / (kn[K] - kn[k])
  B <- cbind(1, x)
  for (k in 1:(K - 2)) B <- cbind(B, dk(k) - dk(K - 1))
  B
}
# Spline with m interior knots at type-7 quantiles j/(m+1); boundary knots at the fitting rows' min and max
fit_spline <- function(rows, m) {
  kn <- c(min(temp[rows]), quantile(temp[rows], (1:m) / (m + 1), type = 7, names = FALSE), max(temp[rows]))
  b <- qr.solve(ns_basis(temp[rows], kn), y_b[rows])
  list(beta = b, knots = kn, predict = function(i) drop(ns_basis(temp[i], kn) %*% b))
}
# Linear regression on all 12 terms (raw units)
fit_linear <- function(rows) {
  m <- lm(y ~ ., data = data.frame(y = y_b[rows], Xb[rows, ]))
  list(beta = coef(m), predict = function(i) unname(predict(m, newdata = data.frame(Xb[i, , drop = FALSE]))))
}

# Benchmark: expected in-sample RMSE, K-fold CV RMSE (mean of the fold RMSEs), holdout RMSE
benchmark <- function(fit) {
  full <- fit(tr)
  cv <- mean(sapply(1:K, function(f) { te <- tr[fold == f]; rmse(y_b[te], fit(tr[fold != f])$predict(te)) }))
  list(fit = full, in_sample = rmse(y_b[tr], full$predict(tr)), cv = cv, holdout = rmse(y_b[ho], full$predict(ho)))
}

cat("Regression: fitting the Part 3 candidates...\n")
B3 <- list()
for (d in 1:4) B3[[paste0("deg", d)]] <- benchmark(function(r) fit_poly(r, d))
B3$spline <- benchmark(function(r) fit_spline(r, 3))
B3$linear <- benchmark(fit_linear)

# KNN neighbor lists for k = 1..50 (used for k = 10 in Part 3 and the k grid in Part 4)
KMAX <- 50
cat("Regression: k-nearest neighbors for k = 1 to 50 (this takes a minute)...\n")
knn_train <- knn_all_k(Xb[tr, ], y_b[tr], Xb[tr, ], KMAX)          # in-sample (each row is its own neighbor)
knn_hold  <- knn_all_k(Xb[tr, ], y_b[tr], Xb[ho, ], KMAX)
knn_fold  <- lapply(1:K, function(f) { te <- tr[fold == f]; trn <- tr[fold != f]
  list(te = te, pred = knn_all_k(Xb[trn, ], y_b[trn], Xb[te, ], KMAX)) })
knn_err <- function(k) list(
  in_sample = rmse(y_b[tr], knn_train[, k]),
  cv = mean(sapply(knn_fold, function(F) rmse(y_b[F$te], F$pred[, k]))),
  holdout = rmse(y_b[ho], knn_hold[, k]))
B3$knn <- knn_err(10)

# ---- 3.2 Record Part 3 coefficients and the 21 errors ------------------------
add("reg.z.mean", B3$deg1$fit$mu); add("reg.z.sd", B3$deg1$fit$sd)
for (d in 1:4) for (j in seq_along(B3[[paste0("deg", d)]]$fit$beta)) add(sprintf("reg.coef.deg%d.b%d", d, j - 1), B3[[paste0("deg", d)]]$fit$beta[j])
for (j in 1:5) add(sprintf("reg.spline.knot%d", j), B3$spline$fit$knots[j])
for (j in 1:5) add(sprintf("reg.coef.spline.b%d", j - 1), B3$spline$fit$beta[j])
lin_names <- c("intercept", colnames(Xb))
for (j in seq_along(lin_names)) add(paste0("reg.coef.linear.", lin_names[j]), B3$linear$fit$beta[j])
for (m in names(B3)) { add(sprintf("reg.err.%s.in_sample", m), B3[[m]]$in_sample); add(sprintf("reg.err.%s.cv", m), B3[[m]]$cv); add(sprintf("reg.err.%s.holdout", m), B3[[m]]$holdout) }

# ---- 4.1 Part 4: ridge and lasso on standardized columns ---------------------
# Cost: (1/n) sum (y - b0 - z b)^2 + lambda * sum b_j^2 (ridge) or lambda * sum |b_j| (lasso).
# Every design column is standardized with the fitting rows' mean and sd; the intercept (= mean y) is not penalized.
# Ridge: (G + lambda I) b = c with G = Z'Z/n, c = Z'(y - ybar)/n.
# Lasso: coordinate descent b_j = soft(c_j - sum_{k != j} G_jk b_k, lambda / 2) / G_jj, warm-started along the grid.
pen_path <- function(A, y, grid, type) {
  st <- standardizer(A); Z <- st$apply(A); n <- nrow(Z); ybar <- mean(y)
  G <- crossprod(Z) / n; cc <- drop(crossprod(Z, y - ybar)) / n
  b <- rep(0, ncol(Z)); betas <- list()
  for (lam in grid) {
    if (type == "ridge" || lam == 0) b <- solve(G + diag(lam, ncol(Z)), cc)
    else repeat {
      old <- b
      for (j in seq_along(b)) b[j] <- soft(cc[j] - sum(G[j, -j] * b[-j]), lam / 2) / G[j, j]
      if (max(abs(b - old)) < 1e-12 * max(abs(cc))) break
    }
    betas[[length(betas) + 1]] <- b
  }
  list(betas = betas, cc = cc, predict = function(B, k) ybar + drop(st$apply(B) %*% betas[[k]]))
}
# Design columns: polynomial (z, z^2, z^3 with z from the fitting rows) or the 12 linear terms
design_poly <- function(rows, d = 3) { mu <- mean(temp[rows]); s <- sd(temp[rows]); function(i) outer((temp[i] - mu) / s, 1:d, "^") }
design_lin  <- function(rows) function(i) Xb[i, , drop = FALSE]
ridge_grid <- c(0, 10^(-3 + 6 * (0:29) / 29))
lasso_grid <- function(design) { D <- design(tr); Z <- standardizer(D(tr))$apply(D(tr))
  lmax <- 2 * max(abs(crossprod(Z, y_b[tr] - mean(y_b[tr])) / length(tr))); c(0, lmax * 10^(-4 + 4 * (0:29) / 29)) }

# Tune lambda by CV RMSE on the same folds; ties go to the larger lambda
tune_pen <- function(design, type) {
  grid <- if (type == "ridge") ridge_grid else lasso_grid(design)
  D <- design(tr); P <- pen_path(D(tr), y_b[tr], grid, type)
  hold <- sapply(seq_along(grid), function(k) rmse(y_b[ho], P$predict(D(ho), k)))
  cvm <- sapply(1:K, function(f) { te <- tr[fold == f]; trn <- tr[fold != f]; Df <- design(trn)
    Pf <- pen_path(Df(trn), y_b[trn], grid, type); sapply(seq_along(grid), function(k) rmse(y_b[te], Pf$predict(Df(te), k))) })
  cv <- rowMeans(cvm); g <- max(which(cv <= min(cv)))
  list(tuned = grid[g], cv = cv[g], before = hold[1], after = hold[g], beta = P$betas[[g]])
}
cat("Regression: ridge and lasso paths...\n")
for (nm in c("poly", "linear")) for (type in c("ridge", "lasso")) {
  r <- tune_pen(if (nm == "poly") design_poly else design_lin, type); id <- sprintf("reg.tune.%s_%s", nm, type)
  add(paste0(id, ".tuned"), r$tuned); add(paste0(id, ".cv"), r$cv); add(paste0(id, ".before"), r$before); add(paste0(id, ".after"), r$after)
  for (j in seq_along(r$beta)) add(sprintf("%s.b%d", id, j), r$beta[j])
}
# Spline: interior knots 1..5 by CV RMSE (ties go to fewer knots); "before" = 3 knots
sp <- lapply(1:5, function(m) benchmark(function(r) fit_spline(r, m)))
sp_cv <- sapply(sp, `[[`, "cv"); gs <- which.min(sp_cv)
add("reg.tune.spline.tuned", gs); add("reg.tune.spline.cv", sp_cv[gs]); add("reg.tune.spline.before", sp[[3]]$holdout); add("reg.tune.spline.after", sp[[gs]]$holdout)
# KNN: k = 1..50 by CV RMSE (ties go to the larger k); "before" = k = 10
kcv <- sapply(1:KMAX, function(k) knn_err(k)$cv); gk <- max(which(kcv <= min(kcv)))
add("reg.tune.knn.tuned", gk); add("reg.tune.knn.cv", kcv[gk]); add("reg.tune.knn.before", knn_err(10)$holdout); add("reg.tune.knn.after", knn_err(gk)$holdout)

# =============================================================================
# CLASSIFICATION: OULAD course BBB 2014J (Parts 7 and 8)
# =============================================================================
y_c <- oulad$completed
num <- c("total_clicks", "active_days", "tma1_score", "tma2_score", "tma1_days_late", "tma2_days_late",
         "date_registration", "studied_credits", "num_of_prev_attempts")
# 9 numeric inputs + indicators for A Level and HE or higher (baseline Below A Level)
Xc <- cbind(as.matrix(oulad[, num]),
            edu_a_level      = as.numeric(oulad$highest_education == "A Level"),
            edu_he_or_higher = as.numeric(oulad$highest_education == "HE or higher"))
sc <- split_of("oulad", nrow(oulad)); trc <- sc$train; hoc <- sc$holdout; foldc <- sc$fold; Kc <- sc$K
dfc <- data.frame(y = y_c, Xc)

# ---- 7.1 The four candidates (score = predicted probability; LPM may leave [0, 1]) ----
cls_fit <- list(
  lpm    = function(r) { m <- lm(y ~ ., dfc[r, ]); list(beta = coef(m), predict = function(i) unname(predict(m, dfc[i, ]))) },
  logit  = function(r) { m <- glm(y ~ ., binomial("logit"),  dfc[r, ]); list(beta = coef(m), iter = m$iter, predict = function(i) unname(predict(m, dfc[i, ], type = "response"))) },
  probit = function(r) { m <- glm(y ~ ., binomial("probit"), dfc[r, ]); list(beta = coef(m), iter = m$iter, predict = function(i) unname(predict(m, dfc[i, ], type = "response"))) })
# Benchmark: accuracy at 50% and AUC; CV accuracy = mean of fold accuracies; CV AUC = AUC of pooled out-of-fold scores
cls_bench <- function(fit) {
  full <- fit(trc); oy <- c(); os <- c(); fa <- c()
  for (f in 1:Kc) { te <- trc[foldc == f]; s <- fit(trc[foldc != f])$predict(te); fa <- c(fa, accuracy(y_c[te], s)); oy <- c(oy, y_c[te]); os <- c(os, s) }
  st <- full$predict(trc); sh <- full$predict(hoc)
  list(fit = full, st = st, sh = sh, acc_in_sample = accuracy(y_c[trc], st), acc_cv = mean(fa), acc_holdout = accuracy(y_c[hoc], sh),
       auc_in_sample = auc(y_c[trc], st), auc_cv = auc(oy, os), auc_holdout = auc(y_c[hoc], sh))
}
cat("Classification: fitting the Part 7 candidates...\n")
B7 <- lapply(cls_fit, cls_bench)
# KNN shares for k = 1..50 (k = 15 in Part 7; the k grid in Part 8)
kc_train <- knn_all_k(Xc[trc, ], y_c[trc], Xc[trc, ], KMAX)
kc_hold  <- knn_all_k(Xc[trc, ], y_c[trc], Xc[hoc, ], KMAX)
kc_fold  <- lapply(1:Kc, function(f) { te <- trc[foldc == f]; trn <- trc[foldc != f]; list(te = te, pred = knn_all_k(Xc[trn, ], y_c[trn], Xc[te, ], KMAX)) })
knn_cls <- function(k) list(sh = kc_hold[, k],
  acc_in_sample = accuracy(y_c[trc], kc_train[, k]), acc_cv = mean(sapply(kc_fold, function(F) accuracy(y_c[F$te], F$pred[, k]))),
  acc_holdout = accuracy(y_c[hoc], kc_hold[, k]), auc_in_sample = auc(y_c[trc], kc_train[, k]),
  auc_cv = auc(unlist(lapply(kc_fold, function(F) y_c[F$te])), unlist(lapply(kc_fold, function(F) F$pred[, k]))),
  auc_holdout = auc(y_c[hoc], kc_hold[, k]))
B7$knn <- knn_cls(15)

# ---- 7.2 Record Part 7 coefficients, iterations, metrics, confusion matrices ----
cnames <- c("intercept", colnames(Xc))
for (m in c("lpm", "logit", "probit")) for (j in seq_along(cnames)) add(sprintf("cls.coef.%s.%s", m, cnames[j]), B7[[m]]$fit$beta[j])
add("cls.iter.logit", B7$logit$fit$iter); add("cls.iter.probit", B7$probit$fit$iter)
add("cls.lpm.below0", sum(B7$lpm$st < 0)); add("cls.lpm.above1", sum(B7$lpm$st > 1))
for (m in names(B7)) {
  for (k in c("acc_in_sample", "acc_cv", "acc_holdout", "auc_in_sample", "auc_cv", "auc_holdout")) add(sprintf("cls.metric.%s.%s", m, k), B7[[m]][[k]])
  pred <- as.numeric(B7[[m]]$sh >= 0.5); a <- y_c[hoc]
  add(sprintf("cls.cm.%s.tn", m), sum(a == 0 & pred == 0)); add(sprintf("cls.cm.%s.fp", m), sum(a == 0 & pred == 1))
  add(sprintf("cls.cm.%s.fn", m), sum(a == 1 & pred == 0)); add(sprintf("cls.cm.%s.tp", m), sum(a == 1 & pred == 1))
}

# ---- 8.1 Part 8: penalized LPM, logit, probit on standardized inputs ---------
# Cost: mean squared error (LPM) or mean cross-entropy (logit, probit) + lambda * penalty.
# LPM: closed form (ridge) or coordinate descent with threshold lambda / 2 (lasso).
# Logit, probit: iteratively reweighted least squares; each step minimizes the weighted quadratic
# approximation plus the penalty (ridge: linear solve; lasso: coordinate descent), with step halving
# if the cost rises. lambda = 0 is the unregularized glm() fit expressed on the standardized scale.
linkinv <- list(logit = plogis, probit = function(e) pnorm(pmin(pmax(e, -8.125890664701906), 8.125890664701906)))
dmu <- list(logit = function(e) pmax(exp(e) / (1 + exp(e))^2, .Machine$double.eps), probit = function(e) pmax(dnorm(e), .Machine$double.eps))
glm_path <- function(rows, grid, type, link) {
  st <- standardizer(Xc[rows, ]); X1 <- cbind(1, st$apply(Xc[rows, ])); y <- y_c[rows]; n <- length(rows); q <- ncol(X1)
  pen <- function(b) if (type == "ridge") sum(b[-1]^2) else sum(abs(b[-1]))
  cost <- function(b, lam) { m <- linkinv[[link]](drop(X1 %*% b)); -mean(y * log(m) + (1 - y) * log(1 - m)) + lam * pen(b) }
  betas <- list(); b <- NULL
  for (lam in grid) {
    if (lam == 0) {                                          # unregularized: glm, then convert to the standardized scale
      f <- coef(glm(y ~ ., binomial(link), data.frame(y = y, Xc[rows, ])))
      b <- c(f[1] + sum(f[-1] * st$mu), f[-1] * st$sd)
    } else {
      Fo <- cost(b, lam)
      for (it in 1:200) {
        e <- drop(X1 %*% b); m <- linkinv[[link]](e); d <- dmu[[link]](e)
        w <- d^2 / (m * (1 - m)); z <- e + (y - m) / d
        H <- crossprod(X1, w * X1) / n; g <- drop(crossprod(X1, w * z)) / n
        if (type == "ridge") nb <- solve(H + diag(c(0, rep(2 * lam, q - 1))), g)
        else { nb <- b; repeat { old <- nb
          for (j in 1:q) { rho <- g[j] - sum(H[j, -j] * nb[-j]); nb[j] <- if (j == 1) rho / H[1, 1] else soft(rho, lam) / H[j, j] }
          if (max(abs(nb - old)) < 1e-13) break } }
        Fn <- cost(nb, lam); h <- 0
        while (Fn > Fo + 1e-14 && h < 40) { nb <- (nb + b) / 2; Fn <- cost(nb, lam); h <- h + 1 }
        step <- max(abs(nb - b)); b <- nb; Fo <- Fn
        if (step < 1e-10) break
      }
    }
    betas[[length(betas) + 1]] <- unname(b)
  }
  list(betas = betas, score = function(i, k) linkinv[[link]](drop(cbind(1, st$apply(Xc[i, , drop = FALSE])) %*% betas[[k]])))
}
lpm_path <- function(rows, grid, type) {
  st <- standardizer(Xc[rows, ]); P <- pen_path(Xc[rows, ], y_c[rows], grid, type)
  list(betas = lapply(P$betas, function(b) c(mean(y_c[rows]), b)), score = function(i, k) P$predict(Xc[i, , drop = FALSE], k))
}
cls_ridge_grid <- c(0, 10^(-4 + 6 * (0:29) / 29))
cls_lasso_grid <- function(model) {
  Z <- standardizer(Xc[trc, ])$apply(Xc[trc, ]); yb <- mean(y_c[trc])
  m <- max(abs(crossprod(Z, y_c[trc] - yb) / length(trc)))
  lmax <- switch(model, lpm = 2 * m, logit = m, probit = dnorm(qnorm(yb)) / (yb * (1 - yb)) * m)
  c(0, lmax * 10^(-4 + 4 * (0:29) / 29))
}
# Tune lambda by CV accuracy (mean of fold accuracies) on the same folds; ties go to the larger lambda
tune_cls <- function(model, type) {
  grid <- if (type == "ridge") cls_ridge_grid else cls_lasso_grid(model)
  path <- function(r) if (model == "lpm") lpm_path(r, grid, type) else glm_path(r, grid, type, model)
  P <- path(trc)
  acc_f <- sapply(1:Kc, function(f) { te <- trc[foldc == f]; Pf <- path(trc[foldc != f]); sapply(seq_along(grid), function(k) accuracy(y_c[te], Pf$score(te, k))) })
  cv <- rowMeans(acc_f); g <- max(which(cv >= max(cv) - 1e-12))
  list(tuned = grid[g], cv_acc = cv[g], acc_before = accuracy(y_c[hoc], P$score(hoc, 1)), acc_after = accuracy(y_c[hoc], P$score(hoc, g)),
       auc_before = auc(y_c[hoc], P$score(hoc, 1)), auc_after = auc(y_c[hoc], P$score(hoc, g)), beta = P$betas[[g]])
}
cat("Classification: ridge and lasso paths (about a minute)...\n")
for (model in c("lpm", "logit", "probit")) for (type in c("ridge", "lasso")) {
  r <- tune_cls(model, type); id <- sprintf("cls.tune.%s_%s", model, type)
  for (k in c("tuned", "cv_acc", "acc_before", "acc_after", "auc_before", "auc_after")) add(paste0(id, ".", k), r[[k]])
  for (j in seq_along(r$beta)) add(sprintf("%s.b%d", id, j - 1), r$beta[j])
}
# KNN: k = 1..50 by CV accuracy (ties go to the larger k); "before" = k = 15
kacc <- sapply(1:KMAX, function(k) knn_cls(k)$acc_cv); gk <- max(which(kacc >= max(kacc) - 1e-12))
add("cls.tune.knn.tuned", gk); add("cls.tune.knn.cv_acc", kacc[gk])
add("cls.tune.knn.acc_before", knn_cls(15)$acc_holdout); add("cls.tune.knn.acc_after", knn_cls(gk)$acc_holdout)
add("cls.tune.knn.auc_before", knn_cls(15)$auc_holdout); add("cls.tune.knn.auc_after", knn_cls(gk)$auc_holdout)

# =============================================================================
# COMPARE with the page (and with Python, if its results exist)
# =============================================================================
# Flag a value when it does not agree with the reference to three significant digits:
# |difference| > 0.0005 x |reference|; for a reference of exactly 0 (lasso), |difference| > 1e-6.
flag_of <- function(a, b) ifelse(b == 0, abs(a - b) > 1e-6, abs(a - b) > 5e-4 * abs(b))
mine <- data.frame(id = names(results), value = unlist(results), stringsAsFactors = FALSE)
write.csv(mine, file.path(data_dir, "replication_results_R.csv"), row.names = FALSE)

cmp <- merge(mine, page, by = "id", all = TRUE, suffixes = c("_R", "_page"), sort = FALSE)
cmp <- cmp[match(page$id, cmp$id, nomatch = 0), ]                  # page order
cmp$difference <- cmp$value_R - cmp$value_page
cmp$flag <- ifelse(is.na(cmp$difference), "MISSING", ifelse(flag_of(cmp$value_R, cmp$value_page), "FLAG", ""))
options(width = 160)
cat("\n==== R versus the page (", nrow(cmp), " values) ====\n", sep = "")
print(data.frame(id = cmp$id, R = signif(cmp$value_R, 8), page = signif(cmp$value_page, 8),
                 difference = signif(cmp$difference, 3), flag = cmp$flag), row.names = FALSE)
cat(sprintf("\nR versus page: %d values compared, %d flagged beyond three significant digits, %d missing.\n",
            sum(!is.na(cmp$difference)), sum(cmp$flag == "FLAG"), sum(cmp$flag == "MISSING")))

py_file <- file.path(data_dir, "replication_results_py.csv")
if (file.exists(py_file)) {
  py <- read.csv(py_file, stringsAsFactors = FALSE)
  rp <- merge(mine, py, by = "id", suffixes = c("_R", "_py"))
  rp$flag <- flag_of(rp$value_py, rp$value_R)
  cat(sprintf("R versus Python: %d values compared, %d flagged beyond three significant digits, largest relative difference %.2e.\n",
              nrow(rp), sum(rp$flag), max(abs(rp$value_py - rp$value_R) / pmax(abs(rp$value_R), 1e-12))))
  if (any(rp$flag)) print(rp[rp$flag, ], row.names = FALSE)
} else cat("Python results not found yet (run scripts/replication.py to compare R with Python).\n")
