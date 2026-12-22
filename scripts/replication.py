"""
replication.py

Reproduces every coefficient and every error in the page's two benchmark
tables (Part 3 regression, Part 7 classification) and two regularization
tables (Part 4 regression, Part 8 classification) at the default settings:
  seed 10, 70% training, K = 5 folds, 3 interior knots,
  k = 10 (regression KNN), k = 15 (classification KNN).

Inputs (all in data/):
  seoul_bike_clean.csv, oulad_bbb2014j_clean.csv   cleaned data
  partition_seed10_train70_k5.csv                  training rows and folds exported by the page
  page_values_default.csv                          the values the page prints to its console
Output:
  a comparison table (script value, page value, difference, flag) printed to the console
  data/replication_results_py.csv                  this script's values
  If data/replication_results_R.csv exists, a Python-versus-R comparison is printed too.

Packages: numpy, pandas, statsmodels (scipy comes with statsmodels).
Run from anywhere:  python3 scripts/replication.py
"""
from pathlib import Path

import numpy as np
import pandas as pd
import statsmodels.api as sm
from scipy.stats import norm, rankdata

# ---- 0. Locate the project folder (the parent of scripts/) ------------------
ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"

# ---- 1. Load the data, the page's partition, and the page's values ----------
bike = pd.read_csv(DATA / "seoul_bike_clean.csv")
oulad = pd.read_csv(DATA / "oulad_bbb2014j_clean.csv")
parts = pd.read_csv(DATA / "partition_seed10_train70_k5.csv")
page = pd.read_csv(DATA / "page_values_default.csv")


def split_of(key, n):
    """Training rows (0-based here; the file is 1-based), their folds, and the holdout rows."""
    p = parts[parts.dataset == key].sort_values("row")
    train = p.row.to_numpy() - 1
    return train, p.fold.to_numpy(), np.setdiff1d(np.arange(n), train), int(p.fold.max())


# ---- 2. Shared helpers ------------------------------------------------------
results = {}                                            # id -> value, filled as we go


def add(key, value):
    results[key] = float(value)


def rmse(y, yhat):
    return float(np.sqrt(np.mean((y - yhat) ** 2)))


def accuracy(y, score, t=0.5):
    return float(np.mean((score >= t) == (y == 1)))


def auc(y, score):
    """Probability a random 1 outranks a random 0; ties count one half (mid-ranks)."""
    r = rankdata(score)
    n1, n0 = np.sum(y == 1), np.sum(y == 0)
    return float((r[y == 1].sum() - n1 * (n1 + 1) / 2) / (n1 * n0))


class Standardizer:
    """Column means and sample standard deviations (n - 1) of the fitting rows."""
    def __init__(self, A):
        self.mu = A.mean(axis=0)
        self.sd = A.std(axis=0, ddof=1)
        self.sd[~(self.sd > 0)] = 1.0

    def __call__(self, B):
        return (B - self.mu) / self.sd


def soft(x, t):
    return np.sign(x) * max(0.0, abs(x) - t)


def knn_all_k(Xfit, yfit, Xq, kmax):
    """k-nearest neighbors for every k = 1..kmax: inputs standardized with the fitting rows'
    statistics, Euclidean distance, ties in distance to the lower row number (stable sort).
    Returns one row per query; column k-1 = mean output of the k nearest fitting rows."""
    st = Standardizer(Xfit)
    Zt, Zq = st(Xfit), st(Xq)
    out = np.empty((len(Zq), kmax))
    for start in range(0, len(Zq), 256):                # in chunks to limit memory
        q = Zq[start:start + 256]
        d2 = ((q[:, None, :] - Zt[None, :, :]) ** 2).sum(axis=2)
        idx = np.argsort(d2, axis=1, kind="stable")[:, :kmax]
        out[start:start + 256] = np.cumsum(yfit[idx], axis=1) / np.arange(1, kmax + 1)
    return out


