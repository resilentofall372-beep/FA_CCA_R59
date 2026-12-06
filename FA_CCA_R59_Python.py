# %% [markdown]
# # Financial Analytics (BCB701) CCA - Python notebook
# **Utkarsh Jain | 1BY23CB059 | Roll number R = 59**
#
# Python is used for: (1) computing the personal assignment, (2) downloading the data,
# (3) loading it into Snowflake, (4) the portfolio simulation and (5) the charts.
# All statistics, VaR, correlation, beta, rolling volatility and anomaly flags are computed
# in Snowflake SQL (see FA_CCA_R59_Snowflake_Worksheet.sql); this notebook cross-checks them.

# %%
!pip install -q yfinance "snowflake-connector-python[pandas]" matplotlib scipy

# %% [markdown]
# ## 0. Personal assignment from R = 59

# %%
R = 59
MASTER = ["RELIANCE","TCS","HDFCBANK","INFY","ICICIBANK","HINDUNILVR","ITC","SBIN","BHARTIARTL","KOTAKBANK",
          "LT","AXISBANK","BAJFINANCE","ASIANPAINT","MARUTI","HCLTECH","SUNPHARMA","TITAN","ULTRACEMCO","WIPRO",
          "NESTLEIND","ONGC","NTPC","POWERGRID","M&M","TATAMOTORS","TATASTEEL","JSWSTEEL","ADANIENT","ADANIPORTS",
          "COALINDIA","GRASIM","HINDALCO","BAJAJFINSV","BAJAJ-AUTO","BRITANNIA","CIPLA","DRREDDY","DIVISLAB","EICHERMOT",
          "HEROMOTOCO","INDUSINDBK","TECHM","APOLLOHOSP","BPCL","HDFCLIFE","SBILIFE","TATACONSUM","LTIM","UPL",
          "DMART","PIDILITIND","GODREJCP","DABUR","HAVELLS","SIEMENS","BOSCHLTD","AMBUJACEM","BANKBARODA","PNB",
          "GAIL","IOC","VEDL","ZOMATO","DLF","ICICIPRULI","MARICO"]
idx = [(R + 13 * k) % 67 for k in range(5)]
basket = [MASTER[i] for i in idx]
crypto = ["BTC-USD", "ETH-USD", "SOL-USD", "XRP-USD"][R % 4]
params = {
    "Risk-free rate Rf": 0.060 + (R % 10) * 0.001,
    "VaR confidence": 0.95 if R % 2 else 0.99,
    "VaR horizon (days)": 5 + (R % 6),
    "Max weight cap": 0.30 + (R % 5) * 0.05,
    "PD": (1 + (R % 5)) / 100,
    "Recovery": 0.55 + (R % 4) * 0.05,
    "EAD (Rs)": (5 + (R % 6)) * 100_000,
}
params["LGD"] = 1 - params["Recovery"]
print("Indices:", idx)
print("Basket :", basket)
print("Crypto :", crypto)
for k, v in params.items():
    print(f"{k:20s}: {v}")
# -> Indices [59, 5, 18, 31, 44]; PNB, HINDUNILVR, ULTRACEMCO, GRASIM, BPCL; XRP-USD
# -> Rf 6.9%, VaR 95%, h = 10 days, cap 50%, PD 5%, recovery 70% (LGD 30%), EAD Rs 10,00,000

# %% [markdown]
# ## 1. Download daily OHLCV (Yahoo Finance) -> all_prices.csv

# %%
import yfinance as yf, pandas as pd, numpy as np

tickers = {"PNB.NS": "PNB", "HINDUNILVR.NS": "HINDUNILVR", "ULTRACEMCO.NS": "ULTRACEMCO",
           "GRASIM.NS": "GRASIM", "BPCL.NS": "BPCL", "^NSEI": "NSEI", "XRP-USD": "XRP_USD"}
frames = []
for tk, name in tickers.items():
    df = yf.download(tk, start="2022-11-01", end="2025-11-01", auto_adjust=True, progress=False)  # end is exclusive
    if isinstance(df.columns, pd.MultiIndex):
        df.columns = df.columns.get_level_values(0)
    df = df.reset_index()[["Date", "Open", "High", "Low", "Close", "Volume"]]
    df.columns = ["trade_date", "open", "high", "low", "close", "volume"]
    df.insert(0, "ticker", name)
    frames.append(df)
    print(f"{name:11s} {len(df):5d} rows  {df.trade_date.min().date()} -> {df.trade_date.max().date()}")
