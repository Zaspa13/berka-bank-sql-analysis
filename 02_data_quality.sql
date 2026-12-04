-- Berka bank dataset: data quality checks and cleaned views (SQLite)
-- The raw tables are never changed. Cleaning is done in views named <table>_clean.

--=======================================
--LOAN TABLE
--=======================================

--1. Loans per status
SELECT status, COUNT(*) AS loans
FROM loan
GROUP BY status
ORDER BY status;

--2. Missing values per column
SELECT 
  COUNT(*) - COUNT(loan_id) AS missing_loan_id,
  COUNT(*) - COUNT(account_id) AS missing_account_id,
  COUNT(*) - COUNT(date) AS missing_date,
  COUNT(*) - COUNT(amount) AS missing_amount,
  COUNT(*) - COUNT(duration) AS missing_duration,
  COUNT(*) - COUNT(payments) AS missing_payments,
  COUNT(*) - COUNT(status) AS missing_status
FROM loan;

--3. Check duration * payments = amount?
SELECT COUNT(*) AS inconstistent_loans
FROM loan
WHERE ABS(amount - duration * payments) > 1;

--4. Duplicate loan IDs
SELECT loan_id, COUNT(*) AS times
FROM loan
GROUP BY loan_id
HAVING COUNT(*) > 1;

--5. Loans without a matching account
SELECT l.loan_id, l.account_id
FROM loan AS L
LEFT JOIN account AS a
  ON l.account_id = a.account_id
WHERE a.account_id IS NULL;

--6. Cleaned loan view
DROP VIEW IF EXISTS loan_clean;

CREATE VIEW loan_clean AS
SELECT
  loan_id,
  account_id,
  DATE('19' || SUBSTR(CAST(date AS TEXT), 1, 2) || '-' ||
  SUBSTR(CAST(date AS TEXT), 3, 2) || '-' ||
  SUBSTR(CAST(date AS TEXT), 5, 2)) AS loan_date,
  amount,
  duration,
  payments,
  CASE status
    WHEN 'A' THEN 'Finished - paid'
    WHEN 'B' THEN 'Finished - unpaid'
	WHEN 'C' THEN 'Running - OK'
	WHEN 'D' THEN 'Running - in debt'
  END AS loan_status
FROM loan;

--7. Check date range after conversion
SELECT 
  MIN(loan_date) AS earliest,
  MAX(loan_date) AS latest,
  COUNT(*) - COUNT(loan_date) AS failed_dates,
  COUNT(*) - COUNT(loan_date) AS untranslated_codes
FROM loan_clean;

--=======================================
--CLIENT TABLE
--=======================================

--8. Cleaned client view
DROP VIEW IF EXISTS client_clean;

CREATE VIEW client_clean AS
SELECT
  client_id,
  district_id,
  CASE WHEN month_raw > 50 THEN 'Female' ELSE 'Male' END AS gender,
  DATE('19' || year2 || '-' ||
    printf('%02d', CASE WHEN month_raw > 50 THEN month_raw - 50
	  ELSE month_raw END)
	|| '-' || day2) AS birth_date
FROM (
  SELECT
    client_id,
	district_id,
	SUBSTR(CAST(birth_number AS TEXT), 1, 2) AS year2,
  CAST(SUBSTR(CAST(birth_number AS TEXT), 3, 2) AS INTEGER) AS month_raw,
  SUBSTR(CAST(birth_number AS TEXT), 5, 2) AS day2
  FROM client
 );
 
--9. Check client cleaning
 SELECT gender,
   COUNT(*) AS clients,
   MIN(birth_date) AS oldest,
   MAX(birth_date) AS youngest,
   COUNT(*) - COUNT(birth_date) AS failed_dates
FROM client_clean
GROUP BY gender;

--10. Clients under 18 at the end of the dataset (1999-01-01)
SELECT COUNT(*) AS minors
FROM client_clean
WHERE birth_date > DATE('1999-01-01', '-18 years');

--=======================================
--ACCOUNT TABLE
--=======================================