# =============================================================================
# REGRESSION: Seoul bike rentals (Parts 3 and 4)
# =============================================================================
y_b = bike.rented_bike_count.to_numpy(float)
temp = bike.temperature.to_numpy(float)
# Multivariate inputs: 8 numeric + Spring, Summer, Autumn (baseline Winter) + Holiday (baseline No Holiday)
lin_cols = ["temperature", "humidity", "wind_speed", "visibility", "solar_radiation", "rainfall", "snowfall", "hour"]
Xb = np.column_stack([bike[lin_cols].to_numpy(float),
                      (bike.seasons == "Spring"), (bike.seasons == "Summer"),
                      (bike.seasons == "Autumn"), (bike.holiday == "Holiday")]).astype(float)
lin_names = ["intercept"] + lin_cols + ["season_spring", "season_summer", "season_autumn", "holiday_yes"]
tr, fold, ho, K = split_of("bike", len(bike))


# ---- 3.1 Candidate fits; each returns predictions for any rows --------------
def fit_poly(rows, d):
    """Polynomial of degree d in z = (temperature - mean) / sd of the fitting rows."""
    mu, s = temp[rows].mean(), temp[rows].std(ddof=1)
    D = lambda i: ((temp[i] - mu) / s)[:, None] ** np.arange(d + 1)
    b = np.linalg.lstsq(D(rows), y_b[rows], rcond=None)[0]
    return dict(beta=b, mu=mu, sd=s, predict=lambda i: D(i) @ b)


def ns_basis(x, kn):
    """Natural cubic spline basis (truncated power form, ESL eq. 5.4-5.5)."""
    K_ = len(kn)
    dk = lambda k: (np.maximum(x - kn[k], 0) ** 3 - np.maximum(x - kn[-1], 0) ** 3) / (kn[-1] - kn[k])
    return np.column_stack([np.ones_like(x), x] + [dk(k) - dk(K_ - 2) for k in range(K_ - 2)])


def fit_spline(rows, m):
    """Spline with m interior knots at type-7 quantiles j/(m+1) (numpy's default 'linear' method)."""
    t = temp[rows]
    kn = np.concatenate([[t.min()], np.quantile(t, np.arange(1, m + 1) / (m + 1)), [t.max()]])
    b = np.linalg.lstsq(ns_basis(t, kn), y_b[rows], rcond=None)[0]
    return dict(beta=b, knots=kn, predict=lambda i: ns_basis(temp[i], kn) @ b)


def fit_linear(rows):
    """Linear regression on all 12 terms (raw units), by statsmodels OLS."""
    m = sm.OLS(y_b[rows], sm.add_constant(Xb[rows], has_constant="add")).fit()
    return dict(beta=m.params, predict=lambda i: sm.add_constant(Xb[i], has_constant="add") @ m.params)


def benchmark(fit):
    """Expected in-sample RMSE, K-fold CV RMSE (mean of the fold RMSEs), holdout RMSE."""
    full = fit(tr)
    cv = np.mean([rmse(y_b[tr[fold == f]], fit(tr[fold != f])["predict"](tr[fold == f])) for f in range(1, K + 1)])
    return dict(fit=full, in_sample=rmse(y_b[tr], full["predict"](tr)), cv=cv, holdout=rmse(y_b[ho], full["predict"](ho)))


print("Regression: fitting the Part 3 candidates...")
B3 = {f"deg{d}": benchmark(lambda r, d=d: fit_poly(r, d)) for d in range(1, 5)}
B3["spline"] = benchmark(lambda r: fit_spline(r, 3))
B3["linear"] = benchmark(fit_linear)

# KNN neighbor lists for k = 1..50 (k = 10 in Part 3, the k grid in Part 4)
KMAX = 50
print("Regression: k-nearest neighbors for k = 1 to 50...")
knn_train = knn_all_k(Xb[tr], y_b[tr], Xb[tr], KMAX)       # in-sample: each row is its own neighbor
knn_hold = knn_all_k(Xb[tr], y_b[tr], Xb[ho], KMAX)
knn_fold = [(tr[fold == f], knn_all_k(Xb[tr[fold != f]], y_b[tr[fold != f]], Xb[tr[fold == f]], KMAX)) for f in range(1, K + 1)]