allp = pd.concat(frames, ignore_index=True)
allp.to_csv("all_prices.csv", index=False)
print("Total rows:", len(allp))   # 5,548 = 6 x 742 + 1,096

# %% [markdown]
# ## 2. Load all_prices.csv into Snowflake (FA_DB.MARKET.ALL_PRICES)

# %%
import snowflake.connector
from snowflake.connector.pandas_tools import write_pandas
from getpass import getpass

conn = snowflake.connector.connect(
    account=input("Snowflake account identifier: "),
    user=input("Snowflake user: "),
    password=getpass("Snowflake password: "),
    role="ACCOUNTADMIN", warehouse="FA_WH", database="FA_DB", schema="MARKET")
allp["trade_date"] = pd.to_datetime(allp["trade_date"]).dt.date
ok, _, nrows, _ = write_pandas(conn, allp, table_name="ALL_PRICES", database="FA_DB", schema="MARKET",
                               quote_identifiers=False, auto_create_table=True, overwrite=True)
print("Loaded:", ok, "| rows:", nrows)

# %% [markdown]
# ## 3. Read the cleaned log returns back from Snowflake (RETURNS view, built in the worksheet)

# %%
S = ["PNB", "HINDUNILVR", "ULTRACEMCO", "GRASIM", "BPCL"]
q = """SELECT ticker, trade_date, log_ret FROM FA_DB.MARKET.RETURNS
       WHERE log_ret IS NOT NULL AND ticker <> 'XRP_USD' ORDER BY trade_date"""
ret_long = pd.read_sql(q, conn)
ret_long.columns = [c.lower() for c in ret_long.columns]
R_all = ret_long.pivot(index="trade_date", columns="ticker", values="log_ret")
R_all.index = pd.to_datetime(R_all.index)
r = R_all[S]
print(r.shape)   # (741, 5)

px = pd.read_sql("SELECT ticker, trade_date, close FROM FA_DB.MARKET.CLEAN_PRICES WHERE ticker <> 'XRP_USD'", conn)
px.columns = [c.lower() for c in px.columns]
P = px.pivot(index="trade_date", columns="ticker", values="close"); P.index = pd.to_datetime(P.index)

xrp = pd.read_sql("SELECT trade_date, close FROM FA_DB.MARKET.ALL_PRICES WHERE ticker = 'XRP_USD' ORDER BY trade_date", conn)
xrp.columns = [c.lower() for c in xrp.columns]
xr = np.log(xrp.close / xrp.close.shift(1)).dropna()

# %% [markdown]
# ## 4. Cross-check of the Snowflake statistics (Part C)

# %%
desc = pd.DataFrame({
    "mean %": r.mean() * 100, "median %": r.median() * 100, "sd daily %": r.std() * 100,
    "sd annual %": r.std() * np.sqrt(252) * 100, "skew": r.skew(), "excess kurt": r.kurt(),
    "worst %": r.min() * 100, "best %": r.max() * 100})
print(desc.sort_values("sd daily %", ascending=False).round(4))
print("\nCorrelation matrix:\n", r.corr().round(3))

# %% [markdown]
# ## 5. Risk cross-check (Part E): 95% VaR on Rs 10,00,000 in PNB, h = 10 days, and credit EL

# %%
POS, Z95, H = 1_000_000, 1.645, 10
for s in S:
    hs = -np.percentile(r[s], 5) * POS                       # = PERCENTILE_CONT(0.05)
    pv = -(r[s].mean() - Z95 * r[s].std()) * POS
    print(f"{s:11s} HS 1d {hs:9,.0f} | 10d {hs*np.sqrt(H):10,.0f} || Param 1d {pv:9,.0f} | 10d {pv*np.sqrt(H):10,.0f}")
p = r["PNB"]; qv = np.percentile(p, 5)
print("PNB historical ES (avg of worst 5%):", round(-p[p <= qv].mean() * POS))
PD, LGD, EAD = 0.05, 0.30, 1_000_000
print("EL base    :", PD * LGD * EAD)          # 15,000
print("EL stressed:", 3 * PD * LGD * EAD)      # 45,000

# %% [markdown]
# ## 6. Portfolio simulation (Part F): 10,000 random long-only portfolios, cap 50%, Rf 6.9%

