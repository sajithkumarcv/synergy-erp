/* 0012_job_budget_header_not_unique.sql
   Several open in-house jobs may use one budget header.
   Companies: India, UAE.  Source: 2026-12-01c_job_budget_header_not_unique.sql.
   Self-recording: the ledger row is written only if every batch ran without error and the check passes.
   Run the whole file (SSMS or sqlcmd -I). Safe to re-run. */
SET NOEXEC OFF;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
IF OBJECT_ID(N'tempdb..#patch_failed') IS NOT NULL DROP TABLE #patch_failed;
CREATE TABLE #patch_failed (x INT);
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NULL
BEGIN
    RAISERROR('Ledger proj.TBL_DB_PATCH is missing. Patch 0012 stopped.', 16, 1);
    INSERT #patch_failed VALUES (1);
    SET NOEXEC ON;
END
GO
IF EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 12)
BEGIN
    PRINT 'Patch 0012 already applied - skipping.';
    SET NOEXEC ON;
END
GO
-- 2026-12-01c  In-house jobs: a budget header may be used by more than one open job.
--
-- Fault: sp_SetJob allowed one open in-house job per budget header. A job now carries several budget headers,
--        and the rule stopped existing in-house jobs from being edited.
-- Fix:   that check is removed (with the screen change that makes the Budget Header optional).
-- Needs: 2026-12-01a (script 01) on the same database - without it, issue stock follows the newest job of a header.
-- No table or data change. Safe to re-run.

