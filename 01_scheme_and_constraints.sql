USE master;
GO

IF DB_ID(N'FinVaultDB') IS NOT NULL
BEGIN
    ALTER DATABASE FinVaultDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE FinVaultDB;
END
GO

CREATE DATABASE FinVaultDB;
GO

ALTER DATABASE FinVaultDB SET READ_COMMITTED_SNAPSHOT ON;
GO

USE FinVaultDB;
GO

CREATE TABLE dbo.Users (
    UserID          INT IDENTITY(1,1) NOT NULL,
    FullName        NVARCHAR(120)     NOT NULL,
    Email           VARCHAR(150)      NOT NULL,
    Phone           VARCHAR(20)       NOT NULL,
    KycTier         TINYINT           NOT NULL CONSTRAINT DF_Users_KycTier DEFAULT (1),
    AccountStatus   VARCHAR(20)       NOT NULL CONSTRAINT DF_Users_AccountStatus DEFAULT ('ACTIVE'),
    CreatedAt       DATETIME2(3)      NOT NULL CONSTRAINT DF_Users_CreatedAt DEFAULT (SYSUTCDATETIME()),

    CONSTRAINT PK_Users PRIMARY KEY CLUSTERED (UserID),
    CONSTRAINT UQ_Users_Email UNIQUE (Email),
    CONSTRAINT UQ_Users_Phone UNIQUE (Phone),
    CONSTRAINT CK_Users_KycTier CHECK (KycTier IN (1, 2)),
    CONSTRAINT CK_Users_AccountStatus CHECK (AccountStatus IN ('ACTIVE', 'FROZEN', 'SUSPENDED'))
);

CREATE TABLE dbo.Wallets (
    WalletID        INT IDENTITY(1,1) NOT NULL,
    UserID          INT               NOT NULL,
    CurrencyCode    CHAR(3)           NOT NULL CONSTRAINT DF_Wallets_Currency DEFAULT ('INR'),
    CurrentBalance  DECIMAL(18,2)     NOT NULL CONSTRAINT DF_Wallets_Balance DEFAULT (0.00),
    DailyLimit      DECIMAL(18,2)     NOT NULL CONSTRAINT DF_Wallets_DailyLimit DEFAULT (10000.00),
    WalletStatus    VARCHAR(20)       NOT NULL CONSTRAINT DF_Wallets_Status DEFAULT ('ACTIVE'),
    UpdatedAt       DATETIME2(3)      NOT NULL CONSTRAINT DF_Wallets_UpdatedAt DEFAULT (SYSUTCDATETIME()),
    RowVersion      ROWVERSION        NOT NULL,

    CONSTRAINT PK_Wallets PRIMARY KEY CLUSTERED (WalletID),
    CONSTRAINT UQ_Wallets_UserID UNIQUE (UserID),
    CONSTRAINT FK_Wallets_Users FOREIGN KEY (UserID) REFERENCES dbo.Users(UserID),
    CONSTRAINT CK_Wallets_Balance CHECK (CurrentBalance >= 0.00),
    CONSTRAINT CK_Wallets_DailyLimit CHECK (DailyLimit > 0.00),
    CONSTRAINT CK_Wallets_Status CHECK (WalletStatus IN ('ACTIVE', 'FROZEN', 'CLOSED'))
);

