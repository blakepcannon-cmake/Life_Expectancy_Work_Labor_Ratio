/*
Title: Period Rollover || Case Life Expectancy || Work To Labor Ratio
Author: Blake Cannon
Date: 02/09/2016 || revisions 2/22

Purpose: This script was used to analyze past case time to close to essentially create a life expectancy table and attach to open cases.

THen, it attached that expectancy to each open case to project remaining work to be done and compared that against current capacity levels.

This approach allowed the team to ahve more junior folks deidcated to case resolution and escalate to senior folks as necessary to ensure case exposure to junior folks for learning
while simultaneously freeing up senior resources. Additionally, the resulting number could inform the team when senior folks should begin to jump in as work was exceeding
capacity so we were at risk of SLAs and customer satisfaction scores slipping.
*/

-- exec procRefreshTablesFromSF 'case'

-- Local Variables
	-- Don't know if using these
	-- DECLARE @HoursPerCase FLOAT = 2.5;
	-- DECLARE @HoursPerFTE FLOAT = 6.4;

	-- Key to Period Roller
	DECLARE @periodIntervals DECIMAL(10,2) = 0.25;
	DECLARE @recordHigh Decimal(10,2) = 39.08;

	-- Dates
	DECLARE @EndDate DATE = GETDATE();
	DECLARE @StartDate DATE = DATEADD(year,-1,@endDate); --one year previous

	-- Minutes left between now and EOD
	DECLARE @minsLeft nvarchar(100) = DATEDIFF(mi,GETDATE(),CAST(convert(date,GETDATE()) as varchar(20)) + ' 17:00:00.000');
	DECLARE @minsPassed nvarchar(100) = DATEDIFF(mi,CAST(convert(date,GETDATE()) as varchar(20)) + ' 09:00:00.000',GETDATE());
	
	--Average Resolution Time
	--DECLARE @ResTime DECIMAL(10,2) = 120.0 --minutes

	--TC Utilization Rate
	DECLARE @UtilTC DECIMAL(10,2) = 0.8 --8 hours day; 80% utilization
	DECLARE @NConsultants INT = 5

	
	--Removing Potential TempTables
	IF OBJECT_ID('tempdb..#tempNames2') IS NOT NULL
		DROP TABLE #tempNames2
	ELSE
		print 'TODO'

	IF OBJECT_ID('tempdb..#records') IS NOT NULL
		DROP TABLE #records
	ELSE
		print 'TODO'

	
	--Filtering on Names
	SELECT name INTO #tempNames2 FROM dbo.[User]
	WHERE Name IN ('Blake Cannon'); -- redacted remaing names
	
	DECLARE @names3 TABLE(Names VARCHAR(25));
	INSERT INTO @names3
	VALUES ('Blake Cannon');


	--Record Type Filter
	SELECT name INTO #records FROM RecordType 
	WHERE Id IN ('123' --Email to case RecordType (redacted IDs)
									);

