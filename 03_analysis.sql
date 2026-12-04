-- Berka bank dataset: loan and transaction analysis (SQLite)
-- Run 02_data_quality.sql first: these queries use the <table>_clean views.
-- A loan counts as bad if it finished unpaid (status B) or is running in debt (status D).

-- ========================================
-- BASE VIEW
-- ========================================

-- 1. One row per loan, joined to the account owner, the district of the owner and the account
DROP VIEW IF EXISTS loan_base;
CREATE VIEW loan_base AS
SELECT
  l.loan_id,
  l.account_id,
  l.loan_date,
  l.amount,
  l.duration,
  l.payments,
  l.loan_status,
  CASE WHEN l.loan_status IN ('Finished - unpaid', 'Running - in debt')
       THEN 1 ELSE 0 END AS is_bad,
  c.gender,
  CAST((julianday(l.loan_date) - julianday(c.birth_date)) / 365.25 AS INTEGER) AS
age_at_loan,
  d.region,
  a.opened_date,
  CASE WHEN u.disp_id IS NULL THEN 'No' ELSE 'Yes' END AS has_second_user
FROM loan_clean AS l
JOIN account_clean AS a
  ON a.account_id = l.account_id
JOIN disp AS o
  ON o.account_id = l.account_id
AND o.type = 'OWNER'
JOIN client_clean AS c
  ON c.client_id = o.client_id
JOIN district_clean AS d
  ON d.district_id = c.district_id
LEFT JOIN disp AS u
  ON u.account_id = l.account_id
AND u.type = 'DISPONENT';

-- 2. Verify loan_base: the joins must not add or lose loans
SELECT
  COUNT(*)                AS row_count,
  COUNT(DISTINCT loan_id) AS unique_loans,
  SUM(is_bad)             AS bad_loans
FROM loan_base;

-- ========================================
-- LOAN PORTFOLIO
-- ========================================

-- 3. Portfolio by status
SELECT
  loan_status,
  COUNT(*) AS loans,
  ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM loan_base), 1) AS pct_of_loans,
  SUM(amount)           AS total_amount,
  ROUND(AVG(amount), 0) AS avg_amount
FROM loan_base
GROUP BY loan_status;

