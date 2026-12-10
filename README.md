# FinVault — Double-Entry Digital Wallet & Real-Time Fraud Engine

An ACID-compliant backend financial ledger and fraud-detection engine engineered in **MS SQL Server (T-SQL)**. Built to demonstrate production database architecture, concurrency control, automated anomaly detection, and query performance tuning.

---

## Architecture & Schema (3NF)

- **`dbo.Users`**: Stores user identity, KYC tier (`1` = Basic, `2` = Full KYC), and account state (`ACTIVE`, `FROZEN`, `SUSPENDED`).
- **`dbo.Wallets`**: Tracks cached balances, KYC-tiered daily transfer limits, wallet status, and `ROWVERSION` tokens for optimistic concurrency checks.
- **`dbo.Transactions`**: Captures payment events (`P2P_TRANSFER`, `TOPUP`, `WITHDRAWAL`, `REFUND`), enforced with unique `IdempotencyKey` constraints to eliminate duplicate API retries.
- **`dbo.Ledger_Entries`**: Immutable double-entry accounting log where every completed transfer writes paired `DEBIT` (`-`) and `CREDIT` (`+`) entries summing to `0.00`.
- **`dbo.Fraud_Alerts`**: Stores automated security alerts and risk scores triggered by suspicious velocity spikes or high-ratio drains to new recipients.

---

## Key Engineering Features

1. **Atomic P2P Transfer Engine (`dbo.usp_ProcessP2PTransfer`)**
   - Uses `SET XACT_ABORT ON`, `BEGIN TRANSACTION`, and `TRY...CATCH` rollbacks for strict ACID guarantees.
   - Prevents race-condition double spending and deadlocks by locking sender and receiver wallets deterministically with `UPDLOCK, HOLDLOCK`.
   - Enforces idempotency keys, KYC tier single-transfer caps, and rolling UTC daily spend limits while recording auditable `FAILED` transaction logs on rule violations.

2. **Real-Time Fraud Detection Trigger (`dbo.trg_DetectVelocityFraud`)**
   - `AFTER INSERT` trigger on `dbo.Transactions` evaluating a 2-minute sliding velocity window and new-recipient balance drain ratios (`>= 80%`).
   - Logs scored alerts into `dbo.Fraud_Alerts` and automatically freezes compromised wallets (`WalletStatus = 'FROZEN'`) upon velocity threshold breaches.

3. **Zero-Sum Reconciliation & Analytical Views**
   - `dbo.usp_ReconcileWalletBalances`: Audits `Wallets.CurrentBalance` against `SUM(Ledger_Entries.SignedAmount)` to guarantee zero balance drift.
   - `dbo.vw_WalletPassbook` & `dbo.vw_ActiveFraudSummary`: Uses window functions (`LAG`, `SUM() OVER`) to compute running net flows and previous balances.

4. **Index Tuning & Execution Proof**
   - Implements composite covering indexes (`INCLUDE` columns) and filtered indexes (`WHERE Status IN ('PENDING', 'FLAGGED')`) to eliminate key lookups and table scans.


![Execution Results 1](Benchmark_01.png)
![Execution Results 2](Benchmark_02.png)
![Execution Results 3](Benchmark_03.png)
---

