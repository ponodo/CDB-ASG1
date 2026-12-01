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
/** Stored Procedure: uspReserveBike                **/
/**=================================================**/
IF EXISTS (SELECT * FROM SYSOBJECTS WHERE NAME='uspReserveBike' AND TYPE='P')
DROP PROCEDURE uspReserveBike
GO

CREATE PROCEDURE uspReserveBike
    @memberid   CHAR(6),
    @catid      CHAR(2),
    @stationid  CHAR(3),
    @startdate  SMALLDATETIME,
    @duration   TINYINT,
    @rentid     INT OUTPUT,     -- new rent_id if successful
    @bikeid     CHAR(5) OUTPUT  -- bike assigned if successful
AS
BEGIN
    SET NOCOUNT ON
    SET @rentid = NULL
    SET @bikeid = NULL

    DECLARE @status VARCHAR(15), @dob SMALLDATETIME, @memlicence VARCHAR(2)
    DECLARE @catlicence CHAR(2), @dailyrate SMALLMONEY
    DECLARE @expectedreturn SMALLDATETIME, @estcost SMALLMONEY

    -- 1. Null / basic input checks
    IF @memberid IS NULL OR @catid IS NULL OR @stationid IS NULL
       OR @startdate IS NULL OR @duration IS NULL
    BEGIN
        PRINT 'Error: All parameters must be provided.'
        RETURN -1
    END

    IF @duration < 1
    BEGIN
        PRINT 'Error: Duration must be at least 1 day.'
        RETURN -2
    END

    -- 2. Member checks
    SELECT @status = mem_status, @dob = mem_dob, @memlicence = mem_licence_class
    FROM Member WHERE mem_id = @memberid

    IF @status IS NULL
    BEGIN
        PRINT 'Error: Member ' + @memberid + ' does not exist.'
        RETURN -3
    END

    IF @status <> 'Active'
    BEGIN
        PRINT 'Error: Member status is ' + @status + '. Only Active members can reserve.'
        RETURN -4
    END

    -- age must be 22 to 65 (inclusive) on the start date
    IF NOT (@dob <= DATEADD(YEAR, -22, @startdate) AND @dob > DATEADD(YEAR, -66, @startdate))
    BEGIN
        PRINT 'Error: Member must be between 22 and 65 years old to rent.'
        RETURN -5
    END

    -- 3. Category and station checks
    SELECT @catlicence = cat_licence_class, @dailyrate = cat_rental_rate
    FROM BikeCategory WHERE cat_id = @catid

    IF @catlicence IS NULL
    BEGIN
        PRINT 'Error: Bike category ' + @catid + ' does not exist.'
        RETURN -6
    END

    IF NOT EXISTS (SELECT 1 FROM BikeStation WHERE stat_id = @stationid)
    BEGIN
        PRINT 'Error: Station ' + @stationid + ' does not exist.'
        RETURN -7
    END

    -- 4. Licence check (class 2 > 2A > 2B, higher class can ride lower categories)
    IF (CASE @memlicence WHEN '2B' THEN 1 WHEN '2A' THEN 2 WHEN '2' THEN 3 ELSE 0 END)
     < (CASE @catlicence WHEN '2B' THEN 1 WHEN '2A' THEN 2 WHEN '2' THEN 3 ELSE 99 END)
    BEGIN
        PRINT 'Error: Member licence class ' + @memlicence
            + ' is not qualified for category ' + @catid + ' (needs ' + @catlicence + ').'
        RETURN -8
    END

    -- 5. Date / time checks
    IF @startdate < GETDATE()
    BEGIN
        PRINT 'Error: Start date and time cannot be in the past.'
        RETURN -9
    END

    IF CAST(@startdate AS TIME) < '07:00' OR CAST(@startdate AS TIME) > '19:00'
    BEGIN
        PRINT 'Error: Pickup time must be between 7:00am and 7:00pm.'
        RETURN -10
    END

    -- expected return = 7pm on the last day of the booking
    SET @expectedreturn = DATEADD(HOUR, 19,
                            CAST(CAST(DATEADD(DAY, @duration - 1, @startdate) AS DATE) AS SMALLDATETIME))
    SET @estcost = @duration * @dailyrate

    -- 6. Find an available bike and insert (in a transaction to avoid double booking)
    BEGIN TRY
        BEGIN TRANSACTION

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

        IF @bikeid IS NULL
        BEGIN
            ROLLBACK TRANSACTION
            PRINT 'Error: No available bike for that category, station and period.'
            RETURN -11
        END

        -- return date, extra km and total cost are NOT NULL, so use placeholders
        -- (expected return, 0 km, estimated cost) until the bike is returned
        INSERT INTO BikeRental
            (rent_start_date, rent_duration, rent_return_date, rent_extra_km,
             rent_total_cost, rent_memberid, rent_bikeid)
        VALUES
            (@startdate, @duration, @expectedreturn, 0, @estcost, @memberid, @bikeid)

        SET @rentid = SCOPE_IDENTITY()

        COMMIT TRANSACTION
        PRINT 'Reservation successful. Rent ID: ' + CAST(@rentid AS VARCHAR(10))
            + ', Bike: ' + @bikeid
        RETURN 0
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
        PRINT 'Error: ' + ERROR_MESSAGE()
        RETURN -99
    END CATCH
END
GO

/** Test cases (use future dates) **/
DECLARE @rid INT, @bid CHAR(5), @rc INT

-- success: M00003 (licence 2) books C3 at S01 (Ang Mo Kio)
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/01/05 08:00',2,@rid OUTPUT,@bid OUTPUT
SELECT @rc AS ReturnCode, @rid AS RentID, @bid AS BikeID

-- fail: Pending member
EXEC @rc = uspReserveBike 'M00001','C1','S06','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
-- fail: licence 2B on category C3
EXEC @rc = uspReserveBike 'M00002','C3','S01','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
-- fail: pickup before 7am
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/01/05 06:00',1,@rid OUTPUT,@bid OUTPUT
-- fail: double booking (same bike, overlapping dates, only 1 C3 bike at S01)
EXEC @rc = uspReserveBike 'M00006','C3','S01','2027/01/06 08:00',1,@rid OUTPUT,@bid OUTPUT
-- fail: no bike at station for that category
EXEC @rc = uspReserveBike 'M00003','C3','S02','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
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
GO