def knn_err(k):
    return dict(in_sample=rmse(y_b[tr], knn_train[:, k - 1]),
                cv=float(np.mean([rmse(y_b[te], P[:, k - 1]) for te, P in knn_fold])),
                holdout=rmse(y_b[ho], knn_hold[:, k - 1]))


B3["knn"] = knn_err(10)

# ---- 3.2 Record Part 3 coefficients and the 21 errors -----------------------
add("reg.z.mean", B3["deg1"]["fit"]["mu"]); add("reg.z.sd", B3["deg1"]["fit"]["sd"])
for d in range(1, 5):
    for j, b in enumerate(B3[f"deg{d}"]["fit"]["beta"]):
        add(f"reg.coef.deg{d}.b{j}", b)
for j, v in enumerate(B3["spline"]["fit"]["knots"]):
    add(f"reg.spline.knot{j + 1}", v)
for j, b in enumerate(B3["spline"]["fit"]["beta"]):
    add(f"reg.coef.spline.b{j}", b)
for nm, b in zip(lin_names, B3["linear"]["fit"]["beta"]):
    add(f"reg.coef.linear.{nm}", b)
for m, e in B3.items():
    for k in ("in_sample", "cv", "holdout"):
        add(f"reg.err.{m}.{k}", e[k])


# ---- 4.1 Part 4: ridge and lasso on standardized columns --------------------
def pen_path(A, y, grid, kind):
    """Cost (1/n) sum (y - b0 - z b)^2 + lambda * penalty on standardized columns; intercept = mean y, not penalized.
    Ridge: (G + lambda I) b = c. Lasso: coordinate descent with threshold lambda / 2, warm-started along the grid."""
    st = Standardizer(A); Z = st(A); n = len(Z); ybar = y.mean()
    G = Z.T @ Z / n; c = Z.T @ (y - ybar) / n
    b = np.zeros(Z.shape[1]); betas = []
    for lam in grid:
        if kind == "ridge" or lam == 0:
            b = np.linalg.solve(G + lam * np.eye(len(c)), c)
        else:
            while True:
                old = b.copy()
                for j in range(len(b)):
                    b[j] = soft(c[j] - G[j] @ b + G[j, j] * b[j], lam / 2) / G[j, j]
                if np.max(np.abs(b - old)) < 1e-12 * np.max(np.abs(c)):
                    break
        betas.append(b.copy())
    return dict(betas=betas, c=c, predict=lambda B, k: ybar + st(B) @ betas[k])


def design_poly(rows, d=3):
    mu, s = temp[rows].mean(), temp[rows].std(ddof=1)
    return lambda i: ((temp[i] - mu) / s)[:, None] ** np.arange(1, d + 1)


def design_lin(rows):
    return lambda i: Xb[i]


ridge_grid = np.concatenate([[0], 10 ** (-3 + 6 * np.arange(30) / 29)])


def lasso_grid(design):
    D = design(tr); Z = Standardizer(D(tr))(D(tr))
    lmax = 2 * np.max(np.abs(Z.T @ (y_b[tr] - y_b[tr].mean()) / len(tr)))
    return np.concatenate([[0], lmax * 10 ** (-4 + 4 * np.arange(30) / 29)])


def tune_pen(design, kind):
    """Tune lambda by CV RMSE on the same folds; ties go to the larger lambda."""
    grid = ridge_grid if kind == "ridge" else lasso_grid(design)
    D = design(tr); P = pen_path(D(tr), y_b[tr], grid, kind)
    hold = [rmse(y_b[ho], P["predict"](D(ho), k)) for k in range(len(grid))]
    cvm = []
    for f in range(1, K + 1):
        te, trn = tr[fold == f], tr[fold != f]; Df = design(trn)
        Pf = pen_path(Df(trn), y_b[trn], grid, kind)
        cvm.append([rmse(y_b[te], Pf["predict"](Df(te), k)) for k in range(len(grid))])
    cv = np.mean(cvm, axis=0); g = int(np.max(np.where(cv <= cv.min())[0]))
    return dict(tuned=grid[g], cv=cv[g], before=hold[0], after=hold[g], beta=P["betas"][g])