SET ANSI_NULLS ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET QUOTED_IDENTIFIER ON;
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
CREATE OR ALTER PROCEDURE [PROJ].[sp_SetJob]
    @JobId                      NVARCHAR(50)  = NULL,
    @ParentJobId                NVARCHAR(50)  = NULL,
    @JobTypeId                  NVARCHAR(50),
    @JobStageId                 NVARCHAR(10),
    @CustomerId                 INT,
    @JobCurrencyId              INT,
    @JobExcRate                 NUMERIC(18,6) = 1,
    @JobDescription             VARCHAR(1000) = NULL,
    @JobDate                    DATETIME      = NULL,
    @ProjectName                VARCHAR(500)  = NULL,
    @LpoDate                    DATE          = NULL,
    @ContractRef                NVARCHAR(100) = NULL,
    @LpoRef                     NVARCHAR(100) = NULL,
    @JobStatusId                INT           = 1,
    @ExternalRef                NVARCHAR(50)  = NULL,
    @CreatedBy                  NVARCHAR(50),
    @ModifiedBy                 NVARCHAR(50)  = NULL,
    @OrderValue                 DECIMAL(18,2) = 0,
    @JobAdvanceAmount           DECIMAL(18,2) = 0,
    @JobPlannedStartDate        DATE          = NULL,
    @JobExpectedCompleteDate    DATE          = NULL,
    @JobExpectedDeliveryDate    DATE          = NULL,
    @BudgetCategoryId           INT           = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @RequiresParentJob BIT = 0;
    DECLARE @IsBudgetHeaderLinked BIT = 0;
    SELECT @RequiresParentJob    = ISNULL(RequiresParentJob, 0),
           @IsBudgetHeaderLinked = ISNULL(IsBudgetHeaderLinked, 0)
    FROM PROJ.TBL_JOBTYPE
    WHERE JobTypeId = @JobTypeId;

    IF @IsBudgetHeaderLinked = 1 AND @BudgetCategoryId IS NOT NULL
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM proj.TBL_JOB_EXPENSE_CATEGORY
                       WHERE ExpenseCategoryId = @BudgetCategoryId AND UsedForBudget = 1)
        BEGIN
            RAISERROR('The selected budget header is invalid or not flagged for budgeting.', 16, 1);
            RETURN;
        END
        -- 2026-12-01c: several open in-house jobs may carry the same budget header
    END
    ELSE IF @IsBudgetHeaderLinked = 0 AND @BudgetCategoryId IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM proj.TBL_JOB_EXPENSE_CATEGORY
            WHERE ExpenseCategoryId = @BudgetCategoryId AND UsedForBudget = 1)
    BEGIN
        RAISERROR('The selected budget header is invalid or not flagged for budgeting.', 16, 1);
        RETURN;
    END

    DECLARE @IsNew BIT = 0;
    DECLARE @GeneratedJobId NVARCHAR(100);

    IF @JobId IS NULL OR LTRIM(RTRIM(@JobId)) = ''
    BEGIN
        SET @IsNew = 1;
        EXEC proj.SP_GENERATEJOBSERIES
            @JobTypeId = @JobTypeId,
            @JobID     = @GeneratedJobId OUTPUT;
        SET @JobId = @GeneratedJobId;
    END

    IF @IsNew = 1 AND @RequiresParentJob = 1 AND (@ParentJobId IS NULL OR LTRIM(RTRIM(@ParentJobId)) = '') BEGIN RAISERROR('A Parent Job is required for this job type.', 16, 1); RETURN; END

    IF @IsNew = 1 AND @ParentJobId IS NOT NULL AND LTRIM(RTRIM(@ParentJobId)) <> ''
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM PROJ.TBL_JOB WHERE JobId = @ParentJobId) BEGIN RAISERROR('The specified Parent Job does not exist.', 16, 1); RETURN; END

        DECLARE @ParentRequiresParent BIT = 0;
        SELECT @ParentRequiresParent = ISNULL(jt.RequiresParentJob, 0)
        FROM PROJ.TBL_JOB j
        JOIN PROJ.TBL_JOBTYPE jt ON j.JobTypeId = jt.JobTypeId
        WHERE j.JobId = @ParentJobId;

        IF @ParentRequiresParent = 1 BEGIN RAISERROR('An additional job cannot be used as a parent job. Please select a main job.', 16, 1); RETURN; END
    END

    IF @IsNew = 1
    BEGIN
        INSERT INTO proj.TBL_JOB (
            JobId, ParentJobId, JobTypeId, JobStageId, CustomerId,
            JobCurrencyId, JobExcRate, JobDescription, JobDate, ProjectName,
            LpoDate, ContractRef, LpoRef, JobStatusId, ExternalRef,
            BudgetCategoryId,
            JobCreatedBy, JobCreatedDate, JobLastModifiedBy, JobLastUpdatedDate
        ) VALUES (
            @JobId, @ParentJobId, @JobTypeId, @JobStageId, @CustomerId,
            @JobCurrencyId, @JobExcRate, @JobDescription,
            ISNULL(@JobDate, GETDATE()), @ProjectName,
            @LpoDate, @ContractRef, @LpoRef, @JobStatusId, @ExternalRef,
            @BudgetCategoryId,
            @CreatedBy, GETDATE(), NULL, NULL
        );

        IF NOT EXISTS (SELECT 1 FROM proj.TBL_JOB_FINANCE WHERE JobId = @JobId)
            INSERT INTO proj.TBL_JOB_FINANCE
                (JobId, OrderValue, JobAdvanceAmount, ExchangeRate, CreatedBy, CreatedDate)
            VALUES
                (@JobId, @OrderValue, @JobAdvanceAmount, @JobExcRate, @CreatedBy, GETDATE());

        IF NOT EXISTS (SELECT 1 FROM proj.TBL_JOB_DATES WHERE JobId = @JobId)
            INSERT INTO proj.TBL_JOB_DATES
                (JobId, JobPlannedStartDate, JobExpectedCompleteDate, JobExpectedDeliveryDate, CreatedBy)
            VALUES
                (@JobId, @JobPlannedStartDate, @JobExpectedCompleteDate, @JobExpectedDeliveryDate, @CreatedBy);
    END
    ELSE
    BEGIN
        UPDATE proj.TBL_JOB SET
            ParentJobId        = CASE WHEN @ParentJobId IS NOT NULL AND LTRIM(RTRIM(@ParentJobId)) <> ''
                                      THEN @ParentJobId ELSE ParentJobId END,
            JobTypeId          = @JobTypeId,
            JobStageId         = @JobStageId,
            CustomerId         = @CustomerId,
            JobCurrencyId      = @JobCurrencyId,
            JobExcRate         = @JobExcRate,
            JobDescription     = @JobDescription,
            JobDate            = ISNULL(@JobDate, JobDate),
            ProjectName        = @ProjectName,
            LpoDate            = @LpoDate,
            ContractRef        = @ContractRef,
            LpoRef             = @LpoRef,
            ExternalRef        = @ExternalRef,
            BudgetCategoryId   = @BudgetCategoryId,
            JobLastModifiedBy  = @ModifiedBy,
            JobLastUpdatedDate = GETDATE()
        WHERE JobId = @JobId;

        IF EXISTS (SELECT 1 FROM proj.TBL_JOB_FINANCE WHERE JobId = @JobId)
            UPDATE proj.TBL_JOB_FINANCE SET
                OrderValue       = @OrderValue,
                JobAdvanceAmount = @JobAdvanceAmount,
                ExchangeRate     = @JobExcRate,
                ModifiedBy       = @ModifiedBy,
                ModifiedDate     = GETDATE()
            WHERE JobId = @JobId;
        ELSE
            INSERT INTO proj.TBL_JOB_FINANCE
                (JobId, OrderValue, JobAdvanceAmount, ExchangeRate, CreatedBy, CreatedDate)
            VALUES
                (@JobId, @OrderValue, @JobAdvanceAmount, @JobExcRate, @ModifiedBy, GETDATE());

        IF EXISTS (SELECT 1 FROM proj.TBL_JOB_DATES WHERE JobId = @JobId)
            UPDATE proj.TBL_JOB_DATES SET
                JobPlannedStartDate      = @JobPlannedStartDate,
                JobExpectedCompleteDate  = @JobExpectedCompleteDate,
                JobExpectedDeliveryDate  = @JobExpectedDeliveryDate,
                ModifiedBy               = @ModifiedBy,
                ModifiedDate             = GETDATE()
            WHERE JobId = @JobId;
        ELSE
            INSERT INTO proj.TBL_JOB_DATES
                (JobId, JobPlannedStartDate, JobExpectedCompleteDate, JobExpectedDeliveryDate, CreatedBy)
            VALUES
                (@JobId, @JobPlannedStartDate, @JobExpectedCompleteDate, @JobExpectedDeliveryDate, @ModifiedBy);
    END

    SELECT @JobId AS JobId;
END
GO
IF @@ERROR <> 0 BEGIN INSERT #patch_failed VALUES (3); SET NOEXEC ON; END
GO
SET NOEXEC OFF;
GO
IF OBJECT_ID(N'proj.TBL_DB_PATCH') IS NOT NULL AND EXISTS (SELECT 1 FROM proj.TBL_DB_PATCH WHERE PatchNo = 12)
    PRINT 'Patch 0012 is recorded.';
ELSE IF NOT EXISTS (SELECT 1 FROM #patch_failed)
    AND (OBJECT_DEFINITION(OBJECT_ID(N'proj.sp_SetJob')) LIKE N'%2026-12-01c%')
BEGIN
    INSERT proj.TBL_DB_PATCH (PatchNo, FileName, Description) VALUES (12, N'0012_job_budget_header_not_unique.sql', N'Several open in-house jobs may use one budget header.');
    PRINT 'Patch 0012 applied and recorded.';
END
ELSE
    RAISERROR('Patch 0012 did NOT complete. It is not recorded. Read the messages above.', 16, 1);
GO
