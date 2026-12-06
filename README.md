# FA_CCA_R59 - Analysing an Equity Portfolio in Snowflake

Financial Analytics (BCB701) CCA, BMS Institute of Technology and Management

**Utkarsh Jain | 1BY23CB059 | Roll number R = 59**

| Item | Value |
|---|---|
| Basket | PNB, HINDUNILVR, ULTRACEMCO, GRASIM, BPCL |
| Benchmark / crypto | NIFTY 50 (^NSEI) / XRP-USD |
| Parameters | Rf 6.9%, VaR 95% over 10 days, weight cap 50%, PD 5%, LGD 30%, EAD Rs 10,00,000 |
| Window | 1 Nov 2022 - 31 Oct 2025 (742 NSE trading days) |

## Files

- `FA_CCA_R59_Snowflake_Worksheet.sql` - all Snowflake SQL (setup, cleaning, log returns, statistics, correlation, VaR, credit EL, covariance, beta, rolling volatility, 3-sigma anomalies, crypto statistics). Database FA_DB, schema MARKET, warehouse FA_WH.
- `FA_CCA_R59_Python.ipynb` - Google Colab notebook: assignment from R, Yahoo Finance download, load into Snowflake, portfolio simulation (10,000 portfolios) and charts.
- `FA_CCA_R59_Python.py` - the same notebook as a plain Python script.