--11. Codes used in the frequency column
SELECT frequency, COUNT(*) AS accounts
FROM account
GROUP BY frequency
ORDER BY accounts DESC;

--12. Cleaned account view: YYMMDD number -> date, Czech frequency -> English
DROP VIEW IF EXISTS account_clean;

CREATE VIEW account_clean AS
SELECT
  account_id,
  district_id,
  DATE('19' || SUBSTR(CAST(date AS TEXT), 1, 2) || '-' ||
  SUBSTR(CAST(date AS TEXT), 3, 2) || '-' ||
  SUBSTR(CAST(date AS TEXT), 5, 2)) AS opened_date,
  CASE frequency
    WHEN 'POPLATEK MESICNE' THEN 'Monthly'
    WHEN 'POPLATEK TYDNE' THEN 'Weekly'
	WHEN 'POPLATEK PO OBRATU' THEN 'After transaction'
  END AS account_frequency
FROM account;

--13. Verify account_clean: date range, failed dates, codes left untranslated
SELECT
  MIN(opened_date) AS earliest,
  MAX(opened_date) AS latest,
  COUNT(*)-COUNT(opened_date) AS failed_dates,
  COUNT(*)-COUNT(account_frequency) AS untranslated_codes
FROM account_clean;

--=======================================
--DISP TABLE
--=======================================

--14. Disposition types
SELECT type, COUNT(*) AS dispositions
FROM disp
GROUP BY type;

--15. Accounts that do not have exactly one owner
SELECT
  a.account_id,
  SUM(CASE WHEN d.type = 'OWNER' THEN 1 ELSE 0 END) AS owners
FROM account AS a
LEFT JOIN disp AS d
  ON d.account_id = a.account_id
GROUP BY a.account_id
HAVING SUM(CASE WHEN d.type = 'OWNER' THEN 1 ELSE 0 END) <> 1;

--=======================================
--TRANS TABLE
--=======================================

--16. Blank values per column: NULL, empty text, spaces or 0 used as a placeholder
SELECT
  SUM(CASE WHEN type IS NULL OR TRIM(type) = ' ' THEN 1 ELSE 0 END) AS blank_type,
  SUM(CASE WHEN operation IS NULL OR TRIM(operation) = ' ' THEN 1 ELSE 0 END) AS blank_operation,
  SUM(CASE WHEN k_symbol IS NULL OR TRIM(k_symbol) = ' ' THEN 1 ELSE 0 END) AS blank_k_symbol,
  SUM(CASE WHEN bank IS NULL OR TRIM(bank) = ' ' THEN 1 ELSE 0 END) AS blank_bank,
  SUM(CASE WHEN account IS NULL OR TRIM(account) = ' ' THEN 1 ELSE 0 END) AS blank_account,
  SUM(CASE WHEN TRIM(account) = '0' THEN 1 ELSE 0 END) AS zero_account
  FROM trans;
  
--17. Codes used in type, operation, and k_symbol
SELECT 'type' AS column_name, type AS code, COUNT(*) AS transactions FROM trans GROUP BY type
UNION ALL
SELECT 'operation', operation, COUNT(*) FROM trans GROUP BY operation
UNION ALL
SELECT 'k_symbol', k_symbol, COUNT(*) FROM trans GROUP BY k_symbol;

--18. Transactions with no operation: what are they?
SELECT type, k_symbol, COUNT(*) AS transactions
FROM trans
WHERE operation IS NULL OR TRIM(operation) = ''
GROUP BY type, k_symbol;

--19. Transactions with type VYBER, a code that is not in the documentantion
SELECT type, operation, COUNT(*) AS transactions
FROM trans
WHERE type = 'VYBER'
GROUP BY type, operation;

--20. Reconciliation: does the balance move by the amount and in whice direction for each type?
WITH daily AS (
  SELECT
    account_id,
    date,
    COUNT(*)     AS transactions,
    MIN(type)    AS type,
    MIN(amount)  AS amount,
    MIN(balance) AS balance
  FROM trans
  GROUP BY account_id, date
),
with_previous AS (
  SELECT
    type,
	amount,
	balance,
	transactions,
	LAG(balance) OVER (PARTITION BY account_id ORDER BY date) AS
previous_balance,
    LAG(transactions) OVER (PARTITION BY account_id ORDER BY date) AS
previous_transactions
  FROM daily
)
SELECT
  type,
  COUNT(*) AS days_tested,
  SUM(CASE WHEN ABS(balance - previous_balance - amount) < 0.15 THEN 1 ELSE 0 END) AS
