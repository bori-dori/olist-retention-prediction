/*
===============================================================================
File: 04_customer_behavior_analysis.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Analyze customer ordering behavior, repeat purchasing, purchase timing,
    customer lifecycle patterns, and geographic variation.

Core business definitions:
    Valid commercial order:
        order_status NOT IN ('canceled', 'unavailable')

    Persistent customer:
        customer_unique_id

    Repeat customer:
        A customer with at least two valid commercial orders

    90-day repeat customer:
        A customer whose second valid commercial order occurs within
        90 days after the first valid commercial order

    90-day eligibility:
        The customer's first valid order must occur at least 90 days before
        the final valid order timestamp in the dataset

Important:
    - customer_id is an order-level identifier in the Olist source data.
    - customer_unique_id is used for persistent customer analysis.
    - This script is read-only and does not modify raw source tables.
===============================================================================
*/

USE OlistDB;

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY

    /*=========================================================================
    1. Remove Existing Temporary Tables
    =========================================================================*/

    IF OBJECT_ID('tempdb..#valid_orders') IS NOT NULL
        DROP TABLE #valid_orders;

    IF OBJECT_ID('tempdb..#customer_order_sequence') IS NOT NULL
        DROP TABLE #customer_order_sequence;

    IF OBJECT_ID('tempdb..#customer_summary') IS NOT NULL
        DROP TABLE #customer_summary;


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
                'Repeat customer',
                'Customer has two or more valid commercial orders'
            ),
            (
                '90-day repeat customer',
                'Second valid order occurs within 90 days of first valid order'
            ),
            (
                '90-day eligible customer',
                'First valid order has a complete 90-day observation window'
            )
    ) AS definitions
    (
        metric_name,
        metric_definition
    );


    /*=========================================================================
    3. Build Valid Commercial Order Base

    Grain:
        One row per valid order

    customer_id is joined to the customer table to recover the persistent
    customer_unique_id.
    =========================================================================*/

    SELECT
        o.order_id,
        o.customer_id,
        c.customer_unique_id,
        c.customer_state,
        c.customer_city,
        o.order_status,
        o.order_purchase_timestamp,
        o.order_approved_at,
        o.order_delivered_carrier_date,
        o.order_delivered_customer_date,
        o.order_estimated_delivery_date
    INTO #valid_orders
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
        CX_valid_orders_order_id
    ON #valid_orders
    (
        order_id
    );


    CREATE INDEX
        IX_valid_orders_customer_purchase
    ON #valid_orders
    (
        customer_unique_id,
        order_purchase_timestamp,
        order_id
    );


    /*=========================================================================
    4. Validate the Customer Order Base
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS valid_order_rows,
        COUNT_BIG(DISTINCT order_id) AS unique_valid_orders,
        COUNT_BIG(DISTINCT customer_unique_id) AS unique_valid_customers,
        MIN(order_purchase_timestamp) AS earliest_valid_purchase,
        MAX(order_purchase_timestamp) AS latest_valid_purchase
    FROM #valid_orders;


    SELECT
        order_status,
        COUNT_BIG(*) AS order_count,
        CAST
        (
            100.0 * COUNT_BIG(*)
            / SUM(COUNT_BIG(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS order_percentage
    FROM #valid_orders
    GROUP BY
        order_status
    ORDER BY
        order_count DESC;


    /*=========================================================================
    5. Sequence Orders Within Each Persistent Customer

    ROW_NUMBER identifies first, second, and later valid orders.

    LAG calculates elapsed time since the previous order.
    =========================================================================*/

    SELECT
        vo.order_id,
        vo.customer_unique_id,
        vo.customer_state,
        vo.customer_city,
        vo.order_status,
        vo.order_purchase_timestamp,

        ROW_NUMBER() OVER
        (
            PARTITION BY vo.customer_unique_id
            ORDER BY
                vo.order_purchase_timestamp,
                vo.order_id
        ) AS customer_order_number,

        LAG(vo.order_purchase_timestamp) OVER
        (
            PARTITION BY vo.customer_unique_id
            ORDER BY
                vo.order_purchase_timestamp,
                vo.order_id
        ) AS previous_order_timestamp
    INTO #customer_order_sequence
    FROM #valid_orders AS vo;


    CREATE UNIQUE CLUSTERED INDEX
        CX_customer_order_sequence
    ON #customer_order_sequence
    (
        customer_unique_id,
        customer_order_number
    );


    /*=========================================================================
    6. Build One-Row-Per-Customer Summary

    Grain:
        One row per customer_unique_id
    =========================================================================*/

    DECLARE @latest_valid_purchase_timestamp DATETIME2;

    SELECT
        @latest_valid_purchase_timestamp =
            MAX(order_purchase_timestamp)
    FROM #valid_orders;


    SELECT
        customer_unique_id,

        MIN(order_purchase_timestamp)
            AS first_purchase_timestamp,

        MAX(order_purchase_timestamp)
            AS last_purchase_timestamp,

        MAX
        (
            CASE
                WHEN customer_order_number = 2
                    THEN order_purchase_timestamp
            END
        ) AS second_purchase_timestamp,

        COUNT_BIG(*) AS valid_order_count,

        COUNT_BIG
        (
            DISTINCT CAST(
                order_purchase_timestamp AS DATE
            )
        ) AS active_purchase_days,

        DATEDIFF
        (
            DAY,
            MIN(order_purchase_timestamp),
            MAX(order_purchase_timestamp)
        ) AS customer_lifecycle_days,

        MAX
        (
            CASE
                WHEN customer_order_number = 1
                    THEN customer_state
            END
        ) AS first_order_customer_state,

        MAX
        (
            CASE
                WHEN customer_order_number = 1
                    THEN customer_city
            END
        ) AS first_order_customer_city,

        CASE
            WHEN COUNT_BIG(*) >= 2
                THEN 1
            ELSE 0
        END AS is_repeat_customer,

        CASE
            WHEN
                DATEDIFF
                (
                    DAY,
                    MIN(order_purchase_timestamp),
                    @latest_valid_purchase_timestamp
                ) >= 90
                THEN 1
            ELSE 0
        END AS has_complete_90_day_window,

        CASE
            WHEN
                MAX
                (
                    CASE
                        WHEN customer_order_number = 2
                            THEN order_purchase_timestamp
                    END
                ) IS NOT NULL
                AND DATEDIFF
                (
                    DAY,
                    MIN(order_purchase_timestamp),
                    MAX
                    (
                        CASE
                            WHEN customer_order_number = 2
                                THEN order_purchase_timestamp
                        END
                    )
                ) BETWEEN 0 AND 90
                THEN 1
            ELSE 0
        END AS repeat_purchase_90d,

        DATEDIFF
        (
            DAY,
            MIN(order_purchase_timestamp),
            MAX
            (
                CASE
                    WHEN customer_order_number = 2
                        THEN order_purchase_timestamp
                END
            )
        ) AS days_to_second_purchase

    INTO #customer_summary
    FROM #customer_order_sequence
    GROUP BY
        customer_unique_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_customer_summary
    ON #customer_summary
    (
        customer_unique_id
    );


    /*=========================================================================
    7. Customer Summary Validation
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS customer_rows,
        COUNT_BIG(DISTINCT customer_unique_id) AS unique_customers,
        SUM(is_repeat_customer) AS repeat_customers,
        SUM(has_complete_90_day_window) AS customers_with_complete_90_day_window,
        SUM
        (
            CASE
                WHEN has_complete_90_day_window = 1
                    THEN repeat_purchase_90d
                ELSE 0
            END
        ) AS eligible_90_day_repeat_customers
    FROM #customer_summary;


    /*=========================================================================
    8. Overall Customer Purchase Frequency

    This shows the number and percentage of customers by lifetime valid
    order count.
    =========================================================================*/

    WITH frequency_distribution AS
    (
        SELECT
            valid_order_count,
            COUNT_BIG(*) AS customer_count
        FROM #customer_summary
        GROUP BY
            valid_order_count
    )
    SELECT
        valid_order_count,
        customer_count,

        CAST
        (
            100.0 * customer_count
            / SUM(customer_count) OVER ()
            AS DECIMAL(10, 2)
        ) AS customer_percentage,

        CAST
        (
            100.0 * SUM(customer_count) OVER
            (
                ORDER BY valid_order_count
                ROWS BETWEEN UNBOUNDED PRECEDING
                    AND CURRENT ROW
            )
            / SUM(customer_count) OVER ()
            AS DECIMAL(10, 2)
        ) AS cumulative_customer_percentage
    FROM frequency_distribution
    ORDER BY
        valid_order_count;


    /*=========================================================================
    9. Overall Repeat-Customer Rate

    This is a lifetime repeat-order definition within the observed dataset.

    It is different from the 90-day repeat-purchase modeling target.
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS total_customers,
        SUM(is_repeat_customer) AS repeat_customers,
        COUNT_BIG(*) - SUM(is_repeat_customer) AS one_time_customers,

        CAST
        (
            100.0 * SUM(is_repeat_customer)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS lifetime_repeat_customer_rate_pct
    FROM #customer_summary;


    /*=========================================================================
    10. Censoring-Aware 90-Day Repeat-Purchase Rate

    Only customers with a complete 90-day observation window are included
    in the denominator.
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS eligible_customers,
        SUM(repeat_purchase_90d) AS repeat_customers_within_90_days,
        COUNT_BIG(*) - SUM(repeat_purchase_90d)
            AS customers_without_90_day_repeat,

        CAST
        (
            100.0 * SUM(repeat_purchase_90d)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS repeat_purchase_rate_90d_pct
    FROM #customer_summary
    WHERE
        has_complete_90_day_window = 1;


    /*=========================================================================
    11. Observation-Window Comparison

    This demonstrates why customers without a complete 90-day window
    should not be included in the primary retention denominator.
    =========================================================================*/

    SELECT
        has_complete_90_day_window,
        COUNT_BIG(*) AS customer_count,
        SUM(repeat_purchase_90d) AS observed_90_day_repeat_customers,

        CAST
        (
            100.0 * SUM(repeat_purchase_90d)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS observed_repeat_rate_pct
    FROM #customer_summary
    GROUP BY
        has_complete_90_day_window
    ORDER BY
        has_complete_90_day_window DESC;


    /*=========================================================================
12. Time to Second Purchase
=========================================================================*/

WITH repeat_purchase_times AS
(
    SELECT
        days_to_second_purchase
    FROM #customer_summary
    WHERE
        is_repeat_customer = 1
        AND days_to_second_purchase IS NOT NULL
),
repeat_purchase_percentiles AS
(
    SELECT DISTINCT
        PERCENTILE_CONT(0.25) WITHIN GROUP
        (
            ORDER BY days_to_second_purchase
        ) OVER () AS first_quartile_days,

        PERCENTILE_CONT(0.50) WITHIN GROUP
        (
            ORDER BY days_to_second_purchase
        ) OVER () AS median_days,

        PERCENTILE_CONT(0.75) WITHIN GROUP
        (
            ORDER BY days_to_second_purchase
        ) OVER () AS third_quartile_days
    FROM repeat_purchase_times
),
repeat_purchase_aggregates AS
(
    SELECT
        COUNT_BIG(*) AS repeat_customers,
        MIN(days_to_second_purchase)
            AS minimum_days_to_second_purchase,

        AVG
        (
            CAST(
                days_to_second_purchase AS DECIMAL(18, 2)
            )
        ) AS average_days_to_second_purchase,

        MAX(days_to_second_purchase)
            AS maximum_days_to_second_purchase
    FROM repeat_purchase_times
)
SELECT
    a.repeat_customers,
    a.minimum_days_to_second_purchase,
    a.average_days_to_second_purchase,
    a.maximum_days_to_second_purchase,
    p.first_quartile_days,
    p.median_days,
    p.third_quartile_days
FROM repeat_purchase_aggregates AS a
CROSS JOIN repeat_purchase_percentiles AS p;


    /*=========================================================================
    13. Time-to-Second-Purchase Distribution

    Mutually exclusive timing bands help identify when repeat activity
    is concentrated.
    =========================================================================*/

    WITH repeat_timing AS
    (
        SELECT
            CASE
                WHEN days_to_second_purchase = 0
                    THEN 'Same day'
                WHEN days_to_second_purchase BETWEEN 1 AND 7
                    THEN '1-7 days'
                WHEN days_to_second_purchase BETWEEN 8 AND 30
                    THEN '8-30 days'
                WHEN days_to_second_purchase BETWEEN 31 AND 60
                    THEN '31-60 days'
                WHEN days_to_second_purchase BETWEEN 61 AND 90
                    THEN '61-90 days'
                WHEN days_to_second_purchase BETWEEN 91 AND 180
                    THEN '91-180 days'
                ELSE '181+ days'
            END AS repeat_timing_band,

            CASE
                WHEN days_to_second_purchase = 0 THEN 1
                WHEN days_to_second_purchase BETWEEN 1 AND 7 THEN 2
                WHEN days_to_second_purchase BETWEEN 8 AND 30 THEN 3
                WHEN days_to_second_purchase BETWEEN 31 AND 60 THEN 4
                WHEN days_to_second_purchase BETWEEN 61 AND 90 THEN 5
                WHEN days_to_second_purchase BETWEEN 91 AND 180 THEN 6
                ELSE 7
            END AS timing_order
        FROM #customer_summary
        WHERE
            is_repeat_customer = 1
            AND days_to_second_purchase IS NOT NULL
    )
    SELECT
        repeat_timing_band,
        COUNT_BIG(*) AS customer_count,

        CAST
        (
            100.0 * COUNT_BIG(*)
            / SUM(COUNT_BIG(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS repeat_customer_percentage
    FROM repeat_timing
    GROUP BY
        repeat_timing_band,
        timing_order
    ORDER BY
        timing_order;


    /*=========================================================================
    14. Order-Sequence Interval Analysis

    Unlike the first-to-second-order analysis, this section measures
    intervals between every consecutive valid order.
    =========================================================================*/

    WITH order_intervals AS
    (
        SELECT
            customer_order_number,
            DATEDIFF
            (
                DAY,
                previous_order_timestamp,
                order_purchase_timestamp
            ) AS days_since_previous_order
        FROM #customer_order_sequence
        WHERE
            previous_order_timestamp IS NOT NULL
    )
    SELECT
        customer_order_number,
        COUNT_BIG(*) AS observed_intervals,
        AVG
        (
            CAST(
                days_since_previous_order AS DECIMAL(18, 2)
            )
        ) AS average_days_since_previous_order,
        MIN(days_since_previous_order) AS minimum_interval_days,
        MAX(days_since_previous_order) AS maximum_interval_days
    FROM order_intervals
    GROUP BY
        customer_order_number
    ORDER BY
        customer_order_number;


    /*=========================================================================
    15. Monthly New and Returning Customer Activity

    New customer:
        The customer's first valid order occurred in the month.

    Returning customer:
        The customer placed a valid order after the first valid order.

    Each customer is counted once per month.
    =========================================================================*/

    WITH customer_month_activity AS
    (
        SELECT DISTINCT
            customer_unique_id,
            DATEFROMPARTS
            (
                YEAR(order_purchase_timestamp),
                MONTH(order_purchase_timestamp),
                1
            ) AS activity_month,

            MIN(order_purchase_timestamp) OVER
            (
                PARTITION BY customer_unique_id
            ) AS first_purchase_timestamp
        FROM #customer_order_sequence
    ),
    monthly_customer_status AS
    (
        SELECT
            customer_unique_id,
            activity_month,

            CASE
                WHEN
                    YEAR(first_purchase_timestamp)
                        = YEAR(activity_month)
                    AND MONTH(first_purchase_timestamp)
                        = MONTH(activity_month)
                    THEN 'New customer'
                ELSE 'Returning customer'
            END AS customer_type
        FROM customer_month_activity
    )
    SELECT
        activity_month,

        COUNT_BIG
        (
            DISTINCT customer_unique_id
        ) AS active_customers,

        COUNT_BIG
        (
            DISTINCT CASE
                WHEN customer_type = 'New customer'
                    THEN customer_unique_id
            END
        ) AS new_customers,

        COUNT_BIG
        (
            DISTINCT CASE
                WHEN customer_type = 'Returning customer'
                    THEN customer_unique_id
            END
        ) AS returning_customers,

        CAST
        (
            100.0
            * COUNT_BIG
            (
                DISTINCT CASE
                    WHEN customer_type = 'Returning customer'
                        THEN customer_unique_id
                END
            )
            / NULLIF
            (
                COUNT_BIG(DISTINCT customer_unique_id),
                0
            )
            AS DECIMAL(10, 2)
        ) AS returning_customer_share_pct
    FROM monthly_customer_status
    GROUP BY
        activity_month
    ORDER BY
        activity_month;


    /*=========================================================================
    16. Monthly First-Purchase Cohort Size and 90-Day Repeat Rate

    Recent customer cohorts without a complete 90-day observation window
    are excluded.
    =========================================================================*/

    SELECT
        DATEFROMPARTS
        (
            YEAR(first_purchase_timestamp),
            MONTH(first_purchase_timestamp),
            1
        ) AS first_purchase_month,

        COUNT_BIG(*) AS eligible_customers,

        SUM(repeat_purchase_90d)
            AS repeat_customers_within_90_days,

        CAST
        (
            100.0 * SUM(repeat_purchase_90d)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS repeat_purchase_rate_90d_pct
    FROM #customer_summary
    WHERE
        has_complete_90_day_window = 1
    GROUP BY
        DATEFROMPARTS
        (
            YEAR(first_purchase_timestamp),
            MONTH(first_purchase_timestamp),
            1
        )
    ORDER BY
        first_purchase_month;


    /*=========================================================================
    17. 90-Day Repeat Rate by First-Order Customer State

    Only states with sufficient customer volume are displayed separately.
    =========================================================================*/

    SELECT
        first_order_customer_state AS customer_state,
        COUNT_BIG(*) AS eligible_customers,
        SUM(repeat_purchase_90d)
            AS repeat_customers_within_90_days,

        CAST
        (
            100.0 * SUM(repeat_purchase_90d)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS repeat_purchase_rate_90d_pct
    FROM #customer_summary
    WHERE
        has_complete_90_day_window = 1
    GROUP BY
        first_order_customer_state
    HAVING
        COUNT_BIG(*) >= 100
    ORDER BY
        repeat_purchase_rate_90d_pct DESC,
        eligible_customers DESC;


    /*=========================================================================
    18. High-Frequency Customer Profile

    The Olist dataset contains very few customers with many orders.
    This output isolates customers with three or more valid orders.
    =========================================================================*/

    SELECT TOP (100)
        customer_unique_id,
        valid_order_count,
        active_purchase_days,
        first_purchase_timestamp,
        last_purchase_timestamp,
        customer_lifecycle_days,
        days_to_second_purchase,
        first_order_customer_state,
        first_order_customer_city
    FROM #customer_summary
    WHERE
        valid_order_count >= 3
    ORDER BY
        valid_order_count DESC,
        customer_lifecycle_days DESC,
        customer_unique_id;


    /*=========================================================================
    19. Customer Behavior KPI Summary
    =========================================================================*/

    SELECT
        'Unique valid customers' AS metric_name,
        CAST
        (
            COUNT_BIG(*) AS DECIMAL(18, 2)
        ) AS metric_value,
        'customers' AS metric_unit
    FROM #customer_summary

    UNION ALL

    SELECT
        'Lifetime repeat customers',
        CAST
        (
            SUM(is_repeat_customer)
            AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #customer_summary

    UNION ALL

    SELECT
        'Lifetime repeat customer rate',
        CAST
        (
            100.0 * SUM(is_repeat_customer)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(18, 2)
        ),
        'percent'
    FROM #customer_summary

    UNION ALL

    SELECT
        'Eligible 90-day customers',
        CAST
        (
            COUNT_BIG(*) AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #customer_summary
    WHERE
        has_complete_90_day_window = 1

    UNION ALL

    SELECT
        '90-day repeat customers',
        CAST
        (
            SUM(repeat_purchase_90d)
            AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #customer_summary
    WHERE
        has_complete_90_day_window = 1

    UNION ALL

    SELECT
        '90-day repeat purchase rate',
        CAST
        (
            100.0 * SUM(repeat_purchase_90d)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(18, 2)
        ),
        'percent'
    FROM #customer_summary
    WHERE
        has_complete_90_day_window = 1

    UNION ALL

    SELECT
        'Average valid orders per customer',
        CAST
        (
            AVG(
                CAST(
                    valid_order_count AS DECIMAL(18, 4)
                )
            )
            AS DECIMAL(18, 2)
        ),
        'orders'
    FROM #customer_summary

    UNION ALL

    SELECT
        'Average days to second purchase',
        CAST
        (
            AVG(
                CAST(
                    days_to_second_purchase AS DECIMAL(18, 4)
                )
            )
            AS DECIMAL(18, 2)
        ),
        'days'
    FROM #customer_summary
    WHERE
        is_repeat_customer = 1
        AND days_to_second_purchase IS NOT NULL;


    /*=========================================================================
    20. Analysis Interpretation Guide
    =========================================================================*/

    SELECT
        analysis_topic,
        interpretation_rule
    FROM
    (
        VALUES
            (
                'Customer identity',
                'Use customer_unique_id rather than customer_id for repeat-purchase analysis.'
            ),
            (
                'Lifetime repeat rate',
                'Measures repeat purchasing anywhere in the observed dataset and is subject to right censoring.'
            ),
            (
                '90-day repeat rate',
                'Uses only customers with a complete 90-day observation window.'
            ),
            (
                'Recent cohorts',
                'Do not compare incomplete recent cohorts with mature cohorts.'
            ),
            (
                'Multiple same-day orders',
                'Separate valid orders are retained even when purchase dates are identical.'
            ),
            (
                'Business causality',
                'Observed customer differences are descriptive associations and do not establish causal effects.'
            )
    ) AS interpretation
    (
        analysis_topic,
        interpretation_rule
    );


    /*=========================================================================
    21. Remove Temporary Tables
    =========================================================================*/

    DROP TABLE #customer_summary;
    DROP TABLE #customer_order_sequence;
    DROP TABLE #valid_orders;


    PRINT '04_customer_behavior_analysis.sql completed successfully.';

END TRY

BEGIN CATCH

    IF OBJECT_ID('tempdb..#customer_summary') IS NOT NULL
        DROP TABLE #customer_summary;

    IF OBJECT_ID('tempdb..#customer_order_sequence') IS NOT NULL
        DROP TABLE #customer_order_sequence;

    IF OBJECT_ID('tempdb..#valid_orders') IS NOT NULL
        DROP TABLE #valid_orders;

    PRINT '04_customer_behavior_analysis.sql failed.';

    THROW;

END CATCH;