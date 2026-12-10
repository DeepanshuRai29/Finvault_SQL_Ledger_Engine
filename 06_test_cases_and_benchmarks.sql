USE FinVaultDB;
GO

DECLARE @TxnOut UNIQUEIDENTIFIER;

EXEC dbo.usp_ProcessP2PTransfer
    @IdempotencyKey = 'TXN-TEST-001',
    @SenderUserID   = 1,
    @ReceiverUserID = 3,
    @Amount         = 1500.00,
    @TransactionID  = @TxnOut OUTPUT;

EXEC dbo.usp_ProcessP2PTransfer
    @IdempotencyKey = 'TXN-TEST-001',
    @SenderUserID   = 1,
    @ReceiverUserID = 3,
    @Amount         = 1500.00,
    @TransactionID  = @TxnOut OUTPUT;

EXEC dbo.usp_ProcessP2PTransfer @IdempotencyKey = 'TXN-BURST-001', @SenderUserID = 1, @ReceiverUserID = 3, @Amount = 200.00;
EXEC dbo.usp_ProcessP2PTransfer @IdempotencyKey = 'TXN-BURST-002', @SenderUserID = 1, @ReceiverUserID = 3, @Amount = 200.00;
EXEC dbo.usp_ProcessP2PTransfer @IdempotencyKey = 'TXN-BURST-003', @SenderUserID = 1, @ReceiverUserID = 3, @Amount = 200.00;
EXEC dbo.usp_ProcessP2PTransfer @IdempotencyKey = 'TXN-BURST-004', @SenderUserID = 1, @ReceiverUserID = 3, @Amount = 200.00;

EXEC dbo.usp_ReconcileWalletBalances;
SELECT TOP (20) * FROM dbo.vw_WalletPassbook ORDER BY LedgerEntryID DESC;
SELECT * FROM dbo.vw_ActiveFraudSummary ORDER BY DetectedAt DESC;

SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT TOP (50) *
FROM dbo.vw_WalletPassbook
WHERE WalletID = 1
ORDER BY CreatedAt DESC, LedgerEntryID DESC;

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO