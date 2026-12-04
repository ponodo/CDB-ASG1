/**=================================================**/
/** TEST SCRIPT: uspReserveBike                     **/
/** Student: S10273523H - Ng Kai Jie Keith          **/
/**                                                 **/
/** How to run:                                     **/
/**   1. run lecturer's CDB26Asg1Script.sql         **/
/**   2. run schema.sql                             **/
/**   3. run this whole file (F5)                   **/
/**                                                 **/
/** Everything runs inside one transaction that is  **/
/** ROLLED BACK at the end, so the DB goes back to  **/
/** normal and you can run this again and again     **/
/** (good for the demo). Red "Msg 50000" lines in   **/
/** Messages are the expected error messages.       **/
/** Check the Results tab for the PASS/FAIL table.  **/
/**=================================================**/
USE MBikeRental
GO
SET NOCOUNT ON

-- results table, filled after each test
IF OBJECT_ID('tempdb..#Results') IS NOT NULL DROP TABLE #Results
CREATE TABLE #Results (
    test_no     INT,
    test_case   VARCHAR(80),
    expected    INT,
    actual      INT,
    rent_id     INT,
    bike_id     CHAR(5),
    result      AS (CASE WHEN expected = actual THEN 'PASS' ELSE 'FAIL' END)
)

BEGIN TRANSACTION   -- undone at the bottom

DECLARE @rid INT, @bid CHAR(5), @rc INT
DECLARE @young DATE = DATEADD(YEAR, -20, GETDATE())   -- 20 years old now

-- 2 extra test members for the age rule (removed by the rollback)
INSERT INTO Member VALUES ('M90001','S9000001A','Young Tester',@young,'Test address','90000001','young@test.com','2',GETDATE(),'Active',GETDATE())
INSERT INTO Member VALUES ('M90002','S9000002B','Old Tester','1950/01/01','Test address','90000002','old@test.com','2',GETDATE(),'Active',GETDATE())

/*------------------------------------------------*/
/* A. SUCCESS CASES (expect 0)                     */
/*------------------------------------------------*/
PRINT '--- 1. M00003 (licence 2) books C3 at S01, 2 days'
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/01/05 08:00',2,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (1,'Valid booking C3 @ S01, 2 days',0,@rc,@rid,@bid)

PRINT '--- 2. M00003 (licence 2) books lower category C1 at S06'
EXEC @rc = uspReserveBike 'M00003','C1','S06','2027/01/05 09:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (2,'Higher licence can ride lower category',0,@rc,@rid,@bid)

PRINT '--- 3. Same bike as test 1, starting the day after it is due back'
EXEC @rc = uspReserveBike 'M00006','C3','S01','2027/01/07 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (3,'Back-to-back booking (no overlap) is allowed',0,@rc,@rid,@bid)

/*------------------------------------------------*/
/* B. INVALID INPUT (expect -1)                    */
/*------------------------------------------------*/
PRINT '--- 4. Missing member id'
EXEC @rc = uspReserveBike NULL,'C3','S01','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (4,'NULL parameter',-1,@rc,@rid,@bid)

PRINT '--- 5. Duration 0 days'
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/01/05 08:00',0,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (5,'Duration 0',-1,@rc,@rid,@bid)

PRINT '--- 6. Start date in the past'
EXEC @rc = uspReserveBike 'M00003','C3','S01','2025/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (6,'Start date in the past',-1,@rc,@rid,@bid)

PRINT '--- 7. Pickup at 6am (too early)'
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/01/05 06:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (7,'Pickup before 7am',-1,@rc,@rid,@bid)

PRINT '--- 8. Pickup at 7:30pm (too late)'
EXEC @rc = uspReserveBike 'M00003','C3','S01','2027/01/05 19:30',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (8,'Pickup after 7pm',-1,@rc,@rid,@bid)

/*------------------------------------------------*/
/* C. NOT FOUND (expect -2)                        */
/*------------------------------------------------*/
PRINT '--- 9. Member does not exist'
EXEC @rc = uspReserveBike 'M99999','C3','S01','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (9,'Member not found',-2,@rc,@rid,@bid)

PRINT '--- 10. Category does not exist'
EXEC @rc = uspReserveBike 'M00003','C9','S01','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (10,'Category not found',-2,@rc,@rid,@bid)

PRINT '--- 11. Station does not exist'
EXEC @rc = uspReserveBike 'M00003','C3','S99','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (11,'Station not found',-2,@rc,@rid,@bid)

/*------------------------------------------------*/
/* D. BUSINESS RULES (expect -3)                   */
/*------------------------------------------------*/
PRINT '--- 12. Pending member'
EXEC @rc = uspReserveBike 'M00001','C1','S06','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (12,'Pending member cannot rent',-3,@rc,@rid,@bid)

PRINT '--- 13. Member under 22'
EXEC @rc = uspReserveBike 'M90001','C1','S06','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (13,'Member under 22',-3,@rc,@rid,@bid)

PRINT '--- 14. Member over 65'
EXEC @rc = uspReserveBike 'M90002','C1','S06','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (14,'Member over 65',-3,@rc,@rid,@bid)

PRINT '--- 15. Licence 2B trying to book C3 (needs class 2)'
EXEC @rc = uspReserveBike 'M00002','C3','S01','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (15,'Licence too low for category',-3,@rc,@rid,@bid)

PRINT '--- 16. Double booking: only 1 C3 bike at S01 and test 1 has it'
EXEC @rc = uspReserveBike 'M00006','C3','S01','2027/01/06 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (16,'Overlapping booking (bike taken)',-3,@rc,@rid,@bid)

PRINT '--- 17. No C3 bike at S02 at all'
EXEC @rc = uspReserveBike 'M00003','C3','S02','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (17,'No bike of that category at station',-3,@rc,@rid,@bid)

PRINT '--- 18. Only C2 bike at S02 (B0006) is Not Available'
EXEC @rc = uspReserveBike 'M00003','C2','S02','2027/01/05 08:00',1,@rid OUTPUT,@bid OUTPUT
INSERT #Results VALUES (18,'Bike marked Not Available is skipped',-3,@rc,@rid,@bid)

/*------------------------------------------------*/
/* RESULTS                                         */
/*------------------------------------------------*/
-- 1) pass/fail for every test
SELECT * FROM #Results ORDER BY test_no

-- 2) the rows the successful tests inserted (placeholders: return = due 7pm, 0 km, estimate)
SELECT r.* FROM BikeRental r
WHERE r.rent_id IN (SELECT rent_id FROM #Results WHERE rent_id IS NOT NULL)

-- 3) summary
SELECT SUM(CASE WHEN result = 'PASS' THEN 1 ELSE 0 END) AS passed,
       COUNT(*) AS total
FROM #Results

-- undo everything so the DB is back to normal
-- (comment this out if you want to keep the bookings)
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION
DROP TABLE #Results
GO
