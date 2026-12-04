# Berka Bank Dataset: Data Quality Checks and Loan Analysis in SQL

A SQL project on the Berka dataset: anonymised data from a Czech bank for 1993 to 1998, released for the PKDD'99 Discovery Challenge. It has 8 tables with 5,369 clients, 4,500 accounts, 682 loans and 1,056,320 transactions.

The project has two parts:

1. **Data quality.** I checked every table for missing values, duplicates, invalid codes and broken links to other tables, and built cleaned views on top of the raw tables.
2. **Analysis.** Using the cleaned views, I looked at which loans went bad and at how customers use their accounts.

Everything is written for SQLite and was run in DB Browser for SQLite.

## Files

| File | What it does |
| --- | --- |
| `01_setup.sql` | Checks after the import (row counts, unique IDs, column types) and one index. 4 steps. |
| `02_data_quality.sql` | Checks for each table, the cleaned views, and checks across tables. 39 steps. |
| `03_analysis.sql` | Loan portfolio, borrowers, account history before the loan, customer activity. 19 steps. |

Every step is numbered and has a one-line comment that says what it checks or calculates.

## The data

| Table | Rows | Contents |
| --- | ---: | --- |
| `account` | 4,500 | Accounts: district of the branch, opening date, how often statements are issued |
| `client` | 5,369 | Clients: birth number (holds the date of birth and the gender) and district |
| `disp` | 5,369 | Links each client to an account, as owner or as second authorised user |
| `card` | 892 | Cards, each issued on one row of `disp` |
| `loan` | 682 | Loans: date, amount, duration, monthly payment, status |
| `order` | 6,471 | Standing payment orders |
| `trans` | 1,056,320 | Transactions, with the account balance after each one |
| `district` | 77 | Demographic data for each district |

```mermaid
erDiagram
    district ||--o{ account : "district_id"
    district ||--o{ client : "district_id"
    client ||--|| disp : "client_id"
    account ||--|{ disp : "account_id"
    disp ||--o| card : "disp_id"
    account ||--o| loan : "account_id"
    account ||--o{ order : "account_id"
    account ||--|{ trans : "account_id"
```

