-- =====================================================================
-- Financial Analytics (BCB701) CCA - Snowflake worksheet
-- Utkarsh Jain | 1BY23CB059 | Roll number R = 59
-- Basket: PNB, HINDUNILVR, ULTRACEMCO, GRASIM, BPCL | Index: NIFTY 50 | Crypto: XRP-USD
-- Rf 6.9% | VaR 95%, h = 10 days | Cap 50% | PD 5%, LGD 30%, EAD Rs 10,00,000
-- =====================================================================

-- ---------------------------------------------------------------------
-- PART A  Environment + load check
-- ---------------------------------------------------------------------
CREATE WAREHOUSE IF NOT EXISTS FA_WH WAREHOUSE_SIZE = 'XSMALL' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE;
CREATE DATABASE IF NOT EXISTS FA_DB;
CREATE SCHEMA IF NOT EXISTS FA_DB.MARKET;
USE WAREHOUSE FA_WH; USE DATABASE FA_DB; USE SCHEMA MARKET;

-- ALL_PRICES is created and filled from all_prices.csv (Colab write_pandas, or INSERT ... VALUES)
-- CREATE OR REPLACE TABLE FA_DB.MARKET.ALL_PRICES (ticker STRING, trade_date DATE, open FLOAT,
--        high FLOAT, low FLOAT, close FLOAT, volume NUMBER);

-- A.1 Rows loaded per instrument
SELECT ticker, COUNT(*) AS rows_loaded, MIN(trade_date) AS first_date, MAX(trade_date) AS last_date
FROM FA_DB.MARKET.ALL_PRICES GROUP BY ticker ORDER BY ticker;

-- ---------------------------------------------------------------------
-- PART B  Cleaning & preparation
-- ---------------------------------------------------------------------
-- B.1 Missing values per column
SELECT ticker,
       COUNT_IF(trade_date IS NULL) AS miss_date, COUNT_IF(open IS NULL) AS miss_open,
       COUNT_IF(high IS NULL) AS miss_high,       COUNT_IF(low IS NULL) AS miss_low,
       COUNT_IF(close IS NULL) AS miss_close,     COUNT_IF(volume IS NULL) AS miss_volume
FROM FA_DB.MARKET.ALL_PRICES GROUP BY ticker ORDER BY ticker;

-- B.2 Duplicate (ticker, trade_date) rows
SELECT ticker, COUNT(*) - COUNT(DISTINCT trade_date) AS duplicates
FROM FA_DB.MARKET.ALL_PRICES GROUP BY ticker ORDER BY ticker;

-- B.3 Placeholder (non-trading) vendor records: a stock row with zero volume and
--     open = high = low = close (a copy of the previous close), while NIFTY 50 traded normally.
SELECT ticker, trade_date, open, high, low, close, volume
FROM FA_DB.MARKET.ALL_PRICES
WHERE ticker <> 'XRP_USD' AND volume = 0 AND open = high AND high = low AND low = close
ORDER BY trade_date, ticker;

-- B.4 CLEAN_PRICES: dedupe -> NIFTY calendar -> placeholder rows set to NULL -> forward-fill close
CREATE OR REPLACE TABLE FA_DB.MARKET.CLEAN_PRICES AS
WITH dedup AS (
  SELECT * FROM FA_DB.MARKET.ALL_PRICES
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ticker, trade_date ORDER BY trade_date) = 1),
flagged AS (
  SELECT d.*,
         IFF(ticker <> 'XRP_USD' AND volume = 0
             AND open = high AND high = low AND low = close, 1, 0) AS is_stale
  FROM dedup d),
