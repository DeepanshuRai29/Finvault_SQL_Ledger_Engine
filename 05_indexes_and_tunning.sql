USE FinVaultDB;
GO

CREATE NONCLUSTERED INDEX IX_Transactions_Sender_Status_CreatedAt
ON dbo.Transactions (SenderWalletID, Status, CreatedAt DESC)
INCLUDE (ReceiverWalletID, Amount, TxnType, CompletedAt)
WHERE SenderWalletID IS NOT NULL;
GO

CREATE NONCLUSTERED INDEX IX_Transactions_Receiver_CreatedAt
ON dbo.Transactions (ReceiverWalletID, CreatedAt DESC)
INCLUDE (SenderWalletID, Amount, TxnType, Status)
WHERE ReceiverWalletID IS NOT NULL;
GO

CREATE NONCLUSTERED INDEX IX_Transactions_Pending_Status
ON dbo.Transactions (Status, CreatedAt ASC)
INCLUDE (SenderWalletID, ReceiverWalletID, Amount, TxnType)
WHERE Status IN ('PENDING', 'FLAGGED');
GO

CREATE NONCLUSTERED INDEX IX_Ledger_Entries_Wallet_CreatedAt
ON dbo.Ledger_Entries (WalletID, CreatedAt DESC, LedgerEntryID DESC)
INCLUDE (TransactionID, EntryType, SignedAmount, BalanceAfter);
GO

CREATE NONCLUSTERED INDEX IX_Ledger_Entries_TransactionID
ON dbo.Ledger_Entries (TransactionID)
INCLUDE (WalletID, EntryType, SignedAmount, BalanceAfter);
GO

CREATE NONCLUSTERED INDEX IX_Fraud_Alerts_Unresolved_DetectedAt
ON dbo.Fraud_Alerts (IsResolved, DetectedAt DESC)
INCLUDE (WalletID, TransactionID, RuleTriggered, RiskScore);
GO