WITH
	PeriodRoller AS (
		SELECT @periodIntervals as IntervalPeriod
		UNION ALL
		SELECT CAST(IntervalPeriod+@periodIntervals as DECIMAL(10,2)) FROM PeriodRoller where IntervalPeriod<@recordHigh
		)
	,PeriodRN AS (
		SELECT 
			ROW_NUMBER() OVER (ORDER BY x.IntervalPeriod) as RowRN
			,CAST(x.IntervalPeriod-@periodIntervals as DECIMAL(10,2)) as PeriodMin
			,x.IntervalPeriod as PeriodMax
		FROM PeriodRoller x
		)
	,BaseData as (
		SELECT
			--au.Name as Name
			--,DATENAME(month,c.close_date__c) as CloseMonth
			c.CaseNumber
			,CASE
				WHEN us.name IS NULL THEN gp.name
				WHEN gp.name IS NULL THEN us.name
				ELSE 'Error' END as 'Owner'
			,CASE
				WHEN ct.[time] IS NULL THEN 0
				ELSE ct.[time]
				END as 'TimeLogged'
			,c.[Status]
			,ct.[Time] as LaborHours
			,c.Resolved_Date_Time__c
		FROM
			[Case] C
			INNER JOIN Account A ON C.AccountId=A.Id
			INNER JOIN RecordType RT ON C.RecordTypeId=RT.Id
			LEFT OUTER JOIN [user] us on us.Id=c.OwnerId
			LEFT OUTER JOIN [group] gp on gp.Id=c.OwnerId
			LEFT OUTER JOIN dbo.viewCaseTime ct on ct.CaseID=c.Id	
		WHERE
			1=1
			AND RT.Name IN (SELECT name from #records)
			AND (
				C.Close_Date__c BETWEEN @StartDate AND @EndDate
				OR c.Close_Date__c IS NULL
				)
			AND A.Name<>'Redacted'
			AND C.Priority IN ('Critical','Major','Minor','Low')
			AND C.Origin NOT IN ('Internal','Proactive')
			--AND C.Resolver_Role__c IN ('Technical Consultant','Help Desk Analyst')
			AND (
				us.Name IN (SELECT name from #tempNames2) --filtering for now
				OR
				gp.name LIKE '%Support%'
				)
			AND c.SLA_Defer__c='false'
			AND c.V1__V1Association__c='false'
		)
	, LifeExpTab as (
		SELECT 
			pn.RowRN,pn.PeriodMin,pn.PeriodMax,CAST(AVG(bd.LaborHours) as DECIMAL(10,2)) as AvgLife
		FROM BaseData BD
		INNER JOIN PeriodRN PN on bd.LaborHours >= pn.PeriodMin
			--Don't need the less than max. Want average of all cases over periodMin
			--on BD.LaborHours < pn.PeriodMax AND BD.LaborHours>PN.PeriodMin
		WHERE bd.[Status]='Closed'
		GROUP BY pn.RowRN,pn.PeriodMin,pn.PeriodMax
		)
	SELECT
		lt.AvgLife
		,bd2.TimeLogged
		,bd2.[Owner]
		,(@minsPassed*@UtilTC*@NConsultants) as WorkComplete
		,@minsLeft*@UtilTC*@NConsultants as LaborAvailable --LaborAvailable
		,CASE 
			WHEN bd2.Resolved_Date_Time__c IS NULL --assign resolved cases to 5 minutes for wrap-up
				THEN (lt.AvgLife - bd2.TimeLogged)*60.0
			ELSE 5.0
			END as WorkNeededMins
		
	/*	,sum(CASE 
			WHEN bd2.Resolved_Date_Time__c IS NULL --assign resolved cases to 5 minutes for wrap-up
				THEN (lt.AvgLife - bd2.TimeLogged)*60.0
			ELSE 5.0
			END) as WorkLeft
		,(@minsPassed*@UtilTC*@NConsultants) as WorkComplete
		,@minsLeft*@UtilTC*@NConsultants as LaborAvailable --LaborAvailable
		,(
			(@minsLeft*@UtilTC*@NConsultants) --LaborAvailable
			-
			(
				sum(CASE
						WHEN bd2.Resolved_Date_Time__c IS NOT NULL --assign resolved cases to 5 minutes for wrap-up
							THEN 5.0
						ELSE 
							(lt.AvgLife - bd2.TimeLogged)*60.0
					END)
				-(@minsPassed*@UtilTC*@NConsultants) --subtract estimated work completed today
			) --workToComplete
		)	as [Work to Labor Ratio (mins)]
*/
	FROM 
		BaseData bd2
		INNER JOIN LifeExpTab lt on bd2.TimeLogged>=lt.PeriodMin and bd2.TimeLogged<lt.PeriodMax --need max here to assign range
	where
		1=1
		AND bd2.[Status]='Open'
		AND bd2.[owner] IN (SELECT names FROM @names3)

OPTION (MAXRECURSION 0)