cal  AS (SELECT DISTINCT trade_date FROM dedup WHERE ticker = 'NSEI'),
tk   AS (SELECT DISTINCT ticker FROM dedup),
grid AS (SELECT tk.ticker, cal.trade_date FROM tk CROSS JOIN cal)
SELECT g.ticker, g.trade_date,
       f.close AS close_raw,
       LAST_VALUE(IFF(f.is_stale = 1, NULL, f.close)) IGNORE NULLS
         OVER (PARTITION BY g.ticker ORDER BY g.trade_date
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS close,
       IFF(f.close IS NULL OR f.is_stale = 1, 1, 0) AS was_filled
FROM grid g LEFT JOIN flagged f ON f.ticker = g.ticker AND f.trade_date = g.trade_date;

-- B.5 Daily log returns  r_t = ln(P_t / P_t-1)
CREATE OR REPLACE VIEW FA_DB.MARKET.RETURNS AS
SELECT ticker, trade_date, close,
       LN(close / LAG(close) OVER (PARTITION BY ticker ORDER BY trade_date)) AS log_ret
FROM FA_DB.MARKET.CLEAN_PRICES;

-- B.6 Cleaning summary
SELECT a.ticker, a.rows_before, a.rows_before - a.distinct_dates AS duplicates_removed,
       c.gaps_filled, c.rows_after, r.valid_returns
FROM (SELECT ticker, COUNT(*) AS rows_before, COUNT(DISTINCT trade_date) AS distinct_dates
      FROM FA_DB.MARKET.ALL_PRICES GROUP BY ticker) a
JOIN (SELECT ticker, SUM(was_filled) AS gaps_filled, COUNT(*) AS rows_after
      FROM FA_DB.MARKET.CLEAN_PRICES GROUP BY ticker) c ON c.ticker = a.ticker
JOIN (SELECT ticker, COUNT(log_ret) AS valid_returns FROM FA_DB.MARKET.RETURNS GROUP BY ticker) r
  ON r.ticker = a.ticker
ORDER BY a.ticker;

-- ---------------------------------------------------------------------
-- PART C  Descriptive statistics (daily log returns)
-- ---------------------------------------------------------------------
SELECT ticker,
       ROUND(AVG(log_ret)*100, 4)                 AS mean_pct,
       ROUND(MEDIAN(log_ret)*100, 4)              AS median_pct,
       ROUND(STDDEV(log_ret)*100, 4)              AS vol_daily_pct,
       ROUND(STDDEV(log_ret)*SQRT(252)*100, 2)    AS vol_annual_pct,
       ROUND(SKEW(log_ret), 3)                    AS skewness,
       ROUND(KURTOSIS(log_ret), 3)                AS excess_kurtosis,
       ROUND(MIN(log_ret)*100, 2)                 AS worst_day_pct,
       ROUND(MAX(log_ret)*100, 2)                 AS best_day_pct
FROM FA_DB.MARKET.RETURNS
WHERE log_ret IS NOT NULL AND ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
GROUP BY ticker ORDER BY vol_daily_pct DESC;

-- ---------------------------------------------------------------------
-- PART D  Correlation, base-100 performance, candlestick data
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW FA_DB.MARKET.V_CORR AS
SELECT a.ticker AS stock_1, b.ticker AS stock_2, ROUND(CORR(a.log_ret, b.log_ret), 3) AS correlation
FROM FA_DB.MARKET.RETURNS a
JOIN FA_DB.MARKET.RETURNS b ON a.trade_date = b.trade_date
WHERE a.ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
  AND b.ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
  AND a.log_ret IS NOT NULL AND b.log_ret IS NOT NULL
GROUP BY a.ticker, b.ticker;

-- pairs ranked (each pair once)
SELECT stock_1, stock_2, correlation FROM FA_DB.MARKET.V_CORR
WHERE stock_1 < stock_2 ORDER BY correlation DESC;

-- average correlation of each stock with the other four
SELECT stock_1, ROUND(AVG(correlation), 3) AS avg_corr_with_others
FROM FA_DB.MARKET.V_CORR WHERE stock_1 <> stock_2 GROUP BY stock_1 ORDER BY avg_corr_with_others;

CREATE OR REPLACE VIEW FA_DB.MARKET.V_NORM100 AS
SELECT ticker, trade_date,
       100 * close / FIRST_VALUE(close) OVER (PARTITION BY ticker ORDER BY trade_date) AS idx100
FROM FA_DB.MARKET.CLEAN_PRICES;

-- start / end price and total return
SELECT ticker,
       ROUND(MAX(IFF(trade_date = (SELECT MIN(trade_date) FROM FA_DB.MARKET.CLEAN_PRICES), close, NULL)), 2) AS start_price,
       ROUND(MAX(IFF(trade_date = (SELECT MAX(trade_date) FROM FA_DB.MARKET.CLEAN_PRICES), close, NULL)), 2) AS end_price,
       ROUND(100 * end_price / start_price, 1) AS ending_index,
       ROUND(100 * (end_price / start_price - 1), 1) AS total_return_pct
FROM FA_DB.MARKET.CLEAN_PRICES WHERE ticker <> 'XRP_USD'
GROUP BY ticker ORDER BY total_return_pct DESC;

-- candlestick data: PNB, June 2024 (contains PNB's worst day, 4 June 2024)
SELECT trade_date, open, high, low, close, volume
FROM FA_DB.MARKET.ALL_PRICES
WHERE ticker = 'PNB' AND trade_date BETWEEN '2024-06-01' AND '2024-06-30'
ORDER BY trade_date;

-- ---------------------------------------------------------------------
-- PART E  Risk analytics (95% confidence, h = 10 days, Rs 10,00,000 in PNB)
-- ---------------------------------------------------------------------
-- E.1 Historical-simulation VaR (all five stocks for comparison; PNB is the assigned position)
SELECT ticker,
       ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) * 100, 3)                 AS hs_var_1d_pct,
       ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) * 1000000, 0)             AS hs_var_1d_inr,
       ROUND(-PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) * 1000000 * SQRT(10), 0)  AS hs_var_10d_inr