print("Regression: ridge and lasso paths...")
for nm, design in (("poly", design_poly), ("linear", design_lin)):
    for kind in ("ridge", "lasso"):
        r = tune_pen(design, kind); key = f"reg.tune.{nm}_{kind}"
        for k in ("tuned", "cv", "before", "after"):
            add(f"{key}.{k}", r[k])
        for j, b in enumerate(r["beta"]):
            add(f"{key}.b{j + 1}", b)
# Spline: interior knots 1..5 by CV RMSE (ties go to fewer knots); "before" = 3 knots
sp = [benchmark(lambda r, m=m: fit_spline(r, m)) for m in range(1, 6)]
sp_cv = np.array([e["cv"] for e in sp]); gs = int(np.argmin(sp_cv))
add("reg.tune.spline.tuned", gs + 1); add("reg.tune.spline.cv", sp_cv[gs])
add("reg.tune.spline.before", sp[2]["holdout"]); add("reg.tune.spline.after", sp[gs]["holdout"])
# KNN: k = 1..50 by CV RMSE (ties go to the larger k); "before" = k = 10
kcv = np.array([knn_err(k)["cv"] for k in range(1, KMAX + 1)]); gk = int(np.max(np.where(kcv <= kcv.min())[0])) + 1
add("reg.tune.knn.tuned", gk); add("reg.tune.knn.cv", kcv[gk - 1])
add("reg.tune.knn.before", knn_err(10)["holdout"]); add("reg.tune.knn.after", knn_err(gk)["holdout"])

# =============================================================================
# CLASSIFICATION: OULAD course BBB 2014J (Parts 7 and 8)
# =============================================================================
y_c = oulad.completed.to_numpy(float)
num = ["total_clicks", "active_days", "tma1_score", "tma2_score", "tma1_days_late", "tma2_days_late",
       "date_registration", "studied_credits", "num_of_prev_attempts"]
# 9 numeric inputs + indicators for A Level and HE or higher (baseline Below A Level)
Xc = np.column_stack([oulad[num].to_numpy(float), oulad.highest_education == "A Level",
                      oulad.highest_education == "HE or higher"]).astype(float)
cnames = ["intercept"] + num + ["edu_a_level", "edu_he_or_higher"]
trc, foldc, hoc, Kc = split_of("oulad", len(oulad))
LINK = {"logit": sm.families.links.Logit(), "probit": sm.families.links.Probit()}
TH = 8.125890664701906                                  # R's probit guard: eta clamped to +/- this value
EPS = np.finfo(float).eps


def linkinv(link, e):
    return 1 / (1 + np.exp(-e)) if link == "logit" else norm.cdf(np.clip(e, -TH, TH))


def dmu(link, e):
    if link == "logit":
        return np.maximum(np.exp(-np.abs(e)) / (1 + np.exp(-np.abs(e))) ** 2, EPS)
    return np.maximum(norm.pdf(e), EPS)


def glm_iterations(rows, link):
    """Iteration count of R's glm.fit (start mu = (y + 0.5) / 2, stop when |dev - dev_old| / (|dev| + 0.1) < 1e-8).
    statsmodels stops by a different rule, so its own count is not the one the page reports."""
    X = sm.add_constant(Xc[rows], has_constant="add"); y = y_c[rows]
    mu = (y + 0.5) / 2; eta = np.log(mu / (1 - mu)) if link == "logit" else norm.ppf(mu)
    dev = lambda m: -2 * np.sum(np.where(y == 1, np.log(m), np.log(1 - m)))
    dev_old = dev(mu)
    for it in range(1, 26):
        d = dmu(link, eta); w = d ** 2 / (mu * (1 - mu)); z = eta + (y - mu) / d
        b = np.linalg.solve(X.T @ (w[:, None] * X), X.T @ (w * z))
        eta = X @ b; mu = linkinv(link, eta); dv = dev(mu)
        if abs(dv - dev_old) / (abs(dv) + 0.1) < 1e-8:
            return it
        dev_old = dv
    return 25