# %%
rf, cap = 0.069, 0.50
mu = (r.mean() * 252).values
cov = (r.cov() * 252).values
rng = np.random.default_rng(59)
W = rng.random((10_000, 5)); W = W / W.sum(axis=1, keepdims=True)
valid = (W <= cap).all(axis=1); Wv = W[valid]
port_ret = Wv @ mu
port_risk = np.sqrt(np.einsum("ij,jk,ik->i", Wv, cov, Wv))
sharpe = (port_ret - rf) / port_risk
print("valid portfolios:", valid.sum(), "| discarded (cap):", (~valid).sum())
imv, ims = port_risk.argmin(), sharpe.argmax()
for name, i in [("Minimum-variance", imv), ("Maximum-Sharpe", ims)]:
    print(f"\n{name}: " + ", ".join(f"{s} {w*100:.2f}%" for s, w in zip(S, Wv[i])))
    print(f"  return {port_ret[i]*100:.2f}% | risk {port_risk[i]*100:.2f}% | Sharpe {sharpe[i]:.3f}")
ew = np.ones(5) / 5
print(f"\nEqual-weight: return {ew@mu*100:.2f}% | risk {np.sqrt(ew@cov@ew)*100:.2f}% | "
      f"Sharpe {(ew@mu-rf)/np.sqrt(ew@cov@ew):.3f}")

# exact check with an optimiser
from scipy.optimize import minimize
cons = [{"type": "eq", "fun": lambda w: w.sum() - 1}]; bnds = [(0, cap)] * 5
opt = minimize(lambda w: -(w @ mu - rf) / np.sqrt(w @ cov @ w), ew, bounds=bnds, constraints=cons)
print("Optimiser max-Sharpe:", dict(zip(S, (opt.x * 100).round(2))), "Sharpe", round(-opt.fun, 3))

beta = {s: np.polyfit(R_all["NSEI"], R_all[s], 1)[0] for s in S}
bvec = np.array([beta[s] for s in S])
print("Betas:", {k: round(v, 3) for k, v in beta.items()})
print("Portfolio betas -> min-var", round(Wv[imv] @ bvec, 2), "| max-Sharpe", round(Wv[ims] @ bvec, 2))

# %% [markdown]
# ## 7. Charts

# %%
import matplotlib.pyplot as plt, matplotlib.dates as mdates
from scipy.stats import norm
C = {"PNB": "#2E5EAA", "HINDUNILVR": "#E07B39", "ULTRACEMCO": "#3A9E6F", "GRASIM": "#8E5BB5", "BPCL": "#C9483B"}

# C.2 PNB distribution vs normal
x = np.linspace(p.min() * 100 - 1, p.max() * 100 + 1, 500)
plt.figure(figsize=(8, 4))
plt.hist(p * 100, bins=70, density=True, alpha=0.55, color=C["PNB"], label="PNB daily log returns")
plt.plot(x, norm.pdf(x, p.mean() * 100, p.std() * 100), "k", label="Normal fit")
plt.title("PNB daily returns vs a fitted normal distribution"); plt.xlabel("Daily log return (%)"); plt.ylabel("Density")
plt.legend(); plt.show()

# D.3 correlation heatmap
Cm = r.corr()
plt.figure(figsize=(6, 5)); plt.imshow(Cm, cmap="Blues", vmin=0, vmax=1); plt.colorbar(label="Correlation")
plt.xticks(range(5), S, rotation=30); plt.yticks(range(5), S)
for i in range(5):
    for j in range(5):
        plt.text(j, i, f"{Cm.iloc[i, j]:.3f}", ha="center", va="center")
plt.title("Correlation heatmap (daily log returns)"); plt.show()

# D.5 base-100
idx100 = P / P.iloc[0] * 100
plt.figure(figsize=(9.5, 4.5))
for s in S:
    plt.plot(idx100.index, idx100[s], color=C[s], label=s)
plt.plot(idx100.index, idx100["NSEI"], "k--", lw=2, label="NIFTY 50")
plt.axhline(100, color="grey", lw=0.8)
plt.title("Normalised prices (1 Nov 2022 = 100)"); plt.ylabel("Index level"); plt.xlabel("Date"); plt.legend(ncol=3); plt.show()

# D.7 candlestick: PNB, June 2024
c = allp[(allp.ticker == "PNB") & (pd.to_datetime(allp.trade_date) >= "2024-06-01")
         & (pd.to_datetime(allp.trade_date) <= "2024-06-30")].reset_index(drop=True)