FROM FA_DB.MARKET.RETURNS
WHERE log_ret IS NOT NULL AND ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
GROUP BY ticker ORDER BY hs_var_1d_inr DESC;

-- E.2 Parametric (normal) VaR, z(95%) = 1.645
SELECT ticker, AVG(log_ret) AS mu, STDDEV(log_ret) AS sigma,
       ROUND(-(AVG(log_ret) - 1.645 * STDDEV(log_ret)) * 1000000, 0)            AS param_var_1d_inr,
       ROUND(-(AVG(log_ret) - 1.645 * STDDEV(log_ret)) * 1000000 * SQRT(10), 0) AS param_var_10d_inr
FROM FA_DB.MARKET.RETURNS
WHERE log_ret IS NOT NULL AND ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
GROUP BY ticker ORDER BY param_var_1d_inr DESC;

-- E.3 Tail beyond VaR for PNB: historical Expected Shortfall (average of the worst 5% of days)
WITH q AS (SELECT PERCENTILE_CONT(0.05) WITHIN GROUP (ORDER BY log_ret) AS var_q
           FROM FA_DB.MARKET.RETURNS WHERE ticker = 'PNB' AND log_ret IS NOT NULL)
SELECT COUNT(*) AS tail_days, ROUND(-AVG(r.log_ret) * 1000000, 0) AS hs_es_1d_inr,
       ROUND(-MIN(r.log_ret) * 1000000, 0) AS worst_day_loss_inr
FROM FA_DB.MARKET.RETURNS r, q
WHERE r.ticker = 'PNB' AND r.log_ret <= q.var_q;

-- E.4 Credit risk: EL = PD x LGD x EAD (base and PD x 3)
WITH scenarios AS (
  SELECT * FROM VALUES ('Base case', 0.05, 0.30, 1000000), ('Stressed (PD x 3)', 0.15, 0.30, 1000000)
  AS s(scenario, pd, lgd, ead))
SELECT scenario, pd*100 AS pd_pct, lgd*100 AS lgd_pct, ead,
       pd*lgd*ead AS expected_loss, pd*lgd*100 AS el_pct_of_ead
FROM scenarios;

-- ---------------------------------------------------------------------
-- PART F  Portfolio analytics
-- ---------------------------------------------------------------------
-- F.1 Annualised return and volatility
SELECT ticker, ROUND(AVG(log_ret)*252*100, 2) AS ann_return_pct,
       ROUND(STDDEV(log_ret)*SQRT(252)*100, 2) AS ann_vol_pct
FROM FA_DB.MARKET.RETURNS
WHERE log_ret IS NOT NULL AND ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
GROUP BY ticker ORDER BY ann_return_pct DESC;

-- F.2 Annualised covariance matrix (5 x 5, COVAR_SAMP x 252)
WITH c AS (
  SELECT a.ticker AS stock_1, b.ticker AS stock_2,
         ROUND(COVAR_SAMP(a.log_ret, b.log_ret) * 252, 5) AS ann_cov
  FROM FA_DB.MARKET.RETURNS a JOIN FA_DB.MARKET.RETURNS b ON a.trade_date = b.trade_date
  WHERE a.ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
    AND b.ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
    AND a.log_ret IS NOT NULL AND b.log_ret IS NOT NULL
  GROUP BY a.ticker, b.ticker)