# ---- 7.1 The four candidates (score = predicted probability; LPM may leave [0, 1]) ----
def cls_fit(model, rows):
    X = sm.add_constant(Xc[rows], has_constant="add")
    if model == "lpm":
        m = sm.OLS(y_c[rows], X).fit()
        return dict(beta=m.params, predict=lambda i: sm.add_constant(Xc[i], has_constant="add") @ m.params)
    m = sm.GLM(y_c[rows], X, family=sm.families.Binomial(link=LINK[model])).fit(tol=1e-12, maxiter=100)
    return dict(beta=m.params, predict=lambda i: m.predict(sm.add_constant(Xc[i], has_constant="add")))


def cls_bench(model):
    """Accuracy at 50% and AUC; CV accuracy = mean of fold accuracies; CV AUC = AUC of pooled out-of-fold scores."""
    full = cls_fit(model, trc); oy, os_, fa = [], [], []
    for f in range(1, Kc + 1):
        te = trc[foldc == f]; s = cls_fit(model, trc[foldc != f])["predict"](te)
        fa.append(accuracy(y_c[te], s)); oy.append(y_c[te]); os_.append(s)
    st, sh = full["predict"](trc), full["predict"](hoc)
    oy, os_ = np.concatenate(oy), np.concatenate(os_)
    return dict(fit=full, st=st, sh=sh, acc_in_sample=accuracy(y_c[trc], st), acc_cv=float(np.mean(fa)),
                acc_holdout=accuracy(y_c[hoc], sh), auc_in_sample=auc(y_c[trc], st), auc_cv=auc(oy, os_), auc_holdout=auc(y_c[hoc], sh))


print("Classification: fitting the Part 7 candidates...")
B7 = {m: cls_bench(m) for m in ("lpm", "logit", "probit")}
# KNN shares for k = 1..50 (k = 15 in Part 7; the k grid in Part 8)
kc_train = knn_all_k(Xc[trc], y_c[trc], Xc[trc], KMAX)
kc_hold = knn_all_k(Xc[trc], y_c[trc], Xc[hoc], KMAX)
kc_fold = [(trc[foldc == f], knn_all_k(Xc[trc[foldc != f]], y_c[trc[foldc != f]], Xc[trc[foldc == f]], KMAX)) for f in range(1, Kc + 1)]


def knn_cls(k):
    oy = np.concatenate([y_c[te] for te, _ in kc_fold]); os_ = np.concatenate([P[:, k - 1] for _, P in kc_fold])
    return dict(sh=kc_hold[:, k - 1], acc_in_sample=accuracy(y_c[trc], kc_train[:, k - 1]),
                acc_cv=float(np.mean([accuracy(y_c[te], P[:, k - 1]) for te, P in kc_fold])),
                acc_holdout=accuracy(y_c[hoc], kc_hold[:, k - 1]), auc_in_sample=auc(y_c[trc], kc_train[:, k - 1]),
                auc_cv=auc(oy, os_), auc_holdout=auc(y_c[hoc], kc_hold[:, k - 1]))


B7["knn"] = knn_cls(15)

# ---- 7.2 Record Part 7 coefficients, iterations, metrics, confusion matrices ----
for m in ("lpm", "logit", "probit"):
    for nm, b in zip(cnames, B7[m]["fit"]["beta"]):
        add(f"cls.coef.{m}.{nm}", b)
add("cls.iter.logit", glm_iterations(trc, "logit")); add("cls.iter.probit", glm_iterations(trc, "probit"))
add("cls.lpm.below0", np.sum(B7["lpm"]["st"] < 0)); add("cls.lpm.above1", np.sum(B7["lpm"]["st"] > 1))
for m, e in B7.items():
    for k in ("acc_in_sample", "acc_cv", "acc_holdout", "auc_in_sample", "auc_cv", "auc_holdout"):
        add(f"cls.metric.{m}.{k}", e[k])
    pred = (e["sh"] >= 0.5).astype(int); a = y_c[hoc]
    add(f"cls.cm.{m}.tn", np.sum((a == 0) & (pred == 0))); add(f"cls.cm.{m}.fp", np.sum((a == 0) & (pred == 1)))
    add(f"cls.cm.{m}.fn", np.sum((a == 1) & (pred == 0))); add(f"cls.cm.{m}.tp", np.sum((a == 1) & (pred == 1)))