balance_up,
  SUM(CASE WHEN ABS(balance - previous_balance + amount) < 0.15 THEN 1 ELSE 0 END) AS
balance_down
FROM with_previous
WHERE transactions = 1
  AND previous_transactions = 1
GROUP BY type;

--21. Amount and balance ranges
SELECT
  MIN(amount) AS min_amount,
  MAX(amount) AS max_amount,
  SUM(CASE WHEN amount = 0 THEN 1 ELSE 0 END) AS zero_amounts,
  SUM(CASE WHEN amount < 0 THEN 1 ELSE 0 END) AS negative_amounts,
  MIN(balance) AS min_balance,
  MAX(balance) AS max_balance,
  SUM(CASE WHEN balance = 0 THEN 1 ELSE 0 END) AS zero_balances,
  SUM(CASE WHEN balance < 0 THEN 1 ELSE 0 END) AS negative_balances
FROM trans;

-- 22. Cleaned transaction view: dates, English labels, signed amount, blanks -> NULL
DROP VIEW IF EXISTS trans_clean;
CREATE VIEW trans_clean AS
SELECT
  trans_id,
  account_id,
  DATE('19' || SUBSTR(CAST(date AS TEXT), 1, 2) || '-' ||
               SUBSTR(CAST(date AS TEXT), 3, 2) || '-' ||
               SUBSTR(CAST(date AS TEXT), 5, 2)) AS trans_date,
  CASE type
    WHEN 'PRIJEM' THEN 'Credit'
    WHEN 'VYDAJ'  THEN 'Debit'
    WHEN 'VYBER'  THEN 'Debit'
  END AS direction,
  CASE operation
    WHEN 'VKLAD'          THEN 'Cash deposit'
    WHEN 'VYBER'          THEN 'Cash withdrawal'
    WHEN 'VYBER KARTOU'   THEN 'Card withdrawal'
    WHEN 'PREVOD Z UCTU'  THEN 'Transfer from another bank'
    WHEN 'PREVOD NA UCET' THEN 'Transfer to another bank'
  END AS operation,
  CASE k_symbol
    WHEN 'POJISTNE'    THEN 'Insurance payment'
    WHEN 'SLUZBY'      THEN 'Statement fee'
    WHEN 'UROK'        THEN 'Interest credited'
    WHEN 'SANKC. UROK' THEN 'Penalty interest'
    WHEN 'SIPO'        THEN 'Household payment'
    WHEN 'DUCHOD'      THEN 'Pension'
    WHEN 'UVER'        THEN 'Loan payment'
  END AS purpose,
  amount,
  CASE WHEN type = 'PRIJEM' THEN amount ELSE -amount END AS signed_amount,
  balance,
  NULLIF(TRIM(bank), '') AS partner_bank,
  CASE WHEN TRIM(account) IN ('', '0') THEN NULL ELSE account END AS partner_account
FROM trans;

-- 23. Verify trans_clean: date range, failed dates, codes left untranslated
SELECT
  MIN(trans_date) AS earliest,
  MAX(trans_date) AS latest,
  COUNT(*) - COUNT(trans_date) AS failed_dates,
  COUNT(*) - COUNT(direction)  AS untranslated_types,
  COUNT(*) - COUNT(operation)  AS null_operation,
  COUNT(*) - COUNT(purpose)    AS null_purpose
FROM trans_clean;

-- ========================================
-- DISTRICT TABLE
-- ========================================