CREATE TABLE dbo.Transactions (
    TransactionID    UNIQUEIDENTIFIER NOT NULL CONSTRAINT DF_Transactions_ID DEFAULT (NEWID()),
    IdempotencyKey   VARCHAR(100)     NOT NULL,
    SenderWalletID   INT              NULL,
    ReceiverWalletID INT              NULL,
    Amount           DECIMAL(18,2)    NOT NULL,
    TxnType          VARCHAR(20)      NOT NULL,
    Status           VARCHAR(20)      NOT NULL CONSTRAINT DF_Transactions_Status DEFAULT ('PENDING'),
    FailureReason    NVARCHAR(255)    NULL,
    CreatedAt        DATETIME2(3)     NOT NULL CONSTRAINT DF_Transactions_CreatedAt DEFAULT (SYSUTCDATETIME()),
    CompletedAt      DATETIME2(3)     NULL,

    CONSTRAINT PK_Transactions PRIMARY KEY CLUSTERED (TransactionID),
    CONSTRAINT UQ_Transactions_IdempotencyKey UNIQUE (IdempotencyKey),
    CONSTRAINT FK_Transactions_SenderWallet FOREIGN KEY (SenderWalletID) REFERENCES dbo.Wallets(WalletID),
    CONSTRAINT FK_Transactions_ReceiverWallet FOREIGN KEY (ReceiverWalletID) REFERENCES dbo.Wallets(WalletID),
    CONSTRAINT CK_Transactions_Amount CHECK (Amount > 0.00),
    CONSTRAINT CK_Transactions_TxnType CHECK (TxnType IN ('P2P_TRANSFER', 'TOPUP', 'WITHDRAWAL', 'REFUND')),
    CONSTRAINT CK_Transactions_Status CHECK (Status IN ('PENDING', 'COMPLETED', 'FAILED', 'FLAGGED')),
    CONSTRAINT CK_Transactions_DistinctWallets CHECK (
        SenderWalletID IS NULL OR ReceiverWalletID IS NULL OR SenderWalletID <> ReceiverWalletID
    )
);

CREATE TABLE dbo.Ledger_Entries (
    LedgerEntryID   BIGINT           IDENTITY(1,1) NOT NULL,
    TransactionID   UNIQUEIDENTIFIER NOT NULL,
    WalletID        INT              NOT NULL,
    EntryType       VARCHAR(10)      NOT NULL,
    SignedAmount    DECIMAL(18,2)    NOT NULL,
    BalanceAfter    DECIMAL(18,2)    NOT NULL,
    CreatedAt       DATETIME2(3)     NOT NULL CONSTRAINT DF_Ledger_CreatedAt DEFAULT (SYSUTCDATETIME()),

    CONSTRAINT PK_Ledger_Entries PRIMARY KEY CLUSTERED (LedgerEntryID),
    CONSTRAINT FK_Ledger_Transactions FOREIGN KEY (TransactionID) REFERENCES dbo.Transactions(TransactionID),
    CONSTRAINT FK_Ledger_Wallets FOREIGN KEY (WalletID) REFERENCES dbo.Wallets(WalletID),
    CONSTRAINT CK_Ledger_EntryType CHECK (EntryType IN ('DEBIT', 'CREDIT')),
    CONSTRAINT CK_Ledger_SignMatchesType CHECK (
        (EntryType = 'DEBIT' AND SignedAmount < 0.00) OR
        (EntryType = 'CREDIT' AND SignedAmount > 0.00)
    ),
    CONSTRAINT CK_Ledger_BalanceAfter CHECK (BalanceAfter >= 0.00)
);

CREATE TABLE dbo.Fraud_Alerts (
    AlertID         BIGINT           IDENTITY(1,1) NOT NULL,
    WalletID        INT              NOT NULL,
    TransactionID   UNIQUEIDENTIFIER NULL,
    RuleTriggered   VARCHAR(80)      NOT NULL,
    RiskScore       TINYINT          NOT NULL,
    Details         NVARCHAR(400)    NOT NULL,
    IsResolved      BIT              NOT NULL CONSTRAINT DF_FraudAlerts_Resolved DEFAULT (0),
    DetectedAt      DATETIME2(3)     NOT NULL CONSTRAINT DF_FraudAlerts_DetectedAt DEFAULT (SYSUTCDATETIME()),

    CONSTRAINT PK_Fraud_Alerts PRIMARY KEY CLUSTERED (AlertID),
    CONSTRAINT FK_FraudAlerts_Wallets FOREIGN KEY (WalletID) REFERENCES dbo.Wallets(WalletID),
    CONSTRAINT FK_FraudAlerts_Transactions FOREIGN KEY (TransactionID) REFERENCES dbo.Transactions(TransactionID),
    CONSTRAINT CK_FraudAlerts_RiskScore CHECK (RiskScore BETWEEN 1 AND 100)
);
GO