USE FinVaultDB;
GO

INSERT INTO dbo.Users (FullName, Email, Phone, KycTier, AccountStatus)
VALUES
    (N'Aarav Sharma',  'aarav.sharma@example.com',  '+919811100001', 2, 'ACTIVE'),
    (N'Neha Verma',    'neha.verma@example.com',    '+919811100002', 1, 'ACTIVE'),
    (N'Rohan Gupta',   'rohan.gupta@example.com',   '+919811100003', 2, 'ACTIVE'),
    (N'Priya Nair',    'priya.nair@example.com',    '+919811100004', 1, 'FROZEN');

INSERT INTO dbo.Wallets (UserID, CurrencyCode, CurrentBalance, DailyLimit, WalletStatus)
SELECT
    UserID,
    'INR',
    0.00,
    CASE WHEN KycTier = 2 THEN 50000.00 ELSE 10000.00 END,
    CASE WHEN AccountStatus = 'ACTIVE' THEN 'ACTIVE' ELSE 'FROZEN' END
FROM dbo.Users;

DECLARE @Txn1 UNIQUEIDENTIFIER = NEWID();
DECLARE @Txn2 UNIQUEIDENTIFIER = NEWID();
DECLARE @Now  DATETIME2(3)     = SYSUTCDATETIME();

INSERT INTO dbo.Transactions (TransactionID, IdempotencyKey, SenderWalletID, ReceiverWalletID, Amount, TxnType, Status, CreatedAt, CompletedAt)
VALUES
    (@Txn1, 'TOPUP-INIT-001', NULL, 1, 25000.00, 'TOPUP', 'COMPLETED', @Now, @Now),
    (@Txn2, 'TOPUP-INIT-002', NULL, 2,  8000.00, 'TOPUP', 'COMPLETED', @Now, @Now);

INSERT INTO dbo.Ledger_Entries (TransactionID, WalletID, EntryType, SignedAmount, BalanceAfter, CreatedAt)
VALUES
    (@Txn1, 1, 'CREDIT', 25000.00, 25000.00, @Now),
    (@Txn2, 2, 'CREDIT',  8000.00,  8000.00, @Now);

UPDATE dbo.Wallets SET CurrentBalance = 25000.00, UpdatedAt = @Now WHERE WalletID = 1;
UPDATE dbo.Wallets SET CurrentBalance =  8000.00, UpdatedAt = @Now WHERE WalletID = 2;
GO