# ---- 8.1 Part 8: penalized LPM, logit, probit on standardized inputs --------
def glm_path(rows, grid, kind, link):
    """Mean cross-entropy + lambda * penalty (intercept not penalized), by iteratively reweighted least squares:
    each step minimizes the weighted quadratic approximation plus the penalty (ridge: linear solve;
    lasso: coordinate descent), with step halving if the cost rises. lambda = 0 is the unregularized
    statsmodels GLM fit expressed on the standardized scale."""
    st = Standardizer(Xc[rows]); X1 = np.column_stack([np.ones(len(rows)), st(Xc[rows])]); y = y_c[rows]; n, q = X1.shape
    pen = (lambda b: np.sum(b[1:] ** 2)) if kind == "ridge" else (lambda b: np.sum(np.abs(b[1:])))

    def cost(b, lam):
        m = linkinv(link, X1 @ b)
        return -np.mean(y * np.log(m) + (1 - y) * np.log(1 - m)) + lam * pen(b)

    betas, b = [], None
    for lam in grid:
        if lam == 0:
            f = cls_fit(link, rows)["beta"]
            b = np.concatenate([[f[0] + np.sum(f[1:] * st.mu)], f[1:] * st.sd])
        else:
            Fo = cost(b, lam)
            for _ in range(200):
                e = X1 @ b; m = linkinv(link, e); d = dmu(link, e)
                w = d ** 2 / (m * (1 - m)); z = e + (y - m) / d
                H = X1.T @ (w[:, None] * X1) / n; g = X1.T @ (w * z) / n
                if kind == "ridge":
                    nb = np.linalg.solve(H + np.diag(np.r_[0, np.full(q - 1, 2 * lam)]), g)
                else:
                    nb = b.copy()
                    while True:
                        old = nb.copy()
                        for j in range(q):
                            rho = g[j] - H[j] @ nb + H[j, j] * nb[j]
                            nb[j] = rho / H[0, 0] if j == 0 else soft(rho, lam) / H[j, j]
                        if np.max(np.abs(nb - old)) < 1e-13:
                            break
                Fn, h = cost(nb, lam), 0
                while Fn > Fo + 1e-14 and h < 40:
                    nb = (nb + b) / 2; Fn = cost(nb, lam); h += 1
                step = np.max(np.abs(nb - b)); b, Fo = nb, Fn
                if step < 1e-10:
                    break
        betas.append(b.copy())
    return dict(betas=betas, score=lambda i, k: linkinv(link, np.column_stack([np.ones(len(i)), st(Xc[i])]) @ betas[k]))


def lpm_path(rows, grid, kind):
    P = pen_path(Xc[rows], y_c[rows], grid, kind)
    return dict(betas=[np.r_[y_c[rows].mean(), b] for b in P["betas"]], score=lambda i, k: P["predict"](Xc[i], k))


cls_ridge_grid = np.concatenate([[0], 10 ** (-4 + 6 * np.arange(30) / 29)])


def cls_lasso_grid(model):
    Z = Standardizer(Xc[trc])(Xc[trc]); yb = y_c[trc].mean()
    m = np.max(np.abs(Z.T @ (y_c[trc] - yb) / len(trc)))
    lmax = {"lpm": 2 * m, "logit": m, "probit": norm.pdf(norm.ppf(yb)) / (yb * (1 - yb)) * m}[model]
    return np.concatenate([[0], lmax * 10 ** (-4 + 4 * np.arange(30) / 29)])