-- 24. Numeric columns that hold something other than a number
SELECT A1, A2, A12, A15
FROM district
WHERE CAST(A4  AS TEXT) GLOB '*[^0-9.]*'
   OR CAST(A10 AS TEXT) GLOB '*[^0-9.]*'
   OR CAST(A11 AS TEXT) GLOB '*[^0-9.]*'
   OR CAST(A12 AS TEXT) GLOB '*[^0-9.]*'
   OR CAST(A13 AS TEXT) GLOB '*[^0-9.]*'
   OR CAST(A14 AS TEXT) GLOB '*[^0-9.]*'
   OR CAST(A15 AS TEXT) GLOB '*[^0-9.]*'
   OR CAST(A16 AS TEXT) GLOB '*[^0-9.]*';
   
-- 25. Cleaned district view: readable column names, question marks -> NULL
DROP VIEW IF EXISTS district_clean;
CREATE VIEW district_clean AS
SELECT
  A1  AS district_id,
  A2  AS district_name,
  A3  AS region,
  CAST(A4  AS INTEGER) AS population,
  CAST(A10 AS REAL)    AS urban_population_pct,
  CAST(A11 AS INTEGER) AS avg_salary,
  CAST(NULLIF(A12, '?') AS REAL)    AS unemployment_1995_pct,
  CAST(A13 AS REAL)    AS unemployment_1996_pct,
  CAST(A14 AS INTEGER) AS entrepreneurs_per_1000,
  CAST(NULLIF(A15, '?') AS INTEGER) AS crimes_1995,
  CAST(A16 AS INTEGER) AS crimes_1996
FROM district;

-- 26. Verify district_clean: row count, regions, values turned into NULL
SELECT
  COUNT(*)               AS districts,
  COUNT(DISTINCT region) AS regions,
  COUNT(*) - COUNT(unemployment_1995_pct) AS null_unemployment_1995,
  COUNT(*) - COUNT(crimes_1995)           AS null_crimes_1995,
  MIN(avg_salary) AS min_salary,
  MAX(avg_salary) AS max_salary
FROM district_clean;

-- ========================================
-- CARD TABLE
-- ========================================

-- 27. Card types
SELECT type, COUNT(*) AS cards
FROM card
GROUP BY type
ORDER BY cards DESC;

-- 28. Cleaned card view: text in the form YYMMDD 00:00:00 -> date
DROP VIEW IF EXISTS card_clean;
CREATE VIEW card_clean AS
SELECT
  card_id,
  disp_id,
  type AS card_type,
  DATE('19' || SUBSTR(issued, 1, 2) || '-' ||
               SUBSTR(issued, 3, 2) || '-' ||
               SUBSTR(issued, 5, 2)) AS issued_date
FROM card;

-- 29. Verify card_clean: date range and failed dates
SELECT
  MIN(issued_date) AS earliest,
  MAX(issued_date) AS latest,
  COUNT(*) - COUNT(issued_date) AS failed_dates
FROM card_clean;

-- ========================================
-- ORDER TABLE (standing payment orders)
-- ========================================

-- 30. Codes used in k_symbol, including blanks
SELECT k_symbol, COUNT(*) AS orders
FROM "order"
GROUP BY k_symbol
ORDER BY orders DESC;

-- 31. Cleaned order view: Czech purpose codes -> English, blanks -> NULL
DROP VIEW IF EXISTS order_clean;
CREATE VIEW order_clean AS
SELECT
  order_id,
  account_id,
  bank_to,
  account_to,
  amount,
  CASE k_symbol
    WHEN 'POJISTNE' THEN 'Insurance payment'
    WHEN 'SIPO'     THEN 'Household payment'
    WHEN 'LEASING'  THEN 'Leasing'
    WHEN 'UVER'     THEN 'Loan payment'
  END AS purpose
FROM "order";

-- 32. Verify order_clean: English labels, blanks as NULL
SELECT purpose, COUNT(*) AS orders
FROM order_clean
GROUP BY purpose
ORDER BY orders DESC;

-- ========================================
-- CHECKS ACROSS TABLES
-- ========================================

