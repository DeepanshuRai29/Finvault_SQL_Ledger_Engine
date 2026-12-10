USE FinVaultDB;
GO

SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER TRIGGER dbo.trg_DetectVelocityFraud
ON dbo.Transactions
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @NowUTC DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @WindowStart DATETIME2(3) = DATEADD(MINUTE, -2, @NowUTC);

    ;WITH NewCompletedTransfers AS (
        SELECT
            i.TransactionID,
            i.SenderWalletID,
            i.ReceiverWalletID,
            i.Amount,
            i.CreatedAt
        FROM inserted i
        WHERE i.TxnType = 'P2P_TRANSFER'
          AND i.Status = 'COMPLETED'
          AND i.SenderWalletID IS NOT NULL
    ),
    WalletBurstStats AS (
        SELECT
            n.TransactionID,
            n.SenderWalletID,
            n.ReceiverWalletID,
            n.Amount,
            w.CurrentBalance,
            COUNT(t.TransactionID) AS TxnCountLast2Min
        FROM NewCompletedTransfers n
        INNER JOIN dbo.Wallets w
            ON w.WalletID = n.SenderWalletID
        LEFT JOIN dbo.Transactions t
            ON t.SenderWalletID = n.SenderWalletID
           AND t.Status = 'COMPLETED'
           AND t.TxnType = 'P2P_TRANSFER'
           AND t.CreatedAt >= @WindowStart
        GROUP BY
            n.TransactionID,
            n.SenderWalletID,
            n.ReceiverWalletID,
            n.Amount,
            w.CurrentBalance
    ),
    PriorRecipientCheck AS (
        SELECT DISTINCT
            b.TransactionID,
            CASE
                WHEN EXISTS (
                    SELECT 1
                    FROM dbo.Transactions prev_t
                    WHERE prev_t.SenderWalletID = b.SenderWalletID
                      AND prev_t.ReceiverWalletID = b.ReceiverWalletID
                      AND prev_t.Status = 'COMPLETED'
                      AND prev_t.TransactionID <> b.TransactionID
                ) THEN 0
                ELSE 1
            END AS IsNewRecipient
        FROM WalletBurstStats b
    ),
    FlaggedWallets AS (
        SELECT
            b.TransactionID,
            b.SenderWalletID AS WalletID,
            b.TxnCountLast2Min,
            b.Amount,
            b.CurrentBalance,
            p.IsNewRecipient,
            CASE
                WHEN b.TxnCountLast2Min > 3 AND p.IsNewRecipient = 1 AND b.Amount >= (b.CurrentBalance * 0.80) THEN 95
                WHEN b.TxnCountLast2Min > 3 THEN 85
                WHEN p.IsNewRecipient = 1 AND b.Amount >= (b.CurrentBalance * 0.80) THEN 80
                ELSE 0
            END AS RiskScore,
            CASE
                WHEN b.TxnCountLast2Min > 3 AND (p.IsNewRecipient = 1 AND b.Amount >= (b.CurrentBalance * 0.80))
                    THEN 'VELOCITY_AND_HIGH_RATIO_NEW_RECIPIENT'
                WHEN b.TxnCountLast2Min > 3
                    THEN 'HIGH_VELOCITY_BURST'
                WHEN p.IsNewRecipient = 1 AND b.Amount >= (b.CurrentBalance * 0.80)
                    THEN 'HIGH_BALANCE_DRAIN_NEW_RECIPIENT'
                ELSE 'NONE'
            END AS RuleTriggered
        FROM WalletBurstStats b
        INNER JOIN PriorRecipientCheck p
            ON p.TransactionID = b.TransactionID
    )
    INSERT INTO dbo.Fraud_Alerts (
        WalletID,
        TransactionID,
        RuleTriggered,
        RiskScore,
        Details,
        IsResolved,
        DetectedAt
    )
    SELECT
        f.WalletID,
        f.TransactionID,
        f.RuleTriggered,
        f.RiskScore,
        CONCAT(
            N'Rule=', f.RuleTriggered,
            N'; TxnsLast2Min=', f.TxnCountLast2Min,
            N'; TransferAmount=', CAST(f.Amount AS NVARCHAR(30)),
            N'; PostBalance=', CAST(f.CurrentBalance AS NVARCHAR(30)),
            N'; NewRecipient=', f.IsNewRecipient
        ),
        0,
        @NowUTC
    FROM FlaggedWallets f
    WHERE f.RuleTriggered <> 'NONE';

    ;WITH NewCompletedTransfers AS (
        SELECT DISTINCT i.SenderWalletID AS WalletID
        FROM inserted i
        WHERE i.TxnType = 'P2P_TRANSFER'
          AND i.Status = 'COMPLETED'
          AND i.SenderWalletID IS NOT NULL
    ),
    BurstCheck AS (
        SELECT
            n.WalletID,
            COUNT(t.TransactionID) AS TxnCountLast2Min
        FROM NewCompletedTransfers n
        INNER JOIN dbo.Transactions t
            ON t.SenderWalletID = n.WalletID
           AND t.Status = 'COMPLETED'
           AND t.TxnType = 'P2P_TRANSFER'
           AND t.CreatedAt >= @WindowStart
        GROUP BY n.WalletID
        HAVING COUNT(t.TransactionID) > 3
    )
    UPDATE w
    SET w.WalletStatus = 'FROZEN',
        w.UpdatedAt = @NowUTC
    FROM dbo.Wallets w
    INNER JOIN BurstCheck b
        ON b.WalletID = w.WalletID
    WHERE w.WalletStatus = 'ACTIVE';
END;
GO

CREATE OR ALTER VIEW dbo.vw_WalletPassbook
AS
SELECT
    le.LedgerEntryID,
    le.WalletID,
    w.UserID,
    u.FullName,
    le.TransactionID,
    t.IdempotencyKey,
    t.TxnType,
    t.Status AS TxnStatus,
    le.EntryType,
    le.SignedAmount,
    le.BalanceAfter,
    LAG(le.BalanceAfter) OVER (
        PARTITION BY le.WalletID
        ORDER BY le.CreatedAt, le.LedgerEntryID
    ) AS PreviousBalance,
    SUM(le.SignedAmount) OVER (
        PARTITION BY le.WalletID
        ORDER BY le.CreatedAt, le.LedgerEntryID
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS RunningNetFlow,
    le.CreatedAt
FROM dbo.Ledger_Entries le
INNER JOIN dbo.Wallets w
    ON w.WalletID = le.WalletID
INNER JOIN dbo.Users u
    ON u.UserID = w.UserID
INNER JOIN dbo.Transactions t
    ON t.TransactionID = le.TransactionID;
GO

CREATE OR ALTER VIEW dbo.vw_ActiveFraudSummary
AS
SELECT
    fa.AlertID,
    fa.WalletID,
    w.UserID,
    u.FullName,
    u.Email,
    w.WalletStatus,
    w.CurrentBalance,
    fa.RuleTriggered,
    fa.RiskScore,
    fa.Details,
    fa.DetectedAt
FROM dbo.Fraud_Alerts fa
INNER JOIN dbo.Wallets w
    ON w.WalletID = fa.WalletID
INNER JOIN dbo.Users u
    ON u.UserID = w.UserID
WHERE fa.IsResolved = 0;
GO