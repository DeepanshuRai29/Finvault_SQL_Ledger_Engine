USE FinVaultDB;
GO

SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.usp_ProcessP2PTransfer
    @IdempotencyKey   VARCHAR(100),
    @SenderUserID     INT,
    @ReceiverUserID   INT,
    @Amount           DECIMAL(18,2),
    @TransactionID    UNIQUEIDENTIFIER = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NowUTC           DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @DayStartUTC      DATETIME2(3) = DATEADD(DAY, DATEDIFF(DAY, 0, SYSUTCDATETIME()), 0);
    DECLARE @SenderWalletID   INT;
    DECLARE @ReceiverWalletID INT;
    DECLARE @SenderStatus     VARCHAR(20);
    DECLARE @ReceiverStatus   VARCHAR(20);
    DECLARE @SenderUserStatus VARCHAR(20);
    DECLARE @ReceiverUserStatus VARCHAR(20);
    DECLARE @SenderKycTier    TINYINT;
    DECLARE @SenderBalance    DECIMAL(18,2);
    DECLARE @ReceiverBalance  DECIMAL(18,2);
    DECLARE @DailyLimit       DECIMAL(18,2);
    DECLARE @SpentToday       DECIMAL(18,2);
    DECLARE @NewSenderBal     DECIMAL(18,2);
    DECLARE @NewReceiverBal   DECIMAL(18,2);
    DECLARE @FailureReason    NVARCHAR(255) = NULL;
    DECLARE @ExistingTxnID    UNIQUEIDENTIFIER;

    IF @Amount IS NULL OR @Amount <= 0.00
    BEGIN
        RAISERROR('Transfer amount must be greater than 0.00.', 16, 1);
        RETURN;
    END

    IF @SenderUserID = @ReceiverUserID
    BEGIN
        RAISERROR('Sender and receiver cannot be the same user.', 16, 1);
        RETURN;
    END

    SELECT @ExistingTxnID = TransactionID
    FROM dbo.Transactions
    WHERE IdempotencyKey = @IdempotencyKey;

    IF @ExistingTxnID IS NOT NULL
    BEGIN
        SET @TransactionID = @ExistingTxnID;
        SELECT * FROM dbo.Transactions WHERE TransactionID = @ExistingTxnID;
        RETURN;
    END

    SELECT @SenderWalletID = WalletID FROM dbo.Wallets WHERE UserID = @SenderUserID;
    SELECT @ReceiverWalletID = WalletID FROM dbo.Wallets WHERE UserID = @ReceiverUserID;

    IF @SenderWalletID IS NULL OR @ReceiverWalletID IS NULL
    BEGIN
        RAISERROR('One or both user wallets do not exist.', 16, 1);
        RETURN;
    END

    SET @TransactionID = COALESCE(@TransactionID, NEWID());

    BEGIN TRY
        BEGIN TRANSACTION;

        ;WITH OrderedWallets AS (
            SELECT
                w.WalletID,
                w.UserID,
                w.CurrentBalance,
                w.DailyLimit,
                w.WalletStatus,
                u.AccountStatus,
                u.KycTier
            FROM dbo.Wallets w WITH (UPDLOCK, HOLDLOCK)
            INNER JOIN dbo.Users u ON u.UserID = w.UserID
            WHERE w.WalletID IN (@SenderWalletID, @ReceiverWalletID)
        )
        SELECT
            @SenderBalance      = MAX(CASE WHEN WalletID = @SenderWalletID   THEN CurrentBalance END),
            @ReceiverBalance    = MAX(CASE WHEN WalletID = @ReceiverWalletID THEN CurrentBalance END),
            @DailyLimit         = MAX(CASE WHEN WalletID = @SenderWalletID   THEN DailyLimit END),
            @SenderStatus       = MAX(CASE WHEN WalletID = @SenderWalletID   THEN WalletStatus END),
            @ReceiverStatus     = MAX(CASE WHEN WalletID = @ReceiverWalletID THEN WalletStatus END),
            @SenderUserStatus   = MAX(CASE WHEN WalletID = @SenderWalletID   THEN AccountStatus END),
            @ReceiverUserStatus = MAX(CASE WHEN WalletID = @ReceiverWalletID THEN AccountStatus END),
            @SenderKycTier      = MAX(CASE WHEN WalletID = @SenderWalletID   THEN KycTier END)
        FROM OrderedWallets
        OPTION (FORCE ORDER);

        IF @SenderUserStatus <> 'ACTIVE' OR @SenderStatus <> 'ACTIVE'
            SET @FailureReason = 'Sender account or wallet is not ACTIVE.';
        ELSE IF @ReceiverUserStatus <> 'ACTIVE' OR @ReceiverStatus <> 'ACTIVE'
            SET @FailureReason = 'Receiver account or wallet is not ACTIVE.';
        ELSE IF @SenderKycTier = 1 AND @Amount > 5000.00
            SET @FailureReason = 'Basic KYC (Tier 1) single transfer cap is 5000.00.';
        ELSE IF @SenderBalance < @Amount
            SET @FailureReason = 'Insufficient wallet balance.';

        IF @FailureReason IS NULL
        BEGIN
            SELECT @SpentToday = COALESCE(SUM(Amount), 0.00)
            FROM dbo.Transactions
            WHERE SenderWalletID = @SenderWalletID
              AND Status = 'COMPLETED'
              AND TxnType IN ('P2P_TRANSFER', 'WITHDRAWAL')
              AND CreatedAt >= @DayStartUTC;

            IF (@SpentToday + @Amount) > @DailyLimit
                SET @FailureReason = 'Daily wallet transfer limit exceeded.';
        END

        IF @FailureReason IS NOT NULL
        BEGIN
            INSERT INTO dbo.Transactions (
                TransactionID, IdempotencyKey, SenderWalletID, ReceiverWalletID,
                Amount, TxnType, Status, FailureReason, CreatedAt, CompletedAt
            )
            VALUES (
                @TransactionID, @IdempotencyKey, @SenderWalletID, @ReceiverWalletID,
                @Amount, 'P2P_TRANSFER', 'FAILED', @FailureReason, @NowUTC, @NowUTC
            );

            COMMIT TRANSACTION;

            SELECT * FROM dbo.Transactions WHERE TransactionID = @TransactionID;
            RETURN;
        END

        SET @NewSenderBal   = @SenderBalance - @Amount;
        SET @NewReceiverBal = @ReceiverBalance + @Amount;

        UPDATE dbo.Wallets
        SET CurrentBalance = @NewSenderBal,
            UpdatedAt      = @NowUTC
        WHERE WalletID = @SenderWalletID;

        UPDATE dbo.Wallets
        SET CurrentBalance = @NewReceiverBal,
            UpdatedAt      = @NowUTC
        WHERE WalletID = @ReceiverWalletID;

        INSERT INTO dbo.Transactions (
            TransactionID, IdempotencyKey, SenderWalletID, ReceiverWalletID,
            Amount, TxnType, Status, FailureReason, CreatedAt, CompletedAt
        )
        VALUES (
            @TransactionID, @IdempotencyKey, @SenderWalletID, @ReceiverWalletID,
            @Amount, 'P2P_TRANSFER', 'COMPLETED', NULL, @NowUTC, @NowUTC
        );

        INSERT INTO dbo.Ledger_Entries (
            TransactionID, WalletID, EntryType, SignedAmount, BalanceAfter, CreatedAt
        )
        VALUES
            (@TransactionID, @SenderWalletID,   'DEBIT',  -@Amount, @NewSenderBal,   @NowUTC),
            (@TransactionID, @ReceiverWalletID, 'CREDIT',  @Amount, @NewReceiverBal, @NowUTC);

        COMMIT TRANSACTION;

        SELECT * FROM dbo.Transactions WHERE TransactionID = @TransactionID;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;

        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_ReconcileWalletBalances
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH LedgerTotals AS (
        SELECT
            WalletID,
            COALESCE(SUM(SignedAmount), 0.00) AS LedgerNetBalance,
            COUNT(*) AS TotalEntries
        FROM dbo.Ledger_Entries
        GROUP BY WalletID
    )
    SELECT
        w.WalletID,
        w.UserID,
        w.CurrentBalance AS CachedWalletBalance,
        COALESCE(lt.LedgerNetBalance, 0.00) AS LedgerNetBalance,
        w.CurrentBalance - COALESCE(lt.LedgerNetBalance, 0.00) AS Discrepancy,
        COALESCE(lt.TotalEntries, 0) AS TotalEntries,
        CASE
            WHEN w.CurrentBalance = COALESCE(lt.LedgerNetBalance, 0.00) THEN 'BALANCED'
            ELSE 'MISMATCH'
        END AS ReconciliationStatus
    FROM dbo.Wallets w
    LEFT JOIN LedgerTotals lt ON lt.WalletID = w.WalletID
    ORDER BY
        CASE WHEN w.CurrentBalance = COALESCE(lt.LedgerNetBalance, 0.00) THEN 1 ELSE 0 END,
        w.WalletID;
END;
GO