-- 4. Bad-loan rate by loan duration
SELECT
  duration AS duration_months,
  COUNT(*)    AS loans,
  SUM(is_bad) AS bad_loans,
  ROUND(100.0 * SUM(is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base
GROUP BY duration
ORDER BY duration;

-- 5. Bad-loan rate by monthly payment
SELECT
  CASE
    WHEN payments < 2000 THEN '1. Under 2,000'
    WHEN payments < 4000 THEN '2. 2,000 - 3,999'
    WHEN payments < 6000 THEN '3. 4,000 - 5,999'
    WHEN payments < 8000 THEN '4. 6,000 - 7,999'
    ELSE                      '5. 8,000 or more'
  END AS monthly_payment,
  COUNT(*)    AS loans,
  SUM(is_bad) AS bad_loans,
  ROUND(100.0 * SUM(is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base
GROUP BY monthly_payment
ORDER BY monthly_payment;

-- 6. Loans granted per year
SELECT
  strftime('%Y', loan_date) AS year_granted,
  COUNT(*)    AS loans,
  SUM(amount) AS total_amount,
  SUM(is_bad) AS bad_loans,
  ROUND(100.0 * SUM(is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base
GROUP BY year_granted
ORDER BY year_granted;

-- ========================================
-- BORROWERS
-- ========================================

-- 7. Bad-loan rate by gender
SELECT
  gender,
  COUNT(*)    AS loans,
  SUM(is_bad) AS bad_loans,
  ROUND(100.0 * SUM(is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base
GROUP BY gender;

-- 8. Bad-loan rate by age on the loan date
SELECT
  CASE
    WHEN age_at_loan < 25 THEN '1. Under 25'
    WHEN age_at_loan < 35 THEN '2. 25 - 34'
    WHEN age_at_loan < 45 THEN '3. 35 - 44'
    WHEN age_at_loan < 55 THEN '4. 45 - 54'
    ELSE                       '5. 55 or older'
  END AS age_group,
  COUNT(*)    AS loans,
  SUM(is_bad) AS bad_loans,
  ROUND(100.0 * SUM(is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base
GROUP BY age_group
ORDER BY age_group;

-- 9. Regions ranked by bad-loan rate
SELECT
  region,
  COUNT(*)    AS loans,
  SUM(is_bad) AS bad_loans,
  ROUND(100.0 * SUM(is_bad) / COUNT(*), 1) AS bad_rate_pct,
  RANK() OVER (ORDER BY 1.0 * SUM(is_bad) / COUNT(*) DESC) AS risk_rank
FROM loan_base
GROUP BY region
ORDER BY risk_rank;

-- 10. Accounts with a second authorised user
SELECT
  has_second_user,
  COUNT(*)    AS loans,
  SUM(is_bad) AS bad_loans,
  ROUND(100.0 * SUM(is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base
GROUP BY has_second_user;

-- ========================================
-- ACCOUNT HISTORY BEFORE THE LOAN
-- ========================================

-- 11. One row per loan: what the account looked like before the loan was granted
DROP VIEW IF EXISTS loan_history;
CREATE VIEW loan_history AS
SELECT
  b.loan_id,
  COUNT(*)       AS transactions_before,
  MIN(t.balance) AS lowest_balance_before,
  SUM(CASE WHEN t.direction = 'Credit'
            AND t.trans_date >= DATE(b.loan_date, '-3 months')
           THEN t.amount ELSE 0 END) / 3.0 AS monthly_inflow_before
FROM loan_base AS b
JOIN trans_clean AS t
  ON t.account_id = b.account_id
AND t.trans_date < b.loan_date
GROUP BY b.loan_id;

-- 12. Verify loan_history: one row per loan, and at least 3 months of history behind every loan
SELECT
  COUNT(*)                   AS row_count,
  MIN(h.transactions_before) AS fewest_transactions_before,
  MIN(julianday(b.loan_date) - julianday(b.opened_date)) AS shortest_history_days
FROM loan_history AS h
JOIN loan_base AS b
  ON b.loan_id = h.loan_id;
  
-- 13. Was the account overdrawn before the loan?
SELECT
  CASE WHEN h.lowest_balance_before < 0 THEN 'Overdrawn before the loan'
       ELSE 'Never overdrawn' END AS account_history,
  COUNT(*)      AS loans,
  SUM(b.is_bad) AS bad_loans,
  ROUND(100.0 * SUM(b.is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base AS b
JOIN loan_history AS h
  ON h.loan_id = b.loan_id
GROUP BY account_history;

-- 14. Monthly payment as a share of the money coming into the account
SELECT
  CASE
    WHEN b.payments < 0.10 * h.monthly_inflow_before THEN '1. Under 10%'
    WHEN b.payments < 0.20 * h.monthly_inflow_before THEN '2. 10% - 19%'
    WHEN b.payments < 0.30 * h.monthly_inflow_before THEN '3. 20% - 29%'
    ELSE                                                  '4. 30% or more'
  END AS payment_vs_inflow,
  COUNT(*)      AS loans,
  SUM(b.is_bad) AS bad_loans,
  ROUND(100.0 * SUM(b.is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base AS b
JOIN loan_history AS h
  ON h.loan_id = b.loan_id
GROUP BY payment_vs_inflow
ORDER BY payment_vs_inflow;

-- 15. Risk segments: the three strongest signals combined
SELECT
  CASE
    WHEN h.lowest_balance_before < 0                  THEN '4. Overdrawn before the
loan'
    WHEN b.has_second_user = 'Yes'                    THEN '1. Second account user'
    WHEN b.payments >= 0.30 * h.monthly_inflow_before THEN '3. One user, payment 30%
or more of inflow'
    ELSE                                                   '2. One user, payment
under 30% of inflow'
  END AS segment,
  COUNT(*)      AS loans,
  SUM(b.is_bad) AS bad_loans,
  ROUND(100.0 * SUM(b.is_bad) / COUNT(*), 1) AS bad_rate_pct
FROM loan_base AS b
JOIN loan_history AS h
  ON h.loan_id = b.loan_id
GROUP BY segment
ORDER BY segment;

-- ========================================
-- CUSTOMER ACTIVITY (ALL ACCOUNTS)
-- ========================================

-- 16. Activity per year, with a running total and year-over-year growth
WITH yearly AS (
  SELECT
    strftime('%Y', trans_date) AS year,
    COUNT(*)                   AS transactions,
    COUNT(DISTINCT account_id) AS active_accounts,
    SUM(signed_amount)         AS net_flow
  FROM trans_clean
  GROUP BY year
)
SELECT
  year,
  transactions,
  active_accounts,
  ROUND(net_flow / 1000000.0, 1) AS net_flow_m,
  ROUND(SUM(net_flow) OVER (ORDER BY year) / 1000000.0, 1) AS cumulative_net_flow_m,
  ROUND(100.0 * (transactions - LAG(transactions) OVER (ORDER BY year))
        / LAG(transactions) OVER (ORDER BY year), 1) AS growth_pct
FROM yearly
ORDER BY year;

-- 17. Where the money goes: outgoing amount by category
SELECT
  COALESCE(purpose, operation) AS category,
  COUNT(*) AS transactions,
  ROUND(SUM(amount) / 1000000.0, 1) AS amount_m,
  ROUND(100.0 * SUM(amount) /
        (SELECT SUM(amount) FROM trans_clean WHERE direction = 'Debit'), 1) AS
pct_of_outflow
FROM trans_clean
WHERE direction = 'Debit'
GROUP BY category
ORDER BY SUM(amount) DESC;

-- 18. Unusually large withdrawals: over 5 times the average withdrawal of the account and at least 20,000
WITH withdrawals AS (
  SELECT
    trans_id,
    account_id,
    trans_date,
    amount,
    AVG(amount) OVER (PARTITION BY account_id) AS account_avg
  FROM trans_clean
  WHERE operation IN ('Cash withdrawal', 'Card withdrawal')
    AND purpose IS NULL
)
SELECT
  trans_id,
  account_id,
  trans_date,
  amount,
  ROUND(account_avg, 0)          AS account_avg,
  ROUND(amount / account_avg, 1) AS times_the_average
FROM withdrawals
WHERE amount > 5 * account_avg
  AND amount >= 20000
ORDER BY times_the_average DESC;

-- 19. Account activity in 1998 by the type of card the owner holds
WITH activity AS (
  SELECT
    account_id,
    COUNT(*)     AS transactions,
    AVG(balance) AS avg_balance,
    SUM(CASE WHEN direction = 'Debit' THEN amount ELSE 0 END) AS amount_out
  FROM trans_clean
  WHERE trans_date >= '1998-01-01'
  GROUP BY account_id
)
SELECT
  COALESCE(k.card_type, 'no card') AS card_type,
  COUNT(*) AS accounts,
  ROUND(AVG(a.transactions), 0) AS avg_transactions,
  ROUND(AVG(a.avg_balance), 0)  AS avg_balance,
  ROUND(AVG(a.amount_out), 0)   AS avg_amount_out
FROM activity AS a
JOIN disp AS o
  ON o.account_id = a.account_id
AND o.type = 'OWNER'
LEFT JOIN card_clean AS k
  ON k.disp_id = o.disp_id
GROUP BY COALESCE(k.card_type, 'no card')
ORDER BY avg_amount_out DESC;