SELECT * FROM c PIVOT (MAX(ann_cov) FOR stock_2 IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL'))
  AS p (stock, pnb, hindunilvr, ultracemco, grasim, bpcl)
ORDER BY stock;

-- F.3 Export for the portfolio simulation (Python): wide table of daily returns
SELECT * FROM (SELECT ticker, trade_date, log_ret FROM FA_DB.MARKET.RETURNS
               WHERE ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL') AND log_ret IS NOT NULL)
PIVOT (MAX(log_ret) FOR ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL'))
ORDER BY trade_date;

-- F.4 Beta vs NIFTY 50
CREATE OR REPLACE VIEW FA_DB.MARKET.V_BETA AS
SELECT s.ticker, ROUND(REGR_SLOPE(s.log_ret, m.log_ret), 3) AS beta,
       ROUND(CORR(s.log_ret, m.log_ret), 3) AS corr_with_nifty
FROM FA_DB.MARKET.RETURNS s
JOIN FA_DB.MARKET.RETURNS m ON s.trade_date = m.trade_date
WHERE m.ticker = 'NSEI' AND s.ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
  AND s.log_ret IS NOT NULL AND m.log_ret IS NOT NULL
GROUP BY s.ticker;
SELECT * FROM FA_DB.MARKET.V_BETA ORDER BY beta DESC;

-- F.5 30-day rolling annualised volatility: PNB
SELECT trade_date,
       STDDEV(log_ret) OVER (ORDER BY trade_date ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) * SQRT(252) * 100
         AS roll_vol_30_ann_pct
FROM FA_DB.MARKET.RETURNS WHERE ticker = 'PNB' AND log_ret IS NOT NULL ORDER BY trade_date;

-- min / max of the full 30-day windows
WITH rv AS (
  SELECT trade_date,
         STDDEV(log_ret) OVER (ORDER BY trade_date ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) * SQRT(252) * 100 AS v,
         ROW_NUMBER() OVER (ORDER BY trade_date) AS rn
  FROM FA_DB.MARKET.RETURNS WHERE ticker = 'PNB' AND log_ret IS NOT NULL)
SELECT ROUND(MIN(v), 2) AS min_roll_vol, ROUND(MAX(v), 2) AS max_roll_vol,
       MAX_BY(trade_date, v) AS peak_date, MIN_BY(trade_date, v) AS trough_date
FROM rv WHERE rn >= 30;

-- ---------------------------------------------------------------------
-- PART G  Advanced application
-- ---------------------------------------------------------------------
-- G.1 3-sigma abnormal return days
WITH stock_stats AS (
  SELECT ticker, AVG(log_ret) AS mean_return, STDDEV(log_ret) AS std_return
  FROM FA_DB.MARKET.RETURNS
  WHERE log_ret IS NOT NULL AND ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL')
  GROUP BY ticker)
SELECT r.ticker, r.trade_date, ROUND(r.log_ret*100, 2) AS return_pct,
       ROUND((r.log_ret - s.mean_return) / s.std_return, 2) AS z_score
FROM FA_DB.MARKET.RETURNS r JOIN stock_stats s ON r.ticker = s.ticker
WHERE r.log_ret IS NOT NULL AND ABS((r.log_ret - s.mean_return) / s.std_return) > 3
ORDER BY r.ticker, r.trade_date;

-- G.1b outlier count per stock
WITH stock_stats AS (
  SELECT ticker, AVG(log_ret) AS m, STDDEV(log_ret) AS sd FROM FA_DB.MARKET.RETURNS
  WHERE log_ret IS NOT NULL AND ticker IN ('PNB','HINDUNILVR','ULTRACEMCO','GRASIM','BPCL') GROUP BY ticker),
z AS (SELECT r.ticker, (r.log_ret - s.m) / s.sd AS z FROM FA_DB.MARKET.RETURNS r JOIN stock_stats s USING (ticker)
      WHERE r.log_ret IS NOT NULL)
SELECT ticker, COUNT_IF(ABS(z) > 3) AS outlier_days, COUNT_IF(z > 3) AS up_days, COUNT_IF(z < -3) AS down_days
FROM z GROUP BY ticker ORDER BY outlier_days DESC;

-- G.2 Crypto: XRP on its native 7-day calendar (annualised with SQRT(365))
WITH c AS (
  SELECT trade_date, LN(close / LAG(close) OVER (ORDER BY trade_date)) AS log_ret
  FROM FA_DB.MARKET.ALL_PRICES WHERE ticker = 'XRP_USD')
SELECT COUNT(log_ret) AS n_days,
       ROUND(STDDEV(log_ret)*100, 3)            AS vol_daily_pct,
       ROUND(STDDEV(log_ret)*SQRT(365)*100, 2)  AS vol_annual_pct,
       ROUND(SKEW(log_ret), 3)                  AS skewness,
       ROUND(KURTOSIS(log_ret), 3)              AS excess_kurtosis,
       ROUND(MIN(log_ret)*100, 2)               AS worst_day_pct,
       ROUND(MAX(log_ret)*100, 2)               AS best_day_pct
FROM c WHERE log_ret IS NOT NULL;

-- G.2b the same statistics for the stocks and NIFTY 50 (annualised with SQRT(252))
SELECT ticker, ROUND(STDDEV(log_ret)*100, 3) AS vol_daily_pct,
       ROUND(STDDEV(log_ret)*SQRT(252)*100, 2) AS vol_annual_pct,
       ROUND(SKEW(log_ret), 3) AS skewness, ROUND(KURTOSIS(log_ret), 3) AS excess_kurtosis,
       ROUND(MIN(log_ret)*100, 2) AS worst_day_pct, ROUND(MAX(log_ret)*100, 2) AS best_day_pct
FROM FA_DB.MARKET.RETURNS WHERE log_ret IS NOT NULL AND ticker <> 'XRP_USD'
GROUP BY ticker ORDER BY vol_daily_pct DESC;