The tables and their codes are described in the [official documentation of the dataset](https://sorry.vse.cz/~berka/challenge/pkdd1999/berka.htm). The data files are not included in this repository.

## Part 1: Data quality

`02_data_quality.sql` goes through the tables one at a time. For each table it profiles the columns, runs the checks, creates a cleaned view named `<table>_clean` and then verifies the view. The raw tables are never changed.

What was checked:

- **Completeness:** NULL and blank values in each column
- **Uniqueness:** duplicate IDs
- **Validity:** every code against the documentation, value ranges, dates that fail to convert
- **Consistency:** loan amount against duration and monthly payment, each loan against its standing order, each balance against the previous balance and the amount
- **Referential integrity:** the 8 relationships between the tables
- **Chronology:** loans, transactions and cards dated before the account was opened
- **Plausibility:** age of the account owner on the loan date

### Problems found

| Finding | What I did |
| --- | --- |
| Dates are stored as numbers in the form YYMMDD (in `card` as text with a time part). | Converted to dates in the views. No value failed to convert. |
| There is no gender column. Gender is encoded in the client's birth number: 50 is added to the month for women. | Decoded into `gender` and `birth_date`: 2,645 women and 2,724 men. |
| Categories are Czech codes such as `POPLATEK MESICNE`, `PRIJEM` and `SIPO`. | Mapped to English labels. Each view is checked for codes left unmapped, and there are none. |
| 16,666 transactions have the type `VYBER`. The documentation lists only `PRIJEM` (credit) and `VYDAJ` (withdrawal). | All of them are cash withdrawals, and where it can be tested the balance falls by the amount. I treat them as debits. |
| Blank values in `trans`: operation in 183,114 rows, purpose in 535,314, partner bank in 782,812, partner account in 760,931 and a `0` placeholder in 21,881 more. | The rows with no operation are all interest credits, so nothing is missing there. Blanks and the `0` placeholder become NULL in the view. |
| One district (Jesenik) has `?` in two numeric columns: the unemployment rate and the number of crimes for 1995. | Turned into NULL, so the columns can be used as numbers. |
| 35 standing orders for loan payments are on accounts that have no row in `loan`. | Flagged, not changed. |
| In 30 loans the account owner was under 18 on the loan date. | Flagged, not changed. |

### Checks that passed

- IDs are unique in all 8 tables, and `loan` has no missing values.
- The loan amount equals duration times monthly payment for all 682 loans.
- The 8 relationships between tables have no orphan rows.
- Every account has exactly one owner, and no account has more than one loan.
- No loan, transaction or card is dated before the account was opened.
- Every loan has a standing order for exactly its monthly payment.
- Balances reconcile. A day with a single transaction that follows a day with a single transaction is the only case where the order of transactions is certain. On all 406,941 such days the balance equals the previous balance plus or minus the amount, within 0.1.
- The loan status agrees with the transaction history: all 76 loans with a problem status are on accounts that were overdrawn at some point, and none of the other 606 are.

## Part 2: Analysis

A loan is counted as **bad** if it finished unpaid (status B) or is running with the client in debt (status D). That is 76 of the 682 loans, or 11.1%.

**The monthly payment matters more than the duration.** The bad-loan rate rises steadily with the size of the monthly payment. By duration it is 8.4% for 12-month loans and between 11.5% and 12.3% for all longer ones.

| Monthly payment | Loans | Bad loans | Bad rate |
| --- | ---: | ---: | ---: |
| Under 2,000 | 129 | 4 | 3.1% |
| 2,000 - 3,999 | 219 | 20 | 9.1% |
| 4,000 - 5,999 | 177 | 20 | 11.3% |
| 6,000 - 7,999 | 116 | 23 | 19.8% |
| 8,000 or more | 41 | 9 | 22.0% |

**No loan went bad on an account with a second authorised user.** That is 0 of 145 loans, against 76 of 537 (14.2%) on accounts with a single user.

**The account history before the loan already shows the risk.** Using only transactions dated before the loan:

- 27 loans were granted on accounts that had already been overdrawn. All 27 went bad.
- Where the monthly payment was 30% or more of the money coming into the account (monthly average over the 3 months before the loan), 31 of 107 loans went bad (29.0%). Below 30% it was 45 of 575 (7.8%).

Combining the three signals gives four segments:

| Segment | Loans | Bad loans | Bad rate |
| --- | ---: | ---: | ---: |
| Second account user | 145 | 0 | 0.0% |
| One user, payment under 30% of inflow | 437 | 29 | 6.6% |
| One user, payment 30% or more of inflow | 73 | 20 | 27.4% |
| Overdrawn before the loan | 27 | 27 | 100.0% |

The last two segments are 100 loans, 14.7% of the portfolio, and hold 47 of the 76 bad loans.

**Gender, age and region show smaller or less reliable differences.** The rate is 11.8% for women and 10.5% for men. By age it is highest for borrowers under 25 (13.6%) and for those 55 or older (14.1%). By region it ranges from 1.6% to 16.2%, but each region has only 56 to 133 loans.

**Customer activity:**

- Transactions grew from 28,205 in 1993 to 322,277 in 1998, and active accounts from 1,139 to 4,492.
- Cash withdrawals are 76.4% of the money leaving accounts and household payments 16.5%. Every other category is under 4%.
- 879 of 282,711 withdrawals are flagged as unusually large: more than 5 times the account's own average withdrawal and at least 20,000.
- In 1998, accounts whose owner holds a card had higher average balances than accounts without one: 72,941 for gold, 55,147 for classic, 53,106 for junior and 34,602 with no card.

## SQL used

Inner and left joins, anti-joins to find orphan rows, aggregation with `CASE`, subqueries, common table expressions, window functions (`LAG`, `RANK`, running totals, averages per partition), views, an index, and date and text functions.

## How to run

1. Get the 8 `.asc` files of the dataset.
2. In DB Browser for SQLite create a new database and import each file with File > Import > Table from CSV file. Use `;` as the field separator and keep the first line as column names. Name the tables `account`, `card`, `client`, `disp`, `district`, `loan`, `order` and `trans`.
3. Run `01_setup.sql`, then `02_data_quality.sql`, then `03_analysis.sql`. The third file uses the views that the second one creates.

The window functions need SQLite 3.25 or newer.

## Limitations

- Loans that are still running may go bad later. Only 2.5% of the loans granted in 1998 are bad so far, against 13% to 20% for earlier years, so 11.1% understates the final rate.
- There are only 76 bad loans. Differences between small groups, such as regions or age bands, may be chance.
- Every bad loan is on an account that was overdrawn at some point, so the loan status and the overdraft history are not independent signals.
- The thresholds (30% of inflow, 5 times the average, 20,000) are my own choices and were not tuned or validated. This is a description of past loans, not a prediction model.
- The data is anonymised and from the 1990s.

## Author

Zacharias Pasparakis · [LinkedIn](https://www.linkedin.com/in/zacharias-pasparakis-06782a151)
