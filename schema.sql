/**-----------------------------------------------------------**/
/**  CDB ASSIGNMENT 1 - MOTORBIKE RENTAL SYSTEM (MBikeRental)  **/
/**  INDIVIDUAL COMPONENT: STORED PROCEDURES FOR MEMBER TABLE  **/
/**  Student: S10268696E - Aniq Hariss Bin Srajudeen    **/
/**-----------------------------------------------------------**/
/**
  RETURN CODES USED BY ALL PROCEDURES
     0  = success
    -1  = invalid input (validation failed)
    -2  = record not found
    -3  = business rule violated
   -99  = unexpected error (transaction rolled back)

  ERROR HANDLING
    - Input and business-rule checks: IF ... RAISERROR(...) + RETURN code
    - DML (INSERT/UPDATE/DELETE): wrapped in TRANSACTION with TRY...CATCH,
      so any unexpected error rolls back and a meaningful message is raised.
**/

USE MBikeRental
GO

/**=====================================================**/
/** 1. INSERT: sp_RegisterMember                         **/
/**    Registers a new member. New members start as      **/
/**    'Pending' (cannot rent until made 'Active').      **/
/**    Member id (M00001 format) is generated and        **/
/**    returned through an OUTPUT parameter.             **/
/**=====================================================**/
IF OBJECT_ID('dbo.sp_RegisterMember', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_RegisterMember
GO

CREATE PROCEDURE dbo.sp_RegisterMember
    @nric           VARCHAR(20),
    @name           VARCHAR(100),
    @dob            SMALLDATETIME,
    @address        VARCHAR(200),
    @contact        VARCHAR(20),
    @email          VARCHAR(100),
    @licence_class  VARCHAR(5),
    @new_mem_id     CHAR(6) OUTPUT
AS
BEGIN
    SET NOCOUNT ON
    SET @new_mem_id = NULL

    -- Clean up the inputs
    SET @nric          = UPPER(LTRIM(RTRIM(ISNULL(@nric, ''))))
    SET @name          = LTRIM(RTRIM(ISNULL(@name, '')))
    SET @address       = LTRIM(RTRIM(ISNULL(@address, '')))
    SET @contact       = LTRIM(RTRIM(ISNULL(@contact, '')))
    SET @email         = LTRIM(RTRIM(ISNULL(@email, '')))
    SET @licence_class = UPPER(LTRIM(RTRIM(ISNULL(@licence_class, ''))))

    ------------------------------------------------------
    -- VALIDATION
    ------------------------------------------------------
    -- NRIC: 1 letter + 7 digits + 1 letter, e.g. S1234567A
    IF @nric NOT LIKE '[STFGM][0-9][0-9][0-9][0-9][0-9][0-9][0-9][A-Z]'
    BEGIN
        RAISERROR('Invalid NRIC. Expected format: 1 letter, 7 digits, 1 letter (e.g. S1234567A).', 16, 1)
        RETURN -1
    END

    IF @name = '' OR LEN(@name) > 50
    BEGIN
        RAISERROR('Name is required and cannot be longer than 50 characters.', 16, 1)
        RETURN -1
    END

    IF @dob IS NULL OR @dob >= GETDATE()
    BEGIN
        RAISERROR('Date of birth is required and cannot be in the future.', 16, 1)
        RETURN -1
    END

    -- Exact age in years
    DECLARE @age INT
    SET @age = DATEDIFF(YEAR, @dob, GETDATE())
             - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, @dob, GETDATE()), @dob) > GETDATE()
                    THEN 1 ELSE 0 END

    -- Minimum age to hold a motorbike licence. (The 22 to 65 age rule for
    -- renting is enforced when a bike is reserved, not at registration.)
    IF @age < 18
    BEGIN
        RAISERROR('Applicant must be at least 18 years old to register.', 16, 1)
        RETURN -1
    END

    IF @address = '' OR LEN(@address) > 100
    BEGIN
        RAISERROR('Address is required and cannot be longer than 100 characters.', 16, 1)
        RETURN -1
    END

    -- Singapore mobile/home number: 8 digits starting with 6, 8 or 9
    IF @contact NOT LIKE '[689][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
    BEGIN
        RAISERROR('Invalid contact number. Must be 8 digits starting with 6, 8 or 9.', 16, 1)
        RETURN -1
    END

    IF @email = '' OR LEN(@email) > 50 OR @email LIKE '% %' OR @email NOT LIKE '%_@_%._%'
    BEGIN
        RAISERROR('Invalid email address (required, max 50 characters, e.g. name@mail.com).', 16, 1)
        RETURN -1
    END

    IF @licence_class NOT IN ('2B', '2A', '2')
    BEGIN
        RAISERROR('Invalid licence class. Must be 2B, 2A or 2.', 16, 1)
        RETURN -1
    END

    ------------------------------------------------------
    -- BUSINESS RULES: no duplicate NRIC or email
    ------------------------------------------------------
    IF EXISTS (SELECT 1 FROM Member WHERE mem_nric = @nric)
    BEGIN
        RAISERROR('A member with this NRIC is already registered.', 16, 1)
        RETURN -3
    END

    IF EXISTS (SELECT 1 FROM Member WHERE mem_email = @email)
    BEGIN
        RAISERROR('This email address is already used by another member.', 16, 1)
        RETURN -3
    END

    ------------------------------------------------------
    -- INSERT (generate id and insert in one transaction)
    ------------------------------------------------------
    BEGIN TRY
        BEGIN TRANSACTION

        DECLARE @next INT
        SELECT @next = ISNULL(MAX(CAST(SUBSTRING(mem_id, 2, 5) AS INT)), 0) + 1
        FROM Member WITH (UPDLOCK, HOLDLOCK)   -- stops two sessions getting the same id

        IF @next > 99999
            RAISERROR('No more member ids available.', 16, 1)

        SET @new_mem_id = 'M' + RIGHT('00000' + CAST(@next AS VARCHAR(5)), 5)

        INSERT INTO Member
            (mem_id, mem_nric, mem_name, mem_dob, mem_address, mem_contact, mem_email,
             mem_licence_class, mem_join_date, mem_status, mem_status_effective_date)
        VALUES
            (@new_mem_id, @nric, @name, @dob, @address, @contact, @email,
             @licence_class, GETDATE(), 'Pending', GETDATE())

        COMMIT TRANSACTION
        PRINT 'Member ' + @new_mem_id + ' registered successfully with status Pending.'
        RETURN 0
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
        SET @new_mem_id = NULL
        DECLARE @msg VARCHAR(400)
        SET @msg = ERROR_MESSAGE()
        RAISERROR('Member registration failed: %s', 16, 1, @msg)
        RETURN -99
    END CATCH