def tune_cls(model, kind):
    """Tune lambda by CV accuracy (mean of fold accuracies) on the same folds; ties go to the larger lambda."""
    grid = cls_ridge_grid if kind == "ridge" else cls_lasso_grid(model)
    path = (lambda r: lpm_path(r, grid, kind)) if model == "lpm" else (lambda r: glm_path(r, grid, kind, model))
    P = path(trc); acc_f = []
    for f in range(1, Kc + 1):
        te = trc[foldc == f]; Pf = path(trc[foldc != f])
        acc_f.append([accuracy(y_c[te], Pf["score"](te, k)) for k in range(len(grid))])
    cv = np.mean(acc_f, axis=0); g = int(np.max(np.where(cv >= cv.max() - 1e-12)[0]))
    s0, sg = P["score"](hoc, 0), P["score"](hoc, g)
    return dict(tuned=grid[g], cv_acc=cv[g], acc_before=accuracy(y_c[hoc], s0), acc_after=accuracy(y_c[hoc], sg),
                auc_before=auc(y_c[hoc], s0), auc_after=auc(y_c[hoc], sg), beta=P["betas"][g])


print("Classification: ridge and lasso paths...")
for model in ("lpm", "logit", "probit"):
    for kind in ("ridge", "lasso"):
        r = tune_cls(model, kind); key = f"cls.tune.{model}_{kind}"
        for k in ("tuned", "cv_acc", "acc_before", "acc_after", "auc_before", "auc_after"):
            add(f"{key}.{k}", r[k])
        for j, b in enumerate(r["beta"]):
            add(f"{key}.b{j}", b)
# KNN: k = 1..50 by CV accuracy (ties go to the larger k); "before" = k = 15
kacc = np.array([knn_cls(k)["acc_cv"] for k in range(1, KMAX + 1)]); gk = int(np.max(np.where(kacc >= kacc.max() - 1e-12)[0])) + 1
add("cls.tune.knn.tuned", gk); add("cls.tune.knn.cv_acc", kacc[gk - 1])
add("cls.tune.knn.acc_before", knn_cls(15)["acc_holdout"]); add("cls.tune.knn.acc_after", knn_cls(gk)["acc_holdout"])
add("cls.tune.knn.auc_before", knn_cls(15)["auc_holdout"]); add("cls.tune.knn.auc_after", knn_cls(gk)["auc_holdout"])

# =============================================================================
# COMPARE with the page (and with R, if its results exist)
# =============================================================================


def flags(a, ref):
    """Flag values that do not agree with the reference to three significant digits:
    |difference| > 0.0005 x |reference|; for a reference of exactly 0 (lasso), |difference| > 1e-6."""
    return np.where(ref == 0, np.abs(a - ref) > 1e-6, np.abs(a - ref) > 5e-4 * np.abs(ref))


mine = pd.DataFrame({"id": list(results), "value": list(results.values())})
mine.to_csv(DATA / "replication_results_py.csv", index=False)
cmp = page.merge(mine, on="id", how="left", suffixes=("_page", "_py"))
cmp["difference"] = cmp.value_py - cmp.value_page
cmp["flag"] = np.where(cmp.difference.isna(), "MISSING", np.where(flags(cmp.value_py, cmp.value_page), "FLAG", ""))
pd.set_option("display.max_rows", None); pd.set_option("display.width", 160)
print(f"\n==== Python versus the page ({len(cmp)} values) ====")
print(cmp.assign(Python=cmp.value_py.map(lambda v: f"{v:.8g}"), page=cmp.value_page.map(lambda v: f"{v:.8g}"),
                 difference=cmp.difference.map(lambda v: f"{v:.3g}"))[["id", "Python", "page", "difference", "flag"]].to_string(index=False))
print(f"\nPython versus page: {cmp.difference.notna().sum()} values compared, {(cmp.flag == 'FLAG').sum()} flagged "
      f"beyond three significant digits, {(cmp.flag == 'MISSING').sum()} missing.")

r_file = DATA / "replication_results_R.csv"
if r_file.exists():
    rr = pd.read_csv(r_file).merge(mine, on="id", suffixes=("_R", "_py"))
    f = flags(rr.value_py, rr.value_R)
    rel = np.abs(rr.value_py - rr.value_R) / np.maximum(np.abs(rr.value_R), 1e-12)
    print(f"Python versus R: {len(rr)} values compared, {int(f.sum())} flagged beyond three significant digits, "
          f"largest relative difference {rel.max():.2e}.")
    if f.any():
        print(rr[f].to_string(index=False))
else:
    print("R results not found yet (run scripts/replication.R to compare Python with R).")
