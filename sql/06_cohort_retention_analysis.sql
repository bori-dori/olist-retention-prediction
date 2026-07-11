/*
===============================================================================
File: 06_cohort_retention_analysis.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Analyze monthly customer retention using first-purchase cohorts.

Core definitions:
    Valid commercial order:
        order_status NOT IN ('canceled', 'unavailable')

    Persistent customer:
        customer_unique_id

    Cohort month:
        Month of the customer's first valid commercial order

    Activity month:
        Month in which the customer placed at least one valid commercial order

    Cohort age:
        Number of months between cohort month and activity month

    Retention rate:
        Active customers at a cohort age divided by original cohort size

Important:
    - Customers are counted once per activity month.
    - Multiple orders in the same month do not inflate retention.
    - Recent cohorts are right-censored and cannot be evaluated at later ages.
    - Only fully observable cohort ages are included in aggregate retention.
    - Raw source tables are not modified.
===============================================================================
*/

USE OlistDB;

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY

    /*=========================================================================
    1. Remove Existing Temporary Tables
    =========================================================================*/

    IF OBJECT_ID('tempdb..#valid_customer_orders') IS NOT NULL
        DROP TABLE #valid_customer_orders;

    IF OBJECT_ID('tempdb..#customer_cohorts') IS NOT NULL
        DROP TABLE #customer_cohorts;

    IF OBJECT_ID('tempdb..#customer_month_activity') IS NOT NULL
        DROP TABLE #customer_month_activity;

    IF OBJECT_ID('tempdb..#cohort_activity') IS NOT NULL
        DROP TABLE #cohort_activity;

    IF OBJECT_ID('tempdb..#cohort_sizes') IS NOT NULL
        DROP TABLE #cohort_sizes;

    IF OBJECT_ID('tempdb..#cohort_retention') IS NOT NULL
        DROP TABLE #cohort_retention;


    /*=========================================================================
    2. Display Business Definitions
    =========================================================================*/

    SELECT
        metric_name,
        metric_definition
    FROM
    (
        VALUES
            (
                'Valid commercial order',
                'Order status is not canceled or unavailable'
            ),
            (
                'Persistent customer',
                'Customer identity is defined using customer_unique_id'
            ),
            (
                'Cohort month',
                'Month of the customer''s first valid commercial order'
            ),
            (
                'Activity month',
                'Month in which the customer placed at least one valid order'
            ),
            (
                'Cohort age',
                'Number of whole calendar months since the cohort month'
            ),
            (
                'Monthly retention',
                'Active customers at a cohort age divided by original cohort size'
            ),
            (
                'Observable cohort age',
                'Cohort age that occurs on or before the final observed activity month'
            )
    ) AS definitions
    (
        metric_name,
        metric_definition
    );


    /*=========================================================================
    3. Build Valid Customer-Order Base

    Grain:
        One row per valid order
    =========================================================================*/

    SELECT
        o.order_id,
        c.customer_unique_id,
        c.customer_state,
        o.order_status,
        o.order_purchase_timestamp,

        DATEFROMPARTS
        (
            YEAR(o.order_purchase_timestamp),
            MONTH(o.order_purchase_timestamp),
            1
        ) AS order_month

    INTO #valid_customer_orders
    FROM dbo.olist_orders_dataset AS o
    INNER JOIN dbo.olist_customers_dataset AS c
        ON c.customer_id = o.customer_id
    WHERE
        o.order_status NOT IN
        (
            'canceled',
            'unavailable'
        )
        AND o.order_id IS NOT NULL
        AND c.customer_unique_id IS NOT NULL
        AND o.order_purchase_timestamp IS NOT NULL;


    CREATE UNIQUE CLUSTERED INDEX
        CX_valid_customer_orders
    ON #valid_customer_orders
    (
        order_id
    );


    CREATE INDEX
        IX_valid_customer_orders_customer_month
    ON #valid_customer_orders
    (
        customer_unique_id,
        order_month
    );


    /*=========================================================================
    4. Validate Valid-Order Base
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS valid_order_rows,
        COUNT(DISTINCT order_id) AS unique_valid_orders,
        COUNT(DISTINCT customer_unique_id) AS unique_valid_customers,
        MIN(order_purchase_timestamp) AS earliest_valid_purchase,
        MAX(order_purchase_timestamp) AS latest_valid_purchase,
        MIN(order_month) AS earliest_activity_month,
        MAX(order_month) AS latest_activity_month
    FROM #valid_customer_orders;


    /*=========================================================================
    5. Assign Each Customer to a First-Purchase Cohort

    Grain:
        One row per customer_unique_id
    =========================================================================*/

    SELECT
        customer_unique_id,

        MIN(order_purchase_timestamp)
            AS first_purchase_timestamp,

        MIN(order_month)
            AS cohort_month,

        MAX(order_purchase_timestamp)
            AS last_purchase_timestamp,

        COUNT_BIG(*) AS valid_order_count,

        MAX(customer_state)
            AS customer_state

    INTO #customer_cohorts
    FROM #valid_customer_orders
    GROUP BY
        customer_unique_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_customer_cohorts
    ON #customer_cohorts
    (
        customer_unique_id
    );


    /*=========================================================================
    6. Build One Row per Customer per Activity Month

    Multiple orders from the same customer in the same month count only once.
    =========================================================================*/

    SELECT DISTINCT
        customer_unique_id,
        order_month AS activity_month

    INTO #customer_month_activity
    FROM #valid_customer_orders;


    CREATE UNIQUE CLUSTERED INDEX
        CX_customer_month_activity
    ON #customer_month_activity
    (
        customer_unique_id,
        activity_month
    );


    /*=========================================================================
    7. Build Customer-Cohort Activity Table

    Grain:
        One row per customer per observed activity month
    =========================================================================*/

    SELECT
        c.customer_unique_id,
        c.cohort_month,
        a.activity_month,

        DATEDIFF
        (
            MONTH,
            c.cohort_month,
            a.activity_month
        ) AS cohort_age_month,

        c.customer_state

    INTO #cohort_activity
    FROM #customer_cohorts AS c
    INNER JOIN #customer_month_activity AS a
        ON a.customer_unique_id = c.customer_unique_id
    WHERE
        a.activity_month >= c.cohort_month;


    CREATE UNIQUE CLUSTERED INDEX
        CX_cohort_activity
    ON #cohort_activity
    (
        cohort_month,
        cohort_age_month,
        customer_unique_id
    );


    /*=========================================================================
    8. Validate Cohort Assignment and Activity
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS customer_month_rows,
        COUNT(DISTINCT customer_unique_id)
            AS customers_with_activity,
        MIN(cohort_month) AS earliest_cohort_month,
        MAX(cohort_month) AS latest_cohort_month,
        MIN(cohort_age_month) AS minimum_cohort_age,
        MAX(cohort_age_month) AS maximum_cohort_age
    FROM #cohort_activity;


    SELECT
        COUNT_BIG(*) AS invalid_negative_cohort_age_rows
    FROM #cohort_activity
    WHERE
        cohort_age_month < 0;


    /*=========================================================================
    9. Calculate Cohort Sizes

    Grain:
        One row per cohort month
    =========================================================================*/

    DECLARE @latest_activity_month DATE;

    SELECT
        @latest_activity_month = MAX(activity_month)
    FROM #cohort_activity;


    SELECT
        cohort_month,

        COUNT_BIG(*) AS cohort_size,

        DATEDIFF
        (
            MONTH,
            cohort_month,
            @latest_activity_month
        ) AS maximum_observable_cohort_age

    INTO #cohort_sizes
    FROM #customer_cohorts
    GROUP BY
        cohort_month;


    CREATE UNIQUE CLUSTERED INDEX
        CX_cohort_sizes
    ON #cohort_sizes
    (
        cohort_month
    );


    /*=========================================================================
    10. Review Cohort Sizes and Observable Follow-Up
    =========================================================================*/

    SELECT
        cohort_month,
        cohort_size,
        maximum_observable_cohort_age,

        CASE
            WHEN maximum_observable_cohort_age >= 1
                THEN 1
            ELSE 0
        END AS month_1_observable,

        CASE
            WHEN maximum_observable_cohort_age >= 3
                THEN 1
            ELSE 0
        END AS month_3_observable,

        CASE
            WHEN maximum_observable_cohort_age >= 6
                THEN 1
            ELSE 0
        END AS month_6_observable,

        CASE
            WHEN maximum_observable_cohort_age >= 12
                THEN 1
            ELSE 0
        END AS month_12_observable
    FROM #cohort_sizes
    ORDER BY
        cohort_month;


    /*=========================================================================
    11. Build Cohort Retention Table

    Grain:
        One row per cohort month and cohort age
    =========================================================================*/

    WITH cohort_age_activity AS
    (
        SELECT
            cohort_month,
            cohort_age_month,

            COUNT_BIG
            (
                DISTINCT customer_unique_id
            ) AS active_customers

        FROM #cohort_activity
        GROUP BY
            cohort_month,
            cohort_age_month
    )
    SELECT
        a.cohort_month,
        a.cohort_age_month,
        s.cohort_size,
        a.active_customers,
        s.maximum_observable_cohort_age,

        CAST
        (
            100.0 * a.active_customers
            / NULLIF(s.cohort_size, 0)
            AS DECIMAL(10, 4)
        ) AS retention_rate_pct,

        CASE
            WHEN
                a.cohort_age_month
                <= s.maximum_observable_cohort_age
                THEN 1
            ELSE 0
        END AS is_fully_observable

    INTO #cohort_retention
    FROM cohort_age_activity AS a
    INNER JOIN #cohort_sizes AS s
        ON s.cohort_month = a.cohort_month;


    CREATE UNIQUE CLUSTERED INDEX
        CX_cohort_retention
    ON #cohort_retention
    (
        cohort_month,
        cohort_age_month
    );


    /*=========================================================================
    12. Long-Format Cohort Retention Results
    =========================================================================*/

    SELECT
        cohort_month,
        cohort_age_month,
        cohort_size,
        active_customers,
        retention_rate_pct,
        maximum_observable_cohort_age,
        is_fully_observable
    FROM #cohort_retention
    WHERE
        cohort_age_month <= 12
    ORDER BY
        cohort_month,
        cohort_age_month;


    /*=========================================================================
    13. Cohort Retention Matrix: Months 0 through 12

    NULL means the cohort age was not observable or no returning customers
    were observed at that age.
    =========================================================================*/

    SELECT
        s.cohort_month,
        s.cohort_size,

        CAST(100.00 AS DECIMAL(10, 2))
            AS month_0_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 1
                    AND s.maximum_observable_cohort_age >= 1
                    THEN r.retention_rate_pct
            END
        ) AS month_1_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 2
                    AND s.maximum_observable_cohort_age >= 2
                    THEN r.retention_rate_pct
            END
        ) AS month_2_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 3
                    AND s.maximum_observable_cohort_age >= 3
                    THEN r.retention_rate_pct
            END
        ) AS month_3_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 4
                    AND s.maximum_observable_cohort_age >= 4
                    THEN r.retention_rate_pct
            END
        ) AS month_4_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 5
                    AND s.maximum_observable_cohort_age >= 5
                    THEN r.retention_rate_pct
            END
        ) AS month_5_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 6
                    AND s.maximum_observable_cohort_age >= 6
                    THEN r.retention_rate_pct
            END
        ) AS month_6_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 7
                    AND s.maximum_observable_cohort_age >= 7
                    THEN r.retention_rate_pct
            END
        ) AS month_7_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 8
                    AND s.maximum_observable_cohort_age >= 8
                    THEN r.retention_rate_pct
            END
        ) AS month_8_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 9
                    AND s.maximum_observable_cohort_age >= 9
                    THEN r.retention_rate_pct
            END
        ) AS month_9_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 10
                    AND s.maximum_observable_cohort_age >= 10
                    THEN r.retention_rate_pct
            END
        ) AS month_10_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 11
                    AND s.maximum_observable_cohort_age >= 11
                    THEN r.retention_rate_pct
            END
        ) AS month_11_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 12
                    AND s.maximum_observable_cohort_age >= 12
                    THEN r.retention_rate_pct
            END
        ) AS month_12_retention_pct

    FROM #cohort_sizes AS s
    LEFT JOIN #cohort_retention AS r
        ON r.cohort_month = s.cohort_month
        AND r.cohort_age_month BETWEEN 1 AND 12
    GROUP BY
        s.cohort_month,
        s.cohort_size,
        s.maximum_observable_cohort_age
    ORDER BY
        s.cohort_month;


    /*=========================================================================
    14. Weighted Retention by Cohort Age

    Only cohorts with a complete observation window for each age are used.

    Weighted retention:
        Total active customers / total eligible cohort customers
    =========================================================================*/

    WITH eligible_cohort_retention AS
    (
        SELECT
            s.cohort_month,
            s.cohort_size,
            ages.cohort_age_month,

            COALESCE
            (
                r.active_customers,
                0
            ) AS active_customers

        FROM #cohort_sizes AS s
        CROSS JOIN
        (
            SELECT 1 AS cohort_age_month
            UNION ALL SELECT 2
            UNION ALL SELECT 3
            UNION ALL SELECT 4
            UNION ALL SELECT 5
            UNION ALL SELECT 6
            UNION ALL SELECT 7
            UNION ALL SELECT 8
            UNION ALL SELECT 9
            UNION ALL SELECT 10
            UNION ALL SELECT 11
            UNION ALL SELECT 12
        ) AS ages
        LEFT JOIN #cohort_retention AS r
            ON r.cohort_month = s.cohort_month
            AND r.cohort_age_month
                = ages.cohort_age_month
        WHERE
            s.maximum_observable_cohort_age
                >= ages.cohort_age_month
    )
    SELECT
        cohort_age_month,

        COUNT_BIG(*) AS eligible_cohorts,

        SUM(cohort_size)
            AS eligible_customers,

        SUM(active_customers)
            AS active_customers,

        CAST
        (
            100.0 * SUM(active_customers)
            / NULLIF(SUM(cohort_size), 0)
            AS DECIMAL(10, 4)
        ) AS weighted_retention_rate_pct,

        AVG
        (
            CAST
            (
                100.0 * active_customers
                / NULLIF(cohort_size, 0)
                AS DECIMAL(18, 4)
            )
        ) AS unweighted_average_cohort_retention_pct

    FROM eligible_cohort_retention
    GROUP BY
        cohort_age_month
    ORDER BY
        cohort_age_month;


    /*=========================================================================
    15. Key Retention Milestones by Cohort

    Focuses on months 1, 3, 6, and 12.
    =========================================================================*/

    SELECT
        s.cohort_month,
        s.cohort_size,
        s.maximum_observable_cohort_age,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 1
                    AND s.maximum_observable_cohort_age >= 1
                    THEN r.active_customers
            END
        ) AS month_1_active_customers,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 1
                    AND s.maximum_observable_cohort_age >= 1
                    THEN r.retention_rate_pct
            END
        ) AS month_1_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 3
                    AND s.maximum_observable_cohort_age >= 3
                    THEN r.active_customers
            END
        ) AS month_3_active_customers,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 3
                    AND s.maximum_observable_cohort_age >= 3
                    THEN r.retention_rate_pct
            END
        ) AS month_3_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 6
                    AND s.maximum_observable_cohort_age >= 6
                    THEN r.active_customers
            END
        ) AS month_6_active_customers,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 6
                    AND s.maximum_observable_cohort_age >= 6
                    THEN r.retention_rate_pct
            END
        ) AS month_6_retention_pct,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 12
                    AND s.maximum_observable_cohort_age >= 12
                    THEN r.active_customers
            END
        ) AS month_12_active_customers,

        MAX
        (
            CASE
                WHEN r.cohort_age_month = 12
                    AND s.maximum_observable_cohort_age >= 12
                    THEN r.retention_rate_pct
            END
        ) AS month_12_retention_pct

    FROM #cohort_sizes AS s
    LEFT JOIN #cohort_retention AS r
        ON r.cohort_month = s.cohort_month
        AND r.cohort_age_month IN
        (
            1,
            3,
            6,
            12
        )
    GROUP BY
        s.cohort_month,
        s.cohort_size,
        s.maximum_observable_cohort_age
    ORDER BY
        s.cohort_month;


    /*=========================================================================
    16. Customer Retention by First-Purchase State

    A customer is retained if they return in a later calendar month.

    This output is descriptive and does not control for cohort maturity.
    =========================================================================*/

    WITH customer_retention_status AS
    (
        SELECT
            c.customer_unique_id,
            c.customer_state,
            c.cohort_month,

            MAX
            (
                CASE
                    WHEN a.cohort_age_month >= 1
                        THEN 1
                    ELSE 0
                END
            ) AS returned_in_later_month

        FROM #customer_cohorts AS c
        LEFT JOIN #cohort_activity AS a
            ON a.customer_unique_id
                = c.customer_unique_id
        GROUP BY
            c.customer_unique_id,
            c.customer_state,
            c.cohort_month
    )
    SELECT
        customer_state,
        COUNT_BIG(*) AS customers,

        SUM(returned_in_later_month)
            AS customers_returning_in_later_month,

        CAST
        (
            100.0 * SUM(returned_in_later_month)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS later_month_return_rate_pct

    FROM customer_retention_status
    GROUP BY
        customer_state
    HAVING
        COUNT_BIG(*) >= 100
    ORDER BY
        later_month_return_rate_pct DESC,
        customers DESC;


    /*=========================================================================
    17. Cohort Size Growth

    Shows acquisition volume by first-purchase month.
    =========================================================================*/

    WITH cohort_growth AS
    (
        SELECT
            cohort_month,
            cohort_size,

            LAG(cohort_size) OVER
            (
                ORDER BY cohort_month
            ) AS previous_month_cohort_size

        FROM #cohort_sizes
    )
    SELECT
        cohort_month,
        cohort_size,
        previous_month_cohort_size,

        cohort_size
            - previous_month_cohort_size
            AS cohort_size_change,

        CAST
        (
            100.0
            * (
                cohort_size
                - previous_month_cohort_size
            )
            / NULLIF(previous_month_cohort_size, 0)
            AS DECIMAL(10, 2)
        ) AS cohort_size_growth_pct

    FROM cohort_growth
    ORDER BY
        cohort_month;


    /*=========================================================================
    18. Cohort Retention KPI Summary
    =========================================================================*/

    WITH milestone_retention AS
    (
        SELECT
            ages.cohort_age_month,

            SUM(s.cohort_size)
                AS eligible_customers,

            SUM
            (
                COALESCE(
                    r.active_customers,
                    0
                )
            ) AS active_customers

        FROM #cohort_sizes AS s
        CROSS JOIN
        (
            SELECT 1 AS cohort_age_month
            UNION ALL SELECT 3
            UNION ALL SELECT 6
            UNION ALL SELECT 12
        ) AS ages
        LEFT JOIN #cohort_retention AS r
            ON r.cohort_month = s.cohort_month
            AND r.cohort_age_month
                = ages.cohort_age_month
        WHERE
            s.maximum_observable_cohort_age
                >= ages.cohort_age_month
        GROUP BY
            ages.cohort_age_month
    )
    SELECT
        'Total customer cohorts' AS metric_name,
        CAST
        (
            COUNT_BIG(*) AS DECIMAL(18, 2)
        ) AS metric_value,
        'cohorts' AS metric_unit
    FROM #cohort_sizes

    UNION ALL

    SELECT
        'Total cohort customers',
        CAST
        (
            SUM(cohort_size)
            AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #cohort_sizes

    UNION ALL

    SELECT
        'Weighted month 1 retention',
        CAST
        (
            100.0 * active_customers
            / NULLIF(eligible_customers, 0)
            AS DECIMAL(18, 4)
        ),
        'percent'
    FROM milestone_retention
    WHERE
        cohort_age_month = 1

    UNION ALL

    SELECT
        'Weighted month 3 retention',
        CAST
        (
            100.0 * active_customers
            / NULLIF(eligible_customers, 0)
            AS DECIMAL(18, 4)
        ),
        'percent'
    FROM milestone_retention
    WHERE
        cohort_age_month = 3

    UNION ALL

    SELECT
        'Weighted month 6 retention',
        CAST
        (
            100.0 * active_customers
            / NULLIF(eligible_customers, 0)
            AS DECIMAL(18, 4)
        ),
        'percent'
    FROM milestone_retention
    WHERE
        cohort_age_month = 6

    UNION ALL

    SELECT
        'Weighted month 12 retention',
        CAST
        (
            100.0 * active_customers
            / NULLIF(eligible_customers, 0)
            AS DECIMAL(18, 4)
        ),
        'percent'
    FROM milestone_retention
    WHERE
        cohort_age_month = 12;


    /*=========================================================================
    19. Interpretation Guide
    =========================================================================*/

    SELECT
        analysis_topic,
        interpretation_rule
    FROM
    (
        VALUES
            (
                'Month 0',
                'Month 0 retention is always 100 percent because it represents the acquisition month.'
            ),
            (
                'Monthly activity',
                'A customer is counted once per calendar month regardless of the number of orders.'
            ),
            (
                'Right censoring',
                'Recent cohorts cannot be evaluated at later cohort ages and must not be treated as zero retention.'
            ),
            (
                'Weighted retention',
                'Weights each eligible cohort by its customer count.'
            ),
            (
                'Unweighted retention',
                'Gives every cohort equal influence regardless of cohort size.'
            ),
            (
                'Sparse repeat behavior',
                'Very low monthly retention may reflect the marketplace purchase cycle rather than a data-processing error.'
            ),
            (
                'Causal interpretation',
                'Cohort differences are descriptive and do not identify the causal effect of product or marketing changes.'
            )
    ) AS interpretation
    (
        analysis_topic,
        interpretation_rule
    );


    /*=========================================================================
    20. Remove Temporary Tables
    =========================================================================*/

    DROP TABLE #cohort_retention;
    DROP TABLE #cohort_sizes;
    DROP TABLE #cohort_activity;
    DROP TABLE #customer_month_activity;
    DROP TABLE #customer_cohorts;
    DROP TABLE #valid_customer_orders;


    PRINT '06_cohort_retention_analysis.sql completed successfully.';

END TRY

BEGIN CATCH

    IF OBJECT_ID('tempdb..#cohort_retention') IS NOT NULL
        DROP TABLE #cohort_retention;

    IF OBJECT_ID('tempdb..#cohort_sizes') IS NOT NULL
        DROP TABLE #cohort_sizes;

    IF OBJECT_ID('tempdb..#cohort_activity') IS NOT NULL
        DROP TABLE #cohort_activity;

    IF OBJECT_ID('tempdb..#customer_month_activity') IS NOT NULL
        DROP TABLE #customer_month_activity;

    IF OBJECT_ID('tempdb..#customer_cohorts') IS NOT NULL
        DROP TABLE #customer_cohorts;

    IF OBJECT_ID('tempdb..#valid_customer_orders') IS NOT NULL
        DROP TABLE #valid_customer_orders;

    PRINT '06_cohort_retention_analysis.sql failed.';

    THROW;

END CATCH;