END
GO


/**=====================================================**/
/** 2. UPDATE: sp_UpdateMemberDetails                    **/
/**    Updates address, contact, email and/or licence    **/
/**    class. Any parameter left NULL is not changed.    **/
/**=====================================================**/
IF OBJECT_ID('dbo.sp_UpdateMemberDetails', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_UpdateMemberDetails
GO

CREATE PROCEDURE dbo.sp_UpdateMemberDetails
    @mem_id         CHAR(6),
    @address        VARCHAR(200) = NULL,
    @contact        VARCHAR(20)  = NULL,
    @email          VARCHAR(100) = NULL,
    @licence_class  VARCHAR(5)   = NULL
AS
BEGIN
    SET NOCOUNT ON

    DECLARE @status VARCHAR(15)

    -- Member must exist
    SELECT @status = mem_status FROM Member WHERE mem_id = @mem_id
    IF @status IS NULL
    BEGIN
        RAISERROR('Member %s does not exist.', 16, 1, @mem_id)
        RETURN -2
    END

    -- Discontinued members' records are frozen
    IF @status = 'Discontinued'
    BEGIN
        RAISERROR('Member %s is Discontinued. Details cannot be updated.', 16, 1, @mem_id)
        RETURN -3
    END

    -- Something must be supplied
    IF @address IS NULL AND @contact IS NULL AND @email IS NULL AND @licence_class IS NULL
    BEGIN
        RAISERROR('No new details supplied. Nothing to update.', 16, 1)
        RETURN -1
    END

    -- Validate only the values supplied
    IF @address IS NOT NULL
    BEGIN
        SET @address = LTRIM(RTRIM(@address))
        IF @address = '' OR LEN(@address) > 100
        BEGIN
            RAISERROR('Address cannot be blank or longer than 100 characters.', 16, 1)
            RETURN -1
        END
    END

    IF @contact IS NOT NULL
    BEGIN
        SET @contact = LTRIM(RTRIM(@contact))
        IF @contact NOT LIKE '[689][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
        BEGIN
            RAISERROR('Invalid contact number. Must be 8 digits starting with 6, 8 or 9.', 16, 1)
            RETURN -1
        END
    END

    IF @email IS NOT NULL
    BEGIN
        SET @email = LTRIM(RTRIM(@email))
        IF @email = '' OR LEN(@email) > 50 OR @email LIKE '% %' OR @email NOT LIKE '%_@_%._%'
        BEGIN
            RAISERROR('Invalid email address (max 50 characters, e.g. name@mail.com).', 16, 1)
            RETURN -1
        END

        IF EXISTS (SELECT 1 FROM Member WHERE mem_email = @email AND mem_id <> @mem_id)
        BEGIN
            RAISERROR('This email address is already used by another member.', 16, 1)
            RETURN -3
        END
    END

    IF @licence_class IS NOT NULL
    BEGIN
        SET @licence_class = UPPER(LTRIM(RTRIM(@licence_class)))
        IF @licence_class NOT IN ('2B', '2A', '2')
        BEGIN
            RAISERROR('Invalid licence class. Must be 2B, 2A or 2.', 16, 1)
            RETURN -1
        END
    END

    -- Update (ISNULL keeps the old value for anything not supplied)
    BEGIN TRY
        BEGIN TRANSACTION

        UPDATE Member
        SET mem_address       = ISNULL(@address, mem_address),
            mem_contact       = ISNULL(@contact, mem_contact),
            mem_email         = ISNULL(@email, mem_email),
            mem_licence_class = ISNULL(@licence_class, mem_licence_class)
        WHERE mem_id = @mem_id

        COMMIT TRANSACTION
        PRINT 'Member ' + @mem_id + ' details updated successfully.'
        RETURN 0
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
        DECLARE @msg VARCHAR(400)
        SET @msg = ERROR_MESSAGE()
        RAISERROR('Update of member details failed: %s', 16, 1, @msg)
        RETURN -99
    END CATCH
END
GO


/**=====================================================**/
/** 3. UPDATE: sp_UpdateMemberStatus                     **/
/**    Changes a member's status and its effective date. **/
/**    Allowed changes:                                  **/
/**      Pending -> Active, Pending -> Discontinued,     **/
/**      Active  -> Discontinued                         **/
/**    Returns the previous status via OUTPUT parameter. **/
/**=====================================================**/
IF OBJECT_ID('dbo.sp_UpdateMemberStatus', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_UpdateMemberStatus
GO

CREATE PROCEDURE dbo.sp_UpdateMemberStatus
    @mem_id      CHAR(6),
    @new_status  VARCHAR(15),
    @old_status  VARCHAR(15) OUTPUT
AS
BEGIN
    SET NOCOUNT ON
    SET @old_status = NULL
    SET @new_status = LTRIM(RTRIM(ISNULL(@new_status, '')))

    -- Valid status values
    IF @new_status NOT IN ('Pending', 'Active', 'Discontinued')
    BEGIN
        RAISERROR('Invalid status. Must be Pending, Active or Discontinued.', 16, 1)
        RETURN -1
    END

    -- Member must exist
    SELECT @old_status = mem_status FROM Member WHERE mem_id = @mem_id
    IF @old_status IS NULL
    BEGIN
        RAISERROR('Member %s does not exist.', 16, 1, @mem_id)
        RETURN -2
    END

    IF @old_status = @new_status
    BEGIN
        RAISERROR('Member %s is already %s.', 16, 1, @mem_id, @new_status)
        RETURN -3
    END

    -- Only the allowed transitions
    IF NOT (   (@old_status = 'Pending' AND @new_status IN ('Active', 'Discontinued'))
            OR (@old_status = 'Active'  AND @new_status = 'Discontinued'))
    BEGIN
        RAISERROR('Status change from %s to %s is not allowed.', 16, 1, @old_status, @new_status)
        RETURN -3
    END

    -- Cannot discontinue a member with a rental that has not ended yet
    IF @new_status = 'Discontinued'
       AND EXISTS (SELECT 1 FROM BikeRental
                   WHERE rent_memberid = @mem_id
                     AND DATEADD(DAY, rent_duration, rent_start_date) > GETDATE())
    BEGIN
        RAISERROR('Member %s still has an ongoing or upcoming rental and cannot be discontinued.', 16, 1, @mem_id)
        RETURN -3
    END

    BEGIN TRY
        BEGIN TRANSACTION

        UPDATE Member
        SET mem_status = @new_status,
            mem_status_effective_date = GETDATE()
        WHERE mem_id = @mem_id

        COMMIT TRANSACTION
        PRINT 'Member ' + @mem_id + ' status changed from ' + @old_status + ' to ' + @new_status + '.'
        RETURN 0
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
        DECLARE @msg VARCHAR(400)
        SET @msg = ERROR_MESSAGE()
        RAISERROR('Status update failed: %s', 16, 1, @msg)
        RETURN -99
    END CATCH
END
GO


/**=====================================================**/
/** 4. SELECT: sp_GetMember                              **/
/**    Searches members. All filters are optional:      **/
/**    by id, status and/or part of the name.            **/
/**    Returns the number of rows found via OUTPUT.      **/
/**=====================================================**/
IF OBJECT_ID('dbo.sp_GetMember', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_GetMember
GO

CREATE PROCEDURE dbo.sp_GetMember
    @mem_id     CHAR(6)      = NULL,
    @status     VARCHAR(15)  = NULL,
    @name       VARCHAR(50)  = NULL,
    @row_count  INT          OUTPUT
AS
BEGIN
    SET NOCOUNT ON
    SET @row_count = 0

    IF @status IS NOT NULL AND @status NOT IN ('Pending', 'Active', 'Discontinued')
    BEGIN
        RAISERROR('Invalid status filter. Must be Pending, Active or Discontinued.', 16, 1)
        RETURN -1
    END

    SELECT m.mem_id, m.mem_nric, m.mem_name, m.mem_dob, m.mem_address, m.mem_contact,
           m.mem_email, m.mem_licence_class, m.mem_join_date, m.mem_status,
           m.mem_status_effective_date,
           (SELECT COUNT(*) FROM BikeRental r WHERE r.rent_memberid = m.mem_id) AS total_rentals
    FROM Member m
    WHERE (@mem_id IS NULL OR m.mem_id = @mem_id)
      AND (@status IS NULL OR m.mem_status = @status)
      AND (@name   IS NULL OR m.mem_name LIKE '%' + LTRIM(RTRIM(@name)) + '%')
    ORDER BY m.mem_id

    SET @row_count = @@ROWCOUNT

    IF @row_count = 0
    BEGIN
        RAISERROR('No members found matching the search criteria.', 10, 1)  -- severity 10 = information only
        RETURN -2
    END

    RETURN 0
END
GO


/**=====================================================**/
/** 5. DELETE: sp_DeleteMember                           **/
/**    Deletes a member record. Only allowed for         **/
/**    'Pending' members with no rental history          **/
/**    (e.g. registration mistakes). Everyone else       **/
/**    should be set to 'Discontinued' instead.          **/
/**=====================================================**/
IF OBJECT_ID('dbo.sp_DeleteMember', 'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_DeleteMember
GO

CREATE PROCEDURE dbo.sp_DeleteMember
    @mem_id CHAR(6)
AS
BEGIN
    SET NOCOUNT ON

    DECLARE @status VARCHAR(15)
    SELECT @status = mem_status FROM Member WHERE mem_id = @mem_id

    IF @status IS NULL
    BEGIN
        RAISERROR('Member %s does not exist.', 16, 1, @mem_id)
        RETURN -2
    END

    IF EXISTS (SELECT 1 FROM BikeRental WHERE rent_memberid = @mem_id)
    BEGIN
        RAISERROR('Member %s has rental records and cannot be deleted. Set the status to Discontinued instead.', 16, 1, @mem_id)
        RETURN -3
    END

    IF @status <> 'Pending'
    BEGIN
        RAISERROR('Only Pending members can be deleted. Set member %s to Discontinued instead.', 16, 1, @mem_id)
        RETURN -3
    END

    BEGIN TRY
        BEGIN TRANSACTION

        DELETE FROM Member WHERE mem_id = @mem_id

        COMMIT TRANSACTION
        PRINT 'Member ' + @mem_id + ' deleted successfully.'
        RETURN 0
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
        DECLARE @msg VARCHAR(400)
        SET @msg = ERROR_MESSAGE()
        RAISERROR('Member deletion failed: %s', 16, 1, @msg)
        RETURN -99
    END CATCH
END
GO


/**=====================================================**/
/**  TEST SCRIPT (run one block at a time for the demo)  **/
/**  Uncomment to use. Tests change data, so do not      **/
/**  leave them active in the final team script.         **/
/**=====================================================**/
/*
-- A. REGISTER
DECLARE @id CHAR(6), @rc INT
-- A1 valid
EXEC @rc = sp_RegisterMember 'S7777777G', 'Gary Lim', '1998/07/07', 'Blk 777, Bedok North Ave 1, #07-77', '97777777', 'gary@mymail.com.sg', '2B', @id OUTPUT
SELECT @rc AS ReturnCode, @id AS NewMemberId
-- A2 duplicate NRIC (expect -3)
EXEC @rc = sp_RegisterMember 'S7777777G', 'Gary Lim', '1998/07/07', 'Blk 777', '97777777', 'gary2@mymail.com.sg', '2B', @id OUTPUT
SELECT @rc AS ReturnCode
-- A3 bad NRIC (expect -1)
EXEC @rc = sp_RegisterMember '12345', 'Bad Nric', '1998/07/07', 'Blk 1', '97777777', 'bad@mymail.com.sg', '2B', @id OUTPUT
SELECT @rc AS ReturnCode
-- A4 under 18 (expect -1)
EXEC @rc = sp_RegisterMember 'S8888888H', 'Too Young', '2015/01/01', 'Blk 1', '97777777', 'young@mymail.com.sg', '2B', @id OUTPUT
SELECT @rc AS ReturnCode

-- B. UPDATE DETAILS
EXEC @rc = sp_UpdateMemberDetails 'M00002', @contact = '91234567', @email = 'betty.new@yourmail.com.sg'
SELECT @rc AS ReturnCode
EXEC @rc = sp_UpdateMemberDetails 'M99999', @contact = '91234567'   -- not found (-2)
SELECT @rc AS ReturnCode

-- C. UPDATE STATUS
DECLARE @old VARCHAR(15)
EXEC @rc = sp_UpdateMemberStatus 'M00001', 'Active', @old OUTPUT      -- Pending -> Active
SELECT @rc AS ReturnCode, @old AS OldStatus
EXEC @rc = sp_UpdateMemberStatus 'M00006', 'Discontinued', @old OUTPUT -- has upcoming rental (-3)
SELECT @rc AS ReturnCode, @old AS OldStatus
EXEC @rc = sp_UpdateMemberStatus 'M00002', 'Pending', @old OUTPUT      -- not allowed (-3)
SELECT @rc AS ReturnCode

-- D. SELECT
DECLARE @cnt INT
EXEC @rc = sp_GetMember @status = 'Active', @row_count = @cnt OUTPUT
SELECT @rc AS ReturnCode, @cnt AS RowsFound
EXEC @rc = sp_GetMember @name = 'Tan', @row_count = @cnt OUTPUT

-- E. DELETE
EXEC @rc = sp_DeleteMember 'M00002'   -- Active with rentals (-3)
SELECT @rc AS ReturnCode
EXEC @rc = sp_DeleteMember @mem_id = 'M00007'   -- the Pending member created in A1 (0)
SELECT @rc AS ReturnCode
*/
GO

/**=================================================**/
/** RESERVATION                                     **/
/** Student: S10273523H - Ng Kai Jie Keith          **/
/** Stored Procedure: uspReserveBike (INSERT)       **/
/**                                                 **/
/** What it does: member gives category, station,   **/
/** start date/time and no. of days. Proc checks    **/
/** everything, picks a free bike and inserts a new **/
/** BikeRental row. Gives back the rent id + bike.  **/
/**                                                 **/
/** Return codes: 0 ok, -1 invalid input,           **/
/**   -2 not found, -3 business rule, -99 error     **/
/**                                                 **/
/** Sections inside the proc:                       **/
/**   [1] Parameters (INPUT + OUTPUT)               **/
/**   [2] Setup / variables                         **/
/**   [3] Input validation              -> -1       **/
/**   [4] Check records exist           -> -2       **/
/**   [5] Business rules                -> -3       **/
/**   [6] Work out due time + estimate cost         **/
/**   [7] Pick a free bike + insert (transaction)   **/
/**   [8] Error handling (CATCH)        -> -99      **/
/**   [9] No bike found / success       -> -3 / 0   **/
/**=================================================**/

-- drop the old version first so this script can be re-run
IF OBJECT_ID('dbo.uspReserveBike', 'P') IS NOT NULL
    DROP PROCEDURE dbo.uspReserveBike
GO

CREATE PROCEDURE dbo.uspReserveBike
    ------------------------------------------------------
    -- [1] PARAMETERS
    --     5 inputs from the member, 2 outputs sent back
    ------------------------------------------------------
    @memberid   CHAR(6),        -- who is renting, e.g. 'M00003'
    @catid      CHAR(2),        -- bike category wanted, e.g. 'C3'
    @stationid  CHAR(3),        -- pickup station, e.g. 'S01'
    @startdate  SMALLDATETIME,  -- pickup date + time
    @duration   TINYINT,        -- number of days
    @rentid     INT OUTPUT,     -- new rent_id if successful
    @bikeid     CHAR(5) OUTPUT  -- bike assigned if successful
AS
BEGIN
    ------------------------------------------------------
    -- [2] SETUP
    --     NOCOUNT ON = don't print "1 row affected"
    --     outputs start as NULL so a failed call never
    --     hands back a half-filled rent id / bike id
    ------------------------------------------------------
    SET NOCOUNT ON
    SET @rentid = NULL
    SET @bikeid = NULL

    DECLARE @status VARCHAR(15), @dob SMALLDATETIME, @memlicence VARCHAR(2)  -- member info
    DECLARE @catlicence VARCHAR(2), @dailyrate SMALLMONEY                   -- category info
    DECLARE @expectedreturn SMALLDATETIME, @estcost SMALLMONEY              -- worked out later
    DECLARE @msg VARCHAR(400)                                               -- for CATCH message

    ------------------------------------------------------
    -- [3] INPUT VALIDATION (return -1)
    --     cheap checks on the values passed in,
    --     no table lookups needed yet
    ------------------------------------------------------
    -- [3a] nothing can be empty
    IF @memberid IS NULL OR @catid IS NULL OR @stationid IS NULL
       OR @startdate IS NULL OR @duration IS NULL
    BEGIN
        RAISERROR('All parameters must be provided.', 16, 1)
        RETURN -1
    END

    -- [3b] must rent for at least 1 day
    IF @duration < 1
    BEGIN
        RAISERROR('Duration must be at least 1 day.', 16, 1)
        RETURN -1
    END

    -- [3c] can't book in the past
    IF @startdate < GETDATE()
    BEGIN
        RAISERROR('Start date and time cannot be in the past.', 16, 1)
        RETURN -1
    END

    -- [3d] earliest pickup 7am, latest 7pm (case study rule)
    IF CAST(@startdate AS TIME) < '07:00' OR CAST(@startdate AS TIME) > '19:00'
    BEGIN
        RAISERROR('Pickup time must be between 7:00am and 7:00pm.', 16, 1)
        RETURN -1
    END

    ------------------------------------------------------
    -- [4] CHECK RECORDS EXIST (return -2)
    --     also grabs the info needed for step [5]
    ------------------------------------------------------
    -- [4a] member exists (status stays NULL if no row found)
    SELECT @status = mem_status, @dob = mem_dob, @memlicence = mem_licence_class
    FROM Member WHERE mem_id = @memberid

    IF @status IS NULL
    BEGIN
        RAISERROR('Member %s does not exist.', 16, 1, @memberid)
        RETURN -2
    END

    -- [4b] category exists + get its licence class and daily rate
    SELECT @catlicence = RTRIM(cat_licence_class), @dailyrate = cat_rental_rate  -- RTRIM: CHAR(2) pads "2" to "2 "
    FROM BikeCategory WHERE cat_id = @catid

    IF @catlicence IS NULL
    BEGIN
        RAISERROR('Bike category %s does not exist.', 16, 1, @catid)
        RETURN -2
    END

    -- [4c] station exists
    IF NOT EXISTS (SELECT 1 FROM BikeStation WHERE stat_id = @stationid)
    BEGIN
        RAISERROR('Station %s does not exist.', 16, 1, @stationid)
        RETURN -2
    END

    ------------------------------------------------------
    -- [5] BUSINESS RULES (return -3)
    --     the rules from the case study
    ------------------------------------------------------
    -- [5a] only Active members (not Pending / Discontinued)
    IF @status <> 'Active'
    BEGIN
        RAISERROR('Member %s is %s. Only Active members can reserve a motorbike.', 16, 1, @memberid, @status)
        RETURN -3
    END

    -- [5b] age must be 22 to 65 (inclusive) on the start date
    --      born on/before (start - 22 yrs) AND after (start - 66 yrs)
    IF NOT (@dob <= DATEADD(YEAR, -22, @startdate) AND @dob > DATEADD(YEAR, -66, @startdate))
    BEGIN
        RAISERROR('Member must be between 22 and 65 years old to rent.', 16, 1)
        RETURN -3
    END

    -- [5c] licence check: turn classes into numbers (2B=1, 2A=2, 2=3)
    --      member's number must be >= category's number,
    --      so a higher class can ride a lower category
    IF (CASE @memlicence WHEN '2B' THEN 1 WHEN '2A' THEN 2 WHEN '2' THEN 3 ELSE 0 END)
     < (CASE @catlicence WHEN '2B' THEN 1 WHEN '2A' THEN 2 WHEN '2' THEN 3 ELSE 99 END)
    BEGIN
        RAISERROR('Licence class %s is not qualified for category %s (needs class %s).', 16, 1, @memlicence, @catid, @catlicence)
        RETURN -3
    END

    ------------------------------------------------------
    -- [6] DUE TIME + ESTIMATED COST
    --     due = 7pm on the last day
    --     e.g. start 5 Jan 8am, 2 days -> due 6 Jan 7pm
    --     estimate = days x daily rate (final cost is
    --     worked out by uspReturnBike when returned)
    ------------------------------------------------------
    SET @expectedreturn = DATEADD(HOUR, 19,
                            CAST(CAST(DATEADD(DAY, @duration - 1, @startdate) AS DATE) AS SMALLDATETIME))
    SET @estcost = @duration * @dailyrate

    ------------------------------------------------------
    -- [7] PICK A FREE BIKE + INSERT (one transaction)
    --     find + insert happen together so 2 people
    --     can't grab the same bike at the same time
    ------------------------------------------------------
    BEGIN TRY
        BEGIN TRANSACTION

        -- [7a] first bike that matches category + station, is Available,
        --      and has no rental overlapping our period.
        --      overlap = other starts before we end AND other ends after we start
        --      UPDLOCK, HOLDLOCK = lock the rows we read until COMMIT
        SELECT TOP 1 @bikeid = b.bike_id
        FROM Motorbike b WITH (UPDLOCK, HOLDLOCK)
        WHERE b.bike_category = @catid
          AND b.bike_station  = @stationid
          AND b.bike_status   = 'Available'
          AND NOT EXISTS (SELECT 1 FROM BikeRental r
                          WHERE r.rent_bikeid = b.bike_id
                            AND r.rent_start_date  < @expectedreturn
                            AND r.rent_return_date > @startdate)
        ORDER BY b.bike_id

        -- [7b] found one -> insert the reservation
        IF @bikeid IS NOT NULL
        BEGIN
            -- return date, extra km and total cost are NOT NULL, so use placeholders
            -- (expected return, 0 km, estimated cost) until the bike is returned
            INSERT INTO BikeRental
                (rent_start_date, rent_duration, rent_return_date, rent_extra_km,
                 rent_total_cost, rent_memberid, rent_bikeid)
            VALUES
                (@startdate, @duration, @expectedreturn, 0, @estcost, @memberid, @bikeid)

            -- [7c] rent_id is IDENTITY (auto number), SCOPE_IDENTITY() gets the one just made
            SET @rentid = SCOPE_IDENTITY()
        END

        COMMIT TRANSACTION
    END TRY
    ------------------------------------------------------
    -- [8] ERROR HANDLING (return -99)
    --     any unexpected error in [7] jumps here:
    --     undo the transaction, clear outputs, show why
    ------------------------------------------------------
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
        SET @rentid = NULL
        SET @bikeid = NULL
        SET @msg = ERROR_MESSAGE()
        RAISERROR('Reservation failed: %s', 16, 1, @msg)
        RETURN -99
    END CATCH

    ------------------------------------------------------
    -- [9] RESULT
    ------------------------------------------------------
    -- [9a] no free bike for that category / station / period
    IF @bikeid IS NULL
    BEGIN
        RAISERROR('No available bike for that category, station and period.', 16, 1)
        RETURN -3
    END

    -- [9b] success
    PRINT 'Reservation successful. Rent ID: ' + CAST(@rentid AS VARCHAR(10)) + ', Bike: ' + @bikeid
    RETURN 0
END
GO

/**=====================================================**/
/**  TEST SCRIPT: uspReserveBike                         **/
/**  (run one block at a time for the demo)              **/
/**  Uncomment to use. Tests change data, so do not      **/
/**  leave them active in the final team script.         **/
/**  Run E. CLEANUP after so the tests can be run again. **/
/**=====================================================**/
/*
-- A. SUCCESS (expect 0)
DECLARE @rid INT, @bid CHAR(5), @rc INT
-- A1 valid: M00003 (licence 2) books C3 at S01 for 2 days, gets B0004
EXEC @rc = uspReserveBike 'M00003', 'C3', 'S01', '2027/01/05 08:00', 2, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode, @rid AS RentID, @bid AS BikeID
SELECT * FROM BikeRental WHERE rent_id = @rid   -- placeholders: return = due 7pm, 0 km, estimated cost
-- A2 higher licence (2) can book lower category C1, gets B0001
EXEC @rc = uspReserveBike 'M00003', 'C1', 'S06', '2027/01/05 09:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode, @rid AS RentID, @bid AS BikeID
-- A3 same bike as A1, starting the day after it is due back (no overlap, so allowed)
EXEC @rc = uspReserveBike 'M00006', 'C3', 'S01', '2027/01/07 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode, @rid AS RentID, @bid AS BikeID

-- B. INVALID INPUT (expect -1)
-- B1 missing member id
EXEC @rc = uspReserveBike NULL, 'C3', 'S01', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- B2 duration 0 days
EXEC @rc = uspReserveBike 'M00003', 'C3', 'S01', '2027/01/05 08:00', 0, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- B3 start date in the past
EXEC @rc = uspReserveBike 'M00003', 'C3', 'S01', '2025/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- B4 pickup at 6am (too early)
EXEC @rc = uspReserveBike 'M00003', 'C3', 'S01', '2027/01/05 06:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- B5 pickup at 7:30pm (too late)
EXEC @rc = uspReserveBike 'M00003', 'C3', 'S01', '2027/01/05 19:30', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode

-- C. NOT FOUND (expect -2)
-- C1 member does not exist
EXEC @rc = uspReserveBike 'M99999', 'C3', 'S01', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- C2 category does not exist
EXEC @rc = uspReserveBike 'M00003', 'C9', 'S01', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- C3 station does not exist
EXEC @rc = uspReserveBike 'M00003', 'C3', 'S99', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode

-- D. BUSINESS RULES (expect -3)
-- D1 Pending member
EXEC @rc = uspReserveBike 'M00001', 'C1', 'S06', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- D2 under 22 / D3 over 65 (2 test members, removed in E. CLEANUP)
INSERT INTO Member VALUES ('M90001', 'S9000001A', 'Young Tester', '2006/01/01', 'Test address', '90000001', 'young@test.com', '2', GETDATE(), 'Active', GETDATE())
INSERT INTO Member VALUES ('M90002', 'S9000002B', 'Old Tester', '1950/01/01', 'Test address', '90000002', 'old@test.com', '2', GETDATE(), 'Active', GETDATE())
EXEC @rc = uspReserveBike 'M90001', 'C1', 'S06', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
EXEC @rc = uspReserveBike 'M90002', 'C1', 'S06', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- D4 licence 2B booking C3 (needs class 2)
EXEC @rc = uspReserveBike 'M00002', 'C3', 'S01', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- D5 double booking: only 1 C3 bike at S01 and A1 already has it (run A1 first)
EXEC @rc = uspReserveBike 'M00006', 'C3', 'S01', '2027/01/06 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- D6 no C3 bike at S02 at all
EXEC @rc = uspReserveBike 'M00003', 'C3', 'S02', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode
-- D7 only C2 bike at S02 (B0006) is Not Available
EXEC @rc = uspReserveBike 'M00003', 'C2', 'S02', '2027/01/05 08:00', 1, @rid OUTPUT, @bid OUTPUT
SELECT @rc AS ReturnCode

-- E. CLEANUP (removes the bookings from A and the test members from D)
DELETE FROM BikeRental WHERE rent_start_date >= '2027/01/05' AND rent_start_date < '2027/01/08'
DELETE FROM Member WHERE mem_id IN ('M90001', 'M90002')
*/
GO

/**=================================================**/
/** RETURN                                          **/
/** Student: S10275534H        - Lennox low         **/
/** Stored Procedure: uspReturnBike                 **/
/**=================================================**/
IF EXISTS (SELECT * FROM SYSOBJECTS WHERE NAME='uspReturnBike' AND TYPE='P')
DROP PROCEDURE uspReturnBike
GO

CREATE PROCEDURE uspReturnBike
    @rentid      INT,
    @returndate  SMALLDATETIME,
    @totalkm     INT,
    @totalcost   SMALLMONEY OUTPUT
AS
BEGIN
    SET NOCOUNT ON
    SET @totalcost = NULL

    DECLARE @startdate SMALLDATETIME, @duration TINYINT
    DECLARE @currentreturn SMALLDATETIME, @currentextra TINYINT
    DECLARE @dailyrate SMALLMONEY, @distrate SMALLMONEY, @penaltyrate SMALLMONEY
    DECLARE @duedate SMALLDATETIME, @extrakm INT, @latehours INT

    -- 1. Input checks
    IF @rentid IS NULL OR @returndate IS NULL OR @totalkm IS NULL
    BEGIN
        PRINT 'Error: Rent ID, return date and kilometres driven must all be provided.'
        RETURN -1
    END

    IF @totalkm < 0
    BEGIN
        PRINT 'Error: Kilometres driven cannot be negative.'
        RETURN -1
    END

    -- 2. Find the rental and the rates for the bike category
    SELECT @startdate     = r.rent_start_date,
           @duration      = r.rent_duration,
           @currentreturn = r.rent_return_date,
           @currentextra  = r.rent_extra_km,
           @dailyrate     = c.cat_rental_rate,
           @distrate      = c.cat_distance_rate,
           @penaltyrate   = c.cat_late_penalty_rate
    FROM BikeRental r
         INNER JOIN Motorbike b ON r.rent_bikeid = b.bike_id
         INNER JOIN BikeCategory c ON b.bike_category = c.cat_id
    WHERE r.rent_id = @rentid

    IF @startdate IS NULL
    BEGIN
        PRINT 'Error: Rental ' + CAST(@rentid AS VARCHAR(10)) + ' does not exist.'
        RETURN -2
    END

    -- Due time is 7pm on the last day of the booking
    SET @duedate = DATEADD(HOUR, 19,
                     CAST(CAST(DATEADD(DAY, @duration - 1, @startdate) AS DATE) AS SMALLDATETIME))

    -- 3. Business rules
    IF @currentreturn <> @duedate OR @currentextra <> 0
    BEGIN
        PRINT 'Error: Rental ' + CAST(@rentid AS VARCHAR(10)) + ' has already been returned.'
        RETURN -3
    END

    IF @returndate < @startdate
    BEGIN
        PRINT 'Error: Return date and time cannot be before the rental start.'
        RETURN -3
    END

    IF CAST(@returndate AS TIME) < '07:00'
    BEGIN
        PRINT 'Error: Return time cannot be before 7:00am.'
        RETURN -3
    END

    -- 4. Extra distance (20km free for each day booked)
    SET @extrakm = @totalkm - (20 * @duration)
    IF @extrakm < 0 SET @extrakm = 0

    IF @extrakm > 255
    BEGIN
        PRINT 'Error: Extra distance of ' + CAST(@extrakm AS VARCHAR(10))
            + 'km is too high to record (maximum 255km).'
        RETURN -3
    END

    -- 5. Late hours (part of an hour counts as a full hour)
    SET @latehours = 0
    IF @returndate > @duedate
        SET @latehours = CEILING(DATEDIFF(MINUTE, @duedate, @returndate) / 60.0)

    -- 6. Update the rental
    BEGIN TRY
        BEGIN TRANSACTION

        SET @totalcost = (@duration * @dailyrate)
                       + (@extrakm * @distrate)
                       + (@latehours * @penaltyrate)

        UPDATE BikeRental
        SET rent_return_date = @returndate,
            rent_extra_km    = @extrakm,
            rent_total_cost  = @totalcost
        WHERE rent_id = @rentid
          AND rent_return_date = @currentreturn
          AND rent_extra_km = @currentextra

        IF @@ROWCOUNT = 0
        BEGIN
            ROLLBACK TRANSACTION
            SET @totalcost = NULL
            PRINT 'Error: Rental was changed by someone else. Please try again.'
            RETURN -3
        END

        COMMIT TRANSACTION
        PRINT 'Return recorded. Rent ID: ' + CAST(@rentid AS VARCHAR(10))
            + ', Extra km: ' + CAST(@extrakm AS VARCHAR(10))
            + ', Late hours: ' + CAST(@latehours AS VARCHAR(10))
            + ', Total cost: $' + CAST(@totalcost AS VARCHAR(20))
        RETURN 0
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
        SET @totalcost = NULL
        PRINT 'Error: ' + ERROR_MESSAGE()
        RETURN -99
    END CATCH
END
GO

/** Test cases for uspReturnBike **/
/*
DECLARE @rid INT, @bid CHAR(5), @rc INT, @cost SMALLMONEY

-- reserve 2 days, return on time with 30km (no extra km, no late fee)
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/02/01 08:00',2,@rid OUTPUT,@bid OUTPUT
EXEC @rc = uspReturnBike @rid, '2027/02/02 18:00', 30, @cost OUTPUT
SELECT @rc AS ReturnCode, @cost AS TotalCost
SELECT * FROM BikeRental WHERE rent_id = @rid

-- returning the same rental again (expect -3)
EXEC @rc = uspReturnBike @rid, '2027/02/02 18:00', 30, @cost OUTPUT
SELECT @rc AS ReturnCode

-- reserve 2 days, return 1.5 hours late with 100km (60 extra km, 2 late hours)
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/03/01 08:00',2,@rid OUTPUT,@bid OUTPUT
EXEC @rc = uspReturnBike @rid, '2027/03/02 20:30', 100, @cost OUTPUT
SELECT @rc AS ReturnCode, @cost AS TotalCost
SELECT * FROM BikeRental WHERE rent_id = @rid

-- rental does not exist (expect -2)
EXEC @rc = uspReturnBike 99999, '2027/03/02 18:00', 30, @cost OUTPUT
SELECT @rc AS ReturnCode

-- negative km (expect -1)
EXEC @rc = uspReturnBike @rid, '2027/03/02 18:00', -5, @cost OUTPUT
SELECT @rc AS ReturnCode

-- return before the start date (expect -3)
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/04/01 08:00',1,@rid OUTPUT,@bid OUTPUT
EXEC @rc = uspReturnBike @rid, '2027/03/31 18:00', 10, @cost OUTPUT
SELECT @rc AS ReturnCode
*/
GO


/**=================================================**/
/** TEAM: VIEWS AND TRIGGERS                        **/
/** S10268696E - Aniq Hariss Bin Srajudeen          **/
/** S10273523H - Ng Kai Jie Keith                   **/
/** S10275534H - Lennox Low                         **/
/**=================================================**/

/**-------------------------------------------------**/
/** VIEW 1: vwAvailableBikes                        **/
/** What members see when picking a bike to book:   **/
/** only Available bikes, with the category rates,  **/
/** licence needed and the station/zone. Plate      **/
/** number is left out (members don't need it).     **/
/**-------------------------------------------------**/
IF OBJECT_ID('dbo.vwAvailableBikes', 'V') IS NOT NULL
    DROP VIEW dbo.vwAvailableBikes
GO

CREATE VIEW dbo.vwAvailableBikes
AS
SELECT b.bike_id, b.bike_brand, b.bike_model, b.bike_engine_cc,
       c.cat_id, c.cat_engine_cc, c.cat_licence_class,
       c.cat_rental_rate, c.cat_distance_rate, c.cat_late_penalty_rate,
       s.stat_id, s.stat_address, s.stat_zone
FROM Motorbike b
     INNER JOIN BikeCategory c ON b.bike_category = c.cat_id
     INNER JOIN BikeStation  s ON b.bike_station  = s.stat_id
WHERE b.bike_status = 'Available'
GO

/**-------------------------------------------------**/
/** VIEW 2: vwMemberDirectory                       **/
/** Security view for front-desk staff: shows       **/
/** contact + status but hides NRIC, date of birth  **/
/** and home address. Staff get SELECT on this view **/
/** instead of the Member table.                    **/
/**-------------------------------------------------**/
IF OBJECT_ID('dbo.vwMemberDirectory', 'V') IS NOT NULL
    DROP VIEW dbo.vwMemberDirectory
GO

CREATE VIEW dbo.vwMemberDirectory
AS
SELECT mem_id, mem_name, mem_contact, mem_email, mem_licence_class,
       mem_join_date, mem_status, mem_status_effective_date
FROM Member
GO

/**-------------------------------------------------**/
/** VIEW 3: vwRentalSummary                         **/
/** One row per rental with member, bike, category  **/
/** and station names joined in, plus the due time  **/
/** (7pm on the last day). For reservations not yet **/
/** returned, return date / extra km / cost are the **/
/** placeholders set by uspReserveBike.             **/
/**-------------------------------------------------**/
IF OBJECT_ID('dbo.vwRentalSummary', 'V') IS NOT NULL
    DROP VIEW dbo.vwRentalSummary
GO

CREATE VIEW dbo.vwRentalSummary
AS
SELECT r.rent_id,
       m.mem_id, m.mem_name,
       b.bike_id, b.bike_brand, b.bike_model,
       c.cat_id, s.stat_id, s.stat_address,
       r.rent_start_date, r.rent_duration,
       DATEADD(HOUR, 19, CAST(CAST(DATEADD(DAY, r.rent_duration - 1, r.rent_start_date) AS DATE) AS SMALLDATETIME)) AS rent_due_date,
       r.rent_return_date, r.rent_extra_km, r.rent_total_cost
FROM BikeRental r
     INNER JOIN Member       m ON r.rent_memberid = m.mem_id
     INNER JOIN Motorbike    b ON r.rent_bikeid   = b.bike_id
     INNER JOIN BikeCategory c ON b.bike_category = c.cat_id
     INNER JOIN BikeStation  s ON b.bike_station  = s.stat_id
GO

/**-------------------------------------------------**/
/** TRIGGER 1: trgBikeRental_CheckInsert            **/
/** AFTER INSERT on BikeRental. Safety net so the   **/
/** rental rules still hold even if someone skips   **/
/** uspReserveBike and INSERTs directly. If any new **/
/** row breaks a rule, the whole insert is rolled   **/
/** back. Works for multi-row inserts (uses EXISTS  **/
/** on the inserted table).                         **/
/**-------------------------------------------------**/
IF OBJECT_ID('dbo.trgBikeRental_CheckInsert', 'TR') IS NOT NULL
    DROP TRIGGER dbo.trgBikeRental_CheckInsert
GO

CREATE TRIGGER dbo.trgBikeRental_CheckInsert
ON BikeRental
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON

    -- duration must be at least 1 day
    IF EXISTS (SELECT 1 FROM inserted WHERE rent_duration < 1)
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Rental duration must be at least 1 day.', 16, 1)
        RETURN
    END

    -- pickup between 7am and 7pm
    IF EXISTS (SELECT 1 FROM inserted
               WHERE CAST(rent_start_date AS TIME) < '07:00'
                  OR CAST(rent_start_date AS TIME) > '19:00')
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Pickup time must be between 7:00am and 7:00pm.', 16, 1)
        RETURN
    END

    -- member must be Active
    IF EXISTS (SELECT 1 FROM inserted i
                    INNER JOIN Member m ON i.rent_memberid = m.mem_id
               WHERE m.mem_status <> 'Active')
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Only Active members can rent a motorbike.', 16, 1)
        RETURN
    END

    -- member must be 22 to 65 on the start date
    IF EXISTS (SELECT 1 FROM inserted i
                    INNER JOIN Member m ON i.rent_memberid = m.mem_id
               WHERE NOT (m.mem_dob <= DATEADD(YEAR, -22, i.rent_start_date)
                      AND m.mem_dob >  DATEADD(YEAR, -66, i.rent_start_date)))
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Member must be between 22 and 65 years old to rent.', 16, 1)
        RETURN
    END

    -- licence must cover the bike category (2 > 2A > 2B)
    IF EXISTS (SELECT 1 FROM inserted i
                    INNER JOIN Member m       ON i.rent_memberid = m.mem_id
                    INNER JOIN Motorbike b    ON i.rent_bikeid   = b.bike_id
                    INNER JOIN BikeCategory c ON b.bike_category = c.cat_id
               WHERE (CASE m.mem_licence_class WHEN '2B' THEN 1 WHEN '2A' THEN 2 WHEN '2' THEN 3 ELSE 0 END)
                   < (CASE c.cat_licence_class WHEN '2B' THEN 1 WHEN '2A' THEN 2 WHEN '2' THEN 3 ELSE 99 END))
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Member licence class is not qualified for this motorbike category.', 16, 1)
        RETURN
    END

    -- bike must be Available
    IF EXISTS (SELECT 1 FROM inserted i
                    INNER JOIN Motorbike b ON i.rent_bikeid = b.bike_id
               WHERE b.bike_status <> 'Available')
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Motorbike is not available for rent.', 16, 1)
        RETURN
    END

    -- no double booking: new rental must not overlap another rental of the same bike
    -- (AFTER trigger, so the new row is already in BikeRental, hence rent_id <> i.rent_id)
    IF EXISTS (SELECT 1 FROM inserted i
                    INNER JOIN BikeRental r ON r.rent_bikeid = i.rent_bikeid
                                           AND r.rent_id    <> i.rent_id
               WHERE r.rent_start_date  < i.rent_return_date
                 AND r.rent_return_date > i.rent_start_date)
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Motorbike is already booked for an overlapping period.', 16, 1)
        RETURN
    END
END
GO

/**-------------------------------------------------**/
/** TRIGGER 2: trgMotorbike_ProtectBookings         **/
/** AFTER UPDATE on Motorbike. A bike with upcoming **/
/** reservations (start date in the future) cannot  **/
/** be set to 'Not Available' or moved to another   **/
/** station/category, otherwise the member turns up **/
/** and the bike isn't there. Also makes sure       **/
/** bike_status only holds the 2 allowed values.    **/
/**-------------------------------------------------**/
IF OBJECT_ID('dbo.trgMotorbike_ProtectBookings', 'TR') IS NOT NULL
    DROP TRIGGER dbo.trgMotorbike_ProtectBookings
GO

CREATE TRIGGER dbo.trgMotorbike_ProtectBookings
ON Motorbike
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON

    IF EXISTS (SELECT 1 FROM inserted
               WHERE bike_status NOT IN ('Available', 'Not Available'))
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Motorbike status must be ''Available'' or ''Not Available''.', 16, 1)
        RETURN
    END

    -- only UPDATEs have rows in deleted (the old values)
    IF EXISTS (SELECT 1 FROM inserted i
                    INNER JOIN deleted d ON i.bike_id = d.bike_id
               WHERE (   (i.bike_status = 'Not Available' AND d.bike_status = 'Available')
                      OR i.bike_station  <> d.bike_station
                      OR i.bike_category <> d.bike_category)
                 AND EXISTS (SELECT 1 FROM BikeRental r
                             WHERE r.rent_bikeid = i.bike_id
                               AND r.rent_start_date > GETDATE()))
    BEGIN
        ROLLBACK TRANSACTION
        RAISERROR('Motorbike has upcoming reservations. Cancel or reassign them before changing its status, station or category.', 16, 1)
        RETURN
    END
END
GO

/*
-- TEAM TEST CASES (run after the lecturer script + this file)

-- views
SELECT * FROM vwAvailableBikes WHERE stat_zone = 'East'
SELECT * FROM vwMemberDirectory WHERE mem_status = 'Active'
SELECT * FROM vwRentalSummary ORDER BY rent_start_date

-- trigger 1: direct INSERT by a Pending member (blocked)
INSERT INTO BikeRental VALUES ('2027/01/10 08:00',1,'2027/01/10 19:00',0,50,'M00001','B0001')
-- trigger 1: direct INSERT on a 'Not Available' bike (blocked)
INSERT INTO BikeRental VALUES ('2027/01/10 08:00',1,'2027/01/10 19:00',0,60,'M00005','B0006')
-- trigger 1: direct INSERT overlapping the sample rental of B0003 on 12-15 Dec (blocked)
INSERT INTO BikeRental VALUES ('2026/12/13 08:00',1,'2026/12/13 19:00',0,80,'M00003','B0003')

-- trigger 2: B0003 has a reservation on 12 Dec 2026, so this is blocked
UPDATE Motorbike SET bike_status = 'Not Available' WHERE bike_id = 'B0003'
-- trigger 2: bad status value (blocked)
UPDATE Motorbike SET bike_status = 'Broken' WHERE bike_id = 'B0008'
-- trigger 2: B0008 has no upcoming rentals, so this works (set it back after)
UPDATE Motorbike SET bike_status = 'Not Available' WHERE bike_id = 'B0008'
UPDATE Motorbike SET bike_status = 'Available' WHERE bike_id = 'B0008'
*/
GO
