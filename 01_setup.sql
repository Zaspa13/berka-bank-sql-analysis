-- Berka bank dataset: checks after importing the 8 source files (SQLite)
-- Import with DB Browser for SQLite: File > Import > Table from CSV file, with a semicolon as the field separator.

-- 1. SQLite version (the window functions used in this project need 3.25 or newer)
SELECT sqlite_version() AS sqlite_version;

-- 2. Row count and number of unique IDs per table
SELECT 'account' AS table_name, COUNT(*) AS row_count, COUNT(DISTINCT account_id) AS
unique_ids FROM account
UNION ALL SELECT 'card',     COUNT(*), COUNT(DISTINCT card_id)   FROM card
UNION ALL SELECT 'client',   COUNT(*), COUNT(DISTINCT client_id) FROM client
UNION ALL SELECT 'disp',     COUNT(*), COUNT(DISTINCT disp_id)   FROM disp
UNION ALL SELECT 'district', COUNT(*), COUNT(DISTINCT A1)        FROM district
UNION ALL SELECT 'loan',     COUNT(*), COUNT(DISTINCT loan_id)   FROM loan
UNION ALL SELECT 'order',    COUNT(*), COUNT(DISTINCT order_id)  FROM "order"
UNION ALL SELECT 'trans',    COUNT(*), COUNT(DISTINCT trans_id)  FROM trans;

-- 3. Were the amount columns imported as numbers and not as text?
SELECT 'loan.amount' AS column_name, typeof(amount) AS stored_as, COUNT(*) AS
row_count FROM loan GROUP BY typeof(amount)
UNION ALL SELECT 'loan.payments', typeof(payments), COUNT(*) FROM loan    GROUP BY
typeof(payments)
UNION ALL SELECT 'order.amount',  typeof(amount),   COUNT(*) FROM "order" GROUP BY
typeof(amount)
UNION ALL SELECT 'trans.amount',  typeof(amount),   COUNT(*) FROM trans   GROUP BY
typeof(amount)
UNION ALL SELECT 'trans.balance', typeof(balance),  COUNT(*) FROM trans   GROUP BY
typeof(balance);

-- 4. Index on the join key of the largest table
CREATE INDEX IF NOT EXISTS idx_trans_account ON trans (account_id);