-- 33. Referential integrity: rows that point to a record that does not exist
SELECT 'loan -> account' AS relationship, COUNT(*) AS orphan_rows
FROM loan AS x LEFT JOIN account AS y ON x.account_id = y.account_id
WHERE y.account_id IS NULL
UNION ALL
SELECT 'account -> district', COUNT(*)
FROM account AS x LEFT JOIN district AS y ON x.district_id = y.A1
WHERE y.A1 IS NULL
UNION ALL
SELECT 'client -> district', COUNT(*)
FROM client AS x LEFT JOIN district AS y ON x.district_id = y.A1
WHERE y.A1 IS NULL
UNION ALL
SELECT 'disp -> client', COUNT(*)
FROM disp AS x LEFT JOIN client AS y ON x.client_id = y.client_id
WHERE y.client_id IS NULL
UNION ALL
SELECT 'disp -> account', COUNT(*)
FROM disp AS x LEFT JOIN account AS y ON x.account_id = y.account_id
WHERE y.account_id IS NULL
UNION ALL
SELECT 'card -> disp', COUNT(*)
FROM card AS x LEFT JOIN disp AS y ON x.disp_id = y.disp_id
WHERE y.disp_id IS NULL
UNION ALL
SELECT 'order -> account', COUNT(*)
FROM "order" AS x LEFT JOIN account AS y ON x.account_id = y.account_id
WHERE y.account_id IS NULL
UNION ALL
SELECT 'trans -> account', COUNT(*)
FROM trans AS x LEFT JOIN account AS y ON x.account_id = y.account_id
WHERE y.account_id IS NULL;

-- 34. Does any account have more than one loan?
SELECT
  COUNT(*)                   AS loans,
  COUNT(DISTINCT account_id) AS accounts_with_a_loan
FROM loan;

-- 35. Dates in the wrong order: activity dated before the account was opened
SELECT 'loans before account opening' AS check_name, COUNT(*) AS rows_found
FROM loan_clean AS l
JOIN account_clean AS a ON a.account_id = l.account_id
WHERE l.loan_date < a.opened_date
UNION ALL
SELECT 'transactions before account opening', COUNT(*)
FROM trans_clean AS t
JOIN account_clean AS a ON a.account_id = t.account_id
WHERE t.trans_date < a.opened_date
UNION ALL
SELECT 'cards issued before account opening', COUNT(*)
FROM card_clean AS k
JOIN disp AS d ON d.disp_id = k.disp_id
JOIN account_clean AS a ON a.account_id = d.account_id
WHERE k.issued_date < a.opened_date;

-- 36. Does every loan have a standing order equal to its monthly payment?
SELECT
  COUNT(*) AS loans,
  SUM(CASE WHEN o.order_id IS NULL THEN 1 ELSE 0 END)             AS without_order,
  SUM(CASE WHEN ABS(o.amount - l.payments) > 1 THEN 1 ELSE 0 END) AS amount_differs
FROM loan AS l
LEFT JOIN order_clean AS o
  ON o.account_id = l.account_id
AND o.purpose = 'Loan payment';

-- 37. Loan-payment orders on accounts that have no loan record
SELECT COUNT(*) AS orders_without_loan
FROM order_clean AS o
LEFT JOIN loan AS l
  ON l.account_id = o.account_id
WHERE o.purpose = 'Loan payment'
  AND l.loan_id IS NULL;
  
-- 38. Loans where the account owner was under 18 on the loan date
SELECT
  COUNT(*)          AS loans_to_minors,
  MAX(c.birth_date) AS youngest_owner_born
FROM loan_clean AS l
JOIN disp AS d
  ON d.account_id = l.account_id
AND d.type = 'OWNER'
JOIN client_clean AS c
  ON c.client_id = d.client_id
WHERE c.birth_date > DATE(l.loan_date, '-18 years');

-- 39. Do the loan status labels agree with the account history?
SELECT
  l.loan_status,
  COUNT(*) AS loans,
  SUM(CASE WHEN m.lowest_balance < 0 THEN 1 ELSE 0 END) AS accounts_ever_overdrawn
FROM loan_clean AS l
JOIN (
  SELECT account_id, MIN(balance) AS lowest_balance
  FROM trans
  GROUP BY account_id
) AS m
  ON m.account_id = l.account_id
GROUP BY l.loan_status;