fig, (ax, av) = plt.subplots(2, 1, figsize=(9.5, 5.5), sharex=True, gridspec_kw={"height_ratios": [3, 1]})
for i, row in c.iterrows():
    col = "#2E9E5B" if row.close >= row.open else "#D64541"
    ax.vlines(i, row.low, row.high, color=col)
    ax.add_patch(plt.Rectangle((i - 0.32, min(row.open, row.close)), 0.64, max(abs(row.close - row.open), 0.08), color=col))
    av.bar(i, row.volume / 1e6, color=col, width=0.64)
ax.set_xlim(-0.8, len(c) - 0.2); ax.autoscale_view()
ax.set_title("PNB candlestick chart with volume, June 2024"); ax.set_ylabel("Price (Rs)"); av.set_ylabel("Volume (M)")
av.set_xticks(range(len(c))); av.set_xticklabels(pd.to_datetime(c.trade_date).dt.strftime("%d")); plt.show()

# E.2 VaR cut-offs
plt.figure(figsize=(8.5, 4))
plt.hist(p * 100, bins=70, density=True, color="#9DB4D8")
plt.axvline(qv * 100, color="#C9483B", lw=2, label="Historical 95% VaR")
plt.axvline((p.mean() - Z95 * p.std()) * 100, color="#2E5EAA", ls="--", lw=2, label="Parametric 95% VaR")
plt.axvline(p[p <= qv].mean() * 100, color="#7A1F1F", ls=":", label="Historical ES")
plt.title("PNB return distribution with 95% VaR cut-offs"); plt.xlabel("Daily log return (%)"); plt.legend(); plt.show()

# F.3 simulated portfolios
plt.figure(figsize=(8.5, 5))
sc = plt.scatter(port_risk * 100, port_ret * 100, c=sharpe, cmap="viridis", s=6); plt.colorbar(sc, label="Sharpe (Rf 6.9%)")
plt.scatter(port_risk[imv] * 100, port_ret[imv] * 100, marker="*", s=300, color="#2E5EAA", label="Minimum-variance")
plt.scatter(port_risk[ims] * 100, port_ret[ims] * 100, marker="*", s=300, color="#C9483B", label="Maximum-Sharpe")
plt.xlabel("Annualised risk (%)"); plt.ylabel("Annualised return (%)"); plt.title("Simulated portfolios (cap 50%)"); plt.legend(); plt.show()

# F.8 rolling volatility
rv = p.rolling(30).std() * np.sqrt(252) * 100
plt.figure(figsize=(9.5, 4)); plt.plot(rv.index, rv, color=C["PNB"], label="30-day rolling volatility")
plt.axhline(p.std() * np.sqrt(252) * 100, color="k", ls="--", label="Full-period volatility")
plt.title("PNB 30-day rolling annualised volatility"); plt.ylabel("%"); plt.legend(); plt.show()

# G.3 3-sigma outliers for PNB
z = (r - r.mean()) / r.std()
print("3-sigma outlier days per stock:\n", (z.abs() > 3).sum())
fl = p[z["PNB"].abs() > 3]
plt.figure(figsize=(9.5, 4)); plt.plot(p.index, p * 100, color="#9DB4D8")
for b in (p.mean() + 3 * p.std(), p.mean() - 3 * p.std()):
    plt.axhline(b * 100, color="#C9483B", ls="--")
plt.scatter(fl.index, fl * 100, color="#C9483B", zorder=5)
plt.title("PNB daily returns with +/-3 sigma bands"); plt.ylabel("Daily log return (%)"); plt.show()

# G.6 XRP vs the calmest stock
h = r["HINDUNILVR"] * 100; xx = xr * 100
lo, hi = np.percentile(np.r_[h, xx], [1, 99])
plt.figure(figsize=(8.5, 4))
plt.hist(xx[(xx >= lo) & (xx <= hi)], bins=70, density=True, alpha=0.55, color="#6C5CE7", label="XRP-USD")
plt.hist(h[(h >= lo) & (h <= hi)], bins=70, density=True, alpha=0.6, color=C["HINDUNILVR"], label="HINDUNILVR")
plt.title("Return distributions: XRP-USD vs HINDUNILVR"); plt.xlabel("Daily log return (%)"); plt.legend(); plt.show()
print("XRP: daily vol %.3f%%, annual (sqrt 365) %.2f%%, skew %.3f, excess kurtosis %.3f"
      % (xr.std() * 100, xr.std() * np.sqrt(365) * 100, xr.skew(), xr.kurt()))

# %%
